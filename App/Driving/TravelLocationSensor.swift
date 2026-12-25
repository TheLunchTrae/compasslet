import CompassCore
import CoreLocation
import Foundation

enum TravelAuthorization { case notDetermined, authorized, denied, restricted }
enum TravelSensorEvent {
  case reading(TravelReading)
  case authorizationChanged
  case authorizationLost
  case interrupted
  /// Location can't start because the app isn't in use, as after a start in the background.
  case notInUse
}

@MainActor
protocol TravelLocationSensor: AnyObject {
  var authorization: TravelAuthorization { get }
  var fullAccuracy: Bool { get }
  var servicesEnabled: Bool { get }
  var receive: ((TravelSensorEvent) -> Void)? { get set }
  func requestAuthorization()
  func start()
  func stop()
}

/// Each drive gets its own manager so delayed delegate deliveries cannot cross drives.
@MainActor
final class DeviceTravelLocationSensor: NSObject, TravelLocationSensor,
  @preconcurrency CLLocationManagerDelegate
{
  private let authorizationManager = CLLocationManager()
  private var manager: CLLocationManager?
  private var backgroundSession: CLBackgroundActivitySession?
  private var diagnostics: Task<Void, Never>?
  var receive: ((TravelSensorEvent) -> Void)?

  override init() {
    super.init()
    authorizationManager.delegate = self
  }

  var authorization: TravelAuthorization {
    switch authorizationManager.authorizationStatus {
    case .notDetermined: .notDetermined
    case .authorizedAlways, .authorizedWhenInUse: .authorized
    case .restricted: .restricted
    default: .denied
    }
  }
  var fullAccuracy: Bool { authorizationManager.accuracyAuthorization == .fullAccuracy }
  var servicesEnabled: Bool { CLLocationManager.locationServicesEnabled() }

  func requestAuthorization() { authorizationManager.requestWhenInUseAuthorization() }

  func start() {
    guard manager == nil else { return }
    let manager = CLLocationManager()
    manager.delegate = self
    manager.activityType = .automotiveNavigation
    manager.pausesLocationUpdatesAutomatically = false
    manager.allowsBackgroundLocationUpdates = true
    manager.showsBackgroundLocationIndicator = true
    let session = CLBackgroundActivitySession()
    backgroundSession = session
    self.manager = manager
    watchDiagnostics(of: session)
    manager.startUpdatingLocation()
  }

  private func watchDiagnostics(of session: CLBackgroundActivitySession) {
    diagnostics = Task { @MainActor [weak self] in
      do {
        for try await diagnostic in session.diagnostics where diagnostic.insufficientlyInUse {
          guard let self, self.backgroundSession === session else { return }
          self.receive?(.notInUse)
        }
      } catch {}
    }
  }

  func stop() {
    diagnostics?.cancel()
    diagnostics = nil
    manager?.stopUpdatingLocation()
    manager?.allowsBackgroundLocationUpdates = false
    manager?.delegate = nil
    manager = nil
    backgroundSession?.invalidate()
    backgroundSession = nil
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    receive?(.authorizationChanged)
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard manager === self.manager, let location = locations.last else { return }
    // Position is never copied, retained, or passed to the presentation layer.
    receive?(
      .reading(
        TravelReading(
          courseDegrees: location.course,
          courseAccuracyDegrees: location.courseAccuracy,
          speedMetersPerSecond: location.speed,
          speedAccuracyMetersPerSecond: location.speedAccuracy,
          horizontalAccuracyMeters: location.horizontalAccuracy,
          timestamp: location.timestamp)))
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard manager === self.manager else { return }
    if (error as? CLError)?.code == .denied {
      receive?(.authorizationLost)
    } else {
      receive?(.interrupted)
    }
  }
}
