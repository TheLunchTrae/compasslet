import CompassCore
import SwiftUI
import UIKit

/// Used in place of the system text size everywhere the Live Activity shows, so its layout
/// depends only on the space it has.
enum LiveActivityTextSize {
  /// The largest standard size: CarPlay's Last Updated line at this size still leaves a reading
  /// of both fields its full size, and the Dynamic Island's fixed bounds fit it.
  static let standard = DynamicTypeSize.xxxLarge
  /// The Lock Screen card has more room for its Last Updated line: at this size it still leaves a
  /// reading of both fields its full size.
  static let lockScreenLine = DynamicTypeSize.accessibility3
  /// A status on the Lock Screen or in CarPlay has the card to itself, so it uses the largest
  /// size there is and shrinks to fit the card in two lines.
  static let status = DynamicTypeSize.accessibility5
}

/// The Live Activity on the Lock Screen and, when `isSmall`, in CarPlay and the Smart Stack.
struct CompassActivityCard: View {
  let state: CompassActivityAttributes.ContentState
  var isStale = false
  var isSmall = false

  static let lockScreenInsets = EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)

  private var presentation: CompassActivityReading {
    CompassActivityReading(state: state, isStale: isStale)
  }

  private var timestampMode: ActivityTimestampMode { presentation.appearance.lastUpdated }

  var body: some View {
    Group {
      if isSmall {
        layouts
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        LockScreenHeight {
          layouts
            .padding(Self.lockScreenInsets)
            .frame(maxWidth: .infinity)
        }
      }
    }
    .dynamicTypeSize(LiveActivityTextSize.standard)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(CompassActivityView.accessibilitySummary(state: state, isStale: isStale))
  }

  @ViewBuilder private var layouts: some View {
    if presentation.reading != nil {
      if isSmall {
        GeometryReader { geometry in
          CarPlayReading(
            presentation: presentation, size: geometry.size,
            showsTimestamp: timestampMode != .hidden
          ) {
            secondaryLine
          }
          .frame(width: geometry.size.width, height: geometry.size.height)
        }
      } else {
        lockScreenReading
      }
    } else {
      ViewThatFits(in: .vertical) {
        if !isSmall, let update = state.debugUpdateTime {
          VStack(spacing: 2) {
            readout()
            diagnostics(update: update)
          }
          .fixedSize(horizontal: false, vertical: true)
        }
        // CarPlay's card has a fixed height, so a status there shrinks to fit it rather than
        // growing past it.
        if isSmall {
          readout()
        } else {
          readout().fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  private var lockScreenReading: some View {
    ViewThatFits(in: .vertical) {
      if let update = state.debugUpdateTime {
        VStack(spacing: 2) {
          readingWithLine(diagnosticLines: state.sampleTime == nil ? 1 : 2)
          diagnostics(update: update)
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      // The last choice, so it shows even if it doesn't fit.
      readingWithLine(diagnosticLines: 0).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func readingWithLine(diagnosticLines: Int) -> some View {
    VStack(spacing: 2) {
      readout(diagnosticLines: diagnosticLines)
      if timestampMode != .hidden {
        secondaryLine.dynamicTypeSize(LiveActivityTextSize.lockScreenLine)
      }
    }
  }

  private func diagnostics(update: Date) -> some View {
    VStack(spacing: 2) {
      Text("Update \(update, format: .dateTime.hour().minute().second())")
      if let sample = state.sampleTime {
        Text("Sample \(sample, format: .dateTime.hour().minute().second())")
      }
    }
    .font(.caption2).foregroundStyle(secondaryStyle).monospacedDigit()
    .lineLimit(1).minimumScaleFactor(0.85)
  }

  private func readout(diagnosticLines: Int = 0) -> some View {
    Group {
      if presentation.reading == nil {
        Text(presentation.status)
          .font(.title2.weight(.semibold))
          .multilineTextAlignment(.center)
          .lineLimit(2)
          .minimumScaleFactor(isSmall ? Self.carPlayStatusScale : Self.lockScreenStatusScale)
          .dynamicTypeSize(LiveActivityTextSize.status)
      } else {
        ActivityReading(
          presentation: presentation,
          maximumHeight: readingMaximumHeight(diagnosticLines: diagnosticLines))
      }
    }
    .frame(maxWidth: .infinity)
    .contentTransition(.identity)
  }

  /// Leaves room in 160 points for the caption lines beneath the reading.
  private func readingMaximumHeight(diagnosticLines: Int) -> CGFloat {
    let insets = Self.lockScreenInsets.top + Self.lockScreenInsets.bottom
    let line = timestampMode == .hidden ? 0 : LiveActivityTextSize.lockScreenLine.captionHeight
    let diagnostics = CGFloat(diagnosticLines) * LiveActivityTextSize.standard.captionHeight
    return LockScreenHeight.heights.upperBound - insets - line - diagnostics
  }

  static let lockScreenStatusScale: CGFloat = 0.8
  /// Smaller than on the Lock Screen, so two lines still fit CarPlay's smallest card.
  static let carPlayStatusScale: CGFloat = 0.4

  /// Lets the shortest line fit the narrowest card, whose line is 270 points wide on a 375-point
  /// iPhone with Display Zoom.
  static let captionScale: CGFloat = 0.7

  private var secondaryLine: some View {
    Group {
      if timestampMode != .hidden, presentation.reading != nil, let sample = state.sampleTime {
        ActivityTimestamp(sample: sample, mode: timestampMode)
      }
    }
    .font(.caption2).foregroundStyle(secondaryStyle).monospacedDigit()
    .lineLimit(1).minimumScaleFactor(Self.captionScale)
  }

  private var secondaryStyle: AnyShapeStyle {
    if isSmall { return AnyShapeStyle(HierarchicalShapeStyle.secondary) }
    let opacity = LockScreenBackdrop.secondaryTextOpacity
    return AnyShapeStyle(HierarchicalShapeStyle.primary.opacity(opacity))
  }
}

/// A Live Activity reading at one size for every direction, so it doesn't jump as the vehicle
/// turns: the largest at which its characters fit `maximumHeight` and the widest reading the
/// appearance's fields can show fits the line.
struct ActivityReading: View {
  let presentation: CompassActivityReading
  let maximumHeight: CGFloat
  var minimumSize: CGFloat = 34

  /// A line's height as a multiple of its font size, with a little margin over the system font's.
  static let lineHeight: CGFloat = 1.22
  /// The height of capitals and digits as a multiple of the font size, about 0.7, with a little
  /// margin. A reading has no other characters, so the rest of its line's height is blank, and a
  /// reading short of height gives that up before it gets smaller.
  static let characterHeight: CGFloat = 0.8
  /// The step between the sizes tried, small enough that the chosen size nearly fills the line.
  static let sizeStep: CGFloat = 2
  /// Larger than any iPhone's line allows when it shows both fields, so fewer sizes are tried.
  static let largestSizeForBothFields: CGFloat = 96

  private var maximumSize: CGFloat {
    let size = maximumHeight / Self.characterHeight
    return presentation.appearance.readoutMode == .both
      ? min(size, Self.largestSizeForBothFields) : size
  }

  static func sizes(minimum: CGFloat, maximum: CGFloat) -> [CGFloat] {
    let largest = max(minimum, maximum.rounded(.down))
    var sizes = Array(stride(from: largest, through: minimum, by: -sizeStep))
    // The step can pass over the minimum; it's always tried before the shorter form.
    if sizes.last != minimum { sizes.append(minimum) }
    return sizes
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      ForEach(Self.sizes(minimum: minimumSize, maximum: maximumSize), id: \.self) { size in
        // The widest reading, hidden and flat, sets the line's width at this size, so the size
        // chosen fits every direction, not just the one shown.
        VStack(spacing: 0) {
          text(presentation.bearing, size: size)
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: size * Self.lineHeight > maximumHeight ? maximumHeight : nil)
          text(presentation.widestBearing, size: size).fixedSize().hidden().frame(height: 0)
        }
      }
      ForEach(Array(presentation.bearingCandidates.dropFirst()), id: \.self) { candidate in
        text(candidate, size: minimumSize).minimumScaleFactor(0.8)
      }
    }
    .contentTransition(.identity)
  }

  private func text(_ text: String, size: CGFloat) -> some View {
    Text(verbatim: text)
      .font(.system(size: size, weight: .semibold)).monospacedDigit()
      .lineLimit(1)
  }
}

/// The CarPlay reading at one size for every direction. When even its smallest size leaves no room
/// for the Last Updated line, the reading goes alone and fills the height.
struct CarPlayReading<Line: View>: View {
  let presentation: CompassActivityReading
  /// The card's size inside its insets.
  let size: CGSize
  let showsTimestamp: Bool
  @ViewBuilder let line: Line

  struct Sizing: Equatable {
    var readingHeight: CGFloat
    var showsLine: Bool
  }

  static var minimumSize: CGFloat { DynamicTypeSize.large.font(for: .title2).pointSize }

  static func sizing(height: CGFloat, showsTimestamp: Bool) -> Sizing {
    let withLine = height - LiveActivityTextSize.standard.captionHeight
    let showsLine = showsTimestamp && withLine >= minimumSize * ActivityReading.lineHeight
    return Sizing(readingHeight: showsLine ? withLine : height, showsLine: showsLine)
  }

  var body: some View {
    let sizing = Self.sizing(height: size.height, showsTimestamp: showsTimestamp)
    VStack(spacing: 2) {
      ActivityReading(
        presentation: presentation,
        maximumHeight: sizing.readingHeight,
        minimumSize: Self.minimumSize
      )
      if sizing.showsLine {
        line.dynamicTypeSize(LiveActivityTextSize.standard)
      }
    }
  }
}

extension CompassActivityReading {
  /// The widest reading the appearance's fields can show, for sizing a reading once for every
  /// direction: "NW" is the widest point, and monospaced digits make every three-digit angle as
  /// wide as any other.
  var widestBearing: String {
    [
      appearance.showDirection ? Self.widestPoint.abbreviation : nil,
      appearance.showDegrees ? "000°" : nil,
    ].compactMap { $0 }.joined(separator: " ")
  }

  static let widestPoint = CompassPoint.northwest
}

extension DynamicTypeSize {
  func font(for style: UIFont.TextStyle) -> UIFont {
    UIFont.preferredFont(
      forTextStyle: style,
      compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(self)))
  }

  /// The height a caption line takes beneath a reading at this text size, with the space above
  /// it. Rounded up, since text is laid out to whole pixels, which can be taller than its font's
  /// line height.
  fileprivate var captionHeight: CGFloat { font(for: .caption2).lineHeight.rounded(.up) + 2 }
}

extension View {
  /// Puts the see-through Lock Screen backdrop behind the card when `isActive`.
  func lockScreenBackdrop(isActive: Bool) -> some View {
    modifier(LockScreenBackdropModifier(isActive: isActive))
  }
}

/// Tints the Lock Screen card black in the dark look and white in the light look, so the
/// wallpaper shows through. Drawn by the card rather than with the system's background tint,
/// so it changes with the text colours whenever the Lock Screen changes the card's look.
struct LockScreenBackdropModifier: ViewModifier {
  let isActive: Bool
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  func body(content: Content) -> some View {
    let opacity = LockScreenBackdrop.opacity(
      reduceTransparency: reduceTransparency, increaseContrast: contrast == .increased)
    let tint = colorScheme == .dark ? Color.black : Color.white
    content.background(isActive ? tint.opacity(opacity) : Color.clear)
  }
}

/// Lays the Lock Screen card out within the 84 to 160 point height Apple allows a Lock Screen
/// Live Activity: the card picks its layout for at most 160 points, so the system never clips it.
struct LockScreenHeight: Layout {
  static let heights: ClosedRange<CGFloat> = 84...160

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let measured =
      subviews.first?.sizeThatFits(.init(width: proposal.width, height: Self.heights.upperBound))
      ?? .zero
    // Not capped at 160 points, so a layout that overflowed would show (and fail the tests)
    // rather than be hidden here; the system would clip it.
    return CGSize(
      width: proposal.width ?? measured.width,
      height: max(measured.height, Self.heights.lowerBound))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(
      at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
      proposal: .init(width: bounds.width, height: min(bounds.height, Self.heights.upperBound)))
  }
}

struct CompassActivityView: View {
  let state: CompassActivityAttributes.ContentState
  var isStale = false

  /// The height of the reading in the expanded Dynamic Island, whose regions have fixed bounds.
  static let maximumReadingHeight: CGFloat = 52

  /// One spoken description for every presentation, so a retained reading is only ever
  /// announced as recorded travel when one is actually shown.
  static func accessibilitySummary(state: CompassActivityAttributes.ContentState, isStale: Bool)
    -> Text
  {
    let presentation = CompassActivityReading(state: state, isStale: isStale)
    let summary: Text
    if presentation.reading != nil, let sample = state.sampleTime {
      summary = Text("\(presentation.spokenDescription), updated \(sample, style: .time).")
    } else {
      summary = Text("\(presentation.spokenDescription).")
    }
    guard let update = state.debugUpdateTime else { return summary }
    let debug = Text("\(summary) Update \(update, format: .dateTime.hour().minute().second()).")
    guard let sample = state.sampleTime else { return debug }
    return Text("\(debug) Sample \(sample, format: .dateTime.hour().minute().second()).")
  }

  var body: some View {
    let presentation = CompassActivityReading(state: state, isStale: isStale)
    VStack(spacing: 4) {
      if presentation.reading != nil {
        ActivityReading(
          presentation: presentation, maximumHeight: Self.maximumReadingHeight, minimumSize: 28
        )
      } else {
        Text("—").font(.title.bold())
      }
      if presentation.reading != nil, let sample = state.sampleTime {
        ActivityTimestamp(sample: sample, mode: presentation.appearance.lastUpdated)
          .font(.caption2).foregroundStyle(.secondary)
      }
      if isStale || state.status != .usable {
        Text(presentation.status).font(.title3).lineLimit(1).minimumScaleFactor(0.7)
      }
      if let update = state.debugUpdateTime {
        VStack(spacing: 2) {
          Text("Update \(update, format: .dateTime.hour().minute().second())")
          if let sample = state.sampleTime {
            Text("Sample \(sample, format: .dateTime.hour().minute().second())")
          }
        }
        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .dynamicTypeSize(LiveActivityTextSize.standard)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.accessibilitySummary(state: state, isStale: isStale))
  }
}

struct ActivityTimestamp: View {
  let sample: Date
  let mode: ActivityTimestampMode

  /// How long the elapsed timer counts: a Live Activity stays on the Lock Screen for at most 12
  /// hours, 8 while it runs and 4 after it ends.
  static let longestElapsed: TimeInterval = 12 * 60 * 60
  /// The widest the elapsed timer gets: it stops at `longestElapsed`, and the digits are
  /// monospaced.
  static let widestTimer = "00:00:00"

  static func elapsedInterval(since sample: Date) -> ClosedRange<Date> {
    sample...sample.addingTimeInterval(longestElapsed)
  }

  var body: some View {
    switch mode {
    case .hidden:
      EmptyView()
    case .time:
      // With Display Zoom a 375-point iPhone's card line is only 270 points wide, which can be
      // too narrow for the full line even at its smallest scale.
      ViewThatFits(in: .horizontal) {
        Text("Last Updated \(sample, style: .time)")
        Text("Updated \(sample, style: .time)")
      }
    case .elapsed:
      // The timer keeps its full size, so when the line is too wide the label shortens and
      // then goes, rather than shrinking beside it.
      ViewThatFits(in: .horizontal) {
        elapsed { Text("Last Updated \($0)") }
        elapsed { Text("Updated \($0)") }
        elapsed { $0 }
      }
    }
  }

  /// Laid out with the widest timer, since the system advances it without a new layout. The visible
  /// line is a centered overlay, because timer text in a widget fills whatever width it's offered.
  private func elapsed(_ line: (Text) -> Text) -> some View {
    let timer = Text(timerInterval: Self.elapsedInterval(since: sample), countsDown: false)
    let timerLine = line(timer.monospacedDigit())
    return line(Text(verbatim: Self.widestTimer).monospacedDigit()).fixedSize().hidden()
      .overlay {
        timerLine
          .multilineTextAlignment(.center)
          // Its space already fits its widest time, and timer text that may shrink has been
          // reported to draw nothing in widgets.
          .minimumScaleFactor(1)
      }
  }
}
