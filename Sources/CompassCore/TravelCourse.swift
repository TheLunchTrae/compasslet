import Foundation

/// Travel measurements without position or route information.
public struct TravelReading: Sendable, Equatable {
  /// Clockwise from true north.
  public let courseDegrees: Double
  public let courseAccuracyDegrees: Double
  public let speedMetersPerSecond: Double
  public let speedAccuracyMetersPerSecond: Double
  /// Only the uncertainty is kept; no position is retained.
  public let horizontalAccuracyMeters: Double
  public let timestamp: Date

  public init(
    courseDegrees: Double,
    courseAccuracyDegrees: Double,
    speedMetersPerSecond: Double,
    speedAccuracyMetersPerSecond: Double,
    horizontalAccuracyMeters: Double,
    timestamp: Date
  ) {
    self.courseDegrees = courseDegrees
    self.courseAccuracyDegrees = courseAccuracyDegrees
    self.speedMetersPerSecond = speedMetersPerSecond
    self.speedAccuracyMetersPerSecond = speedAccuracyMetersPerSecond
    self.horizontalAccuracyMeters = horizontalAccuracyMeters
    self.timestamp = timestamp
  }
}

extension TravelReading {
  /// The slowest speed that shows driving, about 10 mph (16 km/h): faster than walking and
  /// almost all running, and slow enough that crawling traffic still reaches it now and then.
  public static let drivingSpeedMetersPerSecond: Double = 4.5

  /// Whether the speed shows driving: at least `drivingSpeedMetersPerSecond` even at the low end
  /// of its accuracy. Speed alone can't tell a car from a train, a bus or a bicycle.
  public var isAtDrivingSpeed: Bool {
    speedMetersPerSecond.isFinite && speedAccuracyMetersPerSecond.isFinite
      && speedAccuracyMetersPerSecond >= 0
      && speedMetersPerSecond - speedAccuracyMetersPerSecond >= Self.drivingSpeedMetersPerSecond
  }

  /// Whether the position is known, and to within 50 meters.
  public var hasUsablePositionAccuracy: Bool { (0...50).contains(horizontalAccuracyMeters) }
}

/// Whether a vehicle travel direction can currently be presented. Its raw values are the Live
/// Activity's stored content, so changing a case name breaks activities started before an update.
public enum TravelStatus: String, Codable, Hashable, Sendable {
  case waiting, usable, slow, unreliable, unavailable
}

extension CompassSample {
  /// How long a travel sample stays a current bearing.
  public static let travelLifetime: TimeInterval = 5

  /// Whether this is a current travel bearing at `now`: the vehicle's course against true north,
  /// a finite heading in 0..<360, taken no more than `travelLifetime` before `now`. A sample dated
  /// after `now`, or a nonfinite `now`, is not current. Every surface that shows travel uses it.
  public func isCurrent(at now: Date) -> Bool {
    source == .vehicleCourse && reference == .trueNorth && angle.degrees.isFinite
      && (0..<360).contains(angle.degrees)
      && isFresh(now: now, maximumAge: Self.travelLifetime)
  }

  /// Whether this was a current travel bearing and is now more than `travelLifetime` old, unlike
  /// a sample that was never one, or one dated after `now`, which isn't current but hasn't aged.
  public func hasExpired(at now: Date) -> Bool {
    isCurrent(at: timestamp) && now.timeIntervalSince1970.isFinite
      && now.timeIntervalSince(timestamp) > Self.travelLifetime
  }
}

/// A bearing is present only when the travel measurements are usable.
public struct TravelPresentation: Sendable, Equatable {
  /// The usable smoothed direction, or nil when unavailable.
  public let sample: CompassSample?
  public let status: TravelStatus

  public init(sample: CompassSample?, status: TravelStatus) {
    self.sample = sample
    self.status = status
  }
}

/// Validates travel measurements and smooths usable true-north vehicle course.
public struct TravelCourseFilter: Sendable {
  private var smoother: CompassSmoother
  private var previousTimestamp: Date?

  /// Location course arrives about once a second and is already filtered by the hardware, so
  /// small changes are damped while a turn-sized change of 20 degrees or more is adopted at once.
  public init() {
    guard let smoother = CompassSmoother(fraction: 0.25, fullTrackingDelta: 20) else {
      preconditionFailure("The fixed smoothing fraction must be valid")
    }
    self.smoother = smoother
  }

  public mutating func reset() {
    smoother.reset()
    previousTimestamp = nil
  }

  /// Rejects missing, old, future, inaccurate, or insufficient movement measurements.
  /// Non-increasing timestamps and gaps over five seconds start a new sequence.
  public mutating func update(_ reading: TravelReading?, now: Date) -> TravelPresentation {
    guard let reading, now.timeIntervalSince1970.isFinite,
      reading.timestamp.timeIntervalSince1970.isFinite
    else { return reject(.unavailable) }
    let age = now.timeIntervalSince(reading.timestamp)
    guard age.isFinite, age >= 0, age <= CompassSample.travelLifetime else {
      return reject(.unavailable)
    }
    guard reading.speedMetersPerSecond.isFinite, reading.speedMetersPerSecond >= 2,
      reading.speedAccuracyMetersPerSecond.isFinite, reading.speedAccuracyMetersPerSecond >= 0,
      reading.speedMetersPerSecond - reading.speedAccuracyMetersPerSecond >= 1
    else { return reject(.slow) }
    guard reading.courseDegrees.isFinite, reading.courseDegrees >= 0, reading.courseDegrees < 360,
      reading.courseAccuracyDegrees.isFinite, reading.courseAccuracyDegrees >= 0,
      reading.courseAccuracyDegrees <= 30, reading.hasUsablePositionAccuracy
    else { return reject(.unreliable) }

    if let previousTimestamp, reading.timestamp <= previousTimestamp {
      smoother.reset()
    }
    let sample = CompassSample(
      degrees: reading.courseDegrees, source: .vehicleCourse, reference: .trueNorth,
      accuracyDegrees: reading.courseAccuracyDegrees, timestamp: reading.timestamp)
    let smoothed = smoother.update(sample, now: now, maximumAge: CompassSample.travelLifetime)
    previousTimestamp = reading.timestamp
    return TravelPresentation(sample: smoothed, status: .usable)
  }

  private mutating func reject(_ status: TravelStatus) -> TravelPresentation {
    reset()
    return TravelPresentation(sample: nil, status: status)
  }
}
