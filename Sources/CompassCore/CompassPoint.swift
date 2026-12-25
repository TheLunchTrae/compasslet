public enum CompassPoint: String, CaseIterable, Sendable {
  case north, northeast, east, southeast, south, southwest, west, northwest

  /// The point whose sector contains the angle; sectors are centered on each point.
  public init(angle: CompassAngle) {
    self = Self.allCases[Int((angle.degrees + 22.5) / 45) % Self.allCases.count]
  }

  public var abbreviation: String {
    switch self {
    case .north: "N"
    case .northeast: "NE"
    case .east: "E"
    case .southeast: "SE"
    case .south: "S"
    case .southwest: "SW"
    case .west: "W"
    case .northwest: "NW"
    }
  }

  public var name: String { rawValue }
}
