import CompassCore
import CoreMotion

@MainActor
final class DeviceMotionActivitySensor: MotionActivitySensor {
  static let shared = DeviceMotionActivitySensor()

  private let manager = CMMotionActivityManager()
  private var isRunning = false
  /// Counts the starts, so a reading on its way when the updates stopped doesn't reach whoever
  /// starts them next.
  private var startCount = 0
  var receive: ((MotionActivityReading) -> Void)?

  var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }

  var authorization: MotionAuthorization {
    switch CMMotionActivityManager.authorizationStatus() {
    case .notDetermined: .notDetermined
    case .authorized: .authorized
    case .restricted: .restricted
    default: .denied
    }
  }

  /// iOS asks for access the first time an app reads motion activity, so this reads the present
  /// moment's and waits for the answer.
  func requestAuthorization() async {
    guard isAvailable, authorization == .notDetermined else { return }
    let now = Date()
    await withCheckedContinuation { (answered: CheckedContinuation<Void, Never>) in
      manager.queryActivityStarting(from: now, to: now, to: .main) { _, _ in answered.resume() }
    }
  }

  func start() {
    guard !isRunning, isAvailable else { return }
    isRunning = true
    startCount += 1
    let started = startCount
    manager.startActivityUpdates(to: .main) { [weak self] activity in
      guard let self, let activity else { return }
      let reading = MotionActivityReading(activity)
      MainActor.assumeIsolated {
        guard self.isRunning, self.startCount == started else { return }
        self.receive?(reading)
      }
    }
  }

  func stop() {
    guard isRunning else { return }
    isRunning = false
    manager.stopActivityUpdates()
  }
}

extension MotionActivityReading {
  init(_ activity: CMMotionActivity) {
    let confidence: Confidence =
      switch activity.confidence {
      case .high: .high
      case .medium: .medium
      default: .low
      }
    self.init(
      stationary: activity.stationary, walking: activity.walking, running: activity.running,
      cycling: activity.cycling, automotive: activity.automotive, confidence: confidence)
  }
}
