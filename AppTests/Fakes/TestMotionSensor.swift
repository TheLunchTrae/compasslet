import CompassCore
@testable import Compass

/// Motion activity whose access a test sets and whose readings a test sends, recording what the
/// drive asks of it.
@MainActor
final class TestMotionSensor: MotionActivitySensor {
  var isAvailable = true
  var authorization: MotionAuthorization
  var receive: ((MotionActivityReading) -> Void)?
  /// What access becomes when it is asked for while undecided.
  var answer = MotionAuthorization.authorized
  /// Whether asking waits for `answerPrompt()`, as while the system's prompt shows.
  var holdsPrompt = false
  /// Each request still waiting for the held prompt, so a second request while it shows counts.
  private var prompts: [CheckedContinuation<Void, Never>] = []
  var requests = 0
  var starts = 0
  var stops = 0
  /// Whether the drive is reading motion: started and not stopped since.
  var isRunning = false

  init(authorization: MotionAuthorization = .authorized) { self.authorization = authorization }

  func requestAuthorization() async {
    requests += 1
    guard authorization == .notDetermined else { return }
    if holdsPrompt { await withCheckedContinuation { prompts.append($0) } }
    authorization = answer
  }

  /// Answers a prompt that `holdsPrompt` kept showing, for every request waiting on it.
  func answerPrompt() {
    let waiting = prompts
    prompts = []
    for prompt in waiting { prompt.resume() }
  }

  /// Answers only the oldest request waiting for a held prompt, as when its answer comes late.
  func answerOldestPrompt() {
    guard !prompts.isEmpty else { return }
    prompts.removeFirst().resume()
  }

  /// How many requests wait for a held prompt.
  var promptsShowing: Int { prompts.count }

  func start() {
    starts += 1
    isRunning = true
  }

  func stop() {
    stops += 1
    isRunning = false
  }

  /// Sends a reading as Core Motion would, only while the drive reads motion.
  func send(_ activity: MotionActivityReading) {
    guard isRunning else { return }
    receive?(activity)
  }
}
