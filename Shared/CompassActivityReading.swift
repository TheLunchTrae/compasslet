import CompassCore
import Foundation

/// What every presentation of the Live Activity shows and speaks for a content state.
struct CompassActivityReading {
  struct Reading: Equatable {
    let point: CompassPoint
    let roundedDegrees: Int
    var degrees: String { "\(roundedDegrees)°" }
  }

  let reading: Reading?
  /// Keep each about as short as "Start moving", so it fits the Live Activity in large text with
  /// Bold Text.
  let status: String
  let spokenStatus: String
  let appearance: AppearanceValues

  init(state: CompassActivityAttributes.ContentState, isStale: Bool) {
    appearance = (state.appearance ?? AppearanceValues()).requiringReadout()
    if !isStale, state.status == .usable, let degrees = state.bearing, degrees.isFinite,
      (0..<360).contains(degrees), let angle = CompassAngle(degrees: degrees)
    {
      reading = Reading(point: CompassPoint(angle: angle), roundedDegrees: angle.roundedDegrees)
    } else {
      reading = nil
    }
    let shownStatus = isStale ? TravelStatus.unavailable : state.status
    let (visible, spoken): (String, String) =
      switch shownStatus {
      case .waiting: ("Start moving", "Start moving")
      case .usable, .unavailable: ("Travel unavailable", "Travel unavailable")
      case .slow: ("Keep moving", "Keep moving to show travel direction")
      case .unreliable: ("Finding…", "Finding travel direction")
      }
    status = visible
    spokenStatus = spoken
  }

  /// The visible reading, honoring the appearance's field choices; a dash without a reading.
  var bearing: String { reading.map(text(for:)) ?? "—" }

  private func text(for reading: Reading) -> String {
    [
      appearance.showDirection ? reading.point.abbreviation : nil,
      appearance.showDegrees ? reading.degrees : nil,
    ].compactMap { $0 }.joined(separator: " ")
  }

  /// The widest reading the appearance's fields can show, for sizing a reading once for every
  /// direction: "NW" is the widest point, and monospaced digits make every three-digit angle as
  /// wide as any other.
  var widestBearing: String { text(for: Reading(point: .northwest, roundedDegrees: 100)) }

  /// The visible reading followed by its shorter forms when both fields are shown, the one the
  /// appearance keeps first, so a small presentation can shorten before shrinking; nothing
  /// without a reading.
  var bearingCandidates: [String] {
    guard let reading else { return [] }
    guard appearance.showDirection && appearance.showDegrees else { return [bearing] }
    let degrees = reading.degrees
    let direction = reading.point.abbreviation
    return switch appearance.shortReadout {
    case .degrees: [bearing, degrees, direction]
    case .direction: [bearing, direction, degrees]
    }
  }

  /// The compact Dynamic Island has room for only one field.
  var compactBearing: String {
    guard let reading else { return "—" }
    guard appearance.showDirection && appearance.showDegrees else { return bearing }
    return switch appearance.shortReadout {
    case .degrees: reading.degrees
    case .direction: reading.point.abbreviation
    }
  }

  /// The spoken description without the sample time, which a view appends in the user's format.
  var spokenDescription: String {
    guard let reading else { return spokenStatus }
    return
      "\(CompassAngle.spokenDegrees(reading.roundedDegrees)), \(reading.point.name), last recorded travel direction"
  }
}
