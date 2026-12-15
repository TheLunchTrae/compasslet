import Foundation

/// The iPhone app's color scheme; system-owned surfaces keep their host appearance.
public enum AppTheme: String, CaseIterable, Codable, Sendable {
  case system, light, dark
}

/// Presentations that each keep their own appearance values.
public enum AppearanceSurface: String, CaseIterable, Codable, Sendable {
  case phone, activity
}

/// Position of the four cardinal rim labels, independent of center text.
public enum CardinalLabels: String, CaseIterable, Codable, Sendable {
  case inside, outside, hidden
}

/// Which part of the dial follows the current bearing.
public enum DialRotation: String, CaseIterable, Codable, Sendable {
  case dial, arrow
}

/// How a rotating dial behaves while the system Reduce Motion setting is on.
public enum ReducedMotionDial: String, CaseIterable, Codable, Sendable {
  /// Replace the dial with a steady text reading that keeps direction and degrees current.
  case steadyReadout
  /// Keep the dial; the phone then moves it in steps of a few degrees instead of continuously,
  /// so a settled reading can differ from the sensor by up to one step.
  case rotatingDial
}

/// Number of interior marks between adjacent cardinal major ticks.
public enum MinorTicks: Int, CaseIterable, Codable, Sendable {
  case none = 0, five = 5, eight = 8, seventeen = 17

  /// Four major ticks, with the selected number of interior marks in each quarter.
  public var angles: [Double] {
    (0..<(4 * (rawValue + 1))).map { Double($0) * 90 / Double(rawValue + 1) }
  }
}

/// The twelve Dynamic Type categories available for a custom readout size, in ascending order.
///
/// Raw values are stable storage identifiers; the five accessibility categories extend the
/// original seven standard categories so saved choices keep their meaning.
public enum ReadoutTextSize: Int, CaseIterable, Codable, Sendable {
  case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
  case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

  public var isAccessibilitySize: Bool { rawValue > Self.xxxLarge.rawValue }
}

/// The supported choices when selecting a visible compass readout.
public enum ReadoutMode: CaseIterable, Sendable {
  case direction, degrees, both
}

/// The one field a Live Activity keeps when its direction and degrees don't fit together.
public enum ShortReadout: String, CaseIterable, Codable, Sendable {
  case degrees, direction
}

/// How the last recorded travel sample is dated on a Live Activity.
public enum ActivityTimestampMode: String, CaseIterable, Codable, Sendable {
  case hidden, time, elapsed
}

/// Display-only choices; never contains sensor samples or validity timestamps.
public struct AppearanceValues: Codable, Hashable, Sendable {
  public var showDirection = true
  public var showDegrees = true
  /// Follows the presentation environment's Dynamic Type category when enabled. Only the in-app
  /// compass uses the text size: a Live Activity reading is always as large as fits.
  public var useSystemTextSize = true
  /// Readout-only category used when system sizing is disabled.
  public var customTextSize: ReadoutTextSize = .large
  public var minorTicks: MinorTicks = .seventeen
  public var cardinalLabels: CardinalLabels = .inside
  public var rotation: DialRotation = .dial
  public var reducedMotionDial: ReducedMotionDial = .steadyReadout

  /// How every Live Activity card dates its reading: the Lock Screen, the Dynamic Island, CarPlay
  /// and the Apple Watch Smart Stack.
  public var lastUpdated: ActivityTimestampMode = .time
  /// The field a Live Activity keeps when both are shown and they don't fit together.
  public var shortReadout: ShortReadout = .degrees

  public init() {}

  private enum CodingKeys: String, CodingKey {
    case showDirection, showDegrees, useSystemTextSize, customTextSize, minorTicks
    case cardinalLabels = "labels"
    case rotation, reducedMotionDial
    /// Saved under the Lock Screen's key from when the Lock Screen and CarPlay each had a choice.
    /// The Lock Screen's is the one kept; CarPlay's, saved as `smallActivityTimestamp`, is not read.
    case lastUpdated = "lockScreenTimestamp"
    case shortReadout
  }

  /// Decodes saved values, keeping the standard choice for keys an earlier version did not store.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let standard = Self()
    lastUpdated =
      try values.decodeIfPresent(ActivityTimestampMode.self, forKey: .lastUpdated)
      ?? standard.lastUpdated
    shortReadout =
      try values.decodeIfPresent(ShortReadout.self, forKey: .shortReadout) ?? standard.shortReadout
    showDirection =
      try values.decodeIfPresent(Bool.self, forKey: .showDirection) ?? standard.showDirection
    showDegrees =
      try values.decodeIfPresent(Bool.self, forKey: .showDegrees) ?? standard.showDegrees
    useSystemTextSize =
      try values.decodeIfPresent(Bool.self, forKey: .useSystemTextSize)
      ?? standard.useSystemTextSize
    customTextSize =
      try values.decodeIfPresent(ReadoutTextSize.self, forKey: .customTextSize)
      ?? standard.customTextSize
    minorTicks =
      try values.decodeIfPresent(MinorTicks.self, forKey: .minorTicks) ?? standard.minorTicks
    cardinalLabels =
      try values.decodeIfPresent(CardinalLabels.self, forKey: .cardinalLabels)
      ?? standard.cardinalLabels
    rotation = try values.decodeIfPresent(DialRotation.self, forKey: .rotation) ?? standard.rotation
    reducedMotionDial =
      try values.decodeIfPresent(ReducedMotionDial.self, forKey: .reducedMotionDial)
      ?? standard.reducedMotionDial
  }

  public var hasReadout: Bool { showDirection || showDegrees }

  /// A hidden legacy phone readout has no selected visible mode.
  public var readoutMode: ReadoutMode? {
    switch (showDirection, showDegrees) {
    case (true, false): .direction
    case (false, true): .degrees
    case (true, true): .both
    case (false, false): nil
    }
  }

  /// Sets both readout fields together, preserving unrelated appearance choices.
  public mutating func setReadoutMode(_ mode: ReadoutMode) {
    showDirection = mode != .degrees
    showDegrees = mode != .direction
  }

  /// Recovers direction-only presentation if both fields were disabled.
  public func requiringReadout() -> Self {
    var value = self
    if !value.hasReadout { value.showDirection = true }
    return value
  }
}

/// The app's theme and one complete set of values for each surface.
public struct AppearancePreferences: Codable, Hashable, Sendable {
  /// App-wide theme, independent of each surface's dial and readout choices.
  public var theme: AppTheme = .system
  private var phone = AppearanceValues()
  private var activity = AppearanceValues()

  public init() {}

  private enum CodingKeys: String, CodingKey { case phone, activity, theme }

  /// Earlier versions saved shared values that a surface followed until it stored its own.
  private enum EarlierCodingKeys: String, CodingKey { case global }

  /// A surface saved without its own values takes the shared values an earlier version saved, so
  /// it looks as it did. An unknown theme follows the system without discarding the rest.
  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let shared =
      try decoder.container(keyedBy: EarlierCodingKeys.self)
      .decodeIfPresent(AppearanceValues.self, forKey: .global)?.requiringReadout()
      ?? AppearanceValues()
    phone = try values.decodeIfPresent(AppearanceValues.self, forKey: .phone) ?? shared
    activity =
      (try values.decodeIfPresent(AppearanceValues.self, forKey: .activity) ?? shared)
      .requiringReadout()
    let storedTheme = try values.decodeIfPresent(String.self, forKey: .theme)
    theme = storedTheme.flatMap(AppTheme.init(rawValue:)) ?? .system
  }

  public func values(for surface: AppearanceSurface) -> AppearanceValues {
    switch surface {
    case .phone: phone
    case .activity: activity
    }
  }

  /// Stores a surface's values, keeping a reading on the text-only Live Activity.
  public mutating func setValues(_ value: AppearanceValues, for surface: AppearanceSurface) {
    switch surface {
    case .phone: phone = value
    case .activity: activity = value.requiringReadout()
    }
  }

  /// Returns a surface to the standard values, leaving the other surface and the theme alone.
  public mutating func reset(_ surface: AppearanceSurface) {
    setValues(AppearanceValues(), for: surface)
  }

  /// Loads persisted choices, recovering safely from unsupported or corrupt data.
  public static func decode(_ data: Data?) -> Self {
    guard let data, let preferences = try? JSONDecoder().decode(Self.self, from: data) else {
      return Self()
    }
    return preferences
  }
}

/// Resolves the visible phone content without changing the stored appearance.
public struct PhoneCompassPresentation: Equatable, Sendable {
  /// Whether the dial remains visible in this presentation.
  public let showsDial: Bool
  /// Readout choices, including the direction fallback when the dial is hidden.
  public let appearance: AppearanceValues

  /// Resolves actual or simulated Reduce Motion without mutating preferences.
  public init(appearance: AppearanceValues, reduceMotion: Bool) {
    showsDial = !(reduceMotion && appearance.reducedMotionDial == .steadyReadout)
    self.appearance = showsDial ? appearance : appearance.requiringReadout()
  }
}
