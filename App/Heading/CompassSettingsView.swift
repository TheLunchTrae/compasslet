import CompassCore
import SwiftUI
import UIKit

struct CompassSettingsView: View {
  let drive: DriveSessionController
  let showTour: () -> Void
  /// Present only in TestFlight test builds, so testers can tell which build they have.
  var testBuild = TestBuildIdentity(infoDictionary: Bundle.main.infoDictionary ?? [:])
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @AccessibilityFocusState private var closeFocused: Bool

  var body: some View {
    NavigationStack {
      Form {
        Section("Display") {
          NavigationLink("Appearance") { AppearanceSettingsView() }
        }
        Section("CarPlay") {
          NavigationLink("Live Activity") { LiveActivitySettingsView() }
        }
        // One table: a row for each permission, with its status and a line saying what it's for
        // or how to allow it, as the Settings app's rows do, then the Settings app, where they're
        // changed. Compasslet asks for each on opening; the location notice on the compass screen
        // asks again.
        Section {
          statusRow(
            "Location", detail: drive.setupStatus.permissionDetail,
            value: drive.setupStatus.permissionValue)
          // A phone that doesn't report motion activity, as the simulator doesn't, has no row.
          if let motion = drive.motionAccess {
            statusRow(
              "Motion & Fitness", detail: motion.permissionDetail, value: motion.permissionValue)
          }
          if let url = URL(string: UIApplication.openSettingsURLString) {
            Button("Open Settings to Change Permissions") { openURL(url) }
              .accessibilityHint("Opens Compasslet’s page in the Settings app.")
          }
        } header: {
          Text("Permissions")
        }
        Section {
          Button("Show Welcome Tour", action: showTour)
          if let url = Website.shortcutsURL {
            Link("Live Activity Shortcuts", destination: url)
              .foregroundStyle(.tint)
              .accessibilityHint("Opens the Compasslet website.")
          }
        } header: {
          Text("Help")
        } footer: {
          Text(
            "These shortcuts start the Live Activity when CarPlay connects and end it when CarPlay disconnects."
          )
        }
        DiagnosticsSettingsSection()
        Section {
          if let url = SourceRepository.url {
            Link("View Source on GitHub", destination: url)
              // Links draw in the system blue (3.6:1 on these rows), not the accent, unless told.
              .foregroundStyle(.tint)
          }
        } header: {
          Text("About")
        } footer: {
          Text("Compasslet is open source under the MIT License.")
        }
        if let testBuild {
          Section {
            LabeledContent("Version") {
              Text(testBuild.versionAndBuild).foregroundStyle(.primary).textSelection(.enabled)
            }
            Link(destination: testBuild.commitURL) {
              LabeledContent {
                // The accent, as on the app's other links; links otherwise draw in the system
                // blue, 3.6:1 on these rows.
                Text(testBuild.shortCommit).foregroundStyle(.tint)
              } label: {
                // A fixed colour, since the relative .primary would take the link's colour.
                Text("Commit").foregroundStyle(Color.primary)
              }
            }
            .accessibilityLabel("Commit")
            .accessibilityValue(Text(testBuild.shortCommit).speechSpellsOutCharacters())
            .accessibilityHint("Opens the commit on GitHub.")
            .accessibilityAction(named: "Copy Commit") { copyCommit(testBuild) }
            .contextMenu {
              Button("Copy Commit", systemImage: "doc.on.doc") { copyCommit(testBuild) }
            }
          } header: {
            Text("Test Build")
          } footer: {
            Text("For TestFlight testing only.")
          }
        }
      }
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .frame(minWidth: 44, minHeight: 44)
            // Filled with the accent: white on the light-mode plum, dark on the dark-mode pink,
            // where white would be only 2.14:1. The style is explicit so the fill doesn't
            // depend on how the toolbar chooses to draw a confirming button.
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.confirmActionLabel)
            .accessibilityFocused($closeFocused)
        }
      }
    }
    .task {
      closeFocused = true
    }
  }

  /// A permission row with its status and a line beneath its title, read by VoiceOver as one
  /// element, such as "Location, Coordinates, elevation and direction, Allowed".
  /// The line wraps beside the status rather than pushing it below, as LabeledContent would;
  /// at accessibility text sizes the status goes below, where it has room.
  private func statusRow(_ title: String, detail: String, value: String) -> some View {
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(spacing: 16))
    return layout {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(detail).font(.subheadline).foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Text(value).foregroundStyle(.primary)
        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
    }
    .accessibilityElement(children: .combine)
  }

  /// Copies the full SHA, which the row shortens, and tells VoiceOver it worked.
  private func copyCommit(_ testBuild: TestBuildIdentity) {
    UIPasteboard.general.string = testBuild.commit
    AccessibilityNotification.Announcement("Commit copied").post()
  }
}

struct PhoneLocationReadout: View {
  let location: PhoneLocationController

  var body: some View {
    VStack(spacing: 8) {
      if let fix = location.location {
        let latitude = Self.coordinate(fix.coordinate.latitude, latitude: true)
        let longitude = Self.coordinate(fix.coordinate.longitude, latitude: false)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            coordinateText(latitude)
            coordinateText(longitude)
          }
          .fixedSize(horizontal: true, vertical: true)
          VStack(spacing: 4) {
            coordinateText(latitude)
            coordinateText(longitude)
          }
        }
        .font(.subheadline).monospacedDigit()
        if let city = location.city {
          Text(city)
        }
        if let elevation = location.elevation {
          Text("\(Self.formattedElevation(elevation)) Elevation")
            .accessibilityLabel("Elevation \(Self.formattedElevation(elevation, spoken: true))")
        } else {
          Text("Elevation unavailable").foregroundStyle(.primary)
        }
      } else {
        Text(location.approximate ? "Approximate location" : "Location unavailable")
          .foregroundStyle(.primary)
      }
    }
  }

  /// A coordinate component in its visual notation and in words for assistive technologies.
  struct Coordinate {
    let visual: String
    let spoken: String
  }

  private func coordinateText(_ coordinate: Coordinate) -> some View {
    Text(coordinate.visual).accessibilityLabel(coordinate.spoken)
  }

  /// Degrees, minutes and seconds with a hemisphere letter, plus the same value spoken in full.
  static func coordinate(_ degrees: Double, latitude: Bool) -> Coordinate {
    let totalSeconds = Int((abs(degrees) * 3600).rounded())
    let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0)).grouping(
      .never)
    let d = totalSeconds / 3600
    let m = totalSeconds / 60 % 60
    let s = totalSeconds % 60
    let hemisphere =
      latitude
      ? (degrees < 0 ? String(localized: "S") : String(localized: "N"))
      : (degrees < 0 ? String(localized: "W") : String(localized: "E"))
    let hemisphereName =
      latitude ? (degrees < 0 ? "south" : "north") : (degrees < 0 ? "west" : "east")
    let spokenParts = [
      latitude ? "Latitude" : "Longitude",
      "\(d) \(d == 1 ? "degree" : "degrees")",
      "\(m) \(m == 1 ? "minute" : "minutes")",
      "\(s) \(s == 1 ? "second" : "seconds")",
      hemisphereName,
    ]
    return Coordinate(
      visual:
        "\(Double(d).formatted(style))°\(Double(m).formatted(style))′\(Double(s).formatted(style))″ \(hemisphere)",
      spoken: spokenParts.joined(separator: " "))
  }

  /// Rounded elevation in the locale's unit; the spoken form names the unit in full.
  static func formattedElevation(_ meters: Double, spoken: Bool = false) -> String {
    let unit: UnitLength = Locale.current.measurementSystem == .us ? .feet : .meters
    let converted = Measurement(value: meters, unit: UnitLength.meters).converted(to: unit)
    let rounded = converted.value.rounded()
    // Just below sea level rounds to negative zero, which would show as "-0".
    let value = Measurement(value: rounded == 0 ? 0 : rounded, unit: unit)
    let formatter = MeasurementFormatter()
    formatter.unitOptions = .providedUnit
    formatter.unitStyle = spoken ? .long : .medium
    formatter.numberFormatter.maximumFractionDigits = 0
    return formatter.string(from: value)
  }
}

/// The phone's copy for Motion & Fitness access in Settings.
extension MotionAuthorization {
  /// The status beside "Motion & Fitness" in Settings.
  var permissionValue: String {
    switch self {
    case .authorized: "Allowed"
    case .notDetermined: "Not Set"
    case .denied: "Not Allowed"
    case .restricted: "Restricted"
    }
  }

  /// The line beneath "Motion & Fitness" in Settings: what it's for, or what to do to allow it.
  var permissionDetail: String {
    switch self {
    case .authorized: "Helps tell when you’re driving"
    // Says when Compasslet asks, since nothing here asks: only once location is allowed.
    case .notDetermined: "Asked for once location is allowed, away from the car"
    // It can also be off for the whole iPhone, so this doesn't say where.
    case .denied: "Turn on Motion & Fitness in the Settings app"
    case .restricted: "Restricted by this device’s settings or management"
    }
  }
}
