import Foundation

/// The iPhone app's color scheme; system-owned surfaces keep their host appearance.
public enum AppTheme: String, CaseIterable, Codable, Sendable {
  case system, light, dark
}

public enum AppearanceSurface: String, CaseIterable, Codable, Sendable {
  case phone, activity
}

public enum CardinalLabels: String, CaseIterable, Codable, Sendable {
  case inside, outside, hidden
}

public enum DialRotation: String, CaseIterable, Codable, Sendable {
  case dial, arrow
}

public enum ReducedMotionDial: String, CaseIterable, Codable, Sendable {
  case steadyReadout
  case rotatingDial
}

/// Number of interior marks between adjacent cardinal major ticks.
public enum MinorTicks: Int, CaseIterable, Codable, Sendable {
  case none = 0, five = 5, eight = 8, seventeen = 17

  public var angles: [Double] {
    (0..<(4 * (rawValue + 1))).map { Double($0) * 90 / Double(rawValue + 1) }
  }
}

/// Raw values are saved and are the slider's positions, so keep them in ascending size order.
public enum ReadoutTextSize: Int, CaseIterable, Codable, Sendable {
  case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
  case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

  public var isAccessibilitySize: Bool { rawValue > Self.xxxLarge.rawValue }
}

public enum ReadoutMode: CaseIterable, Sendable {
  case direction, degrees, both
}

/// The one field a Live Activity keeps when its direction and degrees don't fit together.
public enum ShortReadout: String, CaseIterable, Codable, Sendable {
  case degrees, direction
}

public enum ActivityTimestampMode: String, CaseIterable, Codable, Sendable {
  case hidden, time, elapsed
}

public struct AppearanceValues: Codable, Hashable, Sendable {
  public var showDirection = true
  public var showDegrees = true
  /// Only the in-app compass uses the text size.
  public var useSystemTextSize = true
  public var customTextSize: ReadoutTextSize = .large
  public var minorTicks: MinorTicks = .seventeen
  public var cardinalLabels: CardinalLabels = .inside
  public var rotation: DialRotation = .dial
  public var reducedMotionDial: ReducedMotionDial = .steadyReadout

  public var lastUpdated: ActivityTimestampMode = .time
  public var shortReadout: ShortReadout = .degrees

  public init() {}

  private enum CodingKeys: String, CodingKey {
    case showDirection, showDegrees, useSystemTextSize, customTextSize, minorTicks
    case cardinalLabels = "labels"
    case rotation, reducedMotionDial
    /// The key 1.0.0 saved the Lock Screen choice under.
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

public struct AppearancePreferences: Codable, Hashable, Sendable {
  public var theme: AppTheme = .system
  private var phone = AppearanceValues()
  private var activity = AppearanceValues()

  public init() {}

  private enum CodingKeys: String, CodingKey { case phone, activity, theme }

  /// Earlier versions saved shared values that a surface followed until it stored its own.
  private enum EarlierCodingKeys: String, CodingKey { case global }

  /// An unknown theme follows the system without discarding the rest.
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

  public mutating func reset(_ surface: AppearanceSurface) {
    setValues(AppearanceValues(), for: surface)
  }

  public static func decode(_ data: Data?) -> Self {
    guard let data, let preferences = try? JSONDecoder().decode(Self.self, from: data) else {
      return Self()
    }
    return preferences
  }
}

public struct PhoneCompassPresentation: Equatable, Sendable {
  public let showsDial: Bool
  public let appearance: AppearanceValues

  public init(appearance: AppearanceValues, reduceMotion: Bool) {
    showsDial = !(reduceMotion && appearance.reducedMotionDial == .steadyReadout)
    self.appearance = showsDial ? appearance : appearance.requiringReadout()
  }
}
