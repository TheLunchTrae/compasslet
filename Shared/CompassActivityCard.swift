import CompassCore
import SwiftUI
import UIKit

/// The Live Activity's text sizes, used in place of the system's everywhere it shows, so its
/// layout depends only on the space it has. Its readings are as large as that space allows, and
/// its other text as large as it can be without taking room from them.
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

/// The Live Activity on the Lock Screen and in CarPlay: the reading on one line, with Last Updated
/// beneath it. The Lock Screen card shows the reading as large as fits and stays within the 84 to
/// 160 point height Apple allows; the small card fills the size CarPlay gives it.
struct CompassActivityCard: View {
  let state: CompassActivityAttributes.ContentState
  var isStale = false
  var isSmall = false

  /// The Lock Screen card's space between its edges and its text.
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

  /// A reading is sized to leave room for its line beneath it: on the Lock Screen within 160
  /// points, so it always shows it, and in CarPlay within the card's height, unless even the
  /// smallest reading leaves no room. A status has no line beneath it and is centered on its own,
  /// with diagnostic times beneath it on the Lock Screen when they fit, so the Lock Screen card
  /// never grows past 160 points and the CarPlay card never outgrows the size CarPlay gives it.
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

  /// The Lock Screen reading with its Last Updated line directly beneath it, where it is sized to
  /// leave room for it. Diagnostic times go beneath that when they fit too, and otherwise go.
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

  /// A Lock Screen reading is as large as fits, at one size for every direction (see
  /// `ActivityReading`); a CarPlay reading is laid out by `CarPlayReading` instead. Status text
  /// wraps to a second line before it shrinks: on the Lock Screen to no less than 80%, and in
  /// CarPlay to no less than 40%, so two lines still fit its smallest card.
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

  /// The height a Lock Screen reading may take, which leaves room in 160 points for the caption
  /// lines shown beneath it: Last Updated, and any diagnostic times.
  private func readingMaximumHeight(diagnosticLines: Int) -> CGFloat {
    let insets = Self.lockScreenInsets.top + Self.lockScreenInsets.bottom
    let line = timestampMode == .hidden ? 0 : LiveActivityTextSize.lockScreenLine.captionHeight
    let diagnostics = CGFloat(diagnosticLines) * LiveActivityTextSize.standard.captionHeight
    return LockScreenHeight.heights.upperBound - insets - line - diagnostics
  }

  /// How far a status may shrink.
  static let lockScreenStatusScale: CGFloat = 0.8
  static let carPlayStatusScale: CGFloat = 0.4

  /// How far the Last Updated line may shrink. At the largest accessibility text size with Bold
  /// Text, the shortest line with a 12-hour time needed about 80% to fit the 270-point card a
  /// 375-point iPhone shows with Display Zoom; at the Lock Screen line's smaller text size it
  /// needs less, so 70% leaves ample margin.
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

  /// The Lock Screen card is see-through, and the system secondary colour is too faint over a
  /// bright wallpaper, so its secondary text is the primary colour at reduced opacity.
  private var secondaryStyle: AnyShapeStyle {
    if isSmall { return AnyShapeStyle(HierarchicalShapeStyle.secondary) }
    let opacity = LockScreenBackdrop.secondaryTextOpacity
    return AnyShapeStyle(HierarchicalShapeStyle.primary.opacity(opacity))
  }
}

/// A Live Activity reading on one line at one size for every direction, so it never grows or
/// shrinks as the travel direction changes: the largest size at which its characters fit
/// `maximumHeight` and the widest reading the appearance's fields can show fits the line. The
/// text size doesn't change it, since the reading is already as large as its space allows. On a
/// line too narrow even for `minimumSize`, the reading drops to a shorter form, the field the
/// appearance's When Only One Fits setting keeps first.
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

  /// The sizes tried, largest first.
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

/// The CarPlay reading as large as the card allows, at one size for every direction, with its
/// Last Updated line beneath it. When even the smallest reading would leave no room for the line,
/// as on a shorter card, the reading goes alone and fills the height. The smallest reading is the
/// Title 2 size the card has always used; on a line too narrow for it, the reading drops to its
/// shorter form.
struct CarPlayReading<Line: View>: View {
  let presentation: CompassActivityReading
  /// The card's size inside its insets.
  let size: CGSize
  let showsTimestamp: Bool
  @ViewBuilder let line: Line

  /// The height the reading may take, and whether its line fits beneath it.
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
  /// The system font for a text style at this text size.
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

/// The system advances the timer without requiring new ActivityKit updates.
struct ActivityTimestamp: View {
  let sample: Date
  let mode: ActivityTimestampMode

  /// How long the elapsed timer counts: a Live Activity stays on the Lock Screen for at most 12
  /// hours, 8 while it runs and 4 after it ends.
  static let longestElapsed: TimeInterval = 12 * 60 * 60
  /// The widest the elapsed timer gets: it stops at `longestElapsed`, and the digits are
  /// monospaced.
  static let widestTimer = "00:00:00"

  /// The span the elapsed timer counts through. It ends, unlike one counting toward
  /// `Date.distantFuture`, so the timer never shows more than `widestTimer` leaves room for.
  static func elapsedInterval(since sample: Date) -> ClosedRange<Date> {
    sample...sample.addingTimeInterval(longestElapsed)
  }

  var body: some View {
    switch mode {
    case .hidden:
      EmptyView()
    case .time:
      // With Display Zoom a 375-point iPhone's card is only 270 points wide, which can be too
      // narrow for the full line even at its smallest scale.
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

  /// The system advances the timer without a new layout, so the line is laid out with the widest
  /// the timer can grow to, and a label chosen for "0:12" still fits at "12:00:00". The visible
  /// line is drawn over that space and never sizes it: in a widget, timer text expands to fill
  /// whatever width it's offered, so Apple recommends constraining it and aligning it with
  /// `multilineTextAlignment`. The label and timer are one text, so they're centered together,
  /// as the Last Updated time is.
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
