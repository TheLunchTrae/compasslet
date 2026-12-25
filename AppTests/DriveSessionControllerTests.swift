import CompassCore
import Testing
import XCTest
@testable import Compass

/// A not-in-use report while Compasslet is active on CarPlay, which keeps location running. Once
/// the scene resigns, a report with no newer reading since starts the wait for one.
@Suite @MainActor
struct NotInUseReportWhileCarPlayIsActiveTests {
  /// How often the drive held background time and released it.
  @MainActor final class BackgroundTime {
    var holds = 0
    var releases = 0
  }

  let clock: TestDriveClock
  let sensor: TestTravelSensor
  let background: BackgroundTime
  let controller: DriveSessionController

  init() {
    let clock = TestDriveClock(), sensor = TestTravelSensor(), background = BackgroundTime()
    self.clock = clock
    self.sensor = sensor
    self.background = background
    controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: clock,
      backgroundTime: {
        background.holds += 1
        return { background.releases += 1 }
      },
      autoStop: { .oneMinute })
  }

  /// A usable reading below driving speed, so it shows that location runs without starting the
  /// car's absence again.
  private func reading(takenAt timestamp: Date? = nil) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 3,
        speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5,
        timestamp: timestamp ?? clock.now))
  }

  @Test func reportWhileActiveEndsTheDriveAtTheLimitAfterTheSceneResigns() async {
    await controller.carPlayActivated()
    sensor.receive?(reading())
    clock.now += 1
    sensor.receive?(.notInUse)
    clock.now += DriveSessionController.notInUseLimit + 1
    clock.fireDue()
    // In use on CarPlay, location keeps running, so nothing waits yet.
    #expect(controller.isDriving)
    #expect(background.holds == 0)
    let resigned = clock.now
    controller.carPlayResignedActive()
    #expect(background.holds == 1)
    clock.run(until: resigned + DriveSessionController.notInUseLimit)
    #expect(controller.isDriving)
    clock.run(until: resigned + DriveSessionController.notInUseLimit + 0.1)
    #expect(!controller.isDriving)
    #expect(sensor.stops == 1)
    await controller.waitForPendingOperations()
    #expect(background.releases == 1)
  }

  /// Readings while the scene is active don't show that location keeps running once it resigns,
  /// whether or not they are newer than the report.
  @Test(arguments: [1, 0, -0.5])
  func readingWhileActiveStillWaitsOnceTheSceneResigns(secondsAfterTheReport: TimeInterval) async {
    await controller.carPlayActivated()
    let reportedAt = clock.now
    sensor.receive?(.notInUse)
    clock.now += 1
    sensor.receive?(reading(takenAt: reportedAt + secondsAfterTheReport))
    let resigned = clock.now
    controller.carPlayResignedActive()
    #expect(background.holds == 1)
    clock.run(until: resigned + DriveSessionController.notInUseLimit)
    #expect(controller.isDriving)
    clock.run(until: resigned + DriveSessionController.notInUseLimit + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(background.releases == 1)
  }

  /// A reading taken before the scene resigned but delivered after it leaves the wait running, as
  /// it would delivered before; the first reading taken after the resignation clears it.
  @Test(arguments: [false, true])
  func readingTakenBeforeTheResignationKeepsTheWait(freshReadingFollows: Bool) async {
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    clock.now += 1
    let taken = clock.now
    clock.now += 1
    let resigned = clock.now
    controller.carPlayResignedActive()
    sensor.receive?(reading(takenAt: taken))
    #expect(background.holds == 1)
    #expect(background.releases == 0)
    if freshReadingFollows {
      clock.now += 1
      sensor.receive?(reading())
      #expect(background.releases == 1)
    }
    clock.run(until: resigned + DriveSessionController.notInUseLimit + 0.1)
    #expect(controller.isDriving == freshReadingFollows)
    await controller.endDrive()
    await controller.waitForPendingOperations()
    #expect(background.holds == 1)
    #expect(background.releases == 1)
  }

  @Test func reactivatingWithinTheWaitKeepsTheDriveUntilTheSceneResignsAgain() async {
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    let resigned = clock.now
    controller.carPlayResignedActive()
    #expect(background.holds == 1)
    clock.run(until: resigned + DriveSessionController.notInUseLimit - 1)
    await controller.carPlayActivated()
    #expect(background.releases == 1)
    clock.run(until: resigned + 2 * DriveSessionController.notInUseLimit)
    #expect(controller.isDriving)
    // The report still has no newer reading, so the next resignation waits again from then.
    let resignedAgain = clock.now
    controller.carPlayResignedActive()
    #expect(background.holds == 2)
    clock.run(until: resignedAgain + DriveSessionController.notInUseLimit + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(background.releases == 2)
  }

  /// A report while the scene isn't active, then activation, which clears its wait: the next
  /// resignation waits again, since readings while the scene is active don't clear the report.
  @Test(arguments: [false, true])
  func backgroundReportWaitsAgainAfterActivationAndResignation(readingWhileActive: Bool) async {
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    #expect(background.holds == 0)
    sensor.receive?(.notInUse)
    #expect(background.holds == 1)
    clock.now += 5
    await controller.carPlayActivated()
    #expect(background.releases == 1)
    if readingWhileActive {
      clock.now += 1
      sensor.receive?(reading())
    }
    let resigned = clock.now
    controller.carPlayResignedActive()
    #expect(background.holds == 2)
    clock.run(until: resigned + DriveSessionController.notInUseLimit)
    #expect(controller.isDriving)
    clock.run(until: resigned + DriveSessionController.notInUseLimit + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(background.releases == 2)
  }

  @Test func secondReportDuringAWaitFromTheResignationKeepsItsStart() async {
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    clock.now += 1
    let resigned = clock.now
    controller.carPlayResignedActive()
    clock.now += 5
    sensor.receive?(.notInUse)
    #expect(background.holds == 1)
    clock.run(until: resigned + DriveSessionController.notInUseLimit)
    #expect(controller.isDriving)
    clock.run(until: resigned + DriveSessionController.notInUseLimit + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(background.releases == 1)
  }

  /// A reading newer than the wait's start but older than a later report ends that wait, and the
  /// later report starts another from then.
  @Test func readingOlderThanALaterReportKeepsWaiting() async {
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    let resigned = clock.now
    clock.now += 1
    sensor.receive?(.notInUse)
    clock.now += 2
    sensor.receive?(.notInUse)
    let restarted = clock.now
    sensor.receive?(reading(takenAt: resigned + 2))
    #expect(background.holds == 2)
    #expect(background.releases == 1)
    clock.run(until: restarted + DriveSessionController.notInUseLimit)
    #expect(controller.isDriving)
    clock.run(until: restarted + DriveSessionController.notInUseLimit + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(background.releases == 2)
  }

  /// The scene resigns as CarPlay disconnects, so the wait ends the drive well before auto-stop,
  /// unless a newer reading comes and leaves only the auto-stop delay.
  @Test(arguments: [false, true])
  func disconnectAfterAReportWhileActive(readingFollows: Bool) async {
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    let disconnected = clock.now
    controller.carPlayDisconnected()
    #expect(background.holds == 1)
    if readingFollows {
      clock.now += 1
      sensor.receive?(reading())
      #expect(background.releases == 1)
    }
    clock.run(until: disconnected + DriveSessionController.notInUseLimit + 0.1)
    #expect(controller.isDriving == readingFollows)
    clock.run(until: disconnected + DriveSessionController.carPlayAbsenceLimit)
    #expect(controller.isDriving == readingFollows)
    clock.run(until: disconnected + DriveSessionController.carPlayAbsenceLimit + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(background.releases == 1)
  }
}

@MainActor
final class DriveSessionControllerTests: XCTestCase {
  typealias Sensor = TestTravelSensor
  typealias Activity = TestActivityPresenter
  let clock = TestDriveClock()
  var time: Date {
    get { clock.now }
    set { clock.now = newValue }
  }
  var carAudio = false
  /// The auto-stop choice the drive reads, the standard one unless a test changes it.
  var autoStop = LiveActivityAutoStop.oneMinute
  var backgroundHolds = 0
  var backgroundReleases = 0
  func reading(_ course: Double = 90) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: course, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
        speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5, timestamp: time))
  }
  func make(_ sensor: Sensor, _ activity: Activity) -> DriveSessionController {
    DriveSessionController(
      sensor: sensor, activity: activity, clock: clock,
      carAudioRoute: { self.carAudio },
      backgroundTime: {
        self.backgroundHolds += 1
        return { self.backgroundReleases += 1 }
      },
      autoStop: { self.autoStop })
  }
  /// Runs what has come due at the current time: the heartbeat once a second has passed since
  /// the last one, and any limit.
  func tick() { clock.fireDue() }
  func disconnectPastTheAbsenceLimit(_ controller: DriveSessionController) async {
    controller.carPlayDisconnected()
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
    await controller.waitForPendingOperations()
  }

  func testOnlyExplicitSensorInterruptionInvalidatesTheRetainedActivityReading() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading())
    await controller.waitForPendingOperations()
    time += 60
    tick()
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.invalidations, 0)
    sensor.receive?(.interrupted)
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.invalidations, 1)
    await controller.endDrive()
  }

  func testPhoneLaunchDoesNotAcquireAndAsksOnceWhileUndecided() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    XCTAssertEqual(sensor.starts, 0)
    controller.requestPhoneAuthorization(isForeground: false)
    XCTAssertEqual(sensor.requests, 0)
    // The prompt makes the app inactive and active again, which mustn't ask a second time.
    await controller.phoneBecameActive()
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 1)
    XCTAssertEqual(sensor.starts, 0)
    XCTAssertEqual(activity.starts, 0)
    sensor.authorization = .denied
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .denied)
    XCTAssertEqual(sensor.requests, 1)
  }

  func testPermissionUndecidedAgainAfterAGrantAsksAgain() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 1)
    // Allow Once, which iOS later takes back.
    sensor.authorization = .authorized
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .ready)
    sensor.authorization = .notDetermined
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .permissionRequired)
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 2)
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 2)
  }

  func testPermissionUndecidedOnReturnAfterAGrantAsksAgain() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.phoneBecameActive()
    sensor.authorization = .authorized
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .ready)
    // The grant ends while the app is away, with no change reported before it returns.
    sensor.authorization = .notDetermined
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .permissionRequired)
    XCTAssertEqual(sensor.requests, 2)
  }

  func testAskingFromSettingsWorksAfterAnEarlierUnansweredPrompt() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 1)
    // The prompt closed unanswered, so returning doesn't ask, but the user can.
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 1)
    controller.askForLocationPermission()
    XCTAssertEqual(sensor.requests, 2)
    sensor.authorization = .denied
    controller.askForLocationPermission()
    XCTAssertEqual(sensor.requests, 2)
  }

  func testAskingFromSettingsDoesNotAskAgainWhileThePromptShows() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.phoneBecameActive(requestingPermission: false)
    controller.askForLocationPermission()
    await controller.phoneBecameActive()
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 1)
  }

  func testPermissionUndecidedAgainDuringADriveAsksAgainOnReturn() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 1)
    sensor.authorization = .authorized
    sensor.receive?(.authorizationChanged)
    await controller.carPlayActivated()
    XCTAssertTrue(controller.isDriving)
    sensor.authorization = .notDetermined
    sensor.receive?(.authorizationChanged)
    XCTAssertFalse(controller.isDriving)
    await controller.waitForPendingOperations()
    await controller.phoneBecameActive()
    XCTAssertEqual(sensor.requests, 2)
  }

  func testPhoneActivationCanHoldTheLocationPromptUntilAsked() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.phoneBecameActive(requestingPermission: false)
    XCTAssertEqual(controller.setupStatus, .permissionRequired)
    XCTAssertEqual(sensor.requests, 0)
    controller.requestPhoneAuthorization(isForeground: true)
    XCTAssertEqual(sensor.requests, 1)
  }

  func testForegroundRefreshReflectsSettingsWithoutStartingTravel() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .denied
    let controller = make(sensor, activity)
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .denied)
    sensor.authorization = .restricted
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .restricted)
    sensor.authorization = .authorized
    sensor.fullAccuracy = false
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .preciseLocationRequired)
    sensor.servicesEnabled = false
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .servicesDisabled)
    sensor.servicesEnabled = true
    sensor.fullAccuracy = true
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .ready)
    XCTAssertEqual(sensor.requests, 0)
    XCTAssertEqual(sensor.starts, 0)
    XCTAssertEqual(activity.starts, 0)
  }

  func testServicesDisabledOnReturnStopsActiveDriveAndClearsBearing() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading())
    sensor.servicesEnabled = false
    await controller.phoneBecameActive()
    await controller.waitForPendingOperations()
    XCTAssertEqual(controller.setupStatus, .servicesDisabled)
    XCTAssertFalse(controller.isDriving)
    XCTAssertNil(controller.presentation.sample)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
    XCTAssertEqual(sensor.requests, 0)
  }

  func testPhoneForegroundCancelledDuringPreparationDoesNotPrompt() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    activity.pauseEnd = true
    let controller = make(sensor, activity)
    let opening = Task { await controller.phoneBecameActive() }
    while activity.endContinuation == nil { await Task.yield() }
    opening.cancel()
    activity.endContinuation?.resume()
    await opening.value
    XCTAssertEqual(sensor.requests, 0)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testActivationStartsOnceAndResignationRetainsAcquisition() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
    sensor.receive?(reading())
    XCTAssertEqual(controller.presentation.sample?.angle.degrees, 90)
    controller.carPlayDisconnected()
    controller.carPlayDisconnected()
    XCTAssertTrue(controller.isDriving)
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
    tick()
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertNil(controller.presentation.sample)
    XCTAssertFalse(controller.isDriving)
  }

  func testIneligibleAuthorizationAndPrecisionNeverAcquireOrPrompt() async {
    for (authorization, expected) in [
      (TravelAuthorization.notDetermined, DriveSessionController.SetupStatus.permissionRequired),
      (.denied, .denied), (.restricted, .restricted),
    ] {
      let sensor = Sensor(), activity = Activity()
      sensor.authorization = authorization
      let controller = make(sensor, activity)
      await controller.carPlayActivated()
      XCTAssertFalse(controller.isDriving)
      XCTAssertEqual(controller.setupStatus, expected)
      XCTAssertEqual(sensor.starts, 0)
      XCTAssertEqual(sensor.requests, 0)
    }
    let sensor = Sensor(), activity = Activity()
    sensor.fullAccuracy = false
    let controller = make(sensor, activity)
    await controller.carPlayActivated()
    XCTAssertEqual(controller.setupStatus, .preciseLocationRequired)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testExplicitEndSuppressesDuplicateActivationUntilResignation() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    await controller.endDrive()
    await controller.carPlayActivated()
    XCTAssertEqual(sensor.starts, 1)
    controller.carPlayResignedActive()
    await controller.carPlayActivated()
    XCTAssertEqual(sensor.starts, 2)
  }

  func testEndDriveAfterResignationAllowsFirstExplicitReopen() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    await controller.endDrive()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
    await controller.carPlayActivated()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 2)
    XCTAssertEqual(activity.starts, 2)
    await controller.carPlayActivated()
    XCTAssertEqual(sensor.starts, 2)
  }

  func testActivityDismissalAfterResignationKeepsDrivingUntilDisconnect() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    activity.onDismiss?()
    await controller.waitForPendingOperations()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertEqual(sensor.stops, 0)
    await controller.carPlayActivated()
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
    XCTAssertEqual(controller.compactStatus, .dismissed)
    await disconnectPastTheAbsenceLimit(controller)
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
    await controller.carPlayActivated()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 2)
    XCTAssertEqual(activity.starts, 2)
  }

  func testOldCallbackCannotPublishIntoNextDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    let old = sensor.receive
    await disconnectPastTheAbsenceLimit(controller)
    await controller.carPlayActivated()
    old?(reading(180))
    XCTAssertNil(controller.presentation.sample)
    sensor.receive?(reading(45))
    XCTAssertEqual(controller.presentation.sample?.angle.degrees, 45)
  }

  func testRevocationAndExpiryStopOnceAndClear() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading())
    sensor.authorization = .denied
    sensor.receive?(.authorizationChanged)
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertNil(controller.presentation.sample)
    XCTAssertEqual(sensor.stops, 1)
    sensor.authorization = .authorized
    controller.carPlayDisconnected()
    await controller.carPlayActivated()
    time = time.addingTimeInterval(8 * 60 * 60)
    tick()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 2)
  }

  func testInterruptionFreshnessAndReversedTimestampResetBearing() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading(180))
    time = time.addingTimeInterval(-1)
    sensor.receive?(reading(30))
    XCTAssertEqual(controller.presentation.sample?.angle.degrees, 30)
    sensor.receive?(.interrupted)
    XCTAssertNil(controller.presentation.sample)
    XCTAssertTrue(controller.isDriving)
    sensor.receive?(reading())
    time = time.addingTimeInterval(5.01)
    tick()
    XCTAssertNil(controller.presentation.sample)
  }

  func testPrecisionLossAndDeniedDeliveryEndAcquisition() async {
    for losesPrecision in [true, false] {
      let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
      await controller.carPlayActivated()
      sensor.receive?(reading())
      if losesPrecision {
        sensor.fullAccuracy = false
        sensor.receive?(.authorizationChanged)
      } else {
        sensor.receive?(.authorizationLost)
      }
      await controller.waitForPendingOperations()
      XCTAssertFalse(controller.isDriving)
      XCTAssertNil(controller.presentation.sample)
      XCTAssertEqual(sensor.stops, 1)
    }
  }

  func testUnavailableAndBackgroundStartFailureDoNotCreateActivity() async {
    for available in [false, true] {
      let sensor = Sensor(), activity = Activity()
      sensor.available = available
      sensor.fails = true
      let controller = make(sensor, activity)
      await controller.carPlayActivated()
      XCTAssertFalse(controller.isDriving)
      XCTAssertEqual(controller.setupStatus, .unavailable)
      XCTAssertEqual(activity.starts, 0)
      XCTAssertEqual(sensor.stops, available ? 1 : 0)
    }
  }

  func testResignationDuringSurvivorCleanupDoesNotStartLocation() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseEnd = true
    let activation = Task { await controller.carPlayActivated() }
    while activity.endContinuation == nil { await Task.yield() }
    controller.carPlayResignedActive()
    activity.endContinuation?.resume()
    await activation.value
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testDisconnectDuringActivityStartCannotAffectNewDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let first = Task { await controller.carPlayActivated() }
    while activity.startContinuation == nil { await Task.yield() }
    controller.carPlayDisconnected()
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
    XCTAssertFalse(controller.isDriving)
    activity.pauseStart = false
    let next = Task { await controller.carPlayActivated() }
    while sensor.starts < 2 { await Task.yield() }
    activity.startContinuation?.resume()
    await first.value
    await next.value
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
    sensor.receive?(reading(45))
    XCTAssertEqual(controller.presentation.sample?.angle.degrees, 45)
  }

  func testAuthorizationChangesRefreshPhoneSetupWithoutAcquisition() {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    sensor.authorization = .authorized
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .ready)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testActivityDismissalKeepsDrivingWithoutCompactUpdates() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading())
    await controller.waitForPendingOperations()
    let delivered = activity.updates.count
    XCTAssertGreaterThan(delivered, 0)
    let oldDismissal = activity.onDismiss
    oldDismissal?()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.presentation.sample?.angle.degrees, 90)
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertEqual(sensor.stops, 0)
    time += 1
    sensor.receive?(reading(180))
    oldDismissal?()
    await controller.waitForPendingOperations()
    XCTAssertNotNil(controller.presentation.sample)
    XCTAssertEqual(activity.updates.count, delivered)
    XCTAssertEqual(activity.ends, 1)
    await controller.endDrive()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
    oldDismissal?()
    XCTAssertEqual(controller.compactStatus, .inactive)
  }

  func testDismissalDuringActivityStartupCannotPublishLaterActiveState() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let activation = Task { await controller.carPlayActivated() }
    while activity.startContinuation == nil { await Task.yield() }
    sensor.receive?(reading())
    activity.onDismiss?()
    let handedOver = activity.updates.count
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertEqual(sensor.stops, 0)
    activity.startContinuation?.resume()
    await activation.value
    await controller.waitForPendingOperations()
    time += 1
    sensor.receive?(reading(180))
    await controller.waitForPendingOperations()
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertTrue(controller.isDriving)
    XCTAssertNotNil(controller.presentation.sample)
    // Nothing reaches the activity after its dismissal.
    XCTAssertEqual(activity.updates.count, handedOver)
    XCTAssertEqual(activity.ends, 1)
    await disconnectPastTheAbsenceLimit(controller)
    XCTAssertEqual(activity.ends, 2)
  }

  func testManualStartWithCarPlayConnectedRunsUntilTheUserEndsIt() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    controller.carPlayConnected()
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
    sensor.receive?(reading(45))
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.updates.last?.sample?.angle.degrees, 45)
    await controller.startLiveActivity()
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    await controller.endLiveActivity()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .inactive)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
  }

  func testStartBeforeCarPlayConnectsEndsAfterTheAbsenceLimit() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    time += DriveSessionController.carPlayAbsenceLimit
    tick()
    XCTAssertTrue(controller.isDriving)
    time += 1
    tick()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .inactive)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
  }

  func testCarPlayConnectingWithinTheLimitKeepsAnEarlierStart() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    time += DriveSessionController.carPlayAbsenceLimit - 1
    controller.carPlayConnected()
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    await controller.carPlayActivated()
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
    XCTAssertEqual(controller.compactStatus, .active)
    await controller.endDrive()
  }

  func testReconnectingWithinTheLimitKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    XCTAssertFalse(controller.isCarPlayConnected)
    time += 30
    tick()
    XCTAssertTrue(controller.isDriving)
    controller.carPlayConnected()
    XCTAssertTrue(controller.isCarPlayConnected)
    time += DriveSessionController.carPlayAbsenceLimit
    tick()
    XCTAssertTrue(controller.isDriving)
    controller.carPlayDisconnected()
    time += DriveSessionController.carPlayAbsenceLimit
    tick()
    XCTAssertTrue(controller.isDriving)
    time += 1
    tick()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(sensor.stops, 1)
  }

  /// Changes the car audio route and delivers its notification.
  func setCarAudio(_ connected: Bool, _ controller: DriveSessionController) {
    carAudio = connected
    controller.carAudioChanged(connected: connected)
  }

  func testCarAudioKeepsAShortcutStartWithoutTheCarPlayScreen() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isDriving)
    XCTAssertFalse(controller.isCarPlayConnected)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    setCarAudio(false, controller)
    time += DriveSessionController.carPlayAbsenceLimit
    tick()
    XCTAssertTrue(controller.isDriving)
    time += 1
    tick()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
  }

  func testCarAudioConnectingWithinTheLimitKeepsAnEarlierStart() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    time += DriveSessionController.carPlayAbsenceLimit - 1
    setCarAudio(true, controller)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testStartReadsTheCarAudioRouteWithoutANotification() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    carAudio = true
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isCarAudioConnected)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testTickNoticesAMissedCarAudioChange() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    carAudio = false
    time += DriveSessionController.heartbeatInterval
    tick()
    XCTAssertFalse(controller.isCarAudioConnected)
    XCTAssertTrue(controller.isDriving)
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
    XCTAssertFalse(controller.isDriving)
  }

  func testCarPlayScreenDisconnectKeepsTheDriveWhileCarAudioRemains() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    setCarAudio(false, controller)
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
    XCTAssertFalse(controller.isDriving)
  }

  func testCarAudioLossDuringACarPlayScreenDriveKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.carPlayActivated()
    setCarAudio(false, controller)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    await disconnectPastTheAbsenceLimit(controller)
    XCTAssertFalse(controller.isDriving)
  }

  func testFirstReadingIsRecordedPerDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    XCTAssertFalse(controller.hasReceivedReading)
    sensor.receive?(reading())
    XCTAssertTrue(controller.hasReceivedReading)
    await controller.endDrive()
    XCTAssertFalse(controller.hasReceivedReading)
    await controller.startLiveActivity()
    XCTAssertFalse(controller.hasReceivedReading)
    await controller.endDrive()
  }

  func testBackgroundStartWithoutAReadingNeedsTheForeground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    let needed = await controller.needsForegroundStart(waitingUpTo: .milliseconds(300))
    XCTAssertTrue(needed)
    await controller.endDrive()
  }

  func testLocationNotInUseNeedsTheForegroundEvenAfterAReading() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    sensor.receive?(reading())
    sensor.receive?(.notInUse)
    let needed = await controller.needsForegroundStart(waitingUpTo: .seconds(5))
    XCTAssertTrue(needed)
    await controller.endDrive()
    XCTAssertFalse(controller.locationNeedsForeground)
  }

  func testLateNotInUseWithoutLaterReadingsEndsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    sensor.receive?(reading())
    let needed = await controller.needsForegroundStart(waitingUpTo: .milliseconds(300))
    XCTAssertFalse(needed)
    sensor.receive?(.notInUse)
    sensor.receive?(.notInUse)
    XCTAssertEqual(backgroundHolds, 1)
    time += DriveSessionController.notInUseLimit
    tick()
    XCTAssertTrue(controller.isDriving)
    time += 1
    activity.pauseEnd = true
    tick()
    XCTAssertFalse(controller.isDriving)
    while activity.endContinuation == nil { await Task.yield() }
    // The background time lasts until the Live Activity has ended.
    XCTAssertEqual(backgroundReleases, 0)
    activity.endContinuation?.resume()
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.ends, 2)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(backgroundReleases, 1)
  }

  func testReadingTakenBeforeTheNotInUseReportStillEndsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    let earlier = reading()
    time += 1
    sensor.receive?(.notInUse)
    sensor.receive?(earlier)
    XCTAssertEqual(backgroundReleases, 0)
    time += DriveSessionController.notInUseLimit + 1
    tick()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(backgroundReleases, 1)
  }

  func testLateNotInUseFollowedByReadingsKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    sensor.receive?(reading())
    sensor.receive?(.notInUse)
    time += 1
    sensor.receive?(reading())
    XCTAssertEqual(backgroundReleases, 1)
    time += DriveSessionController.notInUseLimit + 1
    sensor.receive?(reading())
    tick()
    XCTAssertTrue(controller.isDriving)
    // A later report waits again, and ending the drive gives the background time back.
    sensor.receive?(.notInUse)
    XCTAssertEqual(backgroundHolds, 2)
    await controller.endDrive()
    XCTAssertEqual(backgroundReleases, 2)
  }

  func testNotInUseDuringACarPlaySceneDriveKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    time += DriveSessionController.notInUseLimit + 1
    tick()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(backgroundHolds, 0)
    await controller.endDrive()
  }

  func testNotInUseBeforeTheCarPlaySceneOpensKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    sensor.receive?(.notInUse)
    await controller.carPlayActivated()
    XCTAssertEqual(backgroundReleases, 1)
    time += DriveSessionController.notInUseLimit + 1
    tick()
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testBackgroundStartWithAReadingStaysInTheBackground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.startLiveActivity()
    sensor.receive?(reading())
    let needed = await controller.needsForegroundStart(waitingUpTo: .milliseconds(300))
    XCTAssertFalse(needed)
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testDriveEndedDuringTheWaitNeverNeedsTheForeground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    Task { await controller.endLiveActivity() }
    let needed = await controller.needsForegroundStart(waitingUpTo: .seconds(5))
    XCTAssertFalse(needed)
    XCTAssertFalse(controller.isDriving)
  }

  func testCarPlaySceneDriveNeverNeedsTheForeground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    let needed = await controller.needsForegroundStart(waitingUpTo: .milliseconds(300))
    XCTAssertFalse(needed)
    await controller.endDrive()
  }

  func testManualStartNeedsReadyLocation() async {
    let sensor = Sensor(), activity = Activity()
    sensor.fullAccuracy = false
    let controller = make(sensor, activity)
    controller.carPlayConnected()
    await controller.startLiveActivity()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.setupStatus, .preciseLocationRequired)
    XCTAssertEqual(sensor.starts, 0)
    XCTAssertEqual(activity.starts, 0)
  }

  func testManualStartRestartsOnlyADismissedActivityDuringACarPlayDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    activity.onDismiss?()
    XCTAssertEqual(controller.compactStatus, .dismissed)
    sensor.receive?(.interrupted)
    time += 1
    sensor.receive?(reading(180))
    await controller.waitForPendingOperations()
    let delivered = activity.updates.count
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 2)
    XCTAssertEqual(activity.invalidations, 0)
    XCTAssertEqual(activity.updates.count, delivered + 1)
    XCTAssertEqual(activity.updates.last?.sample?.angle.degrees, 180)
    activity.onDismiss?()
    XCTAssertEqual(controller.compactStatus, .dismissed)
    await disconnectPastTheAbsenceLimit(controller)
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
  }

  func testManualStartRetriesAnActivityThatCouldNotStart() async {
    let sensor = Sensor(), activity = Activity()
    activity.fails = true
    let controller = make(sensor, activity)
    await controller.carPlayActivated()
    XCTAssertEqual(controller.compactStatus, .unavailable)
    await controller.startLiveActivity()
    XCTAssertEqual(controller.compactStatus, .unavailable)
    activity.fails = false
    await controller.startLiveActivity()
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 3)
  }

  func testManualEndDuringCarPlaySuppressesReactivationButAllowsManualStart() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    await controller.endLiveActivity()
    await controller.carPlayActivated()
    XCTAssertFalse(controller.isDriving)
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 2)
    XCTAssertEqual(activity.starts, 2)
  }

  func testDismissingTheActivityWithoutCarPlayEndsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    activity.onDismiss?()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .inactive)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
    await controller.carPlayActivated()
    controller.carPlayDisconnected()
    activity.onDismiss?()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 2)
  }

  func testStartWithoutCarPlayAndLiveActivitiesOffNeverAcquiresLocation() async {
    let sensor = Sensor(), activity = Activity()
    activity.canStartActivities = false
    let controller = make(sensor, activity)
    await controller.startLiveActivity()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .unavailable)
    XCTAssertEqual(sensor.starts, 0)
    XCTAssertEqual(activity.starts, 0)
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.compactStatus, .unavailable)
    activity.canStartActivities = true
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.compactStatus, .inactive)
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
  }

  func testActivityFailureWithoutCarPlayEndsTheDrive() async {
    let sensor = Sensor(), activity = Activity()
    activity.fails = true
    let controller = make(sensor, activity)
    await controller.startLiveActivity()
    await controller.waitForPendingOperations()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .unavailable)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(sensor.stops, 1)
  }

  func testEndLiveActivityWithoutADriveEndsAnActivityLeftFromEarlier() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.endLiveActivity()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(activity.ends, 1)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testAutoStopEndsTheDriveTheChosenTimeAfterTheCarLeaves() async {
    for (choice, delay) in [
      (LiveActivityAutoStop.fiveMinutes, 5 * 60.0),
      (.fifteenMinutes, 15 * 60),
    ] {
      for carAudioLeaves in [false, true] {
        autoStop = choice
        let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
        if carAudioLeaves { setCarAudio(true, controller) }
        await controller.carPlayActivated()
        controller.carPlayResignedActive()
        controller.carPlayDisconnected()
        let left = time
        if carAudioLeaves {
          // The car audio keeps the drive until it goes too.
          clock.run(until: left + 10 * 60)
          XCTAssertTrue(controller.isDriving)
          setCarAudio(false, controller)
        }
        let since = time
        // The standard minute no longer ends it.
        clock.run(until: since + DriveSessionController.carPlayAbsenceLimit + 1)
        XCTAssertTrue(controller.isDriving)
        clock.run(until: since + delay)
        XCTAssertTrue(controller.isDriving)
        clock.run(until: since + delay + 0.1)
        XCTAssertFalse(controller.isDriving, "\(choice), car audio \(carAudioLeaves)")
        await controller.waitForPendingOperations()
        XCTAssertEqual(sensor.stops, 1)
        XCTAssertEqual(activity.ends, 2)
      }
    }
  }

  func testAutoStopNeverKeepsTheDriveUntilItsLimitOrAnEnd() async {
    autoStop = .never
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: start + 2 * 60 * 60)
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    // Nothing waits for the car, so only the heartbeat is set.
    XCTAssertEqual(clock.pending.count, 1)
    // The eight-hour drive limit still ends it.
    time = start + DriveSessionController.driveLimit - 1
    tick()
    XCTAssertTrue(controller.isDriving)
    time = start + DriveSessionController.driveLimit
    tick()
    XCTAssertFalse(controller.isDriving)
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.ends, 2)

    // An explicit end, or dismissing the Live Activity without CarPlay, still ends it.
    for dismisses in [false, true] {
      let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
      await controller.carPlayActivated()
      controller.carPlayResignedActive()
      controller.carPlayDisconnected()
      time += 60 * 60
      tick()
      XCTAssertTrue(controller.isDriving)
      if dismisses {
        activity.onDismiss?()
      } else {
        await controller.endLiveActivity()
      }
      XCTAssertFalse(controller.isDriving)
      XCTAssertEqual(sensor.stops, 1)
    }
  }

  func testAutoStopLeavesTheStartWindowAwayFromTheCarAsItWas() async {
    for choice in LiveActivityAutoStop.allCases {
      autoStop = choice
      let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
      let start = time
      // Started from Shortcuts away from the car, the drive still ends unless the car shows.
      await controller.startLiveActivity()
      clock.run(until: start + DriveSessionController.carPlayAbsenceLimit)
      XCTAssertTrue(controller.isDriving)
      clock.run(until: start + DriveSessionController.carPlayAbsenceLimit + 0.1)
      XCTAssertFalse(controller.isDriving, "\(choice)")
    }
  }

  func testAutoStopAppliesOnceTheCarHasShownAndLeft() async {
    autoStop = .fiveMinutes
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.startLiveActivity()
    clock.run(until: start + 30)
    controller.carPlayConnected()
    controller.carPlayDisconnected()
    let left = time
    clock.run(until: left + 5 * 60)
    XCTAssertTrue(controller.isDriving)
    clock.run(until: left + 5 * 60 + 0.1)
    XCTAssertFalse(controller.isDriving)
  }

  func testReconnectingDuringAnAutoStopWaitStartsItAgainNextTime() async {
    autoStop = .fiveMinutes
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: time + 4 * 60)
    controller.carPlayConnected()
    clock.run(until: time + 10 * 60)
    XCTAssertTrue(controller.isDriving)
    controller.carPlayDisconnected()
    let left = time
    clock.run(until: left + 5 * 60)
    XCTAssertTrue(controller.isDriving)
    clock.run(until: left + 5 * 60 + 0.1)
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
  }

  func testADriveWithoutItsLiveActivityEndsAMinuteAfterTheCarLeaves() async {
    for choice in [LiveActivityAutoStop.fifteenMinutes, .never] {
      for dismissed in [true, false] {
        autoStop = choice
        let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
        // Dismissed during the CarPlay drive, or unable to start: the drive goes on without it.
        activity.fails = !dismissed
        await controller.carPlayActivated()
        if dismissed { activity.onDismiss?() }
        XCTAssertEqual(controller.compactStatus, dismissed ? .dismissed : .unavailable)
        controller.carPlayResignedActive()
        controller.carPlayDisconnected()
        let left = time
        // Nothing would show the drive once the car has gone, so auto-stop doesn't keep it.
        clock.run(until: left + DriveSessionController.carPlayAbsenceLimit)
        XCTAssertTrue(controller.isDriving)
        clock.run(until: left + DriveSessionController.carPlayAbsenceLimit + 0.1)
        XCTAssertFalse(controller.isDriving, "\(choice), dismissed \(dismissed)")
        XCTAssertEqual(sensor.stops, 1)
      }
    }
  }

  func testChangingAutoStopDuringAWaitAppliesToIt() async {
    // Shorter than the time already waited: the next beat ends the drive.
    autoStop = .never
    var sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    var left = time
    clock.run(until: left + 10 * 60)
    XCTAssertTrue(controller.isDriving)
    autoStop = .fiveMinutes
    clock.run(until: time + DriveSessionController.heartbeatInterval)
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)

    // Longer, with the standard minute's deadline already set: that deadline doesn't end it.
    autoStop = .oneMinute
    sensor = Sensor()
    activity = Activity()
    controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    left = time
    clock.run(until: left + 30)
    autoStop = .fifteenMinutes
    clock.run(until: left + 15 * 60)
    XCTAssertTrue(controller.isDriving)
    clock.run(until: left + 15 * 60 + 0.1)
    XCTAssertFalse(controller.isDriving)

    // Never, during the standard minute: the drive keeps running.
    autoStop = .oneMinute
    sensor = Sensor()
    activity = Activity()
    controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    left = time
    clock.run(until: left + 30)
    autoStop = .never
    clock.run(until: left + 60 * 60)
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testHeartbeatRenewsOnlyARunningActivity() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let beat = DriveSessionController.heartbeatInterval
    time += beat
    tick()
    XCTAssertEqual(activity.renewals, 0)
    await controller.carPlayActivated()
    XCTAssertEqual(controller.compactStatus, .active)
    // The heartbeat waits a full interval after the drive starts.
    tick()
    XCTAssertEqual(activity.renewals, 0)
    time += beat
    tick()
    XCTAssertEqual(activity.renewals, 1)
    activity.onDismiss?()
    XCTAssertEqual(controller.compactStatus, .dismissed)
    time += beat
    tick()
    XCTAssertEqual(activity.renewals, 1)
    await controller.endDrive()
    time += beat
    tick()
    XCTAssertEqual(activity.renewals, 1)
  }

  func testHeartbeatRenewsAStartingActivity() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let activation = Task { await controller.carPlayActivated() }
    while activity.startContinuation == nil { await Task.yield() }
    XCTAssertEqual(controller.compactStatus, .starting)
    // A starting activity may already show, so the renewal keeps its diagnostics clock running.
    time += DriveSessionController.heartbeatInterval
    tick()
    XCTAssertEqual(activity.renewals, 1)
    activity.startContinuation?.resume()
    await activation.value
    XCTAssertEqual(controller.compactStatus, .active)
    await controller.endDrive()
  }

  func testReportsALiveActivityLeftFromAnEarlierLaunch() {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    XCTAssertFalse(controller.hasLiveActivity)
    activity.hasActivities = true
    XCTAssertTrue(controller.hasLiveActivity)
  }

  func testEndingDuringAnActivityRestartLeavesTheDriveEnded() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    activity.onDismiss?()
    activity.pauseStart = true
    let restart = Task { await controller.startLiveActivity() }
    while activity.startContinuation == nil { await Task.yield() }
    let ending = Task { await controller.endDrive() }
    while controller.isDriving { await Task.yield() }
    activity.startContinuation?.resume()
    await restart.value
    await ending.value
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .inactive)
    XCTAssertEqual(activity.starts, 2)
    XCTAssertEqual(activity.ends, 2)
  }

  func testRepeatedStartsDuringActivityStartupStartOnce() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let first = Task { await controller.startLiveActivity() }
    while activity.startContinuation == nil { await Task.yield() }
    await controller.startLiveActivity()
    await controller.carPlayActivated()
    XCTAssertEqual(controller.compactStatus, .starting)
    activity.startContinuation?.resume()
    await first.value
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
  }

  func testInitialSurvivorCleanupAndCompactFailureRetainFullscreen() async {
    let sensor = Sensor(), activity = Activity()
    activity.fails = true
    let controller = make(sensor, activity)
    await controller.prepare()
    await controller.prepare()
    XCTAssertEqual(activity.ends, 1)
    XCTAssertEqual(sensor.starts, 0)
    await controller.carPlayActivated()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .unavailable)
    sensor.receive?(reading())
    XCTAssertNotNil(controller.presentation.sample)
  }

  func testTheAbsenceLimitEndsTheDriveOnTimeBetweenHeartbeats() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    clock.run(until: start + 0.5)
    controller.carPlayDisconnected()
    clock.run(until: start + 0.5 + DriveSessionController.carPlayAbsenceLimit)
    XCTAssertTrue(controller.isDriving)
    // The next heartbeat is half a second away, so only the limit's own deadline ends it.
    clock.run(until: start + 0.6 + DriveSessionController.carPlayAbsenceLimit)
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.ends, 2)
  }

  func testTheNotInUseLimitEndsTheDriveOnTimeBetweenHeartbeats() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    let start = time
    await controller.startLiveActivity()
    clock.run(until: start + 0.5)
    sensor.receive?(.notInUse)
    clock.run(until: start + 0.5 + DriveSessionController.notInUseLimit)
    XCTAssertTrue(controller.isDriving)
    clock.run(until: start + 0.6 + DriveSessionController.notInUseLimit)
    XCTAssertFalse(controller.isDriving)
    await controller.waitForPendingOperations()
    XCTAssertEqual(backgroundReleases, 1)
  }

  func testAReadingExpiresOnTimeBetweenHeartbeats() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    clock.run(until: start + 0.5)
    sensor.receive?(reading())
    clock.run(until: start + 0.5 + DriveSessionController.readingLifetime)
    XCTAssertNotNil(controller.presentation.sample)
    clock.run(until: start + 0.6 + DriveSessionController.readingLifetime)
    XCTAssertNil(controller.presentation.sample)
    XCTAssertEqual(controller.presentation.status, .unavailable)
    XCTAssertNil(activity.updates.last?.sample)
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testEachNewReadingMovesTheExpiryLater() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    sensor.receive?(reading(10))
    // A newer reading arrives before the first expires, so travel stays current past it.
    clock.run(until: start + 4)
    sensor.receive?(reading(20))
    clock.run(until: start + 8)
    XCTAssertNotNil(controller.presentation.sample)
    // The deadline comes first and only then a reading, which shows travel again.
    clock.run(until: start + 9.5)
    XCTAssertNil(controller.presentation.sample)
    sensor.receive?(reading(30))
    XCTAssertNotNil(controller.presentation.sample)
    await controller.endDrive()
  }

  func testViewsSeeTheLiveActivityStatusButNotAnUnchangedSetup() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    // Each reading refreshes the setup, but only a change to it reaches the phone's screen.
    XCTAssertFalse(notifies({ _ = controller.setupStatus }, when: { sensor.receive?(reading(10)) }))
    XCTAssertTrue(notifies({ _ = controller.presentation }, when: { sensor.receive?(reading(20)) }))
    // The status lives on the drive's session, and views still see it change.
    XCTAssertTrue(controller.isLiveActivityRunning)
    XCTAssertTrue(
      notifies({ _ = controller.isLiveActivityRunning }, when: { activity.onDismiss?() }))
    XCTAssertFalse(controller.isLiveActivityRunning)
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }

  func testTheHeartbeatBeatsOnceASecondAndStopsWithTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    XCTAssertTrue(clock.pending.isEmpty)
    await controller.carPlayActivated()
    clock.run(until: start + 10.5)
    XCTAssertEqual(activity.renewals, 10)
    await controller.endDrive()
    // The ended drive leaves no heartbeat or deadline behind.
    XCTAssertTrue(clock.pending.isEmpty)
    clock.run(until: start + 20)
    XCTAssertEqual(activity.renewals, 10)
  }

  func testALateHeartbeatSetsTheNextOneAnIntervalAfterItRan() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    XCTAssertEqual(clock.pending, [start + 1])
    // A beat that wakes late sets the next one a full interval after it ran.
    time = start + 1.4
    tick()
    XCTAssertEqual(activity.renewals, 1)
    XCTAssertEqual(clock.pending, [time.addingTimeInterval(1)])
    // A wake that misses several intervals beats once, with no burst to catch up.
    time = start + 5.5
    tick()
    XCTAssertEqual(activity.renewals, 2)
    XCTAssertEqual(clock.pending, [time.addingTimeInterval(1)])
    await controller.endDrive()
  }

  func testReconnectingAsTheAbsenceLimitComesKeepsTheDrive() async {
    for carAudioReturns in [false, true] {
      let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
      let start = time
      await controller.carPlayActivated()
      controller.carPlayResignedActive()
      controller.carPlayDisconnected()
      clock.run(until: start + DriveSessionController.carPlayAbsenceLimit)
      // The car returns just before the deadline fires.
      if carAudioReturns {
        setCarAudio(true, controller)
      } else {
        controller.carPlayConnected()
      }
      clock.run(until: start + 2 * DriveSessionController.carPlayAbsenceLimit)
      XCTAssertTrue(controller.isDriving)
      XCTAssertEqual(sensor.stops, 0)
      await controller.endDrive()
      setCarAudio(false, controller)
    }
  }

  func testNotInUseClearedByCarPlayAsItsLimitComesKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    let start = time
    await controller.startLiveActivity()
    sensor.receive?(.notInUse)
    clock.run(until: start + DriveSessionController.notInUseLimit)
    await controller.carPlayActivated()
    // The report has had no reading outside CarPlay, so resigning waits again, and a reading
    // taken after the resignation clears that wait.
    controller.carPlayResignedActive()
    time += 1
    sensor.receive?(reading())
    clock.run(until: start + 2 * DriveSessionController.notInUseLimit + 1)
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(backgroundHolds, 2)
    XCTAssertEqual(backgroundReleases, 2)
    await controller.endDrive()
  }

  func testATimerFromAnEndedDriveCannotEndTheNextDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    // The first drive starts without the car, so its absence deadline is set.
    await controller.startLiveActivity()
    await controller.endDrive()
    controller.carPlayConnected()
    await controller.startLiveActivity()
    clock.run(until: start + 2 * DriveSessionController.carPlayAbsenceLimit)
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(sensor.stops, 1)
    await controller.endDrive()
  }

  func testLiveActivityRunningFollowsTheDrivesActivity() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    XCTAssertFalse(controller.isLiveActivityRunning)
    activity.pauseStart = true
    let starting = Task { await controller.carPlayActivated() }
    while activity.startContinuation == nil { await Task.yield() }
    XCTAssertEqual(controller.compactStatus, .starting)
    XCTAssertTrue(controller.isLiveActivityRunning)
    activity.startContinuation?.resume()
    await starting.value
    XCTAssertEqual(controller.compactStatus, .active)
    XCTAssertTrue(controller.isLiveActivityRunning)
    activity.onDismiss?()
    XCTAssertTrue(controller.isDriving)
    XCTAssertFalse(controller.isLiveActivityRunning)
    activity.pauseStart = false
    activity.fails = true
    await controller.startLiveActivity()
    XCTAssertEqual(controller.compactStatus, .unavailable)
    XCTAssertTrue(controller.isDriving)
    XCTAssertFalse(controller.isLiveActivityRunning)
    await controller.endDrive()
    XCTAssertFalse(controller.isLiveActivityRunning)
    XCTAssertEqual(controller.compactStatus, .inactive)
  }

  func testLocationStartFailureLeavesNoLiveActivityState() async {
    let sensor = Sensor(), activity = Activity()
    activity.fails = true
    let controller = make(sensor, activity)
    await controller.startLiveActivity()
    XCTAssertEqual(controller.compactStatus, .unavailable)
    // The next start fails at location instead, before any Live Activity is asked for.
    activity.fails = false
    sensor.fails = true
    await controller.startLiveActivity()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(controller.setupStatus, .unavailable)
    XCTAssertEqual(controller.compactStatus, .inactive)
    XCTAssertFalse(controller.isLiveActivityRunning)
    XCTAssertEqual(activity.starts, 1)
  }

  func testPermissionChangeAfterALocationStartFailureRefreshesSetup() async {
    let sensor = Sensor(), activity = Activity()
    sensor.fails = true
    let controller = make(sensor, activity)
    await controller.startLiveActivity()
    XCTAssertEqual(controller.setupStatus, .unavailable)
    // The failed start left no drive, so the idle controller still follows permission.
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .ready)
    XCTAssertFalse(controller.isDriving)
    sensor.authorization = .denied
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .denied)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testInterruptionHandsOverAClearOnlyWhileTheActivityRuns() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let starting = Task { await controller.carPlayActivated() }
    while activity.startContinuation == nil { await Task.yield() }
    // A clear during startup is handed over, so it reaches the activity once it shows.
    sensor.receive?(.interrupted)
    XCTAssertEqual(activity.invalidations, 1)
    XCTAssertEqual(activity.updates.last?.status, .unavailable)
    activity.startContinuation?.resume()
    await starting.value
    activity.onDismiss?()
    sensor.receive?(.interrupted)
    XCTAssertEqual(activity.invalidations, 1)
    await controller.endDrive()
  }

  func testForegroundWaitEndsAsSoonAsLocationReportsNotInUse() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    let started = ContinuousClock.now
    Task { sensor.receive?(.notInUse) }
    let needed = await controller.needsForegroundStart(waitingUpTo: .seconds(30))
    XCTAssertTrue(needed)
    XCTAssertLessThan(ContinuousClock.now - started, .seconds(10))
    await controller.endDrive()
  }

  func testForegroundWaitEndsWhenCarPlayConnects() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    let started = ContinuousClock.now
    Task { controller.carPlayConnected() }
    let needed = await controller.needsForegroundStart(waitingUpTo: .seconds(30))
    XCTAssertFalse(needed)
    XCTAssertLessThan(ContinuousClock.now - started, .seconds(10))
    await controller.endDrive()
  }

  func testAReadingDuringTheForegroundWaitSettlesAfterASecond() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    let started = ContinuousClock.now
    Task { sensor.receive?(self.reading()) }
    let needed = await controller.needsForegroundStart(waitingUpTo: .seconds(30))
    XCTAssertFalse(needed)
    let waited = ContinuousClock.now - started
    XCTAssertGreaterThanOrEqual(waited, .seconds(1))
    XCTAssertLessThan(waited, .seconds(10))
    await controller.endDrive()
  }

  func testCancellingTheForegroundWaitNeverNeedsTheForeground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    let waiting = Task { await controller.needsForegroundStart(waitingUpTo: .seconds(30)) }
    await Task.yield()
    waiting.cancel()
    let needed = await waiting.value
    XCTAssertFalse(needed)
    XCTAssertTrue(controller.isDriving)
    await controller.endDrive()
  }
}

/// The Start shortcut on a drive whose location reported that the app isn't in use. Only a report
/// from the shortcut's own start, or one location hasn't recovered from, sends it to the
/// foreground.
@Suite @MainActor
struct StartShortcutAfterNotInUseTests {
  let clock: TestDriveClock
  let sensor: TestTravelSensor
  let activity: TestActivityPresenter
  let controller: DriveSessionController

  init() {
    let clock = TestDriveClock(), sensor = TestTravelSensor(), activity = TestActivityPresenter()
    self.clock = clock
    self.sensor = sensor
    self.activity = activity
    controller = DriveSessionController(
      sensor: sensor, activity: activity, clock: clock, autoStop: { .oneMinute })
  }

  private func reading(takenAt timestamp: Date? = nil) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
        speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5,
        timestamp: timestamp ?? clock.now))
  }

  private typealias Run = (outcome: LiveActivityShortcut.StartOutcome, continuedInForeground: Bool)

  /// Runs the Start shortcut as from the background, recording whether it asked to continue in
  /// the foreground.
  private func runStartShortcut() async -> Run {
    var continued = false
    let outcome = await LiveActivityShortcut.start(
      controller, canContinueInForeground: true, waitingUpTo: .seconds(5)
    ) { continued = true }
    return (outcome, continued)
  }

  /// A CarPlay drive gets a report and then newer readings and carries on; its Live Activity is
  /// dismissed and CarPlay disconnects.
  private func driveThatRecovered(sceneActiveAtTheReport: Bool) async {
    await controller.carPlayActivated()
    if !sceneActiveAtTheReport { controller.carPlayResignedActive() }
    sensor.receive?(reading())
    clock.now += 1
    sensor.receive?(.notInUse)
    clock.now += 1
    sensor.receive?(reading())
    clock.now += DriveSessionController.notInUseLimit + 1
    sensor.receive?(reading())
    clock.fireDue()
    activity.onDismiss?()
    controller.carPlayDisconnected()
    clock.now += 30
    sensor.receive?(reading())
    clock.fireDue()
  }

  @Test(arguments: [false, true])
  func driveThatRecoveredFromAnEarlierReportKeepsRunning(sceneActiveAtTheReport: Bool) async {
    await driveThatRecovered(sceneActiveAtTheReport: sceneActiveAtTheReport)
    #expect(controller.isDriving)
    #expect(controller.compactStatus == .dismissed)
    let run = await runStartShortcut()
    #expect(!run.continuedInForeground)
    #expect(run.outcome == .startedWithoutCarPlay(DriveSessionController.shortcutCarWait))
    #expect(controller.compactStatus == .active)
    #expect(sensor.starts == 1)
    #expect(sensor.stops == 0)
    await controller.endDrive()
  }

  @Test func driveWithoutANewerReadingSinceTheReportContinuesInTheForeground() async {
    await controller.carPlayActivated()
    sensor.receive?(reading())
    activity.onDismiss?()
    controller.carPlayDisconnected()
    clock.now += 1
    sensor.receive?(.notInUse)
    let run = await runStartShortcut()
    #expect(run.continuedInForeground)
    #expect(run.outcome == .startedWithoutCarPlay(DriveSessionController.shortcutCarWait))
    // The drive ended and started again from the foreground.
    #expect(sensor.starts == 2)
    #expect(sensor.stops == 1)
    await controller.endDrive()
  }

  /// A reading taken at or before the report, delivered after it, doesn't show that location
  /// recovered.
  @Test(arguments: [0, 0.5])
  func readingNoNewerThanTheReportContinuesInTheForeground(secondsBefore: TimeInterval) async {
    await controller.carPlayActivated()
    sensor.receive?(reading())
    activity.onDismiss?()
    controller.carPlayDisconnected()
    clock.now += 1
    sensor.receive?(.notInUse)
    sensor.receive?(reading(takenAt: clock.now - secondsBefore))
    let run = await runStartShortcut()
    #expect(run.continuedInForeground)
    #expect(run.outcome == .startedWithoutCarPlay(DriveSessionController.shortcutCarWait))
    #expect(sensor.starts == 2)
    #expect(sensor.stops == 1)
    await controller.endDrive()
  }

  @Test func freshStartWithAReportThenANewerReadingContinuesInTheForeground() async {
    activity.pauseStart = true
    let shortcut = Task { await runStartShortcut() }
    while activity.startContinuation == nil { await Task.yield() }
    // As the drive starts, location reports that the app isn't in use and a newer reading
    // follows at once, which doesn't yet show that location carries on.
    sensor.receive?(.notInUse)
    clock.now += 1
    sensor.receive?(reading())
    activity.pauseStart = false
    activity.startContinuation?.resume()
    let run = await shortcut.value
    #expect(run.continuedInForeground)
    #expect(run.outcome == .startedWithoutCarPlay(DriveSessionController.shortcutCarWait))
    #expect(sensor.starts == 2)
    #expect(sensor.stops == 1)
    await controller.endDrive()
  }
}

/// How long a drive started away from the car waits for CarPlay or car audio: a minute from the
/// app, and `shortcutCarWait` from the Start shortcut, which passes it.
@Suite @MainActor
struct CarWaitTests {
  @MainActor final class CarAudio { var connected = false }

  let clock: TestDriveClock
  let sensor: TestTravelSensor
  let activity: TestActivityPresenter
  let carAudio: CarAudio
  let controller: DriveSessionController

  init() {
    let clock = TestDriveClock(), sensor = TestTravelSensor(), activity = TestActivityPresenter()
    let carAudio = CarAudio()
    self.clock = clock
    self.sensor = sensor
    self.activity = activity
    self.carAudio = carAudio
    controller = DriveSessionController(
      sensor: sensor, activity: activity, clock: clock, carAudioRoute: { carAudio.connected },
      autoStop: { .oneMinute })
  }

  /// The app's start, with the default wait, and the Start shortcut's, with its own.
  @Test(arguments: [false, true])
  func driveStartedAwayFromTheCarEndsAfterItsWait(fromTheShortcut: Bool) async {
    let start = clock.now
    let wait: TimeInterval
    if fromTheShortcut {
      wait = DriveSessionController.shortcutCarWait
      await controller.startLiveActivity(carWait: wait)
    } else {
      wait = DriveSessionController.carPlayAbsenceLimit
      await controller.startLiveActivity()
    }
    #expect(controller.isAwaitingTheCar)
    #expect(controller.carWaitDelay == wait)
    clock.run(until: start + wait)
    #expect(controller.isDriving)
    clock.run(until: start + wait + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(sensor.stops == 1)
  }

  /// The car showing ends the wait, so a drive with the car isn't limited by it, and once the car
  /// leaves, Auto-Stop applies.
  @Test func carAudioDuringTheWaitPutsTheDriveOnAutoStop() async {
    await controller.startLiveActivity(carWait: DriveSessionController.shortcutCarWait)
    clock.run(until: clock.now + 10 * 60)
    carAudio.connected = true
    controller.carAudioChanged(connected: true)
    #expect(!controller.isAwaitingTheCar)
    #expect(controller.carWaitDelay == nil)
    clock.run(until: clock.now + 30 * 60)
    #expect(controller.isDriving)
    carAudio.connected = false
    controller.carAudioChanged(connected: false)
    let left = clock.now
    clock.run(until: left + DriveSessionController.carPlayAbsenceLimit)
    #expect(controller.isDriving)
    clock.run(until: left + DriveSessionController.carPlayAbsenceLimit + 0.1)
    #expect(!controller.isDriving)
  }

  /// Starting the Live Activity again away from the car takes the wait that start asks for, from
  /// then, in place of the one it had.
  @Test func startAgainAwayFromTheCarTakesItsOwnWait() async {
    await controller.carPlayActivated()
    activity.onDismiss?()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: clock.now + 50)
    let restarted = clock.now
    await controller.startLiveActivity(carWait: DriveSessionController.shortcutCarWait)
    #expect(controller.carWaitDelay == DriveSessionController.shortcutCarWait)
    clock.run(until: restarted + DriveSessionController.shortcutCarWait)
    #expect(controller.isDriving)
    clock.run(until: restarted + DriveSessionController.shortcutCarWait + 0.1)
    #expect(!controller.isDriving)
  }

  /// During the longer wait, a dismissal away from the car still ends the drive at once.
  @Test func dismissalDuringTheShortcutWaitEndsTheDrive() async {
    await controller.startLiveActivity(carWait: DriveSessionController.shortcutCarWait)
    clock.run(until: clock.now + 10 * 60)
    #expect(controller.isDriving)
    activity.onDismiss?()
    #expect(!controller.isDriving)
  }

  // MARK: Driving while the car doesn't show

  private let shortcutWait = DriveSessionController.shortcutCarWait
  private let minute = DriveSessionController.carPlayAbsenceLimit

  /// A reading taken now, at a city driving speed with good accuracy unless a test says otherwise.
  private func reading(
    speed: Double = 10, speedAccuracy: Double = 1, courseAccuracy: Double = 2,
    horizontalAccuracy: Double = 5, age: TimeInterval = 0
  ) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: courseAccuracy, speedMetersPerSecond: speed,
        speedAccuracyMetersPerSecond: speedAccuracy, horizontalAccuracyMeters: horizontalAccuracy,
        timestamp: clock.now - age))
  }

  /// Readings that show driving: as many at driving speed in a row as that takes, taken a second
  /// apart with the last taken now, all arriving now.
  private func drive(speed: Double = 10, lastTakenBefore age: TimeInterval = 0) {
    let needed = DriveSessionController.drivingReadingsToShowDriving
    for index in 0..<needed {
      sensor.receive?(reading(speed: speed, age: age + TimeInterval(needed - 1 - index)))
    }
  }

  private func expectEnd(justAfter date: Date) async {
    clock.run(until: date)
    #expect(controller.isDriving)
    clock.run(until: date + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(sensor.stops == 1)
  }

  /// A CarPlay automation's start with nothing playing never sees the car
  /// ([#374](https://github.com/TheLunchTrae/compasslet/issues/374)), so driving keeps the drive:
  /// its wait counts from the last reading at driving speed, and it still awaits the car.
  @Test func drivingStartsTheWaitForTheCarAgain() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + 10 * 60)
    drive()
    let drove = clock.now
    #expect(controller.isAwaitingTheCar)
    #expect(controller.carWaitDelay == shortcutWait)
    clock.run(until: start + shortcutWait + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: drove + shortcutWait)
  }

  /// A drive long past its wait keeps running while readings at driving speed come, through stops
  /// shorter than the wait, and ends once the wait passes after the last of them.
  @Test func drivingKeepsADriveThatNeverSeesTheCarThroughStops() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    var drove = start
    while clock.now < start + 60 * 60 {
      // Ten minutes at driving speed, then a stop of ten minutes with slow readings.
      for _ in 0..<600 {
        clock.run(until: clock.now + 1)
        sensor.receive?(reading())
        drove = clock.now
      }
      for _ in 0..<600 {
        clock.run(until: clock.now + 1)
        sensor.receive?(reading(speed: 0, speedAccuracy: 0.5))
      }
      #expect(controller.isDriving)
    }
    await expectEnd(justAfter: drove + shortcutWait)
  }

  /// Speeds below driving speed, a speed that reaches it only within its accuracy, and readings
  /// the travel direction wouldn't use don't show driving, however many come, so the wait runs on.
  @Test(arguments: [
    (4.0, 0.5, 2.0, 5.0, 0.0), (4.5, 0.5, 2.0, 5.0, 0.0), (10, 6, 2, 5, 0), (10, -1, 2, 5, 0),
    (-1, 1, 2, 5, 0), (.nan, 1, 2, 5, 0), (10, .infinity, 2, 5, 0), (10, 1, 31, 5, 0),
    (10, 1, 2, 51, 0), (10, 1, 2, 5, 6),
  ])
  func readingsThatDoNotShowDrivingLeaveTheWaitRunning(
    speed: Double, speedAccuracy: Double, courseAccuracy: Double, horizontalAccuracy: Double,
    age: TimeInterval
  ) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + 10 * 60)
    // Taken a second apart, as readings that showed driving would be.
    for earlier in [2.0, 1, 0] {
      sensor.receive?(
        reading(
          speed: speed, speedAccuracy: speedAccuracy, courseAccuracy: courseAccuracy,
          horizontalAccuracy: horizontalAccuracy, age: age + earlier))
    }
    await expectEnd(justAfter: start + shortcutWait)
  }

  /// The slowest readings that show driving, at driving speed once their accuracy is taken off,
  /// and taken a few seconds before they arrive: the wait counts from when they arrive.
  @Test func readingsJustAtDrivingSpeedStartTheWaitAgain() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + 10 * 60)
    drive(speed: TravelReading.drivingSpeedMetersPerSecond + 1, lastTakenBefore: 2)
    await expectEnd(justAfter: start + 10 * 60 + shortcutWait)
  }

  /// One reading delivered again and again is one reading, and a reading that comes long after a
  /// run of them, before any timer has run to expire the last, starts a new run. Neither shows
  /// driving.
  @Test(arguments: [false, true])
  func aRepeatedOrLateReadingDoesNotShowDriving(late: Bool) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + 60)
    drive()
    let drove = clock.now
    if late {
      clock.now += 10 * 60
      sensor.receive?(reading())
    } else {
      clock.run(until: drove + 10 * 60)
      let once = reading()
      for _ in 0..<10 { sensor.receive?(once) }
    }
    await expectEnd(justAfter: drove + shortcutWait)
  }

  /// Readings at driving speed in a row, a second apart as they come, show driving once enough
  /// have come, and each one after that counts.
  @Test func readingsAtDrivingSpeedInARowShowDriving() async {
    let start = clock.now
    let needed = DriveSessionController.drivingReadingsToShowDriving
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + shortcutWait - 30)
    for _ in 0..<needed {
      clock.run(until: clock.now + 1)
      sensor.receive?(reading())
    }
    clock.run(until: clock.now + 1)
    sensor.receive?(reading())
    let lastDrove = clock.now
    clock.run(until: start + shortcutWait + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: lastDrove + shortcutWait)
  }

  /// One stray speed, or a couple, doesn't show driving. A slower reading, an interruption or a
  /// gap long enough for the last reading to expire starts the run of readings again, so the
  /// readings either side of it don't add up to driving.
  @Test(arguments: 0..<3)
  func aBreakInTheReadingsAtDrivingSpeedStartsTheirRunAgain(breakKind: Int) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + 10 * 60)
    func twoReadings() {
      for _ in 0..<2 {
        clock.run(until: clock.now + 1)
        sensor.receive?(reading())
      }
    }
    twoReadings()
    switch breakKind {
    case 0:
      clock.run(until: clock.now + 1)
      sensor.receive?(reading(speed: 3))
    case 1: sensor.receive?(.interrupted)
    default: clock.run(until: clock.now + DriveSessionController.readingLifetime + 1)
    }
    twoReadings()
    await expectEnd(justAfter: start + shortcutWait)
  }

  /// Readings that show driving after the wait has passed, before the timer that ends the drive has
  /// run, as after the process was held up, end the drive as that timer would have.
  @Test func drivingAfterTheWaitHasPassedEndsTheDriveThoughItsTimerHasNotRun() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.now += shortcutWait + 60 * 60
    drive()
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(sensor.stops == 1)
  }

  /// The limit itself is still within the wait, so a reading at driving speed that comes as the
  /// wait ends keeps the drive, and one that comes after the drive ended starts nothing.
  @Test(arguments: [false, true])
  func drivingAsTheWaitEnds(readingComesFirst: Bool) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + shortcutWait)
    #expect(controller.isDriving)
    let receive = sensor.receive
    if readingComesFirst {
      drive()
      clock.run(until: start + shortcutWait + 60)
      #expect(controller.isDriving)
      await expectEnd(justAfter: start + 2 * shortcutWait)
    } else {
      clock.run(until: start + shortcutWait + 0.1)
      #expect(!controller.isDriving)
      // Deliveries already on their way when the drive ended, to the callback they were sent to.
      for age in [2.0, 1, 0] { receive?(reading(age: age)) }
      clock.run(until: clock.now + 60)
      #expect(!controller.isDriving)
      await controller.waitForPendingOperations()
      #expect(sensor.starts == 1)
      #expect(sensor.stops == 1)
      #expect(activity.starts == 1)
    }
  }

  /// Once the car has shown and left, Auto-Stop counts from the last reading at driving speed, as
  /// when car audio drops because the music stopped, or CarPlay disconnects on the way.
  @Test(arguments: [false, true])
  func drivingAfterTheCarLeavesStartsAutoStopAgain(carPlaySceneLeaves: Bool) async {
    if carPlaySceneLeaves {
      await controller.carPlayActivated()
      controller.carPlayResignedActive()
      controller.carPlayDisconnected()
    } else {
      carAudio.connected = true
      await controller.startLiveActivity(carWait: shortcutWait)
      carAudio.connected = false
      controller.carAudioChanged(connected: false)
    }
    let left = clock.now
    #expect(!controller.isAwaitingTheCar)
    clock.run(until: left + 50)
    drive()
    clock.run(until: left + 100)
    drive()
    #expect(controller.isDriving)
    #expect(!controller.isAwaitingTheCar)
    await expectEnd(justAfter: left + 100 + minute)
  }

  /// A drive whose Live Activity was dismissed shows nothing once the car has gone, so driving
  /// doesn't keep it past its minute.
  @Test func drivingDoesNotKeepADriveWithoutItsLiveActivity() async {
    await controller.carPlayActivated()
    activity.onDismiss?()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    let left = clock.now
    clock.run(until: left + 50)
    drive()
    #expect(controller.compactStatus == .dismissed)
    await expectEnd(justAfter: left + minute)
  }

  /// While the car shows, driving changes nothing: its absence counts from when it leaves.
  @Test func drivingWhileTheCarShowsLeavesAutoStopToCountFromWhenItLeaves() async {
    carAudio.connected = true
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 30 * 60)
    drive()
    #expect(controller.isDriving)
    clock.run(until: clock.now + 20)
    carAudio.connected = false
    controller.carAudioChanged(connected: false)
    await expectEnd(justAfter: clock.now + minute)
  }

  /// The car showing after driving ends the wait as before, in either order with a reading, and
  /// its leaving puts the drive on Auto-Stop from then.
  @Test(arguments: [false, true])
  func theCarShowingAfterDrivingEndsTheWait(readingFollowsTheCar: Bool) async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 10 * 60)
    if !readingFollowsTheCar { drive() }
    carAudio.connected = true
    controller.carAudioChanged(connected: true)
    if readingFollowsTheCar { drive() }
    #expect(!controller.isAwaitingTheCar)
    clock.run(until: clock.now + 2 * shortcutWait)
    #expect(controller.isDriving)
    carAudio.connected = false
    controller.carAudioChanged(connected: false)
    await expectEnd(justAfter: clock.now + minute)
  }

  /// A Live Activity started again away from the car takes its own wait from then, whatever
  /// driving came before, and driving after it starts that wait again.
  @Test func drivingAfterTheLiveActivityStartsAgainAwayFromTheCar() async {
    await controller.carPlayActivated()
    activity.onDismiss?()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: clock.now + 30)
    drive()
    clock.run(until: clock.now + 20)
    let wait: TimeInterval = 5 * 60
    await controller.startLiveActivity(carWait: wait)
    #expect(controller.carWaitDelay == wait)
    clock.run(until: clock.now + wait - 60)
    drive()
    #expect(controller.carWaitDelay == wait)
    await expectEnd(justAfter: clock.now + wait)
  }

  /// Driving keeps a drive only while location and the drive's own limit allow it.
  @Test func drivingKeepsNoDrivePastTheDriveLimitOrALossOfLocation() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    while clock.now < start + DriveSessionController.driveLimit - 60 {
      clock.run(until: clock.now + 60)
      drive()
    }
    #expect(controller.isDriving)
    clock.run(until: start + DriveSessionController.driveLimit)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()

    await controller.startLiveActivity(carWait: shortcutWait)
    drive()
    sensor.authorization = .denied
    sensor.receive?(.authorizationChanged)
    #expect(!controller.isDriving)
  }

  /// A clock corrected backwards after a reading at driving speed, by less or more than the gap
  /// between readings, doesn't end a drive that is being driven: when the next check comes, here
  /// with a reading below driving speed, the wait counts from the clock's new time.
  @Test(arguments: [0.5, 2.0, 300.0])
  func aClockSetBackAfterDrivingKeepsTheDrive(secondsBack: TimeInterval) async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 10 * 60)
    drive()
    clock.now -= secondsBack
    let setBack = clock.now
    sensor.receive?(reading(speed: 0, speedAccuracy: 0.5))
    clock.fireDue()
    #expect(controller.isDriving)
    #expect(controller.isAwaitingTheCar)
    await expectEnd(justAfter: setBack + shortcutWait)
  }

  /// The same once the car has left: Auto-Stop counts from the clock's new time.
  @Test(arguments: [false, true])
  func aClockSetBackAfterTheCarLeavesCountsAutoStopFromThen(drivingCameFirst: Bool) async {
    carAudio.connected = true
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 10 * 60)
    carAudio.connected = false
    controller.carAudioChanged(connected: false)
    if drivingCameFirst { drive() }
    clock.now -= 10
    let setBack = clock.now
    sensor.receive?(reading(speed: 0, speedAccuracy: 0.5))
    clock.fireDue()
    #expect(controller.isDriving)
    await expectEnd(justAfter: setBack + minute)
  }

  /// Driving doesn't keep a drive whose location has stopped: after a report that the app isn't in
  /// use, only a newer reading does.
  @Test(arguments: [false, true])
  func drivingBeforeANotInUseReportDoesNotKeepTheDrive(newerReadingFollows: Bool) async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 60)
    drive()
    sensor.receive?(.notInUse)
    let reported = clock.now
    if newerReadingFollows {
      clock.run(until: reported + 1)
      drive()
    }
    clock.run(until: reported + DriveSessionController.notInUseLimit + 0.1)
    #expect(controller.isDriving == newerReadingFollows)
    if newerReadingFollows { await expectEnd(justAfter: reported + 1 + shortcutWait) }
  }

  /// A change of Auto-Stop applies to a delay that driving started again, counted from the driving.
  @Test func changingAutoStopAppliesToADelayThatDrivingStartedAgain() async {
    @MainActor final class Choice { var autoStop = LiveActivityAutoStop.oneMinute }
    let carAudio = carAudio, choice = Choice()
    let controller = DriveSessionController(
      sensor: sensor, activity: activity, clock: clock, carAudioRoute: { carAudio.connected },
      autoStop: { choice.autoStop })
    carAudio.connected = true
    await controller.startLiveActivity(carWait: shortcutWait)
    carAudio.connected = false
    controller.carAudioChanged(connected: false)
    clock.run(until: clock.now + 30)
    drive()
    let drove = clock.now
    choice.autoStop = .fiveMinutes
    clock.run(until: drove + 5 * 60)
    #expect(controller.isDriving)
    clock.run(until: drove + 5 * 60 + 0.1)
    #expect(!controller.isDriving)
  }

  /// With Auto-Stop at Never nothing counts the car's absence once it has left, and driving
  /// doesn't bring a limit back. A time chosen later counts from the last driving.
  @Test func drivingWithAutoStopAtNeverLeavesTheDriveWithoutALimit() async {
    @MainActor final class Choice { var autoStop = LiveActivityAutoStop.never }
    let carAudio = carAudio, choice = Choice()
    let controller = DriveSessionController(
      sensor: sensor, activity: activity, clock: clock, carAudioRoute: { carAudio.connected },
      autoStop: { choice.autoStop })
    carAudio.connected = true
    await controller.startLiveActivity(carWait: shortcutWait)
    carAudio.connected = false
    controller.carAudioChanged(connected: false)
    drive()
    clock.run(until: clock.now + 2 * 60 * 60)
    #expect(controller.isDriving)
    drive()
    let drove = clock.now
    choice.autoStop = .oneMinute
    clock.run(until: drove + minute)
    #expect(controller.isDriving)
    clock.run(until: drove + minute + 0.1)
    #expect(!controller.isDriving)
  }

  /// Driving after a report that the app isn't in use, made while Compasslet was active on
  /// CarPlay, shows that location still runs once CarPlay has disconnected, and Auto-Stop then
  /// counts from the driving.
  @Test func drivingAfterANotInUseReportAndADisconnectCountsAutoStopFromTheDriving() async {
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    controller.carPlayDisconnected()
    let left = clock.now
    clock.run(until: left + 10)
    drive()
    clock.run(until: left + DriveSessionController.notInUseLimit + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: left + 10 + minute)
  }
}

/// A drive that reads motion activity, which tells a vehicle, moving or stopped, from walking away,
/// while the car doesn't show ([#391](https://github.com/TheLunchTrae/compasslet/issues/391)).
@Suite @MainActor
struct MotionDetectionTests {
  @MainActor final class Choices {
    var autoStop = LiveActivityAutoStop.oneMinute
    var carAudio = false
  }

  let clock: TestDriveClock
  let sensor: TestTravelSensor
  let activity: TestActivityPresenter
  let motion: TestMotionSensor
  let choices: Choices
  let controller: DriveSessionController

  private let shortcutWait = DriveSessionController.shortcutCarWait
  private let minute = DriveSessionController.carPlayAbsenceLimit
  private let stopAllowance = DriveSessionController.vehicleStopAllowance
  private let onFootGrace = DriveSessionController.onFootGrace

  private let driving = MotionActivityReading(automotive: true)
  private let stoppedAtALight = MotionActivityReading(stationary: true, automotive: true)
  private let walking = MotionActivityReading(walking: true)

  init() {
    let clock = TestDriveClock(), sensor = TestTravelSensor(), activity = TestActivityPresenter()
    let motion = TestMotionSensor(), choices = Choices()
    self.clock = clock
    self.sensor = sensor
    self.activity = activity
    self.motion = motion
    self.choices = choices
    controller = DriveSessionController(
      sensor: sensor, activity: activity, clock: clock, carAudioRoute: { choices.carAudio },
      autoStop: { choices.autoStop }, motionSensor: motion)
  }

  private func reading(speed: Double = 10, age: TimeInterval = 0) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: speed,
        speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5,
        timestamp: clock.now - age))
  }

  /// Readings in a row, taken a second apart with the last taken now, all arriving now.
  private func readings(speed: Double = 10) {
    for age in [2.0, 1, 0] { sensor.receive?(reading(speed: speed, age: age)) }
  }

  private func setCarAudio(_ connected: Bool) {
    choices.carAudio = connected
    controller.carAudioChanged(connected: connected)
  }

  /// A drive started from a CarPlay automation whose car shows through audio, which then stops.
  private func startThenLoseCarAudio() async -> Date {
    choices.carAudio = true
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 10 * 60)
    setCarAudio(false)
    return clock.now
  }

  private func expectEnd(justAfter date: Date) async {
    clock.run(until: date)
    #expect(controller.isDriving)
    clock.run(until: date + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
  }

  /// Motion is read only with access granted, a phone that reports it and a Live Activity that
  /// runs, and the drive's end stops it.
  @Test(arguments: 0..<3)
  func motionIsReadOnlyWhenAllowedAndAvailable(withheld: Int) async {
    switch withheld {
    case 1: motion.authorization = .denied
    case 2: motion.isAvailable = false
    default: break
    }
    await controller.startLiveActivity(carWait: shortcutWait)
    #expect(motion.isRunning == (withheld == 0))
    #expect(motion.starts == (withheld == 0 ? 1 : 0))
    await controller.endLiveActivity()
    #expect(!motion.isRunning)
    #expect(motion.stops == (withheld == 0 ? 1 : 0))
    #expect(motion.receive == nil)
  }

  /// Undecided or restricted access reads nothing, and the drive never asks for access itself.
  @Test(arguments: [MotionAuthorization.notDetermined, .restricted])
  func aDriveNeverAsksForMotionAccess(authorization: MotionAuthorization) async {
    motion.authorization = authorization
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 5)
    #expect(motion.starts == 0)
    #expect(motion.requests == 0)
  }

  /// Car audio that stops leaves the drive on Auto-Stop, a minute here. In a vehicle that isn't a
  /// sign that the car left, so a stop at a light gets the stop allowance, and then the drive ends.
  @Test(arguments: [false, true])
  func aStopInAVehicleOutlastsAutoStopAfterCarAudioStops(vehicleShowsFirst: Bool) async {
    if vehicleShowsFirst { choices.carAudio = true }
    await controller.startLiveActivity(carWait: shortcutWait)
    if vehicleShowsFirst { motion.send(driving) }
    clock.run(until: clock.now + 10 * 60)
    if !vehicleShowsFirst {
      setCarAudio(true)
      clock.run(until: clock.now + 60)
    }
    setCarAudio(false)
    var since = clock.now
    if !vehicleShowsFirst {
      clock.run(until: since + 30)
      motion.send(stoppedAtALight)
      since = clock.now
    }
    clock.run(until: since + minute + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: since + stopAllowance)
  }

  /// A longer Auto-Stop or Wait Time keeps its own time: the allowance is a least, not a limit.
  @Test func theStopAllowanceNeverShortensALongerTime() async {
    choices.autoStop = .fifteenMinutes
    let left = await startThenLoseCarAudio()
    motion.send(stoppedAtALight)
    await expectEnd(justAfter: left + 15 * 60)
  }

  /// Compasslet's CarPlay scene disconnecting shows for certain that the car left, so sitting in
  /// the parked car gets Auto-Stop and no more, whether the scene began the drive or joined it.
  @Test(arguments: [false, true])
  func aCarThatTheCarPlaySceneShowsLeavingGetsNoStopAllowance(sceneJoinsLater: Bool) async {
    if sceneJoinsLater {
      await controller.startLiveActivity(carWait: shortcutWait)
      motion.send(driving)
      clock.run(until: clock.now + 60)
      controller.carPlayConnected()
    } else {
      await controller.carPlayActivated()
      motion.send(driving)
    }
    clock.run(until: clock.now + 10 * 60)
    motion.send(stoppedAtALight)
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    await expectEnd(justAfter: clock.now + minute)
  }

  /// iOS reports one disconnect to the scene and to car audio in either order, and it is certain
  /// either way: sitting in the parked car gets Auto-Stop and no more.
  @Test(arguments: [false, true])
  func aDisconnectIsCertainWhicheverSignalComesFirst(sceneFirst: Bool) async {
    choices.carAudio = true
    await controller.carPlayActivated()
    motion.send(driving)
    clock.run(until: clock.now + 10 * 60)
    motion.send(stoppedAtALight)
    controller.carPlayResignedActive()
    if sceneFirst {
      controller.carPlayDisconnected()
      clock.run(until: clock.now + 2)
      setCarAudio(false)
    } else {
      setCarAudio(false)
      clock.run(until: clock.now + 2)
      controller.carPlayDisconnected()
    }
    await expectEnd(justAfter: clock.now + minute)
  }

  /// A vehicle coming to show after the scene disconnected isn't driving on: the parked car is
  /// still the one the scene showed leaving, so Auto-Stop counts from then and gets no allowance.
  @Test func aVehicleShowingAfterTheSceneDisconnectsKeepsTheDisconnectCertain() async {
    await controller.carPlayActivated()
    clock.run(until: clock.now + 10 * 60)
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: clock.now + 20)
    motion.send(stoppedAtALight)
    await expectEnd(justAfter: clock.now + minute)
  }

  /// A car that is driven on after the scene disconnected hasn't been left, as after wireless
  /// CarPlay drops, so its next stop is a guess again and gets the allowance.
  @Test func drivingOnAfterTheSceneDisconnectsMakesTheNextStopAGuess() async {
    await controller.carPlayActivated()
    motion.send(driving)
    clock.run(until: clock.now + 10 * 60)
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    var drove = clock.now
    for _ in 0..<5 {
      clock.run(until: clock.now + 1)
      sensor.receive?(reading())
      drove = clock.now
    }
    motion.send(stoppedAtALight)
    clock.run(until: drove + minute + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: drove + stopAllowance)
  }

  /// Car audio stopping is a guess even on a drive the scene joined: after the scene has gone while
  /// car audio still showed the car, as when iOS closes it, audio pausing at a light gets the
  /// allowance.
  @Test func carAudioStoppingAfterTheSceneHasGoneIsStillAGuess() async {
    choices.carAudio = true
    await controller.carPlayActivated()
    motion.send(driving)
    clock.run(until: clock.now + 10 * 60)
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: clock.now + 10 * 60)
    #expect(controller.isDriving)
    motion.send(stoppedAtALight)
    setCarAudio(false)
    let quiet = clock.now
    clock.run(until: quiet + minute + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: quiet + stopAllowance)
  }

  /// A short Wait Time is a guess too, so a vehicle gets the allowance from when it shows.
  @Test func aVehicleDuringAShortWaitGetsTheStopAllowance() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: 60)
    clock.run(until: start + 10)
    motion.send(stoppedAtALight)
    #expect(controller.carWaitDelay == 60)
    await expectEnd(justAfter: start + 10 + stopAllowance)
  }

  /// In a vehicle that motion shows moving, a speed too slow to show driving by itself is still
  /// the vehicle's, so slow traffic starts the wait again. Without a vehicle, or once it has
  /// stopped, such a speed could be anything, as after leaving the car without walking.
  @Test(arguments: 0..<3)
  func slowTrafficCountsAsDrivingOnlyInAMovingVehicle(vehicle: Int) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    if vehicle > 0 { motion.send(driving) }
    if vehicle > 1 { motion.send(MotionActivityReading(stationary: true)) }
    clock.run(until: start + 10 * 60)
    readings(speed: 3)
    await expectEnd(justAfter: start + (vehicle == 1 ? 10 * 60 : 0) + shortcutWait)
  }

  /// A vehicle that stops and moves on is one vehicle: only its coming to show counts the car's
  /// absence again, so readings that flip between the two can't keep a drive.
  @Test func aVehicleStoppingAndMovingOnDoesNotStartTheWaitAgain() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    motion.send(driving)
    for minutes in [5.0, 10, 14] {
      clock.run(until: start + minutes * 60)
      motion.send(stoppedAtALight)
      motion.send(driving)
    }
    await expectEnd(justAfter: start + shortcutWait)
  }

  /// Walking away after a vehicle leaves the wait as it is: motion never ends a drive sooner than
  /// the time chosen for it, counted from the last sign of the car.
  @Test func walkingAwayLeavesTheWaitAsItIs() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    motion.send(driving)
    clock.run(until: start + 5 * 60 - 3)
    while clock.now < start + 5 * 60 {
      clock.run(until: clock.now + 1)
      sensor.receive?(reading())
    }
    let drove = clock.now
    motion.send(stoppedAtALight)
    clock.run(until: clock.now + 30)
    motion.send(walking)
    #expect(controller.isAwaitingTheCar)
    clock.run(until: drove + 2 * 60)
    #expect(controller.isDriving)
    await expectEnd(justAfter: drove + shortcutWait)
    #expect(!motion.isRunning)
  }

  /// Walking away during a stop that has outlasted a one-minute Auto-Stop, as the allowance lets
  /// it, gets a minute in which a vehicle showing again can correct a wrong reading, within the
  /// allowance. A longer Auto-Stop leaves the rest of its time as it is, since walking never ends a
  /// drive sooner than that.
  @Test(arguments: [
    (3.0, LiveActivityAutoStop.oneMinute, 4.0), (4.5, .oneMinute, 5.0),
    (3.0, .fifteenMinutes, 15.0),
  ])
  func walkingDuringTheStopAllowanceGetsAMinuteOrAutoStop(
    minutesStopped: Double, autoStop: LiveActivityAutoStop, minutesToTheEnd: Double
  ) async {
    choices.autoStop = autoStop
    let left = await startThenLoseCarAudio()
    motion.send(stoppedAtALight)
    clock.run(until: left + minutesStopped * 60)
    motion.send(walking)
    #expect(controller.isDriving)
    await expectEnd(justAfter: left + minutesToTheEnd * 60)
  }

  /// A vehicle showing within the minute after walking corrects a wrong reading of walking: the
  /// drive is in the vehicle again, with the allowance counted from then.
  @Test func aVehicleWithinTheMinuteAfterWalkingKeepsTheDrive() async {
    let left = await startThenLoseCarAudio()
    motion.send(stoppedAtALight)
    clock.run(until: left + 3 * 60)
    motion.send(walking)
    clock.run(until: left + 3 * 60 + 40)
    motion.send(stoppedAtALight)
    let backIn = clock.now
    clock.run(until: left + 3 * 60 + onFootGrace + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: backIn + stopAllowance)
  }

  /// Walking that starts late in Auto-Stop's minute, after a disconnect the CarPlay scene saw,
  /// leaves that minute as it was.
  @Test func walkingLateInAutoStopDoesNotExtendIt() async {
    await controller.carPlayActivated()
    motion.send(driving)
    clock.run(until: clock.now + 10 * 60)
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    let disconnected = clock.now
    clock.run(until: disconnected + 50)
    motion.send(walking)
    await expectEnd(justAfter: disconnected + minute)
  }

  /// A reading of walking that the system isn't sure of, or one of cycling, which a slow car can
  /// give, isn't leaving the vehicle.
  @Test(arguments: [
    MotionActivityReading(walking: true, confidence: .medium),
    MotionActivityReading(cycling: true),
  ])
  func anUnsureReadingOfWalkingOrOneOfCyclingEndsNothingEarly(
    activity: MotionActivityReading
  ) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: 60)
    motion.send(driving)
    clock.run(until: start + 30)
    motion.send(activity)
    // A sure reading of walking would have ended it a minute after leaving.
    clock.run(until: start + 30 + onFootGrace + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: start + stopAllowance)
  }

  /// Walking to the car before any vehicle has shown isn't leaving it, as when wireless CarPlay
  /// connects on the way to the car.
  @Test func walkingBeforeAVehicleShowsLeavesTheWaitAsItIs() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: 60)
    clock.run(until: start + 50)
    // On foot, this would get a minute from now.
    motion.send(walking)
    await expectEnd(justAfter: start + 60)
  }

  /// Getting back in, or a vehicle showing again after a wrong reading of walking, counts the
  /// car's absence from then with its usual time.
  @Test func aVehicleAfterWalkingKeepsTheDrive() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    motion.send(driving)
    clock.run(until: clock.now + 10 * 60)
    motion.send(walking)
    clock.run(until: clock.now + 30)
    motion.send(stoppedAtALight)
    let backIn = clock.now
    clock.run(until: backIn + 2 * 60 + 1)
    #expect(controller.isDriving)
    await expectEnd(justAfter: backIn + shortcutWait)
  }

  /// A clock corrected backwards while on foot counts the minute from the clock's new time.
  @Test func aClockSetBackWhileOnFootCountsTheMinuteFromThen() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: 60)
    motion.send(driving)
    clock.run(until: start + 2 * 60)
    motion.send(walking)
    clock.now -= 10
    let setBack = clock.now
    sensor.receive?(reading(speed: 0))
    clock.fireDue()
    #expect(controller.isDriving)
    await expectEnd(justAfter: setBack + onFootGrace)
  }

  /// With Auto-Stop at Never nothing ends the drive for the car's absence, on foot or not.
  @Test func walkingAwayWithAutoStopAtNeverKeepsTheDrive() async {
    choices.autoStop = .never
    _ = await startThenLoseCarAudio()
    motion.send(driving)
    motion.send(walking)
    clock.run(until: clock.now + 2 * 60 * 60)
    #expect(controller.isDriving)
    await controller.endLiveActivity()
  }

  /// While the car shows, motion ends nothing, and the car leaving counts from when it leaves.
  @Test func walkingWhileTheCarShowsEndsNothing() async {
    choices.carAudio = true
    await controller.startLiveActivity(carWait: shortcutWait)
    motion.send(driving)
    motion.send(walking)
    clock.run(until: clock.now + 30 * 60)
    #expect(controller.isDriving)
    setCarAudio(false)
    await expectEnd(justAfter: clock.now + minute)
  }

  /// Losing access during a drive, where the process survives it, stops reading motion at the
  /// next beat, and the drive goes back to its own time from when the car left.
  @Test func motionWithdrawnDuringADriveFallsBackOnTheTimers() async {
    let left = await startThenLoseCarAudio()
    motion.send(stoppedAtALight)
    let showed = clock.now
    clock.run(until: showed + 30)
    motion.authorization = .denied
    clock.run(until: showed + 32)
    #expect(!motion.isRunning)
    #expect(motion.receive == nil)
    await expectEnd(justAfter: left + minute)
  }

  /// Access granted in the Settings app during a drive starts reading motion at the next beat.
  @Test func motionAllowedDuringADriveIsReadFromTheNextBeat() async {
    motion.authorization = .denied
    let left = await startThenLoseCarAudio()
    clock.run(until: left + 30)
    motion.authorization = .authorized
    clock.run(until: left + 32)
    #expect(motion.isRunning)
    motion.send(stoppedAtALight)
    await expectEnd(justAfter: left + 32 + stopAllowance)
  }

  /// A drive that starts while the Motion & Fitness prompt shows, as from the Start shortcut,
  /// reads motion as soon as access is allowed, without waiting for a beat.
  @Test func motionAllowedWhileADriveStartsIsReadAtOnce() async {
    motion.authorization = .notDetermined
    motion.holdsPrompt = true
    await controller.phoneBecameActive()
    for _ in 0..<1000 where motion.promptsShowing == 0 { await Task.yield() }
    #expect(motion.promptsShowing == 1)
    await controller.startLiveActivity(carWait: shortcutWait)
    #expect(!motion.isRunning)
    motion.answerPrompt()
    await controller.waitForMotionAccessRequest()
    #expect(motion.isRunning)
    #expect(controller.motionAccess == .authorized)
  }

  /// A dismissed Live Activity shows no travel, so motion isn't read until it starts again.
  @Test func motionIsReadOnlyWhileTheLiveActivityRuns() async {
    await controller.carPlayActivated()
    #expect(motion.isRunning)
    activity.onDismiss?()
    #expect(!motion.isRunning)
    motion.send(driving)
    await controller.startLiveActivity()
    #expect(motion.isRunning)
    #expect(motion.starts == 2)
    await controller.endDrive()
    #expect(!motion.isRunning)
  }

  /// A drive whose Live Activity was dismissed keeps its minute once the car leaves, whatever
  /// motion showed before.
  @Test func motionDoesNotKeepADriveWithoutItsLiveActivity() async {
    choices.carAudio = true
    await controller.startLiveActivity(carWait: shortcutWait)
    await controller.carPlayActivated()
    motion.send(driving)
    activity.onDismiss?()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    setCarAudio(false)
    await expectEnd(justAfter: clock.now + minute)
  }

  /// A vehicle showing after the wait has passed, before the timer that ends the drive has run,
  /// ends the drive as that timer would have.
  @Test func aVehicleShowingAfterTheWaitHasPassedEndsTheDrive() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.now += shortcutWait + 60 * 60
    motion.send(driving)
    #expect(!controller.isDriving)
    #expect(!motion.isRunning)
  }

  /// The Start shortcut doesn't state a one-minute wait for a drive that reads motion, which keeps
  /// a stop in a vehicle going for longer.
  @Test(arguments: [false, true])
  func theStartShortcutGivesBothTimesForAOneMinuteWaitWithMotion(readsMotion: Bool) async {
    if !readsMotion { motion.authorization = .denied }
    let controller = controller
    let shortcut = Task {
      await LiveActivityShortcut.start(
        controller, carWait: 60, canContinueInForeground: true, waitingUpTo: .seconds(5)
      ) { Issue.record("The shortcut asked to continue in the foreground") }
    }
    while !controller.isDriving { await Task.yield() }
    sensor.receive?(reading())
    let stated = await shortcut.value
    #expect(
      stated == (readsMotion ? .startedWithoutCarPlayReadingMotion : .startedWithoutCarPlay(60)))
    await controller.endLiveActivity()
  }

  /// A reading on its way when the drive ended reaches no drive, and the next drive starts without
  /// what motion showed during the last.
  @Test func motionFromAnEndedDriveReachesNoDrive() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    motion.send(driving)
    let receive = motion.receive
    motion.send(walking)
    clock.run(until: clock.now + shortcutWait + 0.1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()

    // A vehicle from the last drive's callback would give this one's short wait the allowance.
    let start = clock.now
    await controller.startLiveActivity(carWait: 60)
    receive?(driving)
    await expectEnd(justAfter: start + 60)
  }
}

/// Motion & Fitness is a permission, asked for on opening the app as location is: once location
/// is allowed, so on first launch the two prompts come one after the other.
/// `requestPhoneAuthorization(isForeground:)` is what the compass screen calls on each
/// activation, when the tour ends and when location comes to be allowed. Each check of what was
/// asked follows `waitForMotionAccessRequest()` or `settle()`, since asking runs in a task.
@Suite @MainActor
struct MotionAccessRequestTests {
  /// Whether the audio route shows the car when the drive reads it.
  @MainActor final class Car {
    var audio = false
  }

  let sensor: TestTravelSensor
  let motion: TestMotionSensor
  let car: Car
  let controller: DriveSessionController

  init() {
    let sensor = TestTravelSensor(authorization: .notDetermined)
    let motion = TestMotionSensor(authorization: .notDetermined)
    let car = Car()
    self.sensor = sensor
    self.motion = motion
    self.car = car
    controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: TestDriveClock(),
      carAudioRoute: { car.audio }, motionSensor: motion)
  }

  /// Lets any task that asks for motion run as far as it can.
  private func settle() async {
    for _ in 0..<100 { await Task.yield() }
  }

  /// Lets the task that asks for motion reach the held prompt.
  private func waitForTheMotionPrompt() async {
    for _ in 0..<1000 where motion.promptsShowing == 0 { await Task.yield() }
    #expect(motion.promptsShowing == 1)
  }

  /// Location's answer arriving, as iOS reports it.
  private func answerLocation(_ authorization: TravelAuthorization) {
    sensor.authorization = authorization
    sensor.receive?(.authorizationChanged)
  }

  /// On first launch location is asked for first, and Motion & Fitness once location is allowed.
  /// The prompts make the app inactive, and its return asks for neither again.
  @Test(arguments: [false, true])
  func motionIsAskedForOnceLocationIsAllowed(answerArrivesFirst: Bool) async {
    #expect(controller.motionAccess == .notDetermined)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(sensor.requests == 1)
    #expect(motion.requests == 0)
    if answerArrivesFirst {
      // Answered while the app is still inactive, so only the activation after it asks.
      answerLocation(.authorized)
      await controller.phoneBecameActive()
    } else {
      // Active again before iOS reports the answer, which then asks.
      await controller.phoneBecameActive()
      await controller.waitForMotionAccessRequest()
      #expect(motion.requests == 0)
      answerLocation(.authorized)
      controller.requestPhoneAuthorization(isForeground: true)
    }
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
    #expect(controller.motionAccess == .authorized)
    await controller.phoneBecameActive()
    controller.requestPhoneAuthorization(isForeground: true)
    await controller.waitForMotionAccessRequest()
    #expect(sensor.requests == 1)
    #expect(motion.requests == 1)
  }

  /// The controller never asks by itself when location's answer arrives, as in the background
  /// after a change in the Settings app; the next foreground activation asks.
  @Test func aLocationAnswerAloneAsksForNothing() async {
    await controller.phoneBecameActive()
    answerLocation(.authorized)
    await settle()
    #expect(motion.requests == 0)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
  }

  /// Motion is no use while location is refused, so it waits until location is allowed, as on a
  /// return from the Settings app, whether the activation reads the change or iOS reports it
  /// after.
  @Test(arguments: [false, true])
  func motionWaitsWhileLocationIsRefused(reportedAfterTheActivation: Bool) async {
    await controller.phoneBecameActive()
    answerLocation(.denied)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 0)
    if reportedAfterTheActivation {
      await controller.phoneBecameActive()
      await controller.waitForMotionAccessRequest()
      #expect(motion.requests == 0)
      answerLocation(.authorized)
      controller.requestPhoneAuthorization(isForeground: true)
    } else {
      sensor.authorization = .authorized
      await controller.phoneBecameActive()
    }
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
  }

  /// Restricted location, or Location Services off, leaves motion unasked too.
  @Test func motionWaitsWhileLocationIsRestrictedOrOff() async {
    sensor.authorization = .restricted
    await controller.phoneBecameActive()
    sensor.authorization = .authorized
    sensor.servicesEnabled = false
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 0)
  }

  /// A location prompt that closed without an answer, as when the app left the foreground, leaves
  /// location undecided, and motion waits for it.
  @Test func motionWaitsForAnUnansweredLocationPrompt() async {
    await controller.phoneBecameActive()
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(sensor.requests == 1)
    #expect(motion.requests == 0)
    #expect(controller.motionAccess == .notDetermined)
  }

  /// With location already allowed, as for someone updating the app, opening it asks for motion
  /// once. A prompt that closes without an answer isn't asked again by the activations it causes,
  /// but is the next time the app is opened from the background, since nothing in the app asks.
  @Test func anUnansweredPromptIsAskedAgainOnTheNextOpening() async {
    sensor.authorization = .authorized
    motion.answer = .notDetermined
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(sensor.requests == 0)
    #expect(motion.requests == 1)
    await controller.phoneBecameActive()
    controller.requestPhoneAuthorization(isForeground: true)
    await settle()
    #expect(motion.requests == 1)
    #expect(controller.motionAccess == .notDetermined)
    controller.phoneEnteredBackground()
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 2)
  }

  /// An answered prompt isn't asked again after the background.
  @Test func theBackgroundLeavesAnAnsweredPromptAlone() async {
    sensor.authorization = .authorized
    motion.answer = .denied
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    controller.phoneEnteredBackground()
    await controller.phoneBecameActive()
    await settle()
    #expect(motion.requests == 1)
    #expect(controller.motionAccess == .denied)
  }

  /// Leaving the app while the prompt shows asks again on return, since its query may not return
  /// once the app has left. A late answer to the first request doesn't end the second.
  @Test func leavingTheAppWhileThePromptShowsAsksAgainOnReturn() async {
    sensor.authorization = .authorized
    motion.holdsPrompt = true
    await controller.phoneBecameActive()
    await waitForTheMotionPrompt()
    controller.phoneEnteredBackground()
    await controller.phoneBecameActive()
    await settle()
    #expect(motion.requests == 2)
    motion.answer = .notDetermined
    motion.answerOldestPrompt()
    await settle()
    controller.requestPhoneAuthorization(isForeground: true)
    await settle()
    #expect(motion.requests == 2)
    motion.answer = .authorized
    motion.answerPrompt()
    await controller.waitForMotionAccessRequest()
    #expect(controller.motionAccess == .authorized)
  }

  /// An activation or location coming to be allowed while the prompt may still be showing
  /// doesn't ask twice.
  @Test func nothingAsksAgainWhileThePromptShows() async {
    sensor.authorization = .authorized
    motion.holdsPrompt = true
    await controller.phoneBecameActive()
    await waitForTheMotionPrompt()
    await controller.phoneBecameActive()
    controller.requestPhoneAuthorization(isForeground: true)
    await settle()
    #expect(motion.requests == 1)
    #expect(motion.promptsShowing == 1)
    motion.answerPrompt()
    await controller.waitForMotionAccessRequest()
    #expect(controller.motionAccess == .authorized)
    #expect(motion.requests == 1)
  }

  /// Nothing is asked for in the background or during the welcome tour. Once the tour ends in
  /// the foreground location is asked for, and motion once location is allowed.
  @Test func nothingIsAskedForUntilTheAppIsInFrontWithoutTheTour() async {
    await controller.phoneBecameActive(requestingPermission: false)
    controller.requestPhoneAuthorization(isForeground: false)
    await settle()
    #expect(sensor.requests == 0)
    controller.requestPhoneAuthorization(isForeground: true)
    await controller.waitForMotionAccessRequest()
    #expect(sensor.requests == 1)
    #expect(motion.requests == 0)
    answerLocation(.authorized)
    controller.requestPhoneAuthorization(isForeground: false)
    await settle()
    #expect(motion.requests == 0)
    controller.requestPhoneAuthorization(isForeground: true)
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
  }

  /// Opening the app during a drive, as in the car, doesn't ask, and the first opening after the
  /// drive ends does.
  @Test func motionIsNotAskedForDuringADrive() async {
    sensor.authorization = .authorized
    await controller.startLiveActivity(carWait: DriveSessionController.shortcutCarWait)
    #expect(controller.isDriving)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 0)
    await controller.endLiveActivity()
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
  }

  /// Opening the app while CarPlay or car audio shows, with no drive, doesn't ask either, and the
  /// first opening after the car goes does. Car audio is read from the route itself, since its
  /// notification can be missed while the app is suspended.
  @Test(arguments: [false, true])
  func motionIsNotAskedForWhileTheCarShows(byAudio: Bool) async {
    sensor.authorization = .authorized
    if byAudio {
      car.audio = true
    } else {
      controller.carPlayConnected()
    }
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 0)
    if byAudio {
      car.audio = false
    } else {
      controller.carPlayDisconnected()
    }
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
  }

  /// While a Start shortcut brings the app to the front, its activation doesn't ask, and once the
  /// shortcut is done the next activation does. A hold after asking doesn't let opening the app
  /// ask again.
  @Test func aShortcutsHoldKeepsTheActivationFromAsking() async {
    sensor.authorization = .authorized
    motion.answer = .notDetermined
    controller.holdMotionAccessRequest(true)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 0)
    controller.holdMotionAccessRequest(false)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
    controller.holdMotionAccessRequest(true)
    controller.holdMotionAccessRequest(false)
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 1)
  }

  /// Access changed in the Settings app is read again on return, and decided access, or a phone
  /// that doesn't report motion, is never asked for.
  @Test func decidedOrUnavailableAccessIsNeverAskedFor() async {
    sensor.authorization = .authorized
    motion.authorization = .denied
    await controller.phoneBecameActive()
    #expect(controller.motionAccess == .denied)
    motion.authorization = .authorized
    await controller.phoneBecameActive()
    #expect(controller.motionAccess == .authorized)
    motion.authorization = .notDetermined
    motion.isAvailable = false
    await controller.phoneBecameActive()
    controller.requestPhoneAuthorization(isForeground: true)
    await settle()
    #expect(controller.motionAccess == nil)
    #expect(motion.requests == 0)
  }
}

/// How a way to lose location shows in what the sensor answers.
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

/// Each question about location access can block the main thread, so a drive asks less often while
/// readings show that access holds, and at once when anything puts that in doubt.
@Suite @MainActor
struct LocationAccessDuringADriveTests {
  let clock = TestDriveClock()
  let sensor = TestTravelSensor()
  let controller: DriveSessionController

  init() {
    controller = DriveSessionController(
      sensor: sensor, activity: TestActivityPresenter(), clock: clock, carAudioRoute: { true },
      autoStop: { .oneMinute })
  }

  private func reading(accurateTo meters: Double = 5, late delay: TimeInterval = 0) {
    sensor.receive?(
      .reading(
        TravelReading(
          courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
          speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: meters,
          timestamp: clock.now - delay)))
  }

  /// A reading each second, the last one now.
  private func drive(for seconds: TimeInterval, late delay: TimeInterval = 0) {
    let end = clock.now + seconds
    reading(late: delay)
    while controller.isDriving, clock.now < end {
      clock.run(until: clock.now + 1)
      reading(late: delay)
    }
  }

  @Test(arguments: [0, 1.5])
  func steadyReadingsNeedAFewQuestionsAMinute(late delay: TimeInterval) async {
    await controller.startLiveActivity()
    drive(for: 60, late: delay)
    let before = sensor.servicesEnabledReads
    drive(for: 600, late: delay)
    #expect((60...130).contains(sensor.servicesEnabledReads - before))
    #expect(controller.isDriving)
  }

  @Test(arguments: LocationLoss.allCases)
  func aLossIOSDoesNotReportEndsTheDriveThoughReadingsKeepComing(_ loss: LocationLoss) async {
    await controller.startLiveActivity()
    drive(for: 60)
    loss.apply(to: sensor)
    drive(for: DriveSessionController.accessCheckInterval)
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == loss.status)
  }

  @Test(arguments: LocationLoss.allCases)
  func aLossThatStopsReadingsEndsTheDriveWithinMoments(_ loss: LocationLoss) async {
    await controller.startLiveActivity()
    drive(for: 60)
    loss.apply(to: sensor)
    clock.run(until: clock.now + DriveSessionController.recentReadingLimit + 1)
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == loss.status)
  }

  @Test(arguments: LocationLoss.allCases)
  func aReportedLossEndsTheDriveAtOnce(_ loss: LocationLoss) async {
    await controller.startLiveActivity()
    drive(for: 60)
    loss.apply(to: sensor)
    sensor.receive?(.authorizationChanged)
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == loss.status)
  }

  @Test(arguments: [50.1, 3_000, -1, .nan, .infinity])
  func aReadingAsPoorAsWithoutPreciseLocationAsksAtOnce(accuracy: Double) async {
    await controller.startLiveActivity()
    drive(for: 60)
    reading(accurateTo: accuracy)
    #expect(controller.isDriving)
    sensor.fullAccuracy = false
    reading(accurateTo: accuracy)
    #expect(!controller.isDriving)
    #expect(controller.setupStatus == .preciseLocationRequired)
  }

  /// iOS suspends the app without the drive's timers running, and the clock can be set back.
  @Test(arguments: [600.0, 3, -3, -30])
  func theFirstReadingAfterTheClockJumpsAsksAtOnce(by seconds: TimeInterval) async {
    await controller.startLiveActivity()
    drive(for: 60)
    clock.now += seconds
    sensor.fullAccuracy = false
    reading()
    #expect(!controller.isDriving)
  }

  @Test(arguments: [true, false])
  func theNextCheckAfterAnInterruptionAsksAtOnce(isReading: Bool) async {
    await controller.startLiveActivity()
    drive(for: 60)
    sensor.receive?(.interrupted)
    #expect(controller.isDriving)
    sensor.fullAccuracy = false
    if isReading { reading() } else { clock.run(until: clock.now + 1) }
    #expect(!controller.isDriving)
  }

  /// The phone app can find location off just before it comes back on.
  @Test func locationBackOnBeforeTheNextReadingKeepsTheDrive() async {
    await controller.startLiveActivity()
    drive(for: 60)
    sensor.servicesEnabled = false
    controller.requestPhoneAuthorization(isForeground: true)
    #expect(controller.setupStatus == .servicesDisabled)
    sensor.servicesEnabled = true
    reading()
    #expect(controller.isDriving)
    #expect(controller.setupStatus == .ready)
  }
}
