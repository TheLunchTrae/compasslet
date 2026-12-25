import CompassCore
@testable import Compass

@MainActor
final class TestMotionSensor: MotionActivitySensor {
  var isAvailable = true
  var authorization: MotionAuthorization
  var receive: ((MotionActivityReading) -> Void)?
  /// What access becomes when it is asked for while undecided.
  var answer = MotionAuthorization.authorized
  var holdsPrompt = false
  private var prompts: [CheckedContinuation<Void, Never>] = []
  var requests = 0
  var starts = 0
  var stops = 0
  var isRunning = false

  init(authorization: MotionAuthorization = .authorized) { self.authorization = authorization }

  func requestAuthorization() async {
    requests += 1
    guard authorization == .notDetermined else { return }
    if holdsPrompt { await withCheckedContinuation { prompts.append($0) } }
    authorization = answer
  }

  func answerPrompt() {
    let waiting = prompts
    prompts = []
    for prompt in waiting { prompt.resume() }
  }

  func answerOldestPrompt() {
    guard !prompts.isEmpty else { return }
    prompts.removeFirst().resume()
  }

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
