import CompassCore
import SwiftUI

struct AppearanceSettingsView: View {
  private let store = AppearanceStore.shared

  var body: some View {
    Form {
      Section {
        Picker(
          "Theme",
          selection: Binding(
            get: { store.preferences.theme },
            set: { theme in store.update { $0.theme = theme } }
          )
        ) {
          Text("System").tag(AppTheme.system)
          Text("Light").tag(AppTheme.light)
          Text("Dark").tag(AppTheme.dark)
        }
        .pickerStyle(.segmented)
      } header: {
        Text("Theme")
      } footer: {
        Text("Applies to the iPhone app. CarPlay and Live Activity use the system appearance.")
      }
      Section {
        ForEach(AppearanceSurface.allCases, id: \.self) { surface in
          NavigationLink(surface.title) { AppearanceDetailView(surface: surface) }
        }
      } footer: {
        Text("The Compasslet app on CarPlay doesn’t use these settings.")
      }
    }
    .navigationTitle("Appearance")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// One surface's appearance, showing only the settings that surface uses.
struct AppearanceDetailView: View {
  let surface: AppearanceSurface
  private let store = AppearanceStore.shared
  /// When the Live Activity example's sample reading was taken.
  @State private var sampleTime = Date.now.addingTimeInterval(-12)

  private var value: AppearanceValues { store.preferences.values(for: surface) }

  var body: some View {
    Form {
      switch surface {
      case .phone:
        Section("Example") {
          AppearancePreview(appearance: value)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
      case .activity:
        // No header: the card is the first thing on the page, and reads as the Live Activity.
        // Only the Lock Screen card is shown; CarPlay's is the same reading in a smaller card.
        Section {
          LiveActivityExample(
            presentation: .lockScreen,
            state: .init(
              bearing: 45, status: .usable, sampleTime: sampleTime, expiry: nil,
              appearance: value)
          )
          // With no header to say so, VoiceOver reads "Example" before the card's reading.
          .accessibilityElement(children: .combine)
          .accessibilityLabel { reading in
            Text("Example")
            reading
          }
          .frame(maxWidth: .infinity)
          // The example spans the row, as the real banner spans the screen.
          .listRowInsets(.horizontal, 0)
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      }
      Section {
        AppearanceReadoutControl(surface: surface, store: store)
        if surface == .activity, value.readoutMode == .both {
          Picker("When Only One Fits", selection: binding(\.shortReadout)) {
            Text("Direction").tag(ShortReadout.direction)
            Text("Degrees").tag(ShortReadout.degrees)
          }
        }
      } header: {
        Text("Readout")
      } footer: {
        if value.readoutMode == nil {
          Text("The readout is hidden. Choose Direction, Degrees or Both to show it.")
        } else if surface == .activity, value.readoutMode == .both {
          Text("The Dynamic Island has room for only one. Choose which one shows.")
        }
      }
      // The Live Activity reading is always as large as its space allows, so only the in-app
      // compass has a text size.
      if surface == .phone {
        Section {
          Toggle("Use System Text Size", isOn: binding(\.useSystemTextSize))
          if !value.useSystemTextSize {
            VStack(spacing: 8) {
              Text("Custom Text Size")
              Slider(
                value: Binding(
                  get: { Double(value.customTextSize.rawValue) },
                  set: { selection in
                    binding(\.customTextSize).wrappedValue =
                      ReadoutTextSize(rawValue: Int(selection.rounded())) ?? .large
                  }),
                in: 0...Double(ReadoutTextSize.allCases.count - 1), step: 1
              ) {
                Text("Custom Text Size")
              } minimumValueLabel: {
                Text("A").font(.caption).accessibilityHidden(true)
              } maximumValueLabel: {
                Text("A").font(.title2).accessibilityHidden(true)
              }
              .accessibilityValue(value.customTextSize.title)
              Text(value.customTextSize.title).font(.caption).foregroundStyle(.secondary)
              if value.customTextSize.isAccessibilitySize {
                Text("Accessibility Size")
                  .font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
              }
            }
            .frame(maxWidth: .infinity)
          }
        } header: {
          Text("Text Size")
        } footer: {
          Text(
            value.hasReadout
              ? "Changes the compass readout only."
              : "Show a readout to change its text size.")
        }
        .disabled(!value.hasReadout)
      }
      switch surface {
      case .phone:
        Section {
          editorLink(.minorTicks)
          editorLink(.labels)
          editorLink(.rotation)
        } header: {
          Text("Dial")
        }
        Section {
          editorLink(.reduceMotion)
        } header: {
          Text("Reduce Motion")
        } footer: {
          Text(
            "Used when Reduce Motion is on. Choose a text-only reading or a dial with reduced movement."
          )
        }
      case .activity:
        Section {
          Picker("Last Updated", selection: binding(\.lastUpdated)) {
            Text("Hidden").tag(ActivityTimestampMode.hidden)
            Text("Time").tag(ActivityTimestampMode.time)
            Text("Elapsed").tag(ActivityTimestampMode.elapsed)
          }
        } footer: {
          Text("Applies on the Lock Screen, in the Dynamic Island, in CarPlay and on Apple Watch.")
        }
      }
      Section {
        Button("Reset Appearance") {
          store.update { $0.reset(surface) }
        }
      }
    }
    .navigationTitle(surface.title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func editorLink(_ option: AppearanceOption) -> some View {
    NavigationLink {
      AppearanceOptionEditor(option: option, store: store)
    } label: {
      LabeledContent(option.title, value: option.selectionTitle(in: value))
    }
  }

  private func binding<Value>(_ keyPath: WritableKeyPath<AppearanceValues, Value>) -> Binding<Value>
  {
    store.binding(keyPath, for: surface)
  }
}

struct AppearanceReadoutControl: View {
  let surface: AppearanceSurface
  let store: AppearanceStore
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var selection: ReadoutMode? { store.preferences.values(for: surface).readoutMode }

  var body: some View {
    if let selection, !dynamicTypeSize.isAccessibilitySize {
      ViewThatFits(in: .horizontal) {
        ReadoutPickerLayout {
          Picker(
            "Readout",
            selection: Binding(get: { self.selection ?? selection }, set: select)
          ) {
            ForEach(ReadoutMode.allCases, id: \.self) { mode in
              Text(mode.title).tag(mode)
            }
          }
          .pickerStyle(.segmented)
        }
        menu
      }
    } else {
      menu
    }
  }

  private var menu: some View {
    Menu {
      ForEach(ReadoutMode.allCases, id: \.self) { mode in
        Button {
          select(mode)
        } label: {
          if selection == mode {
            Label(mode.title, systemImage: "checkmark")
          } else {
            Text(mode.title)
          }
        }
        .accessibilityAddTraits(selection == mode ? [.isSelected] : [])
      }
    } label: {
      LabeledContent("Readout", value: selection?.title ?? "Choose Readout")
    }
  }

  func select(_ mode: ReadoutMode) {
    store.update { preferences in
      var changed = preferences.values(for: surface)
      changed.setReadoutMode(mode)
      preferences.setValues(changed, for: surface)
    }
  }
}

// Keep the intrinsic width for ViewThatFits, but give the visible picker the full row.
private struct ReadoutPickerLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let picker = subviews.first else { return .zero }
    let ideal = picker.sizeThatFits(.unspecified)
    let width = max(ideal.width, proposal.width ?? ideal.width)
    let size = picker.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    return CGSize(width: width, height: size.height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(
      at: bounds.origin, anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
  }
}

private extension ReadoutMode {
  var title: String {
    switch self {
    case .direction: "Direction"
    case .degrees: "Degrees"
    case .both: "Both"
    }
  }
}

enum AppearanceOption: CaseIterable {
  case minorTicks, labels, rotation, reduceMotion

  var title: String {
    switch self {
    case .minorTicks: "Minor Ticks per Quarter"
    case .labels: "Cardinal Labels"
    case .rotation: "Rotation"
    case .reduceMotion: "With Reduce Motion"
    }
  }

  func selectionTitle(in value: AppearanceValues) -> String {
    switch self {
    case .minorTicks: "\(value.minorTicks.rawValue)"
    case .labels:
      switch value.cardinalLabels {
      case .inside: "Inside"
      case .outside: "Outside"
      case .hidden: "Hidden"
      }
    case .rotation: value.rotation == .dial ? "Rotate Dial" : "Rotate Arrow"
    case .reduceMotion:
      value.reducedMotionDial == .steadyReadout ? "Steady Reading" : "Keep the Dial"
    }
  }
}

/// Edits one choice for the dial, which only the In-App Compass shows.
struct AppearanceOptionEditor: View {
  let option: AppearanceOption
  let store: AppearanceStore

  var value: AppearanceValues { store.preferences.values(for: .phone) }

  var body: some View {
    Form {
      Section {
        AppearancePreview(appearance: value, reduceMotion: option == .reduceMotion)
          .frame(maxWidth: .infinity)
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
      } header: {
        Text("Example")
      } footer: {
        if option == .reduceMotion {
          Text("This example shows Reduce Motion turned on.")
        }
      }
      Section(option.title) {
        switch option {
        case .minorTicks:
          choices(MinorTicks.allCases, keyPath: \.minorTicks)
        case .labels:
          choices(CardinalLabels.allCases, keyPath: \.cardinalLabels)
        case .rotation:
          choices(DialRotation.allCases, keyPath: \.rotation)
        case .reduceMotion:
          choices(ReducedMotionDial.allCases, keyPath: \.reducedMotionDial)
        }
      }
    }
    .navigationTitle(option.title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func choices<Value: Hashable>(
    _ choices: [Value], keyPath: WritableKeyPath<AppearanceValues, Value>
  ) -> some View {
    ForEach(choices, id: \.self) { choice in
      let selected = value[keyPath: keyPath] == choice
      Button {
        binding(keyPath).wrappedValue = choice
      } label: {
        HStack {
          Text(choiceTitle(choice, keyPath: keyPath))
            .foregroundStyle(Color.primary)
          Spacer()
          if selected {
            Image(systemName: "checkmark").accessibilityHidden(true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
  }

  private func choiceTitle<Value>(
    _ choice: Value, keyPath: WritableKeyPath<AppearanceValues, Value>
  ) -> String {
    var candidate = value
    candidate[keyPath: keyPath] = choice
    return option.selectionTitle(in: candidate)
  }

  func binding<Value>(_ keyPath: WritableKeyPath<AppearanceValues, Value>) -> Binding<Value> {
    store.binding(keyPath, for: .phone)
  }
}

/// The In-App Compass as the settings leave it.
struct AppearancePreview: View {
  let appearance: AppearanceValues
  var reduceMotion = false
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var phone: PhoneCompassPresentation {
    PhoneCompassPresentation(appearance: appearance, reduceMotion: reduceMotion)
  }

  private var accessibilityDescription: String {
    var parts = [
      "In-App Compass, magnetic north",
      phone.showsDial ? "Dial visible" : "Dial hidden",
    ]
    if phone.appearance.showDirection { parts.append("northeast") }
    if phone.appearance.showDegrees { parts.append("45 degrees") }
    if !phone.appearance.hasReadout { parts.append("Readout hidden") }
    return parts.joined(separator: ", ")
  }

  var body: some View {
    VStack(spacing: 4) {
      if phone.showsDial {
        CompassDial(bearing: 45, appearance: phone.appearance)
          .frame(height: 180)
      }
      if phone.appearance.hasReadout {
        ViewThatFits(in: .horizontal) {
          PhoneCompassReadout(bearing: 45, appearance: phone.appearance)
          PhoneCompassReadout(bearing: 45, appearance: phone.appearance, maximumTextSize: 40)
        }
        .dynamicTypeSize(appearance.readoutTextSize(system: dynamicTypeSize))
      }
    }
    .padding().frame(maxWidth: 260)
    .exampleCard()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityDescription)
  }
}

/// A Live Activity card in the shape the system gives it, following Apple's Live Activity
/// specifications: the Lock Screen card fills the width it is given (on the Lock Screen, the
/// screen less 22 points) and stays between 84 and 160 points tall, and the CarPlay card is 240 by
/// 78 points, one of CarPlay Dashboard's sizes, growing taller only if even its shrunk status
/// needs more height.
struct LiveActivityExample: View {
  enum Presentation {
    case lockScreen, carPlay
  }

  let presentation: Presentation
  let state: CompassActivityAttributes.ContentState
  var title: String? = nil

  var body: some View {
    VStack(spacing: 8) {
      if let title {
        Text(title).font(.caption).foregroundStyle(.secondary)
      }
      card.exampleCard()
    }
  }

  @ViewBuilder private var card: some View {
    switch presentation {
    case .lockScreen:
      CompassActivityCard(state: state)
    case .carPlay:
      CarPlayCardLayout { CompassActivityCard(state: state, isSmall: true) }
    }
  }
}

/// Lays the small card out at CarPlay's 240 by 78 points, so it picks the layout CarPlay would,
/// and grows taller only when even that layout needs more height.
private struct CarPlayCardLayout: Layout {
  private let size = ProposedViewSize(width: 240, height: 78)

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let measured = subviews.first?.sizeThatFits(size) ?? .zero
    return CGSize(width: 240, height: max(78, measured.height))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(
      at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: size)
  }
}

extension View {
  /// The rounded card each example sits on, outlined so it stands apart from the background.
  fileprivate func exampleCard() -> some View {
    let shape = RoundedRectangle(cornerRadius: 20)
    return background(.background, in: shape)
      .overlay(shape.strokeBorder(Color(uiColor: .separator)))
  }
}

extension AppearanceSurface {
  fileprivate var title: String {
    switch self {
    case .phone: "In-App Compass"
    case .activity: "Live Activity"
    }
  }
}

@MainActor
private extension AppearanceStore {
  func binding<Value>(
    _ keyPath: WritableKeyPath<AppearanceValues, Value>, for surface: AppearanceSurface
  ) -> Binding<Value> {
    Binding(
      get: { self.preferences.values(for: surface)[keyPath: keyPath] },
      set: { newValue in
        var changed = self.preferences.values(for: surface)
        changed[keyPath: keyPath] = newValue
        self.update { $0.setValues(changed, for: surface) }
      })
  }
}
