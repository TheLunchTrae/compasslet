import CompassCore
import SwiftUI

struct LiveActivitySettingsView: View {
  let store: LiveActivitySettingsStore
  @State private var showingAutoStopInfo: Bool
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// `showingAutoStopInfo` opens the screen with the Auto-Stop popover showing, as for a
  /// screenshot.
  init(
    store: LiveActivitySettingsStore = .shared,
    showingAutoStopInfo: Bool = false
  ) {
    self.store = store
    _showingAutoStopInfo = State(initialValue: showingAutoStopInfo)
  }

  var body: some View {
    Form {
      Section {
        choices(LiveActivityUpdateFrequency.allCases, keyPath: \.updateFrequency, title: \.title)
      } header: {
        Text("Update Frequency")
      } footer: {
        Text(
          "How often, at most, the Live Activity gets a new direction. iOS doesn’t always show each update right away."
        )
      }
      Section {
        choices(LiveActivityAutoStop.allCases, keyPath: \.autoStop, title: \.title)
      } header: {
        HStack {
          Text("Auto-Stop")
          Spacer()
          Button {
            showingAutoStopInfo = true
          } label: {
            Image(systemName: "info.circle")
              .frame(minWidth: 44, minHeight: 44)
              .contentShape(Rectangle())
          }
          .foregroundStyle(.tint)
          .accessibilityLabel("About Auto-Stop")
          .popover(isPresented: $showingAutoStopInfo) {
            // Fits the text exactly, and scrolls only at the largest text sizes, where it is
            // taller than the room the popover has.
            ViewThatFits(in: .vertical) {
              autoStopInfo
              ScrollView { autoStopInfo }
            }
            // A fixed width, so the text wraps when the popover measures it.
            .frame(width: 320)
            .presentationCompactAdaptation(.popover)
          }
        }
      } footer: {
        Text(
          "How long the Live Activity keeps going after CarPlay disconnects. Uses location, and more battery, until it ends. 8 hours is the longest iOS allows a Live Activity."
        )
      }
    }
    .navigationTitle("Live Activity")
    .navigationBarTitleDisplayMode(.inline)
  }

  private var autoStopInfo: some View {
    Text(
      "The time starts once CarPlay disconnects and you stop or slow to a crawl, and starts over whenever you drive again. Choose a longer time if the Live Activity ends in heavy traffic or at long stops."
    )
    // The popover is declared in the section header, so it would take the header's style.
    .font(.body)
    .fontWeight(.regular)
    .foregroundStyle(Color.primary)
    .fixedSize(horizontal: false, vertical: true)
    // Clear of the popover's rounded corners, with a little less at the accessibility sizes
    // so long words still fit the fixed width.
    .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 16 : 24)
    .padding(.vertical, 20)
  }

  /// One row per choice, with a checkmark on the selected one, as on the appearance editors.
  private func choices<Value: Hashable>(
    _ choices: [Value], keyPath: WritableKeyPath<LiveActivityPreferences, Value>,
    title: KeyPath<Value, String>
  ) -> some View {
    ForEach(choices, id: \.self) { choice in
      let selected = store.preferences[keyPath: keyPath] == choice
      Button {
        store.update { $0[keyPath: keyPath] = choice }
      } label: {
        HStack {
          Text(choice[keyPath: title])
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
}

extension LiveActivityUpdateFrequency {
  var title: String {
    switch self {
    case .everySecond: "Every Second"
    case .everyFiveSeconds: "Every 5 Seconds"
    case .everyFifteenSeconds: "Every 15 Seconds"
    }
  }
}

extension LiveActivityAutoStop {
  var title: String {
    switch self {
    case .oneMinute: "1 Minute"
    case .fiveMinutes: "5 Minutes"
    case .fifteenMinutes: "15 Minutes"
    case .never: "Never"
    }
  }
}
