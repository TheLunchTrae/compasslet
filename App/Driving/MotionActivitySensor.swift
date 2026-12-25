import CompassCore

enum MotionAuthorization { case notDetermined, authorized, denied, restricted }

@MainActor
protocol MotionActivitySensor: AnyObject {
  var isAvailable: Bool { get }
  var authorization: MotionAuthorization { get }
  var receive: ((MotionActivityReading) -> Void)? { get set }
  /// Returns once iOS has an answer, which may still be undecided. iOS prompts only in the
  /// foreground.
  func requestAuthorization() async
  func start()
  func stop()
}
