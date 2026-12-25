import Foundation
import Testing
import CompassCore

struct TravelCourseTests {
  private let time = Date(timeIntervalSince1970: 100)

  private func reading(
    course: Double = 90, courseAccuracy: Double = 1, speed: Double = 3,
    speedAccuracy: Double = 1, horizontalAccuracy: Double = 1,
    offset: Double = 0
  ) -> TravelReading {
    TravelReading(
      courseDegrees: course, courseAccuracyDegrees: courseAccuracy, speedMetersPerSecond: speed,
      speedAccuracyMetersPerSecond: speedAccuracy, horizontalAccuracyMeters: horizontalAccuracy,
      timestamp: time.addingTimeInterval(offset))
  }

  @Test func acceptsInclusiveAccuracyMovementAndAgeBoundaries() {
    for course in [0.0, 359.999] {
      for age in [0.0, 5.0] {
        var filter = TravelCourseFilter()
        let result = filter.update(
          reading(
            course: course, courseAccuracy: 30,
            speed: 2, speedAccuracy: 1, horizontalAccuracy: 50, offset: -age), now: time)
        #expect(result.status == .usable)
        #expect(result.sample?.angle.degrees == course)
        #expect(result.sample?.source == .vehicleCourse)
        #expect(result.sample?.reference == .trueNorth)
        #expect(result.sample?.accuracyDegrees == 30)
        #expect(result.sample?.timestamp == time.addingTimeInterval(-age))
      }
    }
    var filter = TravelCourseFilter()
    #expect(
      filter.update(
        reading(
          courseAccuracy: 0, speedAccuracy: 0,
          horizontalAccuracy: 0), now: time
      ).status == .usable)
  }

  @Test func drivingSpeedIsReachedOnlyOnceItsAccuracyIsTakenOff() {
    let driving = TravelReading.drivingSpeedMetersPerSecond
    #expect(reading(speed: driving, speedAccuracy: 0).isAtDrivingSpeed)
    #expect(reading(speed: driving + 1, speedAccuracy: 1).isAtDrivingSpeed)
    #expect(reading(speed: 30, speedAccuracy: 2).isAtDrivingSpeed)
    #expect(!reading(speed: driving.nextDown, speedAccuracy: 0).isAtDrivingSpeed)
    #expect(!reading(speed: driving + 1, speedAccuracy: 1.001).isAtDrivingSpeed)
    // A brisk walk and a jog.
    #expect(!reading(speed: 1.8, speedAccuracy: 0.3).isAtDrivingSpeed)
    #expect(!reading(speed: 3.5, speedAccuracy: 0.5).isAtDrivingSpeed)
  }

  @Test func aSpeedOrAccuracyThatIsNotAMeasurementNeverShowsDriving() {
    let invalid = [-1.0, Double.nan, Double.infinity, -Double.infinity]
    for value in invalid {
      #expect(!reading(speed: value, speedAccuracy: 1).isAtDrivingSpeed)
      #expect(!reading(speed: 30, speedAccuracy: value).isAtDrivingSpeed)
    }
  }

  @Test func rejectsInvalidCourseAndAccuracyWithoutBearing() {
    let invalid = [-1.0, Double.nan, Double.infinity, -Double.infinity]
    var cases = invalid.map { reading(course: $0) }
    cases += [reading(course: 360), reading(course: 360.001)]
    cases += (invalid + [30.001]).map { reading(courseAccuracy: $0) }
    cases += (invalid + [50.001]).map { reading(horizontalAccuracy: $0) }
    for input in cases {
      var filter = TravelCourseFilter()
      let result = filter.update(input, now: time)
      #expect(result.status == .unreliable)
      #expect(result.sample == nil)
    }
  }

  @Test func rejectsInvalidMovementWithoutBearing() {
    let invalid = [-1.0, Double.nan, Double.infinity, -Double.infinity]
    let cases =
      (invalid + [0, 1.999]).map { reading(speed: $0) }
      + invalid.map { reading(speedAccuracy: $0) }
      + [reading(speed: 2, speedAccuracy: 1.001)]
    for input in cases {
      var filter = TravelCourseFilter()
      let result = filter.update(input, now: time)
      #expect(result.status == .slow)
      #expect(result.sample == nil)
    }
  }

  @Test func absentInvalidOrStaleTimeIsUnavailable() {
    for offset in [-5.001, 0.001, Double.nan, Double.infinity, -Double.infinity] {
      var filter = TravelCourseFilter()
      let result = filter.update(reading(offset: offset), now: time)
      #expect(result.status == .unavailable)
      #expect(result.sample == nil)
    }
    for seconds in [Double.nan, Double.infinity, -Double.infinity] {
      var filter = TravelCourseFilter()
      let result = filter.update(reading(), now: Date(timeIntervalSince1970: seconds))
      #expect(result.status == .unavailable)
      #expect(result.sample == nil)
    }
    var filter = TravelCourseFilter()
    #expect(filter.update(nil, now: time).status == .unavailable)
  }

  @Test func smoothsAcrossNorthWithNewMetadata() {
    var filter = TravelCourseFilter()
    _ = filter.update(reading(course: 359), now: time)
    let result = filter.update(
      reading(course: 1, courseAccuracy: 2, offset: 1),
      now: time.addingTimeInterval(1))
    #expect(result.sample?.angle.degrees == 359.5)
    #expect(result.sample?.accuracyDegrees == 2)
    #expect(result.sample?.timestamp == time.addingTimeInterval(1))
  }

  @Test func halfOfATurnSizedChangeAdoptsHalfOfIt() {
    var filter = TravelCourseFilter()
    _ = filter.update(reading(course: 90), now: time)
    #expect(
      filter.update(reading(course: 100, offset: 1), now: time.addingTimeInterval(1))
        .sample?.angle.degrees == 95)
  }

  @Test func turnSizedChangeIsAdoptedOutright() {
    var filter = TravelCourseFilter()
    _ = filter.update(reading(course: 90), now: time)
    #expect(
      filter.update(reading(course: 110, offset: 1), now: time.addingTimeInterval(1))
        .sample?.angle.degrees == 110)
    #expect(
      filter.update(reading(course: 200, offset: 2), now: time.addingTimeInterval(2))
        .sample?.angle.degrees == 200)
  }

  @Test func jitterOfAFewDegreesKeepsTheQuarterFraction() {
    var filter = TravelCourseFilter()
    _ = filter.update(reading(course: 180), now: time)
    #expect(
      filter.update(reading(course: 182, offset: 1), now: time.addingTimeInterval(1))
        .sample?.angle.degrees == 180.5)
  }

  /// The directions shown for readings a second apart.
  private func directionsShown(
    for courses: [Double], speed: Double = 29, speedAtReading: [Int: Double] = [:]
  ) -> [Double] {
    var filter = TravelCourseFilter()
    return courses.enumerated().compactMap { second, course in
      filter.update(
        reading(course: course, speed: speedAtReading[second] ?? speed, offset: Double(second)),
        now: time.addingTimeInterval(Double(second))
      ).sample?.angle.degrees
    }
  }

  private let straightRoad = (0..<60).map { 350 + ($0.isMultiple(of: 2) ? 0.2 : -0.2) }
  private let gentleBend = (1...20).map { Double(330 + $0) }
  private let bendThroughNorth = (1...20).map {
    (350 + 1.5 * Double($0)).truncatingRemainder(dividingBy: 360)
  }

  @Test func aSteadyBendIsShownAsItIsReadAndTheRoadAfterItIsSmoothedAgain() {
    let shown = directionsShown(for: straightRoad + bendThroughNorth + [20, 20, 21])
    #expect(shown.dropLast(3).suffix(12) == bendThroughNorth.suffix(12))
    #expect(shown.suffix(3) == [20, 20, 20.25])
  }

  @Test func aGentleBendIsShownAsItIsReadFromItsFourthReadingClearlyToOneSide() {
    let shown = directionsShown(for: gentleBend)
    #expect(shown[4] != gentleBend[4])
    #expect(shown.dropFirst(5) == gentleBend.dropFirst(5))
  }

  @Test func aBendAfterAWobblingRoadIsFollowedFromItsSixthReading() {
    for wobbleDegrees in [0.2, 0.3] {
      let wobblingRoad = (0..<60).map {
        350 + ($0.isMultiple(of: 2) ? wobbleDegrees : -wobbleDegrees)
      }
      let shown = directionsShown(for: wobblingRoad + bendThroughNorth)
      #expect(shown[64] != bendThroughNorth[4])
      #expect(shown.suffix(15) == bendThroughNorth.suffix(15))
    }
  }

  @Test func aBendEndsWithTheFirstReadingThatTurnsBack() {
    #expect(directionsShown(for: gentleBend + [349, 348]).suffix(2) == [349.75, 349.3125])
  }

  @Test func aBendIsJudgedAfreshAfterAGapOrARepeatedTime() {
    for secondsToNextReading in [6.0, 0] {
      var filter = TravelCourseFilter()
      var second = 0.0
      func shown(for course: Double, after seconds: Double = 1) -> Double? {
        second += seconds
        return filter.update(
          reading(course: course, speed: 29, offset: second), now: time.addingTimeInterval(second)
        ).sample?.angle.degrees
      }
      for course in gentleBend { _ = shown(for: course) }
      #expect(shown(for: 351, after: secondsToNextReading) == 351)
      #expect(shown(for: 352) == 351.25)
    }
  }

  @Test func readingsToOneSideOnlyCountWhenInARow() {
    let shown = directionsShown(for: gentleBend, speedAtReading: [4: 3])
    #expect(shown[7] != gentleBend[7])
    #expect(shown.dropFirst(8) == gentleBend.dropFirst(8))
  }

  @Test func aSmoothSwingEveryTenSecondsIsStillSmoothed() {
    let swinging = (0..<120).map { 90 + 3 * sin(2 * Double.pi * Double($0) / 10) }
    #expect(directionsShown(for: swinging).dropFirst(10).allSatisfy { abs($0 - 90) < 1.5 })
  }

  @Test func aBendIsJudgedAfreshAfterAnInterruptionButScatterIsRemembered() {
    var filter = TravelCourseFilter()
    var second = 0.0
    func shown(for course: Double?) -> Double? {
      second += 1
      return filter.update(
        course.map { reading(course: $0, speed: 29, offset: second) },
        now: time.addingTimeInterval(second)
      ).sample?.angle.degrees
    }
    for course in straightRoad + bendThroughNorth { #expect(shown(for: course) != nil) }
    #expect(shown(for: nil) == nil)
    #expect(shown(for: 21.5) == 21.5)
    #expect(shown(for: 23) == 21.875)
    #expect(shown(for: 24.5) != 24.5)
    #expect(shown(for: 26) != 26)
    #expect(shown(for: 27.5) == 27.5)

    for scattered in 0..<40 { _ = shown(for: scattered % 4 < 2 ? 93 : 87) }
    #expect(shown(for: nil) == nil)
    for course in [90.0, 92, 94, 96] { _ = shown(for: course) }
    #expect(shown(for: 98) != 98)
    #expect(shown(for: 100) != 100)
  }

  @Test func theSameBendAtSlowSpeedIsStillSmoothed() throws {
    let shown = directionsShown(for: straightRoad + bendThroughNorth, speed: 5)
    #expect(bendThroughNorth.last == 20)
    #expect(try (14...17).contains(#require(shown.last)))
  }

  @Test func smoothingCrossesNorthByShortestRotation() {
    var northward = TravelCourseFilter()
    _ = northward.update(reading(course: 5), now: time)
    #expect(
      northward.update(reading(course: 350, offset: 1), now: time.addingTimeInterval(1))
        .sample?.angle.degrees == 353.75)
  }

  @Test func invalidDataAndExplicitResetClearSmoothing() {
    let invalid: [TravelReading?] = [
      nil, reading(speed: 0), reading(course: -1),
      reading(offset: -6),
    ]
    for input in invalid {
      var filter = TravelCourseFilter()
      _ = filter.update(reading(course: 90), now: time)
      #expect(filter.update(input, now: time).sample == nil)
      #expect(filter.update(reading(course: 180), now: time).sample?.angle.degrees == 180)
    }
    var filter = TravelCourseFilter()
    _ = filter.update(reading(), now: time)
    filter.reset()
    #expect(filter.update(reading(course: 180), now: time).sample?.angle.degrees == 180)
  }

  @Test func gapsReversedAndDuplicateTimestampsStartNewSequence() {
    for offset in [-1.0, 0, 6] {
      var filter = TravelCourseFilter()
      _ = filter.update(reading(), now: time)
      let result = filter.update(
        reading(course: 180, offset: offset),
        now: time.addingTimeInterval(max(0, offset)))
      #expect(result.sample?.angle.degrees == 180)
    }
  }

  private func travelSample(
    degrees: Double = 90, source: CompassSource = .vehicleCourse,
    reference: NorthReference = .trueNorth
  ) -> CompassSample? {
    CompassSample(
      degrees: degrees, source: source, reference: reference, accuracyDegrees: 1, timestamp: time)
  }

  /// The Live Activity stores these raw values, so a renamed case would leave activities started
  /// before an update unable to decode.
  @Test func travelStatusRawValuesStayTheSame() {
    let statuses: [TravelStatus] = [.waiting, .usable, .slow, .unreliable, .unavailable]
    #expect(
      statuses.map(\.rawValue) == ["waiting", "usable", "slow", "unreliable", "unavailable"])
    for status in statuses { #expect(TravelStatus(rawValue: status.rawValue) == status) }
  }

  @Test func aTravelSampleIsCurrentForFiveSecondsFromItsTime() throws {
    let sample = try #require(travelSample())
    #expect(CompassSample.travelLifetime == 5)
    #expect(sample.isCurrent(at: time))
    #expect(sample.isCurrent(at: time.addingTimeInterval(5)))
    #expect(!sample.isCurrent(at: time.addingTimeInterval(5.001)))
    // A sample dated after the clock isn't current, as the drive's expiry treats it.
    #expect(!sample.isCurrent(at: time.addingTimeInterval(-0.001)))
  }

  @Test func onlyACurrentBearingThatAgedPastFiveSecondsHasExpired() throws {
    let sample = try #require(travelSample())
    #expect(!sample.hasExpired(at: time))
    #expect(!sample.hasExpired(at: time.addingTimeInterval(5)))
    #expect(sample.hasExpired(at: time.addingTimeInterval(5.001)))
    // Dated after the clock, it isn't current, but it hasn't aged either.
    #expect(!sample.hasExpired(at: time.addingTimeInterval(-1)))
    for now in [Double.nan, .infinity, -.infinity] {
      #expect(!sample.hasExpired(at: Date(timeIntervalSince1970: now)))
    }
    let later = time.addingTimeInterval(10)
    #expect(try !#require(travelSample(reference: .magnetic)).hasExpired(at: later))
    #expect(try !#require(travelSample(source: .deviceHeading)).hasExpired(at: later))
  }

  @Test func onlyAFiniteClockMakesATravelSampleCurrent() throws {
    let sample = try #require(travelSample())
    for now in [Double.nan, .infinity, -.infinity] {
      #expect(!sample.isCurrent(at: Date(timeIntervalSince1970: now)))
    }
  }

  @Test func onlyTheVehicleCourseAgainstTrueNorthIsACurrentTravelBearing() throws {
    #expect(try #require(travelSample()).isCurrent(at: time))
    #expect(try !#require(travelSample(reference: .magnetic)).isCurrent(at: time))
    #expect(try !#require(travelSample(source: .deviceHeading)).isCurrent(at: time))
    #expect(
      try !#require(travelSample(source: .deviceHeading, reference: .magnetic)).isCurrent(at: time))
  }

  @Test func headingsOutside0To360NeverReachTheRule() throws {
    // A sample can't hold a heading outside 0..<360: 360 becomes north, and negative or
    // nonfinite headings make no sample, so the rule's range check never rejects a real one.
    let north = try #require(travelSample(degrees: 360))
    #expect(north.angle.degrees == 0)
    #expect(north.isCurrent(at: time))
    #expect(try #require(travelSample(degrees: 359.999)).isCurrent(at: time))
    for degrees in [-0.001, -90, .nan, .infinity, -.infinity, 360.001] {
      #expect(travelSample(degrees: degrees) == nil)
    }
  }
}
