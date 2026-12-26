import CarPlay
import UIKit

@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var interfaceController: CPInterfaceController?
  private var compass: CarPlayCompassTemplate?
  private var updates: CarPlayTemplateUpdates?
  private var bridge: CarPlayLifecycleBridge?
  private var sceneActive = false
  private var activeSceneChecks: Task<Void, Never>?

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    let coordinator = CompassAppDelegate.sharedDrive
    coordinator.carPlayConnected()
    bridge = CarPlayLifecycleBridge(drive: coordinator)
    self.interfaceController = interfaceController
    WithdrawnCarPlayDisplaySummary.remove()
    let screen = CarPlayCompassTemplate()
    compass = screen
    let updates = CarPlayTemplateUpdates(drive: coordinator) { [weak self] next in
      self?.render(next)
    }
    self.updates = updates
    updates.update()
    interfaceController.setRootTemplate(screen.template, animated: false, completion: nil)
    // Starting makes a second pass, now that the template is shown.
    updates.start()
    // Connection itself is not activation; use UISceneDelegate's foreground callback.
  }

  func sceneWillEnterForeground(_ scene: UIScene) { updates?.resume() }
  func sceneDidBecomeActive(_ scene: UIScene) {
    sceneActive = true
    // Does nothing after sceneWillEnterForeground. If that never came, an active scene would
    // otherwise keep an old bearing.
    updates?.resume()
    refreshStyle()
    observeDiagnostics()
    checkEverySecondWhileActive()
    bridge?.activate()
  }
  func sceneWillResignActive(_ scene: UIScene) {
    sceneActive = false
    stopActiveSceneChecks()
    observeDiagnostics()
    bridge?.resign()
  }
  /// Pauses only the template, not the drive or its Live Activity. Resigning active isn't enough
  /// to pause, because a scene can stay visible behind a system alert.
  func sceneDidEnterBackground(_ scene: UIScene) { updates?.stop() }
  func sceneDidDisconnect(_ scene: UIScene) { disconnect() }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) { disconnect() }

  /// Apple doesn't say whether the car's traits have changed yet, so this checks on a later turn.
  /// The content style isn't the traits' interface style, as with Always Show Dark Map.
  func contentStyleDidChange(_ contentStyle: UIUserInterfaceStyle) {
    Task { [weak self] in self?.refreshStyle() }
  }

  private func disconnect() {
    sceneActive = false
    stopActiveSceneChecks()
    observeDiagnostics()
    bridge?.disconnect()
    bridge = nil
    updates?.stop()
    updates = nil
    compass = nil
    interfaceController = nil
  }

  private func render(_ next: CarPlayPresentation?) {
    guard let compass, let interfaceController else { return }
    observeDiagnostics()
    let traits = interfaceController.carTraitCollection
    if let next {
      compass.update(next, traits: traits)
      _ = try? CompassDiagnostics.shared?.record(.fullscreen, kind: .templateUpdated)
    } else {
      compass.refresh(traits: traits)
    }
  }

  private func refreshStyle() {
    guard let compass, let interfaceController else { return }
    compass.refresh(traits: interfaceController.carTraitCollection)
  }

  private func observeDiagnostics() {
    let active = sceneActive && CompassAppDelegate.sharedDrive.isDriving
    try? CompassDiagnostics.shared?.observe(.fullscreen, active: active)
  }

  /// CarPlay doesn't tell a non-navigation app when the car's light or dark style or display scale
  /// changes, and passes come only with drive changes, so without this an idle scene would keep
  /// the dial's old style. Diagnostics count a gap over 2 seconds as a new session.
  private func checkEverySecondWhileActive() {
    stopActiveSceneChecks()
    activeSceneChecks = Task { [weak self] in
      while true {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, !Task.isCancelled else { return }
        self.refreshStyle()
        self.observeDiagnostics()
      }
    }
  }

  private func stopActiveSceneChecks() {
    activeSceneChecks?.cancel()
    activeSceneChecks = nil
  }
}
