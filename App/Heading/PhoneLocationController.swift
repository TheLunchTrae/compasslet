import CoreLocation
import Foundation
import MapKit
import Observation

enum PhoneLocationEvent {
  case location(CLLocation), authorizationChanged, unavailable
}

@MainActor
protocol PhoneLocationSensor: AnyObject {
  var authorized: Bool { get }
  var precise: Bool { get }
  var receive: ((PhoneLocationEvent) -> Void)? { get set }
  func start()
  func stop()
}

/// Foreground phone fixes never enter the driving pipeline or shared storage.
@MainActor
final class DevicePhoneLocationSensor: NSObject, PhoneLocationSensor,
  @preconcurrency CLLocationManagerDelegate
{
  /// Made on first use, when the controller starts and reads authorization, so a sensor that
  /// never starts, such as one a view builds and discards, allocates no manager.
  private lazy var authorizationManager: CLLocationManager = {
    let manager = CLLocationManager()
    manager.delegate = self
    return manager
  }()
  private var manager: CLLocationManager?
  var receive: ((PhoneLocationEvent) -> Void)?

  /// Whether the app has access, which Location Services being off also denies.
  var authorized: Bool {
    [.authorizedWhenInUse, .authorizedAlways].contains(authorizationManager.authorizationStatus)
  }
  var precise: Bool { authorizationManager.accuracyAuthorization == .fullAccuracy }

  func start() {
    guard manager == nil, authorized else { return }
    let manager = CLLocationManager()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.distanceFilter = kCLDistanceFilterNone
    self.manager = manager
    manager.startUpdatingLocation()
  }

  func stop() {
    manager?.stopUpdatingLocation()
    manager?.delegate = nil
    manager = nil
  }

  isolated deinit { manager?.stopUpdatingLocation() }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard manager === authorizationManager || manager === self.manager else { return }
    receive?(.authorizationChanged)
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard manager === self.manager, let location = locations.last else { return }
    receive?(.location(location))
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
    guard manager === self.manager else { return }
    receive?(.unavailable)
  }
}

@MainActor
protocol PhoneCityLookup: AnyObject {
  func lookup(_ location: CLLocation, completion: @escaping @MainActor (String?) -> Void)
  func cancel()
}

@MainActor
final class ApplePhoneCityLookup: PhoneCityLookup {
  private var request: MKReverseGeocodingRequest?
  private var task: Task<Void, Never>?

  func lookup(_ location: CLLocation, completion: @escaping @MainActor (String?) -> Void) {
    cancel()
    guard let request = MKReverseGeocodingRequest(location: location) else {
      completion(nil)
      return
    }
    request.preferredLocale = .current
    self.request = request
    task = Task {
      let items = try? await request.mapItems
      guard !Task.isCancelled else { return }
      completion(items?.first?.addressRepresentations?.cityWithContext)
    }
  }

  func cancel() {
    task?.cancel()
    request?.cancel()
    task = nil
    request = nil
  }

  isolated deinit {
    task?.cancel()
    request?.cancel()
  }
}

@MainActor @Observable
final class PhoneLocationController {
  /// How often to ask iOS about location access while good fixes keep coming, in case iOS didn't
  /// report a change. Each question can block the main thread.
  static let accessCheckInterval: TimeInterval = 10
  /// How long after a good fix arrives it still shows that location access holds.
  static let recentFixLimit: TimeInterval = 2

  private(set) var location: CLLocation?
  private(set) var approximate = false
  private(set) var city: String?
  private let cityLookup: any PhoneCityLookup
  @ObservationIgnored private var lastFoundCity: (name: String, place: CLLocation)?
  @ObservationIgnored private var cityLookupPlace: CLLocation?
  @ObservationIgnored private var lastCityLookupFailed = false
  @ObservationIgnored private var lastCityAttempt: Date?
  private let sensor: any PhoneLocationSensor
  private let now: () -> Date
  @ObservationIgnored private var active = false
  @ObservationIgnored private var acquiring = false
  @ObservationIgnored private var session: UUID?
  @ObservationIgnored private var accessCheckedAt: Date?
  /// When the fix on screen arrived, which can be well after its own time.
  @ObservationIgnored private var fixArrivedAt: Date?

  init(
    sensor: any PhoneLocationSensor = DevicePhoneLocationSensor(),
    cityLookup: any PhoneCityLookup = ApplePhoneCityLookup(),
    now: @escaping () -> Date = Date.init
  ) {
    self.sensor = sensor
    self.cityLookup = cityLookup
    self.now = now
    sensor.receive = { [weak self] event in self?.receive(event) }
  }

  isolated deinit {
    sensor.stop()
    cityLookup.cancel()
  }

  var elevation: Double? {
    guard let location, location.altitude.isFinite,
      location.verticalAccuracy.isFinite, location.verticalAccuracy > 0,
      location.verticalAccuracy <= 50
    else { return nil }
    return location.altitude
  }

  func start() {
    hideLocation()
    active = true
    refreshAuthorization()
  }

  func stop(preservingLastReading: Bool = false) {
    if preservingLastReading {
      // The reading outlasts the checks, so keep it only if access still holds now.
      accessCheckedAt = nil
      tick()
    }
    session = nil
    active = false
    if acquiring { sensor.stop() }
    acquiring = false
    cancelCityLookup()
    if !preservingLastReading {
      hideLocation()
      approximate = false
    }
  }

  func run(preservingLastReadingOnStop: Bool = false) async {
    guard !Task.isCancelled else { return }
    let token = UUID()
    session = token
    start()
    defer {
      if session == token { stop(preservingLastReading: preservingLastReadingOnStop) }
    }
    while !Task.isCancelled, session == token {
      tick()
      do { try await Task.sleep(for: .seconds(1)) } catch { break }
    }
  }

  func tick() {
    guard active else { return }
    if isAccessCheckDue { refreshAuthorization() }
    if let location, !(0...30).contains(now().timeIntervalSince(location.timestamp)) {
      hideLocation()
    }
  }

  private var isAccessCheckDue: Bool {
    guard location != nil, let accessCheckedAt, let fixArrivedAt else { return true }
    return !(0..<Self.accessCheckInterval).contains(now().timeIntervalSince(accessCheckedAt))
      || !(0..<Self.recentFixLimit).contains(now().timeIntervalSince(fixArrivedAt))
  }

  private func refreshAuthorization() {
    let allowed = active && sensor.authorized
    approximate = allowed && !sensor.precise
    if !allowed || approximate { clearLocation() }
    if allowed && !acquiring {
      acquiring = true
      sensor.start()
    } else if !allowed && acquiring {
      acquiring = false
      sensor.stop()
    }
    accessCheckedAt = now()
  }

  private func receive(_ event: PhoneLocationEvent) {
    guard active else {
      if case .authorizationChanged = event {
        approximate = sensor.authorized && !sensor.precise
        if !sensor.authorized || !sensor.precise { clearLocation() }
      }
      return
    }
    let isFix = if case .location = event { true } else { false }
    if !isFix { refreshAuthorization() }
    switch event {
    case .authorizationChanged: break
    case .unavailable: hideLocation()
    case .location(let fix):
      guard acquiring, !approximate, CLLocationCoordinate2DIsValid(fix.coordinate),
        fix.horizontalAccuracy.isFinite, (0...100).contains(fix.horizontalAccuracy),
        (0...30).contains(now().timeIntervalSince(fix.timestamp))
      else { hideLocation(); return }
      location = fix
      fixArrivedAt = now()
      updateCity(for: fix)
    }
  }

  private func clearLocation() {
    lastFoundCity = nil
    hideLocation()
  }

  private func hideLocation() {
    location = nil
    city = nil
    cancelCityLookup()
  }

  private func cancelCityLookup() {
    cityLookupPlace = nil
    cityLookup.cancel()
  }

  private func updateCity(for fix: CLLocation) {
    if let cityLookupPlace, fix.distance(from: cityLookupPlace) >= 500 {
      cancelCityLookup()
      lastCityLookupFailed = true
    }
    showCity(at: fix)
    guard cityLookupPlace == nil else { return }
    let elapsed = lastCityAttempt.map { now().timeIntervalSince($0) } ?? .infinity
    guard elapsed >= (isNearLastFoundCity(fix) ? 600 : 60) else { return }
    cityLookupPlace = fix
    lastCityAttempt = now()
    cityLookup.lookup(fix) { [weak self] foundCity in
      guard let self, self.cityLookupPlace === fix, let location = self.location else { return }
      self.cityLookupPlace = nil
      self.lastCityLookupFailed = foundCity == nil
      if let foundCity { self.lastFoundCity = (foundCity, fix) }
      self.showCity(at: location)
    }
  }

  private func isNearLastFoundCity(_ place: CLLocation) -> Bool {
    lastFoundCity.map { place.distance(from: $0.place) < 500 } ?? false
  }

  private func showCity(at place: CLLocation) {
    if isNearLastFoundCity(place) {
      city = lastFoundCity?.name
    } else if lastCityLookupFailed {
      city = nil
    }
  }
}
