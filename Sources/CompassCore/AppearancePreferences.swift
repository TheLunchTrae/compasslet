import Foundation

/// The iPhone app's color scheme; system-owned surfaces keep their host appearance.
public enum AppTheme: String, CaseIterable, Codable, Sendable {
  case system, light, dark
}

public enum AppearanceSurface: CaseIterable, Sendable {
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
public enum ShortReadout: String, Codable, Sendable {
  case degrees, direction
}

public enum ActivityTimestampMode: String, Codable, Sendable {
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
    func saved<Value: Decodable>(_ key: CodingKeys, _ standard: Value) throws -> Value {
      try values.decodeIfPresent(Value.self, forKey: key) ?? standard
    }
    showDirection = try saved(.showDirection, showDirection)
    showDegrees = try saved(.showDegrees, showDegrees)
    useSystemTextSize = try saved(.useSystemTextSize, useSystemTextSize)
    customTextSize = try saved(.customTextSize, customTextSize)
    minorTicks = try saved(.minorTicks, minorTicks)
    cardinalLabels = try saved(.cardinalLabels, cardinalLabels)
    rotation = try saved(.rotation, rotation)
    reducedMotionDial = try saved(.reducedMotionDial, reducedMotionDial)
    lastUpdated = try saved(.lastUpdated, lastUpdated)
    shortReadout = try saved(.shortReadout, shortReadout)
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
    theme = try values.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .system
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
    data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
  }
}

public struct PhoneCompassPresentation: Sendable {
  public let showsDial: Bool
  public let appearance: AppearanceValues

  public init(appearance: AppearanceValues, reduceMotion: Bool) {
    showsDial = !(reduceMotion && appearance.reducedMotionDial == .steadyReadout)
    self.appearance = showsDial ? appearance : appearance.requiringReadout()
  }
}
