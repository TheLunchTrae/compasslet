import CompassCore
import Testing
import XCTest
@testable import Compass

/// A not-in-use report while Compasslet is active on CarPlay, which keeps location running. Once
/// the scene resigns, a report with no newer reading since starts the wait for one.
@Suite @MainActor
struct NotInUseReportWhileCarPlayIsActiveTests {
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

  /// Readings while the scene is active don't show that location keeps running once it resigns.
  @Test func readingWhileActiveStillWaitsOnceTheSceneResigns() async {
    await controller.carPlayActivated()
    sensor.receive?(.notInUse)
    clock.now += 1
    sensor.receive?(reading())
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
  func disconnectPastTheAbsenceLimit(_ controller: DriveSessionController) {
    controller.carPlayDisconnected()
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
  }

  func testOnlyExplicitSensorInterruptionInvalidatesTheRetainedActivityReading() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading())
    time += 60
    tick()
    XCTAssertEqual(activity.invalidations, 0)
    sensor.receive?(.interrupted)
    XCTAssertEqual(activity.invalidations, 1)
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

  func testForegroundRefreshReflectsSettingsWithoutStartingTravel() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .denied
    let controller = make(sensor, activity)
    await controller.phoneBecameActive()
    XCTAssertEqual(controller.setupStatus, .denied)
    sensor.authorization = .authorized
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
    XCTAssertEqual(controller.setupStatus, .servicesDisabled)
    XCTAssertFalse(controller.isDriving)
    XCTAssertNil(controller.presentation.sample)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(activity.ends, 2)
    XCTAssertEqual(sensor.requests, 0)
  }

  func testPhoneForegroundCancelledDuringPreparationDoesNotPrompt() async throws {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    activity.pauseEnd = true
    let controller = make(sensor, activity)
    let opening = Task { await controller.phoneBecameActive() }
    try await waitUntil { activity.endContinuation != nil }
    opening.cancel()
    activity.endContinuation?.resume()
    await opening.value
    XCTAssertEqual(sensor.requests, 0)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testActivationWithUndecidedLocationNeitherStartsNorPrompts() async {
    let sensor = Sensor(), activity = Activity()
    sensor.authorization = .notDetermined
    let controller = make(sensor, activity)
    await controller.carPlayActivated()
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.starts, 0)
    XCTAssertEqual(sensor.requests, 0)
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

  func testActivityDismissalAfterResignationKeepsDriving() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    activity.onDismiss?()
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertEqual(sensor.stops, 0)
    await controller.carPlayActivated()
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(activity.starts, 1)
    XCTAssertEqual(controller.compactStatus, .dismissed)
  }

  func testOldCallbackCannotPublishIntoNextDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    let old = sensor.receive
    disconnectPastTheAbsenceLimit(controller)
    await controller.carPlayActivated()
    old?(reading(180))
    XCTAssertNil(controller.presentation.sample)
    sensor.receive?(reading(45))
    XCTAssertEqual(controller.presentation.sample?.angle.degrees, 45)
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
      sensor.available = true
      sensor.fails = false
      await controller.carPlayActivated()
      XCTAssertTrue(controller.isDriving)
    }
  }

  func testResignationDuringSurvivorCleanupDoesNotStartLocation() async throws {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseEnd = true
    let activation = Task { await controller.carPlayActivated() }
    try await waitUntil { activity.endContinuation != nil }
    controller.carPlayResignedActive()
    activity.endContinuation?.resume()
    await activation.value
    XCTAssertFalse(controller.isDriving)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testDisconnectDuringActivityStartCannotAffectNewDrive() async throws {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let first = Task { await controller.carPlayActivated() }
    try await waitUntil { activity.startContinuation != nil }
    controller.carPlayDisconnected()
    time += DriveSessionController.carPlayAbsenceLimit + 1
    tick()
    XCTAssertFalse(controller.isDriving)
    activity.pauseStart = false
    let next = Task { await controller.carPlayActivated() }
    try await waitUntil { sensor.starts >= 2 }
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

  func testActivityDismissalKeepsDrivingWithoutCompactUpdates() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.carPlayActivated()
    sensor.receive?(reading())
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

  func testDismissalDuringActivityStartupCannotPublishLaterActiveState() async throws {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let activation = Task { await controller.carPlayActivated() }
    try await waitUntil { activity.startContinuation != nil }
    sensor.receive?(reading())
    activity.onDismiss?()
    let handedOver = activity.updates.count
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertEqual(sensor.stops, 0)
    activity.startContinuation?.resume()
    await activation.value
    time += 1
    sensor.receive?(reading(180))
    XCTAssertEqual(controller.compactStatus, .dismissed)
    XCTAssertTrue(controller.isDriving)
    XCTAssertNotNil(controller.presentation.sample)
    XCTAssertEqual(activity.updates.count, handedOver)
    XCTAssertEqual(activity.ends, 1)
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
  }

  func setCarAudio(_ connected: Bool, _ controller: DriveSessionController) {
    carAudio = connected
    controller.carAudioChanged(connected: connected)
  }

  func testStartReadsTheCarAudioRouteWithoutANotification() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    carAudio = true
    await controller.startLiveActivity()
    XCTAssertTrue(controller.isCarAudioConnected)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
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

  func testCarAudioLossDuringACarPlayScreenDriveKeepsTheDrive() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    setCarAudio(true, controller)
    await controller.carPlayActivated()
    setCarAudio(false, controller)
    time += 10 * 60
    tick()
    XCTAssertTrue(controller.isDriving)
    disconnectPastTheAbsenceLimit(controller)
    XCTAssertFalse(controller.isDriving)
  }

  func testBackgroundStartWithoutAReadingNeedsTheForeground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    // An earlier drive's reading doesn't count for this one.
    await controller.startLiveActivity()
    sensor.receive?(reading())
    await controller.endDrive()
    await controller.startLiveActivity()
    let needed = await controller.needsForegroundStart(waitingUpTo: .milliseconds(300))
    XCTAssertTrue(needed)
  }

  func testLateNotInUseWithoutLaterReadingsEndsTheDrive() async throws {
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
    try await waitUntil { activity.endContinuation != nil }
    // The background time lasts until the Live Activity has ended.
    XCTAssertEqual(backgroundReleases, 0)
    activity.endContinuation?.resume()
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.ends, 2)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertEqual(backgroundReleases, 1)
  }

  func testDriveEndedDuringTheWaitNeverNeedsTheForeground() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    await controller.startLiveActivity()
    Task { await controller.endLiveActivity() }
    let needed = await controller.needsForegroundStart(waitingUpTo: .seconds(5))
    XCTAssertFalse(needed)
    XCTAssertFalse(controller.isDriving)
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
          clock.run(until: left + 10 * 60)
          XCTAssertTrue(controller.isDriving)
          setCarAudio(false, controller)
        }
        let since = time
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

  func testAutoStopNeverKeepsTheDriveUntilItsLimit() async {
    autoStop = .never
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    controller.carPlayResignedActive()
    controller.carPlayDisconnected()
    clock.run(until: start + 2 * 60 * 60)
    XCTAssertTrue(controller.isDriving)
    XCTAssertEqual(controller.compactStatus, .active)
    time = start + DriveSessionController.driveLimit - 1
    tick()
    XCTAssertTrue(controller.isDriving)
    time = start + DriveSessionController.driveLimit
    tick()
    XCTAssertFalse(controller.isDriving)
    await controller.waitForPendingOperations()
    XCTAssertEqual(activity.ends, 2)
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
  }

  func testHeartbeatRenewsOnlyARunningActivity() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let beat = DriveSessionController.heartbeatInterval
    await controller.carPlayActivated()
    XCTAssertEqual(controller.compactStatus, .active)
    time += beat
    tick()
    XCTAssertEqual(activity.renewals, 1)
    activity.onDismiss?()
    XCTAssertEqual(controller.compactStatus, .dismissed)
    time += beat
    tick()
    XCTAssertEqual(activity.renewals, 1)
  }

  func testHeartbeatRenewsAStartingActivity() async throws {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let activation = Task { await controller.carPlayActivated() }
    try await waitUntil { activity.startContinuation != nil }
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

  func testRepeatedStartsDuringActivityStartupStartOnce() async throws {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let first = Task { await controller.startLiveActivity() }
    try await waitUntil { activity.startContinuation != nil }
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
    clock.run(until: start + 4)
    sensor.receive?(reading(20))
    clock.run(until: start + 8)
    XCTAssertNotNil(controller.presentation.sample)
    clock.run(until: start + 9.5)
    XCTAssertNil(controller.presentation.sample)
    sensor.receive?(reading(30))
    XCTAssertNotNil(controller.presentation.sample)
    await controller.endDrive()
  }

  func testViewsSeeTheLiveActivityStatusButNotAnUnchangedSetup() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    XCTAssertFalse(controller.isLiveActivityRunning)
    await controller.carPlayActivated()
    XCTAssertFalse(notifies({ _ = controller.setupStatus }, when: { sensor.receive?(reading(10)) }))
    XCTAssertTrue(notifies({ _ = controller.presentation }, when: { sensor.receive?(reading(20)) }))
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
    XCTAssertTrue(clock.pending.isEmpty)
    clock.run(until: start + 20)
    XCTAssertEqual(activity.renewals, 10)
  }

  func testALateHeartbeatSetsTheNextOneAnIntervalAfterItRan() async {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    let start = time
    await controller.carPlayActivated()
    XCTAssertEqual(clock.pending, [start + 1])
    time = start + 1.4
    tick()
    XCTAssertEqual(activity.renewals, 1)
    XCTAssertEqual(clock.pending, [time.addingTimeInterval(1)])
    time = start + 5.5
    tick()
    XCTAssertEqual(activity.renewals, 2)
    XCTAssertEqual(clock.pending, [time.addingTimeInterval(1)])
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

  func testLocationStartFailureLeavesNoLiveActivityState() async {
    let sensor = Sensor(), activity = Activity()
    activity.fails = true
    let controller = make(sensor, activity)
    await controller.startLiveActivity()
    XCTAssertEqual(controller.compactStatus, .unavailable)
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
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .ready)
    XCTAssertFalse(controller.isDriving)
    sensor.authorization = .denied
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(controller.setupStatus, .denied)
    XCTAssertEqual(sensor.starts, 0)
  }

  func testInterruptionHandsOverAClearOnlyWhileTheActivityRuns() async throws {
    let sensor = Sensor(), activity = Activity(), controller = make(sensor, activity)
    activity.pauseStart = true
    let starting = Task { await controller.carPlayActivated() }
    try await waitUntil { activity.startContinuation != nil }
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

  private func runStartShortcut() async -> Run {
    var continued = false
    let outcome = await LiveActivityShortcut.start(
      controller, canContinueInForeground: true, waitingUpTo: .seconds(5)
    ) { continued = true }
    return (outcome, continued)
  }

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

  @Test func freshStartWithAReportThenANewerReadingContinuesInTheForeground() async throws {
    activity.pauseStart = true
    let shortcut = Task { await runStartShortcut() }
    try await waitUntil { activity.startContinuation != nil }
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

  // MARK: Driving while the car doesn't show

  private let shortcutWait = DriveSessionController.shortcutCarWait
  private let minute = DriveSessionController.carPlayAbsenceLimit

  private func reading(
    speed: Double = 10, speedAccuracy: Double = 1, horizontalAccuracy: Double = 5,
    age: TimeInterval = 0
  ) -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: speed,
        speedAccuracyMetersPerSecond: speedAccuracy, horizontalAccuracyMeters: horizontalAccuracy,
        timestamp: clock.now - age))
  }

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

  @Test func drivingKeepsADriveThatNeverSeesTheCarThroughStops() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    var drove = start
    while clock.now < start + 60 * 60 {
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

  /// A usable reading below driving speed, and one at driving speed that the travel direction
  /// wouldn't use, don't show driving, however many come, so the wait runs on.
  @Test(arguments: [(4.5, 0.5, 5.0), (10.0, 1.0, 51.0)])
  func readingsThatDoNotShowDrivingLeaveTheWaitRunning(
    speed: Double, speedAccuracy: Double, horizontalAccuracy: Double
  ) async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + 10 * 60)
    // Taken a second apart, as readings that showed driving would be.
    for earlier in [2.0, 1, 0] {
      sensor.receive?(
        reading(
          speed: speed, speedAccuracy: speedAccuracy, horizontalAccuracy: horizontalAccuracy,
          age: earlier))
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

  /// The late reading comes before any timer has run to expire the last one.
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

  /// As after the process was held up.
  @Test func drivingAfterTheWaitHasPassedEndsTheDriveThoughItsTimerHasNotRun() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.now += shortcutWait + 60 * 60
    drive()
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
    #expect(sensor.stops == 1)
  }

  /// The limit itself is still within the wait, so readings at driving speed that come as the wait
  /// ends keep the drive.
  @Test func drivingAsTheWaitEndsKeepsTheDrive() async {
    let start = clock.now
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: start + shortcutWait)
    drive()
    await expectEnd(justAfter: start + 2 * shortcutWait)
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

  /// The wait for a reading after a not-in-use report counts from the clock's new time too.
  @Test func aClockSetBackAfterANotInUseReportCountsItsWaitFromThen() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 60)
    sensor.receive?(.notInUse)
    clock.now -= 5
    let setBack = clock.now
    sensor.receive?(reading(speed: 0, speedAccuracy: 0.5))
    clock.fireDue()
    await expectEnd(justAfter: setBack + DriveSessionController.notInUseLimit)
  }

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

  private func readings(speed: Double = 10) {
    for age in [2.0, 1, 0] { sensor.receive?(reading(speed: speed, age: age)) }
  }

  private func setCarAudio(_ connected: Bool) {
    choices.carAudio = connected
    controller.carAudioChanged(connected: connected)
  }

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
  }

  @Test(arguments: [MotionAuthorization.notDetermined, .restricted])
  func aDriveNeverAsksForMotionAccess(authorization: MotionAuthorization) async {
    motion.authorization = authorization
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.run(until: clock.now + 5)
    #expect(motion.starts == 0)
    #expect(motion.requests == 0)
  }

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

  /// As when iOS closes the scene while CarPlay stays connected.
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

  /// Readings that flip between stopped and moving mustn't keep a drive.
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

  @Test func walkingAwayWithAutoStopAtNeverKeepsTheDrive() async {
    choices.autoStop = .never
    _ = await startThenLoseCarAudio()
    motion.send(driving)
    motion.send(walking)
    clock.run(until: clock.now + 2 * 60 * 60)
    #expect(controller.isDriving)
    await controller.endLiveActivity()
  }

  @Test func aShorterAutoStopChosenLongAfterWalkingAwayEndsTheDrive() async {
    choices.autoStop = .never
    let left = await startThenLoseCarAudio()
    motion.send(stoppedAtALight)
    clock.run(until: left + stopAllowance + 60)
    motion.send(walking)
    clock.run(until: clock.now + 30)
    #expect(controller.isDriving)
    choices.autoStop = .oneMinute
    clock.run(until: clock.now + 1)
    #expect(!controller.isDriving)
    await controller.waitForPendingOperations()
  }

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

  /// Where the process survives losing access.
  @Test func motionWithdrawnDuringADriveFallsBackOnTheTimers() async {
    let left = await startThenLoseCarAudio()
    motion.send(stoppedAtALight)
    let showed = clock.now
    clock.run(until: showed + 30)
    motion.authorization = .denied
    clock.run(until: showed + 32)
    #expect(!motion.isRunning)
    await expectEnd(justAfter: left + minute)
  }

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

  @Test func motionIsReadOnlyWhileTheLiveActivityRuns() async {
    await controller.carPlayActivated()
    #expect(motion.isRunning)
    activity.onDismiss?()
    #expect(!motion.isRunning)
    await controller.startLiveActivity()
    #expect(motion.isRunning)
    #expect(motion.starts == 2)
    await controller.endDrive()
    #expect(!motion.isRunning)
  }

  @Test func aVehicleShowingAfterTheWaitHasPassedEndsTheDrive() async {
    await controller.startLiveActivity(carWait: shortcutWait)
    clock.now += shortcutWait + 60 * 60
    motion.send(driving)
    #expect(!controller.isDriving)
    #expect(!motion.isRunning)
  }

  @Test(arguments: [false, true])
  func theStartShortcutGivesBothTimesForAOneMinuteWaitWithMotion(readsMotion: Bool) async throws {
    if !readsMotion { motion.authorization = .denied }
    let controller = controller
    let shortcut = Task {
      await LiveActivityShortcut.start(
        controller, carWait: 60, canContinueInForeground: true, waitingUpTo: .seconds(5)
      ) { Issue.record("The shortcut asked to continue in the foreground") }
    }
    try await waitUntil { controller.isDriving }
    sensor.receive?(reading())
    let stated = await shortcut.value
    #expect(
      stated == (readsMotion ? .startedWithoutCarPlayReadingMotion : .startedWithoutCarPlay(60)))
    await controller.endLiveActivity()
  }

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

/// Each check of what was asked follows `waitForMotionAccessRequest()` or `settle()`, since asking
/// runs in a task.
@Suite @MainActor
struct MotionAccessRequestTests {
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

  private func waitForTheMotionPrompt() async {
    for _ in 0..<1000 where motion.promptsShowing == 0 { await Task.yield() }
    #expect(motion.promptsShowing == 1)
  }

  private func answerLocation(_ authorization: TravelAuthorization) {
    sensor.authorization = authorization
    sensor.receive?(.authorizationChanged)
  }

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

  @Test func motionWaitsWhileLocationIsRestrictedOrOff() async {
    sensor.authorization = .restricted
    await controller.phoneBecameActive()
    sensor.authorization = .authorized
    sensor.servicesEnabled = false
    await controller.phoneBecameActive()
    await controller.waitForMotionAccessRequest()
    #expect(motion.requests == 0)
  }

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
