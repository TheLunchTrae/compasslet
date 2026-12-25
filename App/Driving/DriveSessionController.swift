import CompassCore
import Foundation
import Observation

/// The drive's time and timers, so tests can set the time and run what has come due.
@MainActor
protocol DriveClock: AnyObject {
  var now: Date { get }
  /// Calls `fire` once `date` has come, unless the timer is cancelled first.
  func timer(at date: Date, _ fire: @escaping @MainActor () -> Void) -> DriveTimer
}

/// A call that a `DriveClock` makes later.
@MainActor
final class DriveTimer {
  private var stop: (@MainActor () -> Void)?

  init(cancel: @escaping @MainActor () -> Void) { stop = cancel }

  func cancel() {
    stop?()
    stop = nil
  }
}

/// The wall clock, with timers that sleep in a task until their time.
@MainActor
final class SystemDriveClock: DriveClock {
  var now: Date { Date() }

  func timer(at date: Date, _ fire: @escaping @MainActor () -> Void) -> DriveTimer {
    // Measured now, so the time the task takes to start doesn't lengthen the wait.
    let delay = date.timeIntervalSinceNow
    let task = Task { @MainActor in
      guard delay.isFinite else { return }
      if delay > 0 {
        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      }
      guard !Task.isCancelled else { return }
      fire()
    }
    return DriveTimer { task.cancel() }
  }
}

@MainActor @Observable
final class DriveSessionController {
  /// The Live Activity as the phone and Shortcuts show it: `inactive` or `unavailable` with no
  /// drive, and otherwise how the drive's activity stands.
  enum CompactStatus { case inactive, starting, active, unavailable, dismissed }
  /// How a drive's Live Activity stands. Without CarPlay, only `starting` and `active` last.
  enum LiveActivityStatus {
    case starting, active, dismissed, unavailable

    /// Whether the activity is showing or about to, so it gets the drive's presentations.
    var isRunning: Bool { self == .starting || self == .active }
  }
  /// Whether a drive's car shows, and how its absence ends the drive. An absence counts from
  /// `since`: when it began, or the latest reading that showed driving since then while the
  /// drive's Live Activity runs (`countCarAbsenceFromNow`).
  private enum CarPresence {
    case present
    /// The drive, or the latest start of its Live Activity, came away from the car, which hasn't
    /// shown since. The drive ends once `limit` passes without it: `carPlayAbsenceLimit`, or
    /// the shortcut's Wait Time for a start from the Start shortcut.
    case awaited(since: Date, limit: TimeInterval)
    /// The car left during the drive. The drive ends once the auto-stop delay passes, unless
    /// auto-stop is never, or after `carPlayAbsenceLimit` while its Live Activity isn't running.
    /// `sceneDisconnected` is whether Compasslet's CarPlay scene disconnecting showed it, which is
    /// certain. Car audio stopping alone is a guess: the car may only have gone quiet.
    case left(since: Date, sceneDisconnected: Bool)
  }
  /// What location has reported during a drive's current start about the app not being in use.
  /// A start is the drive's beginning, or a later start of its Live Activity, which leaves
  /// location running as it was and so carries over only a report it hasn't recovered from.
  /// Unlike `DriveSession.notInUseSince`, it records reports while Compasslet is active on
  /// CarPlay too, and ends no drive.
  private enum NotInUseReport {
    /// No report during this start.
    case unreported
    /// Location reported at this time that the app isn't in use, with no newer reading since.
    case reported(at: Date)
    /// A reading newer than the report came, so location runs again.
    case recovered

    /// Whether location may not have started for this start, so a background start continues in
    /// the foreground. A report followed at once by a reading still counts, because the start
    /// can't yet show that location carries on.
    var needsForeground: Bool {
      if case .unreported = self { return false }
      return true
    }
  }
  /// Whether Compasslet has asked for Motion & Fitness access in this process. iOS shows its
  /// prompt only while access is undecided, and only to an app in front.
  private enum MotionAccessRequest {
    case notAsked
    /// A Start shortcut is bringing the app to the front to start the Live Activity, so the
    /// activation that causes doesn't ask. Back to `notAsked` once the shortcut is done.
    case held
    /// The prompt may be showing. The task ends once iOS has an answer; `number` tells this
    /// request from a later one, as after the app left while the prompt showed.
    case asking(Task<Void, Never>, number: Int)
    /// Asked, whatever the answer. The activations the prompt itself causes don't ask again; a
    /// return from the background while access is still undecided does (`phoneEnteredBackground`).
    case asked
  }
  /// Whether a drive reads the phone's motion activity, and what that last showed.
  private enum MotionReading: Equatable {
    case unread
    case read(VehicleMotion)
  }
  /// No drive, or one drive. `liveActivityFailed` records that the last start ended because its
  /// Live Activity couldn't start, and without CarPlay nothing else would show the drive.
  private enum State {
    case idle(liveActivityFailed: Bool)
    case driving(DriveSession)
  }

  /// One drive, from the start of travel location to its end. Callbacks hold the drive they were
  /// made for, so one from an earlier drive fails `session === current`.
  @MainActor
  private final class DriveSession {
    let startedAt: Date
    var liveActivity = LiveActivityStatus.starting
    var filter = TravelCourseFilter()
    var lastReading: TravelReading?
    /// When the latest reading arrived, which can be well after its own time. Nil once location
    /// has reported anything else since, until the next reading.
    var readingArrivedAt: Date?
    /// When the drive last asked iOS about location access.
    var accessCheckedAt: Date?
    /// How many usable readings at driving speed have come in a row, up to the latest reading,
    /// each taken after the one before and within `readingLifetime` of it.
    var drivingReadingsInARow = 0
    // Views don't observe these two, which only the intents read; a view needs a tracked one.
    /// Whether this drive has had a location reading, which shows location started.
    var hasReceivedReading = false
    /// What location reported during this start about the app not being in use.
    var notInUseReport = NotInUseReport.unreported
    /// Whether the car shows, and since when it hasn't while neither CarPlay nor car audio is
    /// connected.
    var car = CarPresence.present
    /// When Compasslet's CarPlay scene disconnected while car audio still showed the car, until
    /// the scene connects again.
    var sceneDisconnectedAt: Date?
    /// Whether the drive reads motion activity, and what it last showed.
    var motionReading = MotionReading.unread
    var readsMotion: Bool { motionReading != .unread }
    /// What motion last showed: `unknown` while it isn't read.
    var motion: VehicleMotion {
      if case .read(let motion) = motionReading { return motion }
      return .unknown
    }
    /// When location last reported that the app isn't in use, until a newer reading comes while
    /// Compasslet isn't active on CarPlay. It records reports while the scene is active too,
    /// unlike `notInUseSince`, and readings then don't clear it, because location running while
    /// Compasslet is in use on CarPlay doesn't show that it keeps running once the scene resigns.
    /// So it isn't whether location has recovered since the report, which any newer reading shows.
    var notInUseReportedAt: Date?
    /// When the drive began waiting for a reading after a not-in-use report: at the report, or
    /// when Compasslet's CarPlay scene resigned after one. Nil while the scene is active, which
    /// keeps location running.
    var notInUseSince: Date?
    /// Releases the background time held while waiting for a reading after that report.
    var releaseBackgroundTime: (@MainActor () -> Void)?
    var heartbeat: DriveTimer?
    /// The timer for the next limit, and when it fires.
    var deadline: DriveTimer?
    var deadlineDate: Date?

    init(startedAt: Date) { self.startedAt = startedAt }

    func cancelTimers() {
      heartbeat?.cancel()
      heartbeat = nil
      deadline?.cancel()
      deadline = nil
      deadlineDate = nil
    }
  }

  private(set) var presentation = TravelPresentation(sample: nil, status: .unavailable)
  private var state = State.idle(liveActivityFailed: false)
  private(set) var setupStatus: SetupStatus = .ready
  /// Whether Compasslet's CarPlay scene is connected, whether or not it's in front.
  private(set) var isCarPlayConnected = false
  /// Whether the iPhone's audio goes to CarPlay, which shows that the car is connected even
  /// when Compasslet isn't open on CarPlay, as when a CarPlay automation starts the drive.
  private(set) var isCarAudioConnected = false

  var isDriving: Bool { current != nil }

  /// Whether the drive, or the latest start of its Live Activity, came away from the car, which
  /// hasn't shown since, so the drive ends once the start window passes without driving unless
  /// CarPlay or car audio connects. Shortcuts read it, not views.
  var isAwaitingTheCar: Bool {
    guard let session = current, case .awaited = session.car else { return false }
    return true
  }

  /// How long the drive waits for the car while it awaits it, or nil otherwise.
  var carWaitDelay: TimeInterval? {
    guard let session = current, case .awaited(_, let limit) = session.car else { return nil }
    return limit
  }

  var compactStatus: CompactStatus {
    switch state {
    case .idle(liveActivityFailed: true): return .unavailable
    case .idle: return .inactive
    case .driving(let session):
      switch session.liveActivity {
      case .starting: return .starting
      case .active: return .active
      case .dismissed: return .dismissed
      case .unavailable: return .unavailable
      }
    }
  }

  /// Whether the drive reads motion activity, which changes when the car's absence ends it.
  /// Shortcuts read it, not views.
  var readsMotion: Bool { current?.readsMotion ?? false }

  /// Whether a drive runs with its Live Activity starting or showing. A drive whose Live
  /// Activity was dismissed or couldn't start offers to start it again.
  var isLiveActivityRunning: Bool { current?.liveActivity.isRunning ?? false }

  /// Whether this drive has had a location reading, which shows location started.
  var hasReceivedReading: Bool { current?.hasReceivedReading ?? false }
  /// Whether location reported that it can't run until the app is in use, during the drive's
  /// current start or in an earlier start without a newer reading since.
  var locationNeedsForeground: Bool { current?.notInUseReport.needsForeground ?? false }

  /// How long a drive started away from the car waits for CarPlay or car audio before it ends.
  /// It is also the standard auto-stop delay once the car leaves (`LiveActivityAutoStop`).
  static let carPlayAbsenceLimit: TimeInterval = 60
  /// How long a drive started from the Start shortcut waits for CarPlay or car audio unless the
  /// shortcut's Wait Time option says otherwise (`ShortcutCarWait`). A CarPlay automation usually
  /// runs it while CarPlay is connected, but without Compasslet's CarPlay scene the app sees the
  /// car only through the audio route, which iOS often doesn't report to a background app while
  /// nothing plays. So the drive allows for a parked start before it treats the car as gone, and
  /// driving starts the wait again (`countCarAbsenceFromNow`). No choice is unlimited, so a start
  /// away from the car doesn't keep using location for long without CarPlay or driving
  /// ([#334](https://github.com/TheLunchTrae/compasslet/issues/334)).
  static let shortcutCarWait = ShortcutCarWait.standard.delay
  /// How long a drive waits for a reading after location reports that the app isn't in use
  /// before it ends, since the report can arrive while readings still flow and readings can be
  /// sparse where GPS is weak, such as in a garage. It stays within the background time iOS gives.
  static let notInUseLimit: TimeInterval = 15
  /// How many usable readings at driving speed in a row show driving, so one stray speed from a
  /// parked phone doesn't keep a drive.
  static let drivingReadingsToShowDriving = 3
  /// How long a stop in a vehicle can last, at least, before an absence of the car that is a
  /// guess ends the drive, while motion activity shows the vehicle: long enough for a traffic
  /// light or a level crossing, whatever Auto-Stop or the Wait Time is set to.
  static let vehicleStopAllowance: TimeInterval = 5 * 60
  /// How soon after Compasslet's CarPlay scene disconnects car audio stopping still counts as the
  /// same disconnect, since iOS reports the two in either order.
  static let sceneAndAudioGap: TimeInterval = 5
  /// How long a stop in a vehicle keeps going, at most, once motion activity shows its owner on
  /// foot, so a vehicle showing again can correct a wrong reading of walking. It only lengthens a
  /// drive: the absence's own limit still applies when it ends later.
  static let onFootGrace: TimeInterval = 60
  /// How long a reading shows travel before it counts as old.
  static let readingLifetime = CompassSample.travelLifetime
  /// How often a drive asks iOS about location access while readings keep coming, in case iOS
  /// didn't report a change. Each question can block the main thread.
  static let accessCheckInterval: TimeInterval = 10
  /// How long after a reading arrives it still shows that location access holds.
  static let recentReadingLimit: TimeInterval = 2
  /// How long a drive runs at most.
  static let driveLimit: TimeInterval = 8 * 60 * 60
  /// How often a drive re-reads the car audio route and renews its Live Activity, which
  /// keeps the activity's diagnostics clock running. Diagnostics treat a gap over 2 seconds as a
  /// new session.
  static let heartbeatInterval: TimeInterval = 1

  private let sensor: any TravelLocationSensor
  private let activity: any CompassActivityPresenting
  private let clock: any DriveClock
  private let readCarAudioRoute: @MainActor () -> Bool
  private let holdBackgroundTime: @MainActor () -> @MainActor () -> Void
  /// The auto-stop choice, read whenever a limit is checked or set, so a change applies to the
  /// drive in progress.
  private let autoStop: @MainActor () -> LiveActivityAutoStop
  /// The phone's motion activity, where the app can read it.
  private let motionSensor: (any MotionActivitySensor)?
  /// Motion & Fitness access as last read, or nil on a phone that doesn't report motion
  /// activity. It is read again on each phone activation and after asking, since it can change in
  /// the Settings app.
  private(set) var motionAccess: MotionAuthorization?
  @ObservationIgnored private var motionAccessRequest = MotionAccessRequest.notAsked
  /// How many times Motion & Fitness has been asked for, which numbers each request.
  @ObservationIgnored private var motionAccessRequests = 0
  @ObservationIgnored private var active = false
  @ObservationIgnored private var suppressed = false
  /// Whether the location prompt was asked for while permission is undecided. It clears once a
  /// decision arrives, because permission can become undecided again, as after Allow Once.
  @ObservationIgnored private var requestedPermission = false
  @ObservationIgnored private var preparation: Task<Void, Never>?
  /// The end of the last drive's Live Activity, and the background time it releases after.
  @ObservationIgnored private var ending: Task<Void, Never>?
  /// Wakes `needsForegroundStart` on each sensor event, CarPlay connection and drive end, so it
  /// checks again what it waits for.
  private let changes = ChangeSignal()

  init(
    sensor: any TravelLocationSensor, activity: any CompassActivityPresenting,
    clock: any DriveClock = SystemDriveClock(),
    carAudioRoute: @escaping @MainActor () -> Bool = { false },
    backgroundTime: @escaping @MainActor () -> @MainActor () -> Void = { {} },
    autoStop: @escaping @MainActor () -> LiveActivityAutoStop = {
      LiveActivityPreferences().autoStop
    },
    motionSensor: (any MotionActivitySensor)? = nil
  ) {
    self.sensor = sensor
    self.activity = activity
    self.clock = clock
    self.readCarAudioRoute = carAudioRoute
    self.holdBackgroundTime = backgroundTime
    self.autoStop = autoStop
    self.motionSensor = motionSensor
    refreshSetupStatus()
    refreshMotionAccess()
    observeAuthorization()
  }

  isolated deinit {
    current?.cancelTimers()
    sensor.stop()
    if current?.readsMotion == true { motionSensor?.stop() }
  }

  private var current: DriveSession? {
    guard case .driving(let session) = state else { return nil }
    return session
  }

  /// Called on ordinary phone launch to clear surviving activity state, never to acquire location.
  func prepare() async {
    if let preparation { await preparation.value; return }
    let operation = activity.end()
    preparation = operation
    await operation.value
  }

  /// Refresh on return from Settings; permission alone never starts travel acquisition.
  func phoneBecameActive(requestingPermission: Bool = true) async {
    await prepare()
    guard !Task.isCancelled else { return }
    refreshSetupStatus()
    refreshMotionAccess()
    if setupStatus != .ready { stopDrive() }
    // A failed phone start shouldn't keep asking for a setting the user has since changed.
    if case .idle(liveActivityFailed: true) = state, activity.canStartActivities {
      state = .idle(liveActivityFailed: false)
    }
    if requestingPermission { requestPhoneAuthorization(isForeground: true) }
  }

  /// Asks for location once while permission is undecided, so the inactive and active phases
  /// that the prompt itself causes don't ask again. Once location is allowed, asks for Motion &
  /// Fitness once in the same way, so on first launch the two prompts come one after the other.
  /// Motion waits while location is refused, which leaves it no use, and while a drive runs or
  /// the car shows, so the prompt doesn't come up in the car.
  func requestPhoneAuthorization(isForeground: Bool) {
    guard isForeground else { return }
    refreshSetupStatus()
    switch setupStatus {
    case .permissionRequired:
      if !requestedPermission { askForLocationPermission() }
    case .ready, .preciseLocationRequired:
      guard case .notAsked = motionAccessRequest, current == nil else { return }
      // The route itself, since a notification can be missed while the app is suspended.
      refreshCarAudio()
      guard !isCarPlayConnected, !isCarAudioConnected else { return }
      askForMotionAccess()
    case .denied, .restricted, .servicesDisabled, .unavailable:
      break
    }
  }

  /// Asks for location because the user chose to, even if it was asked for before, as when the
  /// prompt closed without an answer because the app left the foreground.
  func askForLocationPermission() {
    refreshSetupStatus()
    guard setupStatus == .permissionRequired, sensor.authorization == .notDetermined else {
      return
    }
    requestedPermission = true
    sensor.requestAuthorization()
    refreshSetupStatus()
  }

  /// Asks for Motion & Fitness access, once location is allowed, while access is undecided. A
  /// drive that starts while the prompt shows reads motion as soon as access is allowed.
  private func askForMotionAccess() {
    refreshMotionAccess()
    guard let motionSensor, motionAccess == .notDetermined else { return }
    motionAccessRequests += 1
    let number = motionAccessRequests
    let task = Task { [weak self] in
      await motionSensor.requestAuthorization()
      self?.motionAccessAnswered(number)
    }
    motionAccessRequest = .asking(task, number: number)
  }

  /// Core Motion's query for request `number` returned. A later request, after the app left while
  /// this one's prompt showed, stays as it is.
  private func motionAccessAnswered(_ number: Int) {
    if case .asking(_, number: number) = motionAccessRequest { motionAccessRequest = .asked }
    refreshMotionAccess()
    if let session = current { refreshMotion(for: session) }
  }

  /// The phone app went to the background. While access is still undecided, the next opening asks
  /// again, since nothing in the app asks for it: after a prompt left unanswered, or while one may
  /// still be showing, whose query may not return once the app has left.
  func phoneEnteredBackground() {
    refreshMotionAccess()
    guard motionAccess == .notDetermined else { return }
    switch motionAccessRequest {
    case .asked, .asking: motionAccessRequest = .notAsked
    case .notAsked, .held: break
    }
  }

  /// Keeps the activations a Start shortcut causes from asking for Motion & Fitness, whose prompt
  /// could keep the Live Activity from starting, until `held` is false again.
  func holdMotionAccessRequest(_ held: Bool) {
    switch (held, motionAccessRequest) {
    case (true, .notAsked): motionAccessRequest = .held
    case (false, .held): motionAccessRequest = .notAsked
    default: break
    }
  }

  /// Waits for an answer to the Motion & Fitness prompt, if it may be showing.
  func waitForMotionAccessRequest() async {
    if case .asking(let task, _) = motionAccessRequest { await task.value }
  }

  private func refreshMotionAccess() {
    let access = motionSensor.flatMap { $0.isAvailable ? $0.authorization : nil }
    if motionAccess != access { motionAccess = access }
  }

  func carPlayConnected() {
    isCarPlayConnected = true
    current?.car = .present
    current?.sceneDisconnectedAt = nil
    changes.signal()
  }

  /// Car audio keeps a drive going without Compasslet's CarPlay scene, and its loss starts the
  /// same auto-stop wait as a CarPlay disconnect.
  func carAudioChanged(connected: Bool) {
    isCarAudioConnected = connected
    guard let session = current else { return }
    if connected {
      session.car = .present
    } else if !isCarPlayConnected, case .present = session.car {
      // Audio that stops just after the scene disconnected is the same disconnect.
      let withTheScene =
        session.sceneDisconnectedAt.map { !hasPassed(Self.sceneAndAudioGap, since: $0) } ?? false
      session.car = .left(since: clock.now, sceneDisconnected: withTheScene)
      armDeadline(for: session)
    }
  }

  func carPlayActivated() async {
    active = true
    carPlayConnected()
    // In use on CarPlay, location runs again.
    clearNotInUse()
    await prepare()
    refreshSetupStatus()
    guard active, !suppressed, !isDriving else { return }
    guard setupStatus == .ready else {
      return
    }
    await beginDrive()
  }

  /// The manual fallback for when the automatic CarPlay start doesn't produce a Live Activity.
  /// With no drive running, it starts one. During a drive whose Live Activity was dismissed or
  /// couldn't start, it starts only the Live Activity again. Either way, started away from the
  /// car, the drive ends once `carWait` passes without driving unless CarPlay connects: the
  /// absence limit, or the Wait Time from the Start shortcut. A Live Activity already running
  /// away from the car gets that wait from now, unless it already ends later.
  /// Call it from the foreground app or a Live Activity intent, because ActivityKit only starts
  /// activities there.
  func startLiveActivity(carWait: TimeInterval = DriveSessionController.carPlayAbsenceLimit) async {
    await prepare()
    refreshSetupStatus()
    guard setupStatus == .ready else { return }
    guard let session = current else {
      // Without CarPlay the drive exists only for the Live Activity, so don't acquire
      // location when the system won't show one.
      guard isCarPlayConnected || activity.canStartActivities else {
        state = .idle(liveActivityFailed: true)
        return
      }
      await beginDrive(carWait: carWait)
      return
    }
    guard session.liveActivity == .dismissed || session.liveActivity == .unavailable else {
      awaitCarLonger(session, carWait: carWait)
      return
    }
    // Location already runs for this drive, so a report it has since recovered from belongs to
    // an earlier start and mustn't send this one to the foreground. One it hasn't recovered from
    // still does, since location may be stopped.
    if case .recovered = session.notInUseReport { session.notInUseReport = .unreported }
    setLiveActivity(.starting, for: session)
    awaitCarIfAway(session, carWait: carWait)
    await startActivity(for: session)
  }

  /// Away from the car, a drive whose Live Activity starts again waits for the car as a new drive
  /// does, so it gets the start window from now, whatever auto-stop is set to, rather than the
  /// auto-stop delay counted from when the car left.
  private func awaitCarIfAway(_ session: DriveSession, carWait: TimeInterval) {
    refreshCarAudio()
    guard !isCarPlayConnected, !isCarAudioConnected else { return }
    session.car = .awaited(since: clock.now, limit: carWait)
    armDeadline(for: session)
  }

  private func awaitCarLonger(_ session: DriveSession, carWait: TimeInterval) {
    refreshCarAudio()
    guard let absence = carAbsence(of: session),
      absence.since.addingTimeInterval(absence.limit) < clock.now.addingTimeInterval(carWait)
    else { return }
    awaitCarIfAway(session, carWait: carWait)
  }

  private func beginDrive(carWait: TimeInterval = DriveSessionController.carPlayAbsenceLimit) async
  {
    let session = DriveSession(startedAt: clock.now)
    sensor.receive = { [weak self, weak session] event in
      guard let self, let session else { return }
      self.receive(event, for: session)
    }
    do { try sensor.start() } catch {
      sensor.stop()
      // No drive follows, so a permission change must still refresh the status set here.
      observeAuthorization()
      setupStatus = .unavailable
      state = .idle(liveActivityFailed: false)
      return
    }
    // A notification can be missed while the app is suspended, so read the route itself.
    isCarAudioConnected = readCarAudioRoute()
    if !isCarPlayConnected, !isCarAudioConnected {
      session.car = .awaited(since: session.startedAt, limit: carWait)
    }
    presentation = TravelPresentation(sample: nil, status: .waiting)
    state = .driving(session)
    refreshMotion(for: session)
    scheduleHeartbeat(for: session)
    armDeadline(for: session)
    await startActivity(for: session)
  }

  private func startActivity(for session: DriveSession) async {
    activity.onDismiss = { [weak self, weak session] in
      guard let self, let session, session === self.current else { return }
      // ActivityKit ends activities on its own, so during a CarPlay drive losing the
      // compact card only ends its updates until CarPlay disconnects or the user ends it.
      // Without CarPlay nothing else shows the drive, so it ends too.
      guard self.isCarPlayConnected else {
        self.stopDrive()
        return
      }
      self.setLiveActivity(.dismissed, for: session)
    }
    // The activity shows the drive's latest presentation once it starts.
    activity.show(presentation)
    do {
      try await activity.start()
      guard session === current, session.liveActivity == .starting else { return }
      setLiveActivity(.active, for: session)
    } catch {
      guard session === current else { return }
      guard isCarPlayConnected else {
        stopDrive(liveActivityFailed: true)
        return
      }
      setLiveActivity(.unavailable, for: session)
    }
  }

  /// Compasslet's CarPlay scene is no longer in use, as when another app comes to the front on
  /// CarPlay or CarPlay disconnects.
  func carPlayResignedActive() {
    active = false
    suppressed = false
    // A report made while the scene was active may mean location stops now that Compasslet isn't
    // in use, and no new report will come to say so.
    if let session = current, session.notInUseReportedAt != nil {
      startNotInUseWait(for: session)
    }
  }

  /// A brief disconnect keeps the drive; auto-stop ends it once CarPlay stays away for the chosen
  /// delay, unless auto-stop is never. Car audio that stays connected keeps the drive too.
  func carPlayDisconnected() {
    // A disconnected scene isn't active either. The bridge has usually resigned it already, and
    // resigning again changes nothing.
    carPlayResignedActive()
    isCarPlayConnected = false
    guard let session = current, case .present = session.car else { return }
    guard !isCarAudioConnected else {
      // Car audio still shows the car. If it stops within moments, that was the car leaving.
      session.sceneDisconnectedAt = clock.now
      return
    }
    session.car = .left(since: clock.now, sceneDisconnected: true)
    armDeadline(for: session)
  }

  func endDrive() async {
    // Only an active scene must be left before the next explicit reopen.
    suppressed = active
    await stopDrive()?.value
  }

  /// Ends the drive, and any Live Activity left from an earlier launch, from the app or Shortcuts.
  func endLiveActivity() async {
    await prepare()
    await endDrive()
  }

  func waitForPendingOperations() async {
    await ending?.value
    await activity.waitForPendingOperations()
  }

  /// Whether a Live Activity is showing, including one left from an earlier launch.
  var hasLiveActivity: Bool { activity.hasActivities }

  /// After a start from the background, waits for location and reports whether it couldn't
  /// start without the app in use, judged by what location reported during this start. A drive
  /// that ended meanwhile, or one with Compasslet's CarPlay scene, never needs a foreground start.
  func needsForegroundStart(waitingUpTo timeout: Duration) async -> Bool {
    guard let session = current, !isCarPlayConnected else { return false }
    let clock = ContinuousClock()
    let start = clock.now
    // A reading can arrive before the session reports that the app isn't in use.
    func settled() -> Bool {
      session.notInUseReport.needsForeground
        || (session.hasReceivedReading && clock.now - start >= .seconds(1))
    }
    while session === current, !isCarPlayConnected, !settled(), clock.now - start < timeout {
      guard !Task.isCancelled else { return false }
      // Wakes on the next change, or when the second after a reading or the timeout ends.
      let wait = session.hasReceivedReading ? min(timeout, .seconds(1)) : timeout
      await changes.wait(until: start + wait)
      guard !Task.isCancelled else { return false }
    }
    guard session === current, !isCarPlayConnected else { return false }
    return session.notInUseReport.needsForeground || !session.hasReceivedReading
  }

  private func observeAuthorization() {
    sensor.receive = { [weak self] event in
      if case .authorizationChanged = event { self?.refreshSetupStatus() }
    }
  }

  /// Reads the car audio route itself during a drive, because a notification can be missed while
  /// the app is suspended.
  private func refreshCarAudio() {
    let connected = readCarAudioRoute()
    if connected != isCarAudioConnected { carAudioChanged(connected: connected) }
  }

  private func refreshSetupStatus() {
    if sensor.authorization != .notDetermined { requestedPermission = false }
    let status = SetupStatus(sensor: sensor)
    // It refreshes throughout a drive, so set it only when it changes, or each refresh would redraw
    // the views that show it.
    if setupStatus != status { setupStatus = status }
  }

  /// Whether the drive should ask iOS about location access again: `accessCheckInterval` after it
  /// last did, or at once while no recent reading shows that access holds or the last answer was
  /// that location isn't ready.
  private func isAccessCheckDue(for session: DriveSession) -> Bool {
    guard setupStatus == .ready, let checkedAt = session.accessCheckedAt,
      let arrivedAt = session.readingArrivedAt
    else { return true }
    return clock.now.timeIntervalSince(checkedAt) >= Self.accessCheckInterval
      || !(0..<Self.recentReadingLimit).contains(clock.now.timeIntervalSince(arrivedAt))
  }

  private func checkAccess(for session: DriveSession) {
    session.accessCheckedAt = clock.now
    refreshSetupStatus()
  }

  private func receive(_ event: TravelSensorEvent, for session: DriveSession) {
    guard session === current else { return }
    if case .reading(let reading) = event {
      // Without Precise Location, readings are only accurate to kilometers.
      if !reading.hasUsablePositionAccuracy || isAccessCheckDue(for: session) {
        checkAccess(for: session)
      }
      session.readingArrivedAt = clock.now
    } else {
      checkAccess(for: session)
      session.readingArrivedAt = nil
    }
    guard setupStatus == .ready else {
      stopDrive()
      return
    }
    switch event {
    case .authorizationChanged: break
    case .authorizationLost:
      setupStatus = sensor.servicesEnabled ? .denied : .servicesDisabled
      stopDrive()
    case .notInUse:
      session.notInUseReport = .reported(at: clock.now)
      // Compasslet in use on CarPlay keeps location running.
      startNotInUseWait(for: session)
      // Kept while the scene is active too, so the wait can start once it resigns.
      session.notInUseReportedAt = clock.now
    case .interrupted:
      session.lastReading = nil
      session.drivingReadingsInARow = 0
      if session.liveActivity.isRunning { activity.invalidateReading() }
      publish(session.filter.update(nil, now: clock.now), for: session)
    case .reading(let reading):
      // A newer reading shows that location runs after the report, but only one that comes while
      // Compasslet isn't active on CarPlay shows that it runs without the scene.
      if !active, let reportedAt = session.notInUseReportedAt, reading.timestamp > reportedAt {
        session.notInUseReportedAt = nil
      }
      // A reading taken before the wait began doesn't show that location still runs.
      if let since = session.notInUseSince, reading.timestamp > since {
        clearNotInUse()
        // A later report that this reading doesn't follow still waits, from now.
        if session.notInUseReportedAt != nil { startNotInUseWait(for: session) }
      }
      // Any newer reading answers the Start shortcut's foreground question, active or not.
      if case .reported(let at) = session.notInUseReport, reading.timestamp > at {
        session.notInUseReport = .recovered
      }
      let previous = session.lastReading
      session.lastReading = reading
      session.hasReceivedReading = true
      let travel = session.filter.update(reading, now: clock.now)
      publish(travel, for: session)
      // In a vehicle that motion shows moving, any speed that gives a travel direction is the
      // vehicle's, as in slow traffic.
      let showsDriving =
        travel.status == .usable
        && (reading.isAtDrivingSpeed || session.motion == .inVehicle(moving: true))
      if !showsDriving {
        session.drivingReadingsInARow = 0
      } else if let previous, follows(previous, reading) {
        session.drivingReadingsInARow += 1
      } else {
        // The same reading delivered again, or one after a gap, starts the run again.
        session.drivingReadingsInARow = 1
      }
      if session.drivingReadingsInARow >= Self.drivingReadingsToShowDriving {
        // A limit already passed ends the drive, though the timer for it has yet to run.
        if endsAtLimit(session) { return }
        countCarAbsenceFromNow(for: session, drivingShows: true)
        // Driving shows that a reading of walking was wrong, or that its owner drove on.
        if case .onFoot = session.motion { setMotion(.unknown, for: session) }
      }
      armDeadline(for: session)
    }
    changes.signal()
  }

  /// Shows a presentation, and hands it to the Live Activity while that is starting or showing.
  private func publish(_ value: TravelPresentation, for session: DriveSession) {
    presentation = value
    if session.liveActivity.isRunning { activity.show(value) }
  }

  private func setLiveActivity(_ status: LiveActivityStatus, for session: DriveSession) {
    session.liveActivity = status
    // The session isn't observable, so setting the state again tells views the status changed.
    if session === current {
      state = .driving(session)
      refreshMotion(for: session)
    }
  }

  /// Starts reading motion activity when the app has Motion & Fitness access and the drive's Live
  /// Activity is starting or showing, and stops reading it when either ends. Motion that isn't
  /// read is unknown, so the drive falls back on speed and its timers.
  private func refreshMotion(for session: DriveSession) {
    guard let motionSensor else { return }
    let wanted =
      session.liveActivity.isRunning && motionSensor.isAvailable
      && motionSensor.authorization == .authorized
    guard wanted != session.readsMotion else { return }
    if wanted {
      session.motionReading = .read(.unknown)
      motionSensor.receive = { [weak self, weak session] activity in
        guard let self, let session else { return }
        self.receiveMotion(activity, for: session)
      }
      motionSensor.start()
    } else {
      stopReadingMotion(for: session)
      // The limit goes back to what it is without motion, which can be sooner.
      if session === current { armDeadline(for: session) }
    }
  }

  private func stopReadingMotion(for session: DriveSession) {
    guard session.readsMotion else { return }
    session.motionReading = .unread
    motionSensor?.stop()
    motionSensor?.receive = nil
  }

  private func receiveMotion(_ activity: MotionActivityReading, for session: DriveSession) {
    guard session === current, session.readsMotion else { return }
    // A limit already passed ends the drive, though the timer for it has yet to run.
    if endsAtLimit(session) { return }
    setMotion(session.motion.after(activity, now: clock.now), for: session)
  }

  /// Takes what motion activity shows, for a drive that reads it. A vehicle coming to show is a
  /// sign of the car, so the car's absence counts from then; a vehicle that stops or moves on, or
  /// being on foot, can change when the absence ends (`carAbsence`) without changing when it
  /// began.
  private func setMotion(_ motion: VehicleMotion, for session: DriveSession) {
    let previous = session.motion
    guard session.readsMotion, motion != previous else { return }
    session.motionReading = .read(motion)
    if motion.isInVehicle, !previous.isInVehicle {
      countCarAbsenceFromNow(for: session, drivingShows: false)
    }
    // Leaving the vehicle ends its stop allowance, which can bring the end earlier than the timer
    // already set, though never sooner than the absence's own limit.
    if session === current { armDeadline(for: session) }
  }

  /// Sets the next beat an interval after now, so each gap is at least the interval and a late
  /// beat brings no burst of catch-up beats. Diagnostics don't write a renewal under 1 s after the
  /// last one written, but still measure their 2 s gap from it.
  private func scheduleHeartbeat(for session: DriveSession) {
    let date = clock.now.addingTimeInterval(Self.heartbeatInterval)
    session.heartbeat = clock.timer(at: date) { [weak self, weak session] in
      guard let self, let session else { return }
      self.beat(session)
    }
  }

  /// The drive's regular work. Once this stops running, as when the app's process ends, the
  /// Live Activity goes stale on its own.
  private func beat(_ session: DriveSession) {
    guard session === current else { return }
    refreshCarAudio()
    if isAccessCheckDue(for: session) { checkAccess(for: session) }
    refreshMotion(for: session)
    let elapsed = clock.now.timeIntervalSince(session.startedAt)
    guard setupStatus == .ready, (0..<Self.driveLimit).contains(elapsed) else {
      stopDrive()
      return
    }
    if endsAtLimit(session) { return }
    // Keeps the activity current through a stop with nothing new to show. A starting activity may
    // already show, so it is renewed too; the activity's controller does nothing without one.
    if session.liveActivity.isRunning { activity.renew() }
    expireReading(of: session)
    armDeadline(for: session)
    scheduleHeartbeat(for: session)
  }

  /// Ends the drive when the car has been away too long, or when location stopped because the
  /// app isn't in use and no newer reading came, and reports whether it did. A wait that starts
  /// ahead of the clock counts from the clock's time first.
  private func endsAtLimit(_ session: DriveSession) -> Bool {
    countWaitsWithinTheClock(of: session)
    if let absence = carAbsence(of: session), hasPassed(absence.limit, since: absence.since) {
      stopDrive()
      return true
    }
    // Location stopped because the app isn't in use, so the drive can't show travel.
    if let since = session.notInUseSince, hasPassed(Self.notInUseLimit, since: since) {
      stopDrive()
      return true
    }
    return false
  }

  /// How long the car can stay away, and since when it has, or since the latest driving that
  /// started the count again: the start window for a drive, or a Live Activity start, away from
  /// it, or the auto-stop delay once it has left. Nil while the car shows, or once it has left
  /// when auto-stop is never. Auto-stop keeps only a drive whose Live Activity is starting or
  /// showing; one whose Live Activity was dismissed or couldn't start shows nothing once the car
  /// has gone, so it ends after the standard minute whatever auto-stop is set to.
  ///
  /// Motion activity, while it is read, can only lengthen an absence that has a limit, so a drive
  /// never ends sooner than the chosen Auto-Stop time or Wait Time. In a vehicle, an absence that
  /// is a guess, because the car was awaited or only its audio stopped, gets at least
  /// `vehicleStopAllowance`, since a stop at a light shouldn't end the drive. One that Compasslet's
  /// CarPlay scene showed by disconnecting keeps its limit. On foot, the vehicle has gone, and so
  /// has its allowance: the drive ends at the absence's own limit, as without motion, or after
  /// `onFootGrace` from when its owner left, within what the vehicle had, if that is later.
  private func carAbsence(of session: DriveSession) -> (since: Date, limit: TimeInterval)? {
    let absence: (since: Date, limit: TimeInterval)
    let isCertain: Bool
    switch session.car {
    case .present:
      return nil
    case .awaited(let since, let limit):
      absence = (since: since, limit: limit)
      isCertain = false
    case .left(let since, let sceneDisconnected):
      guard session.liveActivity.isRunning else {
        return (since: since, limit: Self.carPlayAbsenceLimit)
      }
      guard let delay = autoStop().delay else { return nil }
      absence = (since: since, limit: delay)
      isCertain = sceneDisconnected
    }
    let inVehicle =
      isCertain
      ? absence : (since: absence.since, limit: max(absence.limit, Self.vehicleStopAllowance))
    switch session.motion {
    case .unknown: return absence
    case .inVehicle: return inVehicle
    case .onFoot(let since):
      let leftAt = max(absence.since, since)
      let graceEnd = min(
        leftAt.addingTimeInterval(Self.onFootGrace),
        inVehicle.since.addingTimeInterval(inVehicle.limit))
      let absenceEnd = absence.since.addingTimeInterval(absence.limit)
      guard graceEnd > max(leftAt, absenceEnd) else { return absence }
      return (since: leftAt, limit: graceEnd.timeIntervalSince(leftAt))
    }
  }

  /// Usable readings at driving speed, `drivingReadingsToShowDriving` in a row, show that the
  /// drive goes on though the car doesn't show. Without Compasslet's CarPlay scene the car shows
  /// only through the audio route, which iOS often doesn't report while nothing plays
  /// ([#374](https://github.com/TheLunchTrae/compasslet/issues/374)). So the car's absence counts
  /// from each reading that shows driving, and the drive ends once its limit passes with neither
  /// the car nor driving. A drive whose Live Activity isn't running shows no travel, so its limit
  /// runs on.
  ///
  /// Motion showing a vehicle counts the absence from now in the same way. Driving also makes an
  /// absence a guess again: the scene's disconnect was certain that CarPlay left, but a car that
  /// is driven on has not been left, so its next stop may be a traffic light.
  private func countCarAbsenceFromNow(for session: DriveSession, drivingShows: Bool) {
    guard session.liveActivity.isRunning else { return }
    switch session.car {
    case .present: break
    case .awaited(_, let limit): session.car = .awaited(since: clock.now, limit: limit)
    case .left(_, let sceneDisconnected):
      session.car = .left(
        since: clock.now, sceneDisconnected: sceneDisconnected && !drivingShows)
    }
  }

  /// Whether `reading` was taken after `previous` and within `readingLifetime` of it, so the two
  /// belong to one run of readings.
  private func follows(_ previous: TravelReading, _ reading: TravelReading) -> Bool {
    let gap = reading.timestamp.timeIntervalSince(previous.timestamp)
    return gap > 0 && gap <= Self.readingLifetime
  }

  /// A clock set back to before the car's absence began would put the absence past its limit at
  /// once (`hasPassed`). Driving sets that time on every reading, so even a small correction to
  /// the clock would end a drive that is being driven. The absence counts from the clock's new
  /// time instead, and so does the wait for a reading after a not-in-use report; a clock set back
  /// to before the drive began still ends it (`beat`).
  private func countWaitsWithinTheClock(of session: DriveSession) {
    let now = clock.now
    switch session.car {
    case .awaited(let since, let limit) where since > now:
      session.car = .awaited(since: now, limit: limit)
    case .left(let since, let sceneDisconnected) where since > now:
      session.car = .left(since: now, sceneDisconnected: sceneDisconnected)
    default: break
    }
    if case .onFoot(let since) = session.motion, since > now {
      session.motionReading = .read(.onFoot(since: now))
    }
    if let since = session.notInUseSince, since > now { session.notInUseSince = now }
    if let reportedAt = session.notInUseReportedAt, reportedAt > now {
      session.notInUseReportedAt = now
    }
  }

  private func expireReading(of session: DriveSession) {
    guard let reading = session.lastReading,
      hasPassed(Self.readingLifetime, since: reading.timestamp)
    else { return }
    publish(session.filter.update(nil, now: clock.now), for: session)
    session.lastReading = nil
    session.drivingReadingsInARow = 0
  }

  /// Sets a timer for the next limit, so each one ends on time rather than at the next beat.
  private func armDeadline(for session: DriveSession) {
    var dates: [Date] = []
    if let absence = carAbsence(of: session) {
      dates.append(passing(absence.limit, since: absence.since))
    }
    if let since = session.notInUseSince {
      dates.append(passing(Self.notInUseLimit, since: since))
    }
    if let reading = session.lastReading {
      dates.append(passing(Self.readingLifetime, since: reading.timestamp))
    }
    // A timer already set for an earlier time sets the next one when it fires.
    guard let next = dates.min(), next < session.deadlineDate ?? .distantFuture else { return }
    session.deadline?.cancel()
    session.deadlineDate = next
    session.deadline = clock.timer(at: next) { [weak self, weak session] in
      guard let self, let session else { return }
      session.deadline = nil
      session.deadlineDate = nil
      self.deadlineCame(for: session)
    }
  }

  private func deadlineCame(for session: DriveSession) {
    guard session === current, !endsAtLimit(session) else { return }
    expireReading(of: session)
    armDeadline(for: session)
  }

  /// Whether more than `limit` seconds have passed since `date`, or the clock is before it.
  private func hasPassed(_ limit: TimeInterval, since date: Date) -> Bool {
    !(0...limit).contains(clock.now.timeIntervalSince(date))
  }

  /// When `hasPassed(_:since:)` becomes true: now, if the clock is before `date`, and otherwise
  /// the first moment after the limit, because the limit itself still counts as within it.
  private func passing(_ limit: TimeInterval, since date: Date) -> Date {
    let now = clock.now
    guard now >= date else { return now }
    let end = date.addingTimeInterval(limit).timeIntervalSinceReferenceDate
    return Date(timeIntervalSinceReferenceDate: end.nextUp)
  }

  /// Ends the drive and its Live Activity, recording whether it ended because the Live Activity
  /// couldn't start.
  @discardableResult
  private func stopDrive(liveActivityFailed: Bool = false) -> Task<Void, Never>? {
    guard let session = current else { return nil }
    state = .idle(liveActivityFailed: liveActivityFailed)
    session.cancelTimers()
    // The background time keeps the app running until the Live Activity has ended.
    let releaseBackgroundTime = session.releaseBackgroundTime
    session.releaseBackgroundTime = nil
    sensor.stop()
    stopReadingMotion(for: session)
    observeAuthorization()
    presentation = TravelPresentation(sample: nil, status: .unavailable)
    activity.onDismiss = nil
    let ended = activity.end()
    let task = Task { @MainActor in
      await ended.value
      releaseBackgroundTime?()
    }
    ending = task
    changes.signal()
    return task
  }

  /// Waits for a reading after location reported that the app isn't in use, and ends the drive
  /// if none comes within `notInUseLimit`. It never waits while Compasslet is active on CarPlay,
  /// and a wait already running keeps its start.
  private func startNotInUseWait(for session: DriveSession) {
    guard !active, session.notInUseSince == nil else { return }
    session.notInUseSince = clock.now
    // A drive that lost location in the background could otherwise be suspended before it ends.
    session.releaseBackgroundTime = holdBackgroundTime()
    armDeadline(for: session)
  }

  /// Ends the wait for a reading and releases its background time, as when a newer reading comes
  /// or Compasslet becomes active on CarPlay.
  private func clearNotInUse() {
    guard let session = current else { return }
    session.notInUseSince = nil
    session.releaseBackgroundTime?()
    session.releaseBackgroundTime = nil
  }
}
