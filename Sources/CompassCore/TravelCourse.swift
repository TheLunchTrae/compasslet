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
  /// One more than a smooth swing of 3 degrees every 10 seconds puts to one side of the direction
  /// shown, so that swing stays smoothed. A slower swing, or one that turns at a constant rate,
  /// does reach it and is followed.
  private static let readingsThatStartABend = 4
  private static let wobbleSmoothingFraction = 0.25

  private var smoother: CompassSmoother
  private var previousTimestamp: Date?
  private var previousShown: CompassAngle?
  private var previousCourse: CompassAngle?
  private var previousStep = 0.0
  /// How much one step between readings differs from the next, smoothed. A steady bend makes
  /// equal steps, so this measures the readings' own noise and not the road. It describes the
  /// receiver, so `reset()` keeps it.
  private var wobble = 0.0
  /// How many readings in a row lay clearly to one side of the direction shown before them:
  /// positive when clockwise of it, negative when counterclockwise.
  private var readingsToOneSide = 0

  /// Location course arrives about once a second and is already filtered by the hardware, so
  /// small changes are damped, while a turn-sized change of 20 degrees or more, or a steady bend,
  /// is adopted at once.
  public init() {
    guard let smoother = CompassSmoother(fraction: 0.25, fullTrackingDelta: 20) else {
      preconditionFailure("The fixed smoothing fraction must be valid")
    }
    self.smoother = smoother
  }

  public mutating func reset() {
    smoother.reset()
    previousTimestamp = nil
    previousShown = nil
    previousCourse = nil
    readingsToOneSide = 0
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

    if let previousTimestamp,
      reading.timestamp <= previousTimestamp
        || now.timeIntervalSince(previousTimestamp) > CompassSample.travelLifetime
    {
      reset()
    }
    let sample = CompassSample(
      degrees: reading.courseDegrees, source: .vehicleCourse, reference: .trueNorth,
      accuracyDegrees: reading.courseAccuracyDegrees, timestamp: reading.timestamp)
    if let course = sample?.angle,
      followsBend(to: course, metersPerSecond: reading.speedMetersPerSecond)
    {
      smoother.reset()
    }
    let smoothed = smoother.update(sample, now: now, maximumAge: CompassSample.travelLifetime)
    previousShown = smoothed?.angle
    previousCourse = sample?.angle
    previousTimestamp = reading.timestamp
    return TravelPresentation(sample: smoothed, status: .usable)
  }

  /// Whether to show `course` as it is instead of smoothing it. A bend starts once
  /// `readingsThatStartABend` readings in a row lie to one side of the direction shown, each
  /// further from it than three times the readings' wobble and than a sideways GPS speed error of
  /// 0.75 m/s would put it: 1.5 degrees at highway speed, 8.5 at 5 m/s. It lasts while each
  /// reading turns further the same way. The two factors were set on simulated drives, not logged
  /// ones: twice the wobble follows swings of 5 degrees every 10 seconds, and 0.5 m/s follows 2
  /// degrees every 12.
  private mutating func followsBend(to course: CompassAngle, metersPerSecond: Double) -> Bool {
    guard let previousShown, let previousCourse else { return false }
    let step = previousCourse.shortestDelta(to: course)
    wobble += (abs(step - previousStep) - wobble) * Self.wobbleSmoothingFraction
    previousStep = step
    if abs(readingsToOneSide) >= Self.readingsThatStartABend {
      let turnsFurther = step * Double(readingsToOneSide) > 0
      if !turnsFurther { readingsToOneSide = 0 }
      return turnsFurther
    }
    let courseErrorFromSpeedError = atan(0.75 / metersPerSecond) * 180 / .pi
    let needed = max(courseErrorFromSpeedError, 3 * wobble)
    let offset = previousShown.shortestDelta(to: course)
    let side = offset >= needed ? 1 : offset <= -needed ? -1 : 0
    readingsToOneSide = side * readingsToOneSide > 0 ? readingsToOneSide + side : side
    return abs(readingsToOneSide) >= Self.readingsThatStartABend
  }

  private mutating func reject(_ status: TravelStatus) -> TravelPresentation {
    reset()
    return TravelPresentation(sample: nil, status: status)
  }
}
