import CoreLocation
@testable import Compass

/// A phone location sensor that records its starts and stops. Given a fix, it repeats that fix,
/// fresh each time, while it runs, so the fix never goes stale.
@MainActor
final class TestPhoneLocationSensor: PhoneLocationSensor {
  /// A precise fix at Apple Park.
  static func applePark(at timestamp: Date) -> CLLocation {
    CLLocation(
      coordinate: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.009), altitude: 48,
      horizontalAccuracy: 5, verticalAccuracy: 3, timestamp: timestamp)
  }

  var authorized: Bool {
    get {
      authorizedReads += 1
      return hasAccess
    }
    set { hasAccess = newValue }
  }
  private(set) var authorizedReads = 0
  private var hasAccess: Bool
  var precise = true
  var receive: ((PhoneLocationEvent) -> Void)?
  let fix: (@MainActor (Date) -> CLLocation)?
  var starts = 0
  var stops = 0
  private var repeating: Task<Void, Never>?

  init(authorized: Bool = true, fix: (@MainActor (Date) -> CLLocation)? = nil) {
    hasAccess = authorized
    self.fix = fix
  }

  func start() {
    starts += 1
    guard let fix else { return }
    repeating = Task { [weak self] in
      while !Task.isCancelled {
        self?.receive?(.location(fix(.now)))
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  func stop() {
    stops += 1
    repeating?.cancel()
    repeating = nil
  }
}
