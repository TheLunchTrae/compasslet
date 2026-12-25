import CompassCore
import CoreLocation
@testable import Compass

@MainActor
final class TestTravelSensor: TravelLocationSensor {
  enum Failure: Error { case unavailable }

  /// The app's own access, which the system reports as denied while Location Services is off,
  /// unless `reportsAccessLoss` is false.
  var authorization: TravelAuthorization {
    get {
      reportsAccessLoss && !locationServicesOn && chosenAccess == .authorized
        ? .denied : chosenAccess
    }
    set { chosenAccess = newValue }
  }
  var fullAccuracy: Bool {
    get {
      fullAccuracyReads += 1
      return preciseLocationOn
    }
    set { preciseLocationOn = newValue }
  }
  private(set) var fullAccuracyReads = 0
  var servicesEnabled: Bool {
    get {
      servicesEnabledReads += 1
      return locationServicesOn
    }
    set { locationServicesOn = newValue }
  }
  private(set) var servicesEnabledReads = 0
  /// Set false for the moment when location has failed but access still reads as authorized.
  var reportsAccessLoss = true
  var available: Bool
  var receive: ((TravelSensorEvent) -> Void)?
  /// Whether `requestAuthorization()` also asks the system while access is undecided, so the
  /// simulator shows its prompt.
  var showsSystemPrompt: Bool
  var fails = false
  var requests = 0
  var starts = 0
  var stops = 0
  private var chosenAccess: TravelAuthorization
  private var locationServicesOn: Bool
  private var preciseLocationOn: Bool
  private var permissionManager: CLLocationManager?

  init(
    authorization: TravelAuthorization = .authorized, fullAccuracy: Bool = true,
    servicesEnabled: Bool = true, available: Bool = true, showsSystemPrompt: Bool = false
  ) {
    chosenAccess = authorization
    preciseLocationOn = fullAccuracy
    locationServicesOn = servicesEnabled
    self.available = available
    self.showsSystemPrompt = showsSystemPrompt
  }

  func requestAuthorization() {
    requests += 1
    guard showsSystemPrompt, authorization == .notDetermined else { return }
    let manager = CLLocationManager()
    permissionManager = manager
    manager.requestWhenInUseAuthorization()
  }

  func start() throws {
    if fails { throw Failure.unavailable }
    starts += 1
  }

  func stop() { stops += 1 }
}

extension TravelReading {
  init(course: Double = 90, speed: Double = 10, at timestamp: Date) {
    self.init(
      courseDegrees: course, courseAccuracyDegrees: 2, speedMetersPerSecond: speed,
      speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5, timestamp: timestamp)
  }
}
