import CompassCore
import Foundation
import Testing
@testable import Compass

/// What the sensor reports, and the status it should give.
struct SetupCase: Sendable, CustomTestStringConvertible {
  var services = true
  var available = true
  var authorization = TravelAuthorization.authorized
  var precise = true
  var expected: DriveSessionController.SetupStatus

  var testDescription: String {
    "services \(services), available \(available), \(authorization), precise \(precise)"
  }
}

private let setupCases: [SetupCase] = [
  // Each status with every earlier check passing.
  SetupCase(expected: .ready),
  SetupCase(services: false, expected: .servicesDisabled),
  SetupCase(available: false, expected: .unavailable),
  SetupCase(authorization: .notDetermined, expected: .permissionRequired),
  SetupCase(authorization: .denied, expected: .denied),
  SetupCase(authorization: .restricted, expected: .restricted),
  SetupCase(precise: false, expected: .preciseLocationRequired),
  // An earlier check wins over every later one that also fails.
  SetupCase(
    services: false, available: false, authorization: .denied, precise: false,
    expected: .servicesDisabled),
  SetupCase(
    available: false, authorization: .notDetermined, precise: false, expected: .unavailable),
  SetupCase(authorization: .notDetermined, precise: false, expected: .permissionRequired),
  SetupCase(authorization: .denied, precise: false, expected: .denied),
  SetupCase(authorization: .restricted, precise: false, expected: .restricted),
]

@MainActor
struct SetupStatusTests {
  private func status(
    services: Bool, available: Bool, authorization: TravelAuthorization, precise: Bool
  ) -> DriveSessionController.SetupStatus {
    let sensor = TestTravelSensor(
      authorization: authorization, fullAccuracy: precise, servicesEnabled: services,
      available: available)
    return DriveSessionController.SetupStatus(sensor: sensor)
  }

  @Test(arguments: setupCases)
  func derivesTheFirstFailingCheck(_ setup: SetupCase) {
    let derived = status(
      services: setup.services, available: setup.available, authorization: setup.authorization,
      precise: setup.precise)
    #expect(derived == setup.expected)
  }

  /// Asking whether Location Services is on blocks the main thread, so a check asks only when the
  /// app has no access, and then once.
  @Test(arguments: [TravelAuthorization.notDetermined, .authorized, .denied, .restricted])
  func asksAboutLocationServicesOnlyWithoutAccess(_ authorization: TravelAuthorization) {
    let sensor = TestTravelSensor(authorization: authorization)
    _ = DriveSessionController.SetupStatus(sensor: sensor)
    #expect(sensor.servicesEnabledReads == (authorization == .authorized ? 0 : 1))
  }

  @Test(arguments: [TravelAuthorization.notDetermined, .authorized, .denied, .restricted])
  func locationServicesOffIsReportedWhateverTheAppsAccess(_ authorization: TravelAuthorization) {
    let derived = status(
      services: false, available: true, authorization: authorization, precise: true)
    #expect(derived == .servicesDisabled)
  }

  /// Of every combination the sensor can report, only the fully eligible one is ready.
  @Test func onlyAFullyEligibleSensorIsReady() {
    let authorizations: [TravelAuthorization] = [.notDetermined, .authorized, .denied, .restricted]
    var ready = 0
    for services in [true, false] {
      for available in [true, false] {
        for authorization in authorizations {
          for precise in [true, false] {
            let derived = status(
              services: services, available: available, authorization: authorization,
              precise: precise)
            if derived == .ready { ready += 1 }
          }
        }
      }
    }
    #expect(ready == 1)
  }

  /// A drive asks nothing about Location Services while it has access, and losing location ends
  /// it with the reason, within moments of the last reading if iOS reports no change.
  @Test(arguments: LocationLoss.allCases, [true, false])
  func losingLocationEndsTheDriveAndSaysWhy(_ loss: LocationLoss, reported: Bool) async {
    let clock = TestDriveClock(), sensor = TestTravelSensor()
    let controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: clock, carAudioRoute: { true },
      autoStop: { .oneMinute })
    await controller.startLiveActivity()
    for _ in 0..<60 {
      sensor.receive?(
        .reading(
          TravelReading(
            courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
            speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5, timestamp: clock.now)))
      clock.run(until: clock.now + 1)
    }
    #expect(controller.isDriving)
    #expect(sensor.servicesEnabledReads == 0)
    loss.apply(to: sensor)
    if reported {
      sensor.receive?(.authorizationChanged)
    } else {
      clock.run(until: clock.now + DriveSessionController.recentReadingLimit + 1)
    }
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == loss.status)
    await controller.waitForPendingOperations()
  }

  /// Readings that keep coming show that access holds, so the drive asks only now and then, which
  /// still finds a loss of Precise Location that iOS didn't report.
  @Test(arguments: [0.0, 1.5])
  func aDriveWithReadingsAsksAboutAccessOnlyNowAndThen(readingsLateBy delay: TimeInterval) async {
    let clock = TestDriveClock(), sensor = TestTravelSensor()
    let controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: clock, carAudioRoute: { true })
    await controller.startLiveActivity()
    func drive(for seconds: Int) {
      for _ in 0..<seconds where controller.isDriving {
        sensor.receive?(
          .reading(
            TravelReading(
              courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
              speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5,
              timestamp: clock.now - delay)))
        clock.run(until: clock.now + 1)
      }
    }
    drive(for: 10)
    let before = sensor.fullAccuracyReads
    drive(for: 600)
    #expect((1...60).contains(sensor.fullAccuracyReads - before))
    // A clock set back must not put the next question off until it catches up.
    clock.now -= 60
    sensor.fullAccuracy = false
    drive(for: Int(DriveSessionController.accessCheckInterval))
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == .preciseLocationRequired)
    await controller.waitForPendingOperations()
  }

  @Test(arguments: [true, false])
  func aLocationFailureNamesLocationServicesOnlyWhenTheyAreOff(_ servicesOn: Bool) async {
    let sensor = TestTravelSensor()
    let controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: TestDriveClock(),
      carAudioRoute: { true })
    await controller.startLiveActivity()
    sensor.reportsAccessLoss = false
    sensor.servicesEnabled = servicesOn
    sensor.receive?(.authorizationLost)
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == (servicesOn ? .denied : .servicesDisabled))
    await controller.waitForPendingOperations()
  }

  /// Without Precise Location, readings are only accurate to kilometers.
  @Test(arguments: [50.1, 3_000, -1, .nan, .infinity])
  func aReadingAsPoorAsWithoutPreciseLocationAsksAtOnce(accuracy: Double) async {
    let (controller, sensor, clock) = await startDrive()
    for _ in 0..<5 {
      sensor.receive?(reading(at: clock.now))
      clock.run(until: clock.now + 1)
    }
    sensor.receive?(reading(at: clock.now, accurateTo: accuracy))
    #expect(controller.isDriving)
    sensor.fullAccuracy = false
    sensor.receive?(reading(at: clock.now, accurateTo: accuracy))
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == .preciseLocationRequired)
    await controller.waitForPendingOperations()
  }

  @Test(arguments: [true, false])
  func theNextCheckAfterAnInterruptionAsksAtOnce(isReading: Bool) async {
    let (controller, sensor, clock) = await startDrive()
    sensor.receive?(reading(at: clock.now))
    sensor.receive?(.interrupted)
    #expect(controller.isDriving)
    sensor.fullAccuracy = false
    if isReading {
      sensor.receive?(reading(at: clock.now))
    } else {
      clock.run(until: clock.now + 1)
    }
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
  }

  /// The phone app can find location off just before it comes back on.
  @Test func locationBackOnBeforeTheNextReadingKeepsTheDrive() async {
    let (controller, sensor, clock) = await startDrive()
    sensor.receive?(reading(at: clock.now))
    sensor.servicesEnabled = false
    controller.requestPhoneAuthorization(isForeground: true)
    #expect(controller.setupStatus == .servicesDisabled)
    sensor.servicesEnabled = true
    sensor.receive?(reading(at: clock.now))
    #expect(controller.isDriving)
    #expect(controller.setupStatus == .ready)
    await controller.endDrive()
  }

  private func startDrive() async -> (DriveSessionController, TestTravelSensor, TestDriveClock) {
    let clock = TestDriveClock(), sensor = TestTravelSensor()
    let controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: clock, carAudioRoute: { true })
    await controller.startLiveActivity()
    return (controller, sensor, clock)
  }

  private func reading(at time: Date, accurateTo meters: Double = 5) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
        speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: meters, timestamp: time))
  }
}

enum LocationLoss: CaseIterable {
  case servicesOff, accessDenied, preciseLocationOff

  var status: DriveSessionController.SetupStatus {
    switch self {
    case .servicesOff: .servicesDisabled
    case .accessDenied: .denied
    case .preciseLocationOff: .preciseLocationRequired
    }
  }

  @MainActor func apply(to sensor: TestTravelSensor) {
    switch self {
    case .servicesOff: sensor.servicesEnabled = false
    case .accessDenied: sensor.authorization = .denied
    case .preciseLocationOff: sensor.fullAccuracy = false
    }
  }
}
