import CarPlay
import CompassCore
import UIKit

@MainActor
final class CompassAppDelegate: NSObject, UIApplicationDelegate {
  // One process-lifetime owner shared by the phone and all CarPlay callbacks.
  static let sharedDrive: DriveSessionController = {
    let settings = LiveActivitySettingsStore.shared
    let activity = CompassActivityController(
      refreshInterval: { settings.preferences.updateFrequency.interval },
      voiceOverRunning: { UIAccessibility.isVoiceOverRunning })
    voiceOverObserver = NotificationCenter.default.addObserver(
      forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated { activity.voiceOverChanged() }
    }
    let drive = DriveSessionController(
      sensor: DeviceTravelLocationSensor(),
      activity: activity,
      carAudioRoute: { CarAudioRouteMonitor.isConnected },
      backgroundTime: { holdBackgroundTime() },
      autoStop: { settings.preferences.autoStop },
      motionSensor: DeviceMotionActivitySensor.shared)
    carAudio = CarAudioRouteMonitor { [weak drive] connected in
      drive?.carAudioChanged(connected: connected)
    }
    return drive
  }()
  private static var carAudio: CarAudioRouteMonitor?
  private static var voiceOverObserver: (any NSObjectProtocol)?

  /// Asks iOS for time to finish work in the background, and returns what gives it back.
  private static func holdBackgroundTime() -> @MainActor () -> Void {
    let time = BackgroundTime()
    time.identifier = UIApplication.shared.beginBackgroundTask(withName: "Drive") {
      MainActor.assumeIsolated { time.end() }
    }
    return { time.end() }
  }

  @MainActor private final class BackgroundTime {
    var identifier = UIBackgroundTaskIdentifier.invalid
    func end() {
      guard identifier != .invalid else { return }
      UIApplication.shared.endBackgroundTask(identifier)
      identifier = .invalid
    }
  }

  var drive: DriveSessionController { Self.sharedDrive }

  func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    if connectingSceneSession.role == .carTemplateApplication {
      let configuration = UISceneConfiguration(
        name: "CarPlay", sessionRole: connectingSceneSession.role)
      configuration.sceneClass = CPTemplateApplicationScene.self
      configuration.delegateClass = CarPlaySceneDelegate.self
      return configuration
    }
    return UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
  }
}
