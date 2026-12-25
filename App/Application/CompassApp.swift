import CompassCore
import SwiftUI
import TipKit
import UIKit

@main
struct CompassApp: App {
  @UIApplicationDelegateAdaptor(CompassAppDelegate.self) private var appDelegate

  init() {
    // Without a datastore, the Live Activity button tip never shows; the app works without it.
    try? Tips.configure()
  }

  var body: some Scene {
    WindowGroup {
      CompassView(drive: CompassAppDelegate.sharedDrive)
        .modifier(AppThemeModifier(store: .shared))
        // Switches stay system green unless tinted. The Settings sheet repeats both modifiers,
        // so it follows them while it's open.
        .tint(Color.accentColor)
        .onAppear { WithdrawnCarPlayDisplaySummary.remove() }
    }
  }
}

/// Version 1.0.0 saved this value, and the privacy policy says later versions delete it. Not
/// deleted at launch, because iOS can launch the app before the first unlock, when saved values
/// can't be changed.
enum WithdrawnCarPlayDisplaySummary {
  static func remove(from defaults: UserDefaults = .standard) {
    defaults.removeObject(forKey: "carPlayDisplaySummary")
  }
}

struct AppThemeModifier: ViewModifier {
  let store: AppearanceStore

  func body(content: Content) -> some View {
    content.preferredColorScheme(store.preferences.theme.colorScheme)
  }
}

extension AppTheme {
  var colorScheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

extension Color {
  /// White on this pink is only 2.14:1, so the label is dark in both appearances.
  static let brandActionFill = Color("PrimaryActionFill")
  static let brandActionLabel = Color("PrimaryActionLabel")
  /// The label on a button filled with the accent: white on the light-mode plum (6.75:1), dark
  /// on the dark-mode pink (8.09:1).
  static let confirmActionLabel = Color("ConfirmActionLabel")
}

/// Drawn here because the system could change a tinted style's pressed state and label color.
/// The accent edge outlines the pale pink on light backgrounds.
struct PrimaryActionButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    PrimaryActionCapsule(label: configuration.label, isPressed: configuration.isPressed)
  }
}

private struct PrimaryActionCapsule<Label: View>: View {
  let label: Label
  let isPressed: Bool
  @Environment(\.isEnabled) private var isEnabled
  @ScaledMetric(relativeTo: .body) private var horizontalInset = 20
  @ScaledMetric(relativeTo: .body) private var verticalInset = 14

  var body: some View {
    label
      .font(.body.weight(.semibold))
      .foregroundStyle(Color.brandActionLabel)
      .padding(.horizontal, horizontalInset)
      .padding(.vertical, verticalInset)
      .frame(minHeight: 50)
      .background(Color.brandActionFill, in: Capsule())
      .overlay { Capsule().strokeBorder(Color.accentColor, lineWidth: 1) }
      // Darkens on press rather than fading, so the dark label keeps its contrast.
      .overlay { Capsule().fill(Color.black.opacity(isPressed ? 0.12 : 0)) }
      .opacity(isEnabled ? 1 : 0.4)
      .contentShape(Capsule())
  }
}
