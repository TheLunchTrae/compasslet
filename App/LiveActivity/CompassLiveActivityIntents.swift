import AppIntents
import CompassCore

/// Runs in the background, as from a CarPlay automation on a locked iPhone, because a Live
/// Activity intent can start a Live Activity there. When In Use location may not start in the
/// background, so if location reports that the app isn't in use, or no reading arrives, the
/// intent asks to continue in the foreground and starts again there. Without CarPlay, the
/// drive ends once the shortcut's Wait Time passes without driving.
struct StartLiveActivityIntent: LiveActivityIntent {
  static var title: LocalizedStringResource { "Start Live Activity" }
  static var description: IntentDescription? {
    IntentDescription(
      "Starts the Compasslet Live Activity for CarPlay. It ends once you haven’t driven for the Wait Time you choose here, 15 minutes by default. If you open Compasslet on CarPlay or something plays through the car, the Auto-Stop time in Compasslet’s Settings, a minute by default, applies instead once CarPlay disconnects or the sound stops."
    )
  }
  static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

  /// How long a start away from the car waits for CarPlay. A shortcut saved before this option
  /// existed has no value for it, so it runs with the default, as Siri does. The default is a
  /// literal, as the App Intents metadata needs, and matches `ShortcutCarWait.standard`.
  @Parameter(
    title: "Wait Time",
    description:
      "How long the Live Activity keeps running without driving before it ends. If you open Compasslet on CarPlay or something plays through the car, the Auto-Stop time applies instead.",
    default: .fifteenMinutes)
  var carWait: ShortcutCarWait

  static var parameterSummary: some ParameterSummary {
    Summary(
      "Start Live Activity and wait up to \(\.$carWait) for you to open Compasslet on CarPlay")
  }

  /// How long a background start waits for location before starting in the foreground.
  static let backgroundLocationTimeout: Duration = .seconds(5)

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let outcome = await LiveActivityShortcut.start(
      CompassAppDelegate.sharedDrive, carWait: carWait.delay,
      canContinueInForeground: systemContext.currentMode.canContinueInForeground,
      waitingUpTo: Self.backgroundLocationTimeout
    ) {
      try await continueInForeground(
        "Unlock your iPhone when you’re parked to start the Compasslet Live Activity.",
        alwaysConfirm: false)
    }
    return .result(dialog: outcome.dialog)
  }
}

/// How long a Live Activity started from the Start shortcut away from the car waits for CarPlay
/// or car audio, or for driving, before it ends. Raw values are stored in users' shortcuts, so
/// they stay as they are. There is no unlimited wait, so a drive that the car never joins doesn't
/// keep using location in the background without CarPlay or driving
/// ([#334](https://github.com/TheLunchTrae/compasslet/issues/334)).
enum ShortcutCarWait: String, AppEnum, CaseIterable {
  case oneMinute
  case fiveMinutes
  case fifteenMinutes

  /// The wait for a shortcut that doesn't set one, and for Siri.
  static let standard = ShortcutCarWait.fifteenMinutes

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Wait Time"
  // Lowercase, because Shortcuts shows the choice inside the action's sentence.
  static let caseDisplayRepresentations: [ShortcutCarWait: DisplayRepresentation] = [
    .oneMinute: "1 minute",
    .fiveMinutes: "5 minutes",
    .fifteenMinutes: "15 minutes",
  ]

  /// How long the drive waits for the car.
  var delay: TimeInterval {
    switch self {
    case .oneMinute: 60
    case .fiveMinutes: 5 * 60
    case .fifteenMinutes: 15 * 60
    }
  }
}

struct EndLiveActivityIntent: AppIntent {
  static var title: LocalizedStringResource { "End Live Activity" }
  static var description: IntentDescription? {
    IntentDescription("Ends the Compasslet Live Activity and stops using location for it.")
  }
  static var supportedModes: IntentModes { .background }

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let outcome = await LiveActivityShortcut.end(CompassAppDelegate.sharedDrive)
    return .result(dialog: outcome.dialog)
  }
}

struct CompassAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: StartLiveActivityIntent(),
      phrases: [
        "Start \(.applicationName) Live Activity",
        "Start the \(.applicationName) Live Activity",
      ],
      shortTitle: "Start Live Activity", systemImageName: "play.circle")
    AppShortcut(
      intent: EndLiveActivityIntent(),
      phrases: [
        "End \(.applicationName) Live Activity",
        "End the \(.applicationName) Live Activity",
      ],
      shortTitle: "End Live Activity", systemImageName: "stop.circle")
  }
}

/// What the shortcuts read from and ask of a drive, so their decisions can be tested without
/// location, ActivityKit or the Shortcuts app.
@MainActor
protocol ShortcutDrive: AnyObject {
  var isDriving: Bool { get }
  var compactStatus: DriveSessionController.CompactStatus { get }
  var setupStatus: DriveSessionController.SetupStatus { get }
  var isAwaitingTheCar: Bool { get }
  var carWaitDelay: TimeInterval? { get }
  var readsMotion: Bool { get }
  var hasLiveActivity: Bool { get }
  func startLiveActivity(carWait: TimeInterval) async
  func endLiveActivity() async
  func needsForegroundStart(waitingUpTo timeout: Duration) async -> Bool
  func holdMotionAccessRequest(_ held: Bool)
}

extension DriveSessionController: ShortcutDrive {}

/// The Start and End Live Activity shortcuts' decisions, apart from the intents that run them.
@MainActor
enum LiveActivityShortcut {
  enum StartOutcome: Equatable {
    case alreadyRunning, openWhenParked, unavailable, needsPreciseLocation, couldNotStart
    /// Started away from the car, so the drive ends after this many seconds unless CarPlay
    /// connects or driving starts the wait again.
    case startedWithoutCarPlay(TimeInterval)
    /// Started away from the car with a one-minute wait by a drive that reads motion activity,
    /// which keeps a stop in a vehicle going for `vehicleStopAllowance`, longer than the wait.
    case startedWithoutCarPlayReadingMotion
    case started
  }

  enum EndOutcome: Equatable { case notRunning, ended }

  /// Starts the drive, waiting `carWait` for the car if it starts away from it, and when location
  /// can't start from here, ends it and asks to continue in the foreground, where it starts again.
  static func start(
    _ drive: some ShortcutDrive, carWait: TimeInterval = ShortcutCarWait.standard.delay,
    canContinueInForeground: Bool, waitingUpTo timeout: Duration,
    continueInForeground: @MainActor () async throws -> Void
  ) async -> StartOutcome {
    let wasRunning =
      drive.isDriving && (drive.compactStatus == .active || drive.compactStatus == .starting)
    await drive.startLiveActivity(carWait: carWait)
    guard !wasRunning || !drive.isDriving else { return .alreadyRunning }
    if canContinueInForeground, await drive.needsForegroundStart(waitingUpTo: timeout),
      !Task.isCancelled
    {
      await drive.endLiveActivity()
      // Bringing the app to the front doesn't ask for Motion & Fitness, whose prompt could keep
      // the Live Activity from starting, and the user may be in the car.
      drive.holdMotionAccessRequest(true)
      defer { drive.holdMotionAccessRequest(false) }
      do {
        try await continueInForeground()
      } catch {
        return .openWhenParked
      }
      await drive.startLiveActivity(carWait: carWait)
    }
    return outcome(of: drive)
  }

  /// Ends the drive. A Live Activity left from an earlier launch has no drive in this one, but
  /// ending it still ends the Live Activity the user sees.
  static func end(_ drive: some ShortcutDrive) async -> EndOutcome {
    let wasRunning = drive.isDriving || drive.hasLiveActivity
    await drive.endLiveActivity()
    return wasRunning ? .ended : .notRunning
  }

  private static func outcome(of drive: some ShortcutDrive) -> StartOutcome {
    switch drive.setupStatus {
    case .ready: break
    case .unavailable: return .unavailable
    default: return .needsPreciseLocation
    }
    guard drive.isDriving, drive.compactStatus != .unavailable else { return .couldNotStart }
    // Read when the run ends, since the car can come or go while it runs. A drive whose car left
    // during the run ends on Auto-Stop, which the wait would misstate.
    guard drive.isAwaitingTheCar, let wait = drive.carWaitDelay else { return .started }
    // Motion only lengthens a stop in a vehicle to the allowance, which a longer wait covers.
    return drive.readsMotion && wait < DriveSessionController.vehicleStopAllowance
      ? .startedWithoutCarPlayReadingMotion : .startedWithoutCarPlay(wait)
  }
}

extension LiveActivityShortcut.StartOutcome {
  var dialog: IntentDialog {
    switch self {
    case .alreadyRunning: "The Live Activity is already running."
    case .openWhenParked: "Open Compasslet when you’re parked to start the Live Activity."
    case .unavailable: "Travel direction is unavailable on this iPhone right now."
    case .needsPreciseLocation:
      "Allow precise location for Compasslet in the Settings app, then try again."
    case .couldNotStart:
      "The Live Activity couldn’t start. Make sure Live Activities are allowed for Compasslet in the Settings app."
    case .startedWithoutCarPlay(let wait):
      switch ShortcutCarWait.allCases.first(where: { $0.delay == wait }) {
      case .oneMinute:
        "Live Activity started. It ends after a minute without driving. If you open Compasslet on CarPlay or something plays through the car, Auto-Stop applies instead."
      case .fiveMinutes:
        "Live Activity started. It ends after 5 minutes without driving. If you open Compasslet on CarPlay or something plays through the car, Auto-Stop applies instead."
      case .fifteenMinutes:
        "Live Activity started. It ends after 15 minutes without driving. If you open Compasslet on CarPlay or something plays through the car, Auto-Stop applies instead."
      case nil:
        "Live Activity started. It ends soon after you stop driving. If you open Compasslet on CarPlay or something plays through the car, Auto-Stop applies instead."
      }
    case .startedWithoutCarPlayReadingMotion:
      "Live Activity started. It ends after a minute without driving, or 5 minutes if you’re stopped in a vehicle. If you open Compasslet on CarPlay or something plays through the car, Auto-Stop applies instead."
    case .started: "Live Activity started."
    }
  }
}

extension LiveActivityShortcut.EndOutcome {
  var dialog: IntentDialog {
    switch self {
    case .notRunning: "The Live Activity isn’t running."
    case .ended: "Live Activity ended."
    }
  }
}
