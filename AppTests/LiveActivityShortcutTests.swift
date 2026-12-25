import CompassCore
import Foundation
import Testing
@testable import Compass

@MainActor
private final class FakeDrive: ShortcutDrive {
  enum Call: Equatable { case start, end, wait(Duration), continueInForeground }

  var isDriving = false
  var compactStatus: DriveSessionController.CompactStatus = .inactive
  var setupStatus: DriveSessionController.SetupStatus = .ready
  /// Whether the drive waits for the car, as one started away from it does.
  var isAwaitingTheCar = true
  /// How long the drive waits for the car while it awaits it.
  var carWaitDelay: TimeInterval? = DriveSessionController.shortcutCarWait
  /// Whether the drive reads motion activity.
  var readsMotion = false
  /// The wait each start asked for.
  private(set) var startWaits: [TimeInterval] = []
  var hasLiveActivity = false
  /// What a start leaves the Live Activity as; nil leaves no drive running.
  var startResult: DriveSessionController.CompactStatus? = .active
  /// Whether a start finds the drive ended under it, as when a limit ends it meanwhile.
  var startEndsDrive = false
  var needsForeground = false
  private(set) var calls: [Call] = []
  /// Whether Motion & Fitness requests are held, and whether they were at each foreground
  /// continuation and start.
  private(set) var holdsMotionAccessRequest = false
  private(set) var heldAtForeground: [Bool] = []
  private(set) var heldAtStart: [Bool] = []

  func startLiveActivity(carWait: TimeInterval) async {
    calls.append(.start)
    startWaits.append(carWait)
    heldAtStart.append(holdsMotionAccessRequest)
    if startEndsDrive {
      isDriving = false
      compactStatus = .inactive
      return
    }
    guard let startResult else { return }
    isDriving = true
    compactStatus = startResult
  }

  func endLiveActivity() async {
    calls.append(.end)
    isDriving = false
    compactStatus = .inactive
    hasLiveActivity = false
  }

  func needsForegroundStart(waitingUpTo timeout: Duration) async -> Bool {
    calls.append(.wait(timeout))
    return needsForeground
  }

  func holdMotionAccessRequest(_ held: Bool) { holdsMotionAccessRequest = held }

  func continueInForeground() {
    calls.append(.continueInForeground)
    heldAtForeground.append(holdsMotionAccessRequest)
  }
}

private struct Declined: Error {}

@MainActor
struct LiveActivityShortcutTests {
  private let shortcutWait = DriveSessionController.shortcutCarWait
  private func start(
    _ drive: FakeDrive, carWait: TimeInterval? = nil, canContinueInForeground: Bool = true,
    foregroundFails: Bool = false
  ) async -> LiveActivityShortcut.StartOutcome {
    guard let carWait else {
      return await LiveActivityShortcut.start(
        drive, canContinueInForeground: canContinueInForeground, waitingUpTo: .seconds(5)
      ) {
        drive.continueInForeground()
        if foregroundFails { throw Declined() }
      }
    }
    return await LiveActivityShortcut.start(
      drive, carWait: carWait, canContinueInForeground: canContinueInForeground,
      waitingUpTo: .seconds(5)
    ) {
      drive.continueInForeground()
      if foregroundFails { throw Declined() }
    }
  }

  @Test(arguments: [DriveSessionController.CompactStatus.active, .starting])
  func runningDriveIsLeftAsItIs(status: DriveSessionController.CompactStatus) async {
    let drive = FakeDrive()
    drive.isDriving = true
    drive.compactStatus = status
    drive.startResult = status
    #expect(await start(drive) == .alreadyRunning)
    // Asking again doesn't wait for location or end the drive.
    #expect(drive.calls == [.start])
  }

  @Test func driveThatEndsDuringTheStartIsNotReportedAsRunning() async {
    let drive = FakeDrive()
    drive.isDriving = true
    drive.compactStatus = .active
    drive.startEndsDrive = true
    #expect(await start(drive) == .couldNotStart)
    #expect(drive.calls == [.start, .wait(.seconds(5))])
  }

  /// A shortcut without the Wait Time option, as one saved before it existed, and Siri get the
  /// default wait.
  @Test func startAsksForTheStandardWaitEachTime() async {
    let drive = FakeDrive()
    drive.needsForeground = true
    _ = await start(drive)
    #expect(drive.startWaits == [shortcutWait, shortcutWait])
  }

  /// Bringing the app to the front doesn't ask for Motion & Fitness until the Live Activity has
  /// started again, or the user declined to continue.
  @Test(arguments: [false, true])
  func aForegroundStartHoldsTheMotionPromptUntilItIsDone(foregroundFails: Bool) async {
    let drive = FakeDrive()
    drive.needsForeground = true
    _ = await start(drive, foregroundFails: foregroundFails)
    #expect(drive.heldAtForeground == [true])
    #expect(drive.heldAtStart == (foregroundFails ? [false] : [false, true]))
    #expect(!drive.holdsMotionAccessRequest)
  }

  @Test func startAsksForTheChosenWait() async {
    let drive = FakeDrive()
    drive.needsForeground = true
    _ = await start(drive, carWait: 60)
    #expect(drive.startWaits == [60, 60])
  }

  /// The intent's Wait Time option defaults to 15 minutes, and each choice gives its own wait.
  @Test func waitTimeOptionDefaultsToFifteenMinutes() {
    #expect(StartLiveActivityIntent().carWait == .fifteenMinutes)
    #expect(ShortcutCarWait.allCases.map(\.delay) == [60, 300, 900])
    let titles = ShortcutCarWait.allCases.compactMap {
      ShortcutCarWait.caseDisplayRepresentations[$0]
    }
    #expect(titles.count == ShortcutCarWait.allCases.count)
  }

  /// Motion activity keeps a stop in a vehicle going for at least five minutes, so for a drive
  /// that reads it the shortcut doesn't state a one-minute wait. A longer wait covers the stop and
  /// is stated, since motion never ends a drive sooner than its wait.
  @Test func startStatesOnlyAWaitThatMotionCantLengthen() async {
    let oneMinute = FakeDrive()
    oneMinute.readsMotion = true
    oneMinute.carWaitDelay = 60
    #expect(await start(oneMinute) == .startedWithoutCarPlayReadingMotion)
    let fiveMinutes = FakeDrive()
    fiveMinutes.readsMotion = true
    fiveMinutes.carWaitDelay = 5 * 60
    #expect(await start(fiveMinutes) == .startedWithoutCarPlay(5 * 60))
    // The dialog for a drive that reads motion names a minute, the one wait shorter than the stop
    // allowance.
    #expect(
      ShortcutCarWait.allCases.filter { $0.delay < DriveSessionController.vehicleStopAllowance }
        == [.oneMinute])
  }

  @Test func startThatCantContinueInTheForegroundDoesNotWaitForLocation() async {
    let drive = FakeDrive()
    drive.needsForeground = true
    #expect(
      await start(drive, canContinueInForeground: false) == .startedWithoutCarPlay(shortcutWait))
    #expect(drive.calls == [.start])
  }

  @Test func cancelledStartDoesNotMoveToTheForeground() async {
    let drive = FakeDrive()
    drive.needsForeground = true
    let task = Task {
      await LiveActivityShortcut.start(
        drive, canContinueInForeground: true, waitingUpTo: .seconds(5)
      ) { drive.continueInForeground() }
    }
    task.cancel()
    #expect(await task.value == .startedWithoutCarPlay(shortcutWait))
    #expect(drive.calls == [.start, .wait(.seconds(5))])
  }

  @Test func declinedForegroundStartLeavesTheDriveEnded() async {
    let drive = FakeDrive()
    drive.needsForeground = true
    #expect(await start(drive, foregroundFails: true) == .openWhenParked)
    #expect(drive.calls == [.start, .wait(.seconds(5)), .end, .continueInForeground])
  }

  @Test func startThatCantRunExplainsWhy() async {
    let unavailable = FakeDrive()
    unavailable.setupStatus = .unavailable
    unavailable.startResult = nil
    #expect(await start(unavailable) == .unavailable)

    for status: DriveSessionController.SetupStatus in [
      .permissionRequired, .denied, .restricted, .servicesDisabled, .preciseLocationRequired,
    ] {
      let drive = FakeDrive()
      drive.setupStatus = status
      drive.startResult = nil
      #expect(await start(drive) == .needsPreciseLocation)
    }

    let noDrive = FakeDrive()
    noDrive.startResult = nil
    #expect(await start(noDrive) == .couldNotStart)

    let noActivity = FakeDrive()
    noActivity.startResult = .unavailable
    noActivity.isAwaitingTheCar = false
    #expect(await start(noActivity) == .couldNotStart)
  }

  @Test func endReportsWhetherAnythingWasRunningAndAlwaysEnds() async {
    let driving = FakeDrive()
    driving.isDriving = true
    #expect(await LiveActivityShortcut.end(driving) == .ended)
    #expect(driving.calls == [.end])

    // A Live Activity left from an earlier launch has no drive, but still counts.
    let leftOver = FakeDrive()
    leftOver.hasLiveActivity = true
    #expect(await LiveActivityShortcut.end(leftOver) == .ended)

    let idle = FakeDrive()
    #expect(await LiveActivityShortcut.end(idle) == .notRunning)
    #expect(idle.calls == [.end])
  }
}

/// The car audio route as a drive reads it, which a test changes without telling the drive, as
/// when the notification is missed while the app is suspended.
@MainActor
private final class CarAudioRoute { var connected = false }

/// The Start shortcut on the real drive, away from the car or as the car comes and goes, with
/// what it says checked against when the drive ends. Where it says the drive ends after 15 minutes
/// without driving, that wait runs from the shortcut, whatever Auto-Stop is set to, until the car
/// shows, and where the drive ends on Auto-Stop instead, it doesn't say so
/// ([#357](https://github.com/TheLunchTrae/compasslet/issues/357)).
@Suite(.timeLimit(.minutes(5))) @MainActor
struct StartShortcutAwayFromTheCarTests {
  private let shortcutWait = DriveSessionController.shortcutCarWait
  let clock: TestDriveClock
  let sensor: TestTravelSensor
  let activity: TestActivityPresenter
  private let carAudio: CarAudioRoute

  init() {
    clock = TestDriveClock()
    sensor = TestTravelSensor()
    activity = TestActivityPresenter()
    carAudio = CarAudioRoute()
  }

  private func makeDrive(autoStop: LiveActivityAutoStop) -> DriveSessionController {
    let carAudio = carAudio
    return DriveSessionController(
      sensor: sensor, activity: activity, clock: clock, carAudioRoute: { carAudio.connected },
      autoStop: { autoStop })
  }

  private func reading() -> TravelSensorEvent {
    .reading(
      TravelReading(
        courseDegrees: 90, courseAccuracyDegrees: 2, speedMetersPerSecond: 10,
        speedAccuracyMetersPerSecond: 1, horizontalAccuracyMeters: 5, timestamp: clock.now))
  }

  /// Runs the Start shortcut as a CarPlay automation does, in the background with location
  /// running, so it never needs the foreground.
  private func runStartShortcut(
    _ drive: DriveSessionController, carWait: ShortcutCarWait = .standard
  ) async -> LiveActivityShortcut.StartOutcome {
    await LiveActivityShortcut.start(
      drive, carWait: carWait.delay, canContinueInForeground: true, waitingUpTo: .seconds(5)
    ) { Issue.record("The shortcut asked to continue in the foreground") }
  }

  /// A CarPlay drive whose Live Activity was dismissed, kept 50 seconds after CarPlay disconnects.
  /// Without car audio, that is 50 seconds into the minute it then has; with car audio, the car
  /// still shows.
  private func keptDrive(
    _ drive: DriveSessionController, carAudioAtTheDisconnect: Bool = false
  ) async {
    carAudio.connected = carAudioAtTheDisconnect
    await drive.carPlayActivated()
    sensor.receive?(reading())
    activity.onDismiss?()
    drive.carPlayResignedActive()
    drive.carPlayDisconnected()
    let left = clock.now
    clock.run(until: left + 50)
    sensor.receive?(reading())
    #expect(drive.isDriving)
    #expect(drive.compactStatus == .dismissed)
  }

  /// Checks that the drive ends just after the shortcut's wait for the car from `start`, and not
  /// before: a parked start keeps running well past the minute a start from the app gets.
  private func expectEndAfterTheStartWindow(
    of drive: DriveSessionController, from start: Date
  ) async {
    clock.run(until: start + DriveSessionController.carPlayAbsenceLimit + 1)
    #expect(drive.isDriving)
    clock.run(until: start + shortcutWait)
    #expect(drive.isDriving)
    clock.run(until: start + shortcutWait + 0.1)
    #expect(!drive.isDriving)
    await drive.waitForPendingOperations()
    #expect(sensor.stops == 1)
  }

  /// Checks that the drive ends just after five minutes from `left` with Auto-Stop at 5 Minutes,
  /// and keeps running with Never.
  private func expectAutoStop(
    _ autoStop: LiveActivityAutoStop, of drive: DriveSessionController, from left: Date
  ) async {
    clock.run(until: left + 5 * 60)
    #expect(drive.isDriving)
    clock.run(until: left + 5 * 60 + 0.1)
    #expect(drive.isDriving == (autoStop == .never))
    await drive.endDrive()
  }

  @Test(arguments: [LiveActivityAutoStop.oneMinute, .never])
  func keptDriveEndsTheShortcutWaitAfterIt(autoStop: LiveActivityAutoStop) async {
    let drive = makeDrive(autoStop: autoStop)
    await keptDrive(drive)
    #expect(await runStartShortcut(drive) == .startedWithoutCarPlay(shortcutWait))
    #expect(drive.compactStatus == .active)
    #expect(sensor.starts == 1)
    // Not the Auto-Stop time from when the car left: 10 seconds from now for a minute, and
    // never for Never.
    await expectEndAfterTheStartWindow(of: drive, from: clock.now)
  }

  /// Running the shortcut while the Live Activity runs starts its wait again, unless the Live
  /// Activity would run for longer without it.
  @Test func shortcutRunAgainKeepsTheLaterEnd() async {
    let drive = makeDrive(autoStop: .oneMinute)
    await drive.startLiveActivity(carWait: ShortcutCarWait.fiveMinutes.delay)
    clock.run(until: clock.now + 4 * 60)
    #expect(await runStartShortcut(drive) == .alreadyRunning)
    let ranAgain = clock.now
    clock.run(until: ranAgain + 30)
    #expect(await runStartShortcut(drive, carWait: .oneMinute) == .alreadyRunning)
    await expectEndAfterTheStartWindow(of: drive, from: ranAgain)
  }

  @Test(arguments: [LiveActivityAutoStop.oneMinute, .never])
  func shortcutRunAfterTheCarLeavesKeepsTheLaterEnd(autoStop: LiveActivityAutoStop) async {
    let drive = makeDrive(autoStop: autoStop)
    await drive.carPlayActivated()
    drive.carPlayDisconnected()
    clock.run(until: clock.now + 50)
    #expect(await runStartShortcut(drive) == .alreadyRunning)
    if autoStop == .never {
      clock.run(until: clock.now + 2 * shortcutWait)
      #expect(drive.isDriving)
      await drive.endDrive()
    } else {
      await expectEndAfterTheStartWindow(of: drive, from: clock.now)
    }
  }

  /// A shorter Wait Time on the shortcut ends a parked start sooner, and each start uses the wait
  /// its own shortcut sets, whatever Auto-Stop is.
  @Test func shortcutStartEndsAfterTheChosenWait() async throws {
    let drive = makeDrive(autoStop: .fifteenMinutes)
    for choice in [ShortcutCarWait.oneMinute, .fiveMinutes, .oneMinute] {
      let wait = choice.delay
      let shortcut = Task { await runStartShortcut(drive, carWait: choice) }
      try await waitUntil { drive.isDriving }
      let started = clock.now
      sensor.receive?(reading())
      #expect(await shortcut.value == .startedWithoutCarPlay(wait))
      clock.run(until: started + wait)
      #expect(drive.isDriving)
      clock.run(until: started + wait + 0.1)
      #expect(!drive.isDriving)
      await drive.waitForPendingOperations()
    }
  }

  /// Car audio that went to CarPlay before the drive's next beat read it, as when a CarPlay
  /// automation runs the shortcut before Compasslet opens on CarPlay.
  @Test(arguments: [LiveActivityAutoStop.oneMinute, .never])
  func carAudioAtTheShortcutCountsAsTheCar(autoStop: LiveActivityAutoStop) async {
    let drive = makeDrive(autoStop: autoStop)
    await keptDrive(drive)
    carAudio.connected = true
    #expect(await runStartShortcut(drive) == .started)
    clock.run(until: clock.now + 10 * 60)
    #expect(drive.isDriving)
    #expect(drive.compactStatus == .active)
    await drive.endDrive()
  }

  /// Car audio that kept the car showing after CarPlay disconnected, gone by the shortcut before
  /// the drive read it, so the drive goes from present to left to awaiting the car.
  @Test(arguments: [LiveActivityAutoStop.oneMinute, .never])
  func carAudioGoneAtTheShortcutStartsTheWindow(autoStop: LiveActivityAutoStop) async {
    let drive = makeDrive(autoStop: autoStop)
    await keptDrive(drive, carAudioAtTheDisconnect: true)
    carAudio.connected = false
    #expect(await runStartShortcut(drive) == .startedWithoutCarPlay(shortcutWait))
    await expectEndAfterTheStartWindow(of: drive, from: clock.now)
  }

  /// CarPlay disconnecting while the Live Activity starts again leaves the drive on Auto-Stop, so
  /// the shortcut doesn't announce the wait.
  @Test(arguments: [LiveActivityAutoStop.fiveMinutes, .never])
  func carPlayDisconnectingDuringTheRestartKeepsAutoStop(
    autoStop: LiveActivityAutoStop
  ) async throws {
    let drive = makeDrive(autoStop: autoStop)
    await drive.carPlayActivated()
    sensor.receive?(reading())
    activity.onDismiss?()
    drive.carPlayResignedActive()
    #expect(drive.compactStatus == .dismissed)
    activity.pauseStart = true
    let shortcut = Task { await runStartShortcut(drive) }
    try await waitUntil { activity.startContinuation != nil }
    drive.carPlayDisconnected()
    activity.pauseStart = false
    activity.startContinuation?.resume()
    #expect(await shortcut.value == .started)
    #expect(drive.compactStatus == .active)
    await expectAutoStop(autoStop, of: drive, from: clock.now)
  }

  /// Car audio dropping while the shortcut waits for location leaves a new drive on Auto-Stop, so
  /// the shortcut doesn't announce the wait.
  @Test(arguments: [LiveActivityAutoStop.fiveMinutes, .never])
  func carAudioDroppingDuringTheWaitKeepsAutoStop(autoStop: LiveActivityAutoStop) async throws {
    let drive = makeDrive(autoStop: autoStop)
    carAudio.connected = true
    let shortcut = Task { await runStartShortcut(drive) }
    try await waitUntil { drive.compactStatus == .active }
    sensor.receive?(reading())
    carAudio.connected = false
    drive.carAudioChanged(connected: false)
    #expect(await shortcut.value == .started)
    await expectAutoStop(autoStop, of: drive, from: clock.now)
  }
}
