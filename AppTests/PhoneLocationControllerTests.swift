import CoreLocation
import Testing
import XCTest
@testable import Compass

@MainActor
final class PhoneLocationAccessCheckTests {
  private let sensor = TestPhoneLocationSensor()
  private let lookup = TestCityLookup()
  private var now = Date(timeIntervalSince1970: 1_000)
  private lazy var controller = PhoneLocationController(
    sensor: sensor, cityLookup: lookup, now: { [unowned self] in now })

  private func receiveFix(horizontalAccuracy: Double = 5, lateBy delay: TimeInterval = 0) {
    sensor.receive?(
      .location(
        CLLocation(
          coordinate: .init(latitude: 12, longitude: -78), altitude: 0,
          horizontalAccuracy: horizontalAccuracy, verticalAccuracy: 5, timestamp: now - delay)))
  }

  private func stayOpen(for seconds: Int, fixesLateBy delay: TimeInterval) {
    for _ in 0..<seconds {
      receiveFix(lateBy: delay)
      now += 1
      controller.tick()
    }
  }

  @Test(arguments: [0, 2.5])
  func goodFixesKeepTheQuestionsRare(lateBy delay: TimeInterval) {
    controller.start()
    stayOpen(for: 10, fixesLateBy: delay)
    let before = sensor.authorizedReads
    stayOpen(for: 600, fixesLateBy: delay)
    #expect((1...60).contains(sensor.authorizedReads - before))
    #expect(controller.location != nil)
  }

  @Test func findsAnUnreportedLossWhileGoodFixesKeepComing() {
    controller.start()
    stayOpen(for: 60, fixesLateBy: 0)
    // A clock set back must not put the next question off until it catches up.
    now -= 60
    sensor.precise = false
    stayOpen(for: Int(PhoneLocationController.accessCheckInterval), fixesLateBy: 0)
    #expect(controller.location == nil)
    #expect(controller.approximate)
  }

  @Test func findsAnUnreportedLossSoonAfterFixesStop() {
    controller.start()
    receiveFix()
    sensor.authorized = false
    now += PhoneLocationController.recentFixLimit
    controller.tick()
    #expect(controller.location == nil)
    #expect(sensor.stops == 1)
  }

  @Test func findsAnUnreportedLossOfPrecisionWithTheNextTickAfterAPoorFix() {
    controller.start()
    receiveFix()
    sensor.precise = false
    receiveFix(horizontalAccuracy: 3_000)
    #expect(controller.location == nil)
    controller.tick()
    #expect(controller.approximate)
  }

  @Test func leavingAfterAnUnreportedLossKeepsNoReading() {
    controller.start()
    receiveFix()
    lookup.completions[0]("Sample City")
    sensor.authorized = false
    controller.stop(preservingLastReading: true)
    #expect(controller.location == nil)
    #expect(controller.city == nil)
  }
}

@MainActor
final class PhoneLocationControllerTests: XCTestCase {
  private typealias Sensor = TestPhoneLocationSensor
  private typealias CityLookup = TestCityLookup

  func testCoordinateTextSpeaksAxisUnitsAndHemisphere() {
    let latitude = PhoneLocationReadout.coordinate(37.7749, latitude: true)
    XCTAssertEqual(latitude.visual, "37°46′30″ N")
    XCTAssertEqual(latitude.spoken, "Latitude 37 degrees 46 minutes 30 seconds north")
    let longitude = PhoneLocationReadout.coordinate(-122.4194, latitude: false)
    XCTAssertEqual(longitude.visual, "122°25′10″ W")
    XCTAssertEqual(longitude.spoken, "Longitude 122 degrees 25 minutes 10 seconds west")
    let south = PhoneLocationReadout.coordinate(-33.8688, latitude: true)
    XCTAssertTrue(south.visual.hasSuffix(" S"))
    XCTAssertTrue(south.spoken.hasSuffix(" south"))
    let equator = PhoneLocationReadout.coordinate(0, latitude: true)
    XCTAssertEqual(equator.visual, "0°0′0″ N")
    XCTAssertEqual(equator.spoken, "Latitude 0 degrees 0 minutes 0 seconds north")
    let singular = PhoneLocationReadout.coordinate(1 + 1.0 / 60 + 1.0 / 3600, latitude: false)
    XCTAssertEqual(singular.visual, "1°1′1″ E")
    XCTAssertEqual(singular.spoken, "Longitude 1 degree 1 minute 1 second east")
  }

  func testCityRequestsAreThrottledAndFailuresKeepCoordinates() {
    let sensor = Sensor()
    let lookup = CityLookup()
    var now = time
    let controller = PhoneLocationController(sensor: sensor, cityLookup: lookup, now: { now })
    controller.start()
    sensor.receive?(.location(fix(at: now)))
    XCTAssertEqual(lookup.completions.count, 1)
    sensor.receive?(.location(fix(at: now)))
    XCTAssertEqual(lookup.completions.count, 1)
    lookup.completions[0](nil)
    XCTAssertNotNil(controller.location)
    XCTAssertEqual(controller.elevation, -20)
    now += 59
    sensor.receive?(.location(fix(at: now)))
    XCTAssertEqual(lookup.completions.count, 1)
    now += 1
    sensor.receive?(.location(fix(at: now)))
    XCTAssertEqual(lookup.completions.count, 2)
    lookup.completions[1]("Sample City")
    now += 60
    sensor.receive?(.location(fix(at: now)))
    XCTAssertEqual(lookup.completions.count, 2)
    XCTAssertEqual(controller.city, "Sample City")
  }

  func testMovementAndStopDiscardLateCityResults() {
    let sensor = Sensor()
    let lookup = CityLookup()
    var now = time
    let controller = PhoneLocationController(sensor: sensor, cityLookup: lookup, now: { now })
    controller.start()
    sensor.receive?(.location(fix(at: now)))
    now += 61
    let distant = CLLocation(
      coordinate: .init(latitude: 13, longitude: -78), altitude: 1,
      horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: now)
    sensor.receive?(.location(distant))
    XCTAssertEqual(lookup.completions.count, 2)
    lookup.completions[0]("Old City")
    XCTAssertNil(controller.city)
    lookup.completions[1]("Current City")
    XCTAssertEqual(controller.city, "Current City")
    controller.stop()
    lookup.completions[1]("Late City")
    XCTAssertNil(controller.city)
    XCTAssertNil(controller.location)
    controller.start()
    sensor.receive?(.location(distant))
    XCTAssertEqual(lookup.completions.count, 2)
  }

  private let time = Date(timeIntervalSince1970: 1_000)
  private func fix(at date: Date, verticalAccuracy: Double = 5) -> CLLocation {
    CLLocation(
      coordinate: .init(latitude: 12, longitude: -78), altitude: -20,
      horizontalAccuracy: 5, verticalAccuracy: verticalAccuracy, timestamp: date)
  }

  func testForegroundAuthorizationControlsAcquisitionAndClearsOnRevocation() {
    let sensor = Sensor()
    sensor.authorized = false
    let controller = PhoneLocationController(
      sensor: sensor, cityLookup: CityLookup(), now: { self.time })
    controller.start()
    XCTAssertEqual(sensor.starts, 0)
    sensor.authorized = true
    sensor.receive?(.authorizationChanged)
    XCTAssertEqual(sensor.starts, 1)
    sensor.receive?(.location(fix(at: time)))
    XCTAssertNotNil(controller.location)
    sensor.authorized = false
    sensor.receive?(.authorizationChanged)
    XCTAssertNil(controller.location)
    XCTAssertEqual(sensor.stops, 1)
  }

  func testStopRejectsLateCallbacksAndNextStartRequiresFreshFix() {
    let sensor = Sensor()
    let controller = PhoneLocationController(
      sensor: sensor, cityLookup: CityLookup(), now: { self.time })
    controller.start()
    sensor.receive?(.location(fix(at: time)))
    controller.stop()
    sensor.receive?(.location(fix(at: time)))
    XCTAssertNil(controller.location)
    controller.start()
    XCTAssertNil(controller.location)
    XCTAssertEqual(sensor.starts, 2)
  }

  func testSnapshotRetainsLocationAndCityButRejectsLateCallbacks() {
    let sensor = Sensor()
    let lookup = CityLookup()
    let controller = PhoneLocationController(sensor: sensor, cityLookup: lookup, now: { self.time })
    controller.start()
    sensor.receive?(.location(fix(at: time)))
    lookup.completions[0]("Sample City")
    controller.stop(preservingLastReading: true)
    XCTAssertEqual(sensor.stops, 1)
    XCTAssertNotNil(controller.location)
    XCTAssertEqual(controller.city, "Sample City")
    lookup.completions[0]("Late City")
    sensor.receive?(.unavailable)
    XCTAssertEqual(controller.city, "Sample City")
    controller.stop(preservingLastReading: true)
    XCTAssertNotNil(controller.location)
    controller.start()
    XCTAssertNil(controller.location)
    XCTAssertNil(controller.city)
  }

  func testInactiveSnapshotClearsOnPermissionOrPrecisionLoss() {
    for change in 0..<2 {
      let sensor = Sensor()
      let lookup = CityLookup()
      let controller = PhoneLocationController(
        sensor: sensor, cityLookup: lookup, now: { self.time })
      controller.start()
      sensor.receive?(.location(fix(at: time)))
      lookup.completions[0]("Sample City")
      controller.stop(preservingLastReading: true)
      if change == 0 { sensor.authorized = false }
      if change == 1 { sensor.precise = false }
      sensor.receive?(.authorizationChanged)
      XCTAssertNil(controller.location)
      XCTAssertNil(controller.city)
      XCTAssertEqual(sensor.starts, 1)
    }
  }

  func testSnapshotDoesNotRetainExpiredOrUnavailableFix() {
    let sensor = Sensor()
    var now = time
    let controller = PhoneLocationController(sensor: sensor, cityLookup: CityLookup(), now: { now })
    controller.start()
    controller.stop(preservingLastReading: true)
    XCTAssertNil(controller.location)
    controller.start()
    sensor.receive?(.location(fix(at: time)))
    now += 31
    controller.stop(preservingLastReading: true)
    XCTAssertNil(controller.location)
    controller.start()
    sensor.receive?(.location(fix(at: now)))
    sensor.receive?(.unavailable)
    controller.stop(preservingLastReading: true)
    XCTAssertNil(controller.location)
  }

  func testAlreadyCancelledRunDoesNotRestartOrEraseSnapshot() async {
    let sensor = Sensor()
    let controller = PhoneLocationController(sensor: sensor, cityLookup: CityLookup())
    controller.start()
    sensor.receive?(.location(fix(at: .now)))
    controller.stop(preservingLastReading: true)
    let task = Task { await controller.run(preservingLastReadingOnStop: true) }
    task.cancel()
    await task.value
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertNotNil(controller.location)
  }

  func testCancellationRetainsLocationAndResumeClearsIt() async {
    let sensor = Sensor()
    let controller = PhoneLocationController(sensor: sensor, cityLookup: CityLookup())
    let task = Task { await controller.run(preservingLastReadingOnStop: true) }
    for _ in 0..<100 where sensor.starts == 0 { await Task.yield() }
    XCTAssertEqual(sensor.starts, 1)
    sensor.receive?(.location(fix(at: .now)))
    task.cancel()
    await task.value
    XCTAssertNotNil(controller.location)
    XCTAssertEqual(sensor.stops, 1)
    controller.start()
    XCTAssertNil(controller.location)
  }

  func testFutureAndExpiredFixesNeverRemainVisible() {
    let sensor = Sensor()
    var now = time
    let controller = PhoneLocationController(sensor: sensor, cityLookup: CityLookup(), now: { now })
    controller.start()
    sensor.receive?(.location(fix(at: time + 1)))
    XCTAssertNil(controller.location)
    sensor.receive?(.location(fix(at: time)))
    XCTAssertNotNil(controller.location)
    now += 31
    controller.tick()
    XCTAssertNil(controller.location)
    sensor.receive?(.location(fix(at: time)))
    XCTAssertNil(controller.location)
  }

  func testPoorAltitudeDoesNotHideValidCoordinatesOrInventZeroElevation() {
    let sensor = Sensor()
    let controller = PhoneLocationController(
      sensor: sensor, cityLookup: CityLookup(), now: { self.time })
    controller.start()
    for accuracy in [-1.0, 0, 100, .nan] {
      sensor.receive?(.location(fix(at: time, verticalAccuracy: accuracy)))
      XCTAssertNotNil(controller.location)
      XCTAssertNil(controller.elevation)
    }
    sensor.receive?(.location(fix(at: time)))
    XCTAssertEqual(controller.elevation, -20)
  }

  func testReducedAccuracyAndServiceFailureRemovePreciseValues() {
    let sensor = Sensor()
    let controller = PhoneLocationController(
      sensor: sensor, cityLookup: CityLookup(), now: { self.time })
    controller.start()
    sensor.receive?(.location(fix(at: time)))
    sensor.precise = false
    sensor.receive?(.authorizationChanged)
    XCTAssertNil(controller.location)
    XCTAssertTrue(controller.approximate)
    sensor.receive?(.location(fix(at: time)))
    XCTAssertNil(controller.location)
    sensor.authorized = false
    sensor.receive?(.authorizationChanged)
    XCTAssertNil(controller.location)
    XCTAssertEqual(sensor.stops, 1)
  }
}

@MainActor
struct PhoneLocationReadoutTests {
  @Test(arguments: [false, true])
  func elevationThatRoundsToZeroHasNoSign(spoken: Bool) {
    #expect(
      PhoneLocationReadout.formattedElevation(-0.1, spoken: spoken)
        == PhoneLocationReadout.formattedElevation(0, spoken: spoken))
  }
}

@MainActor
final class LastFoundCityTests {
  enum Loss: CaseIterable {
    case access, precision

    @MainActor func set(_ available: Bool, on sensor: TestPhoneLocationSensor) {
      switch self {
      case .access: sensor.authorized = available
      case .precision: sensor.precise = available
      }
      sensor.receive?(.authorizationChanged)
    }
  }

  private let sensor = TestPhoneLocationSensor()
  private let lookup = TestCityLookup()
  private var now = Date(timeIntervalSince1970: 1_000)
  private lazy var controller = PhoneLocationController(
    sensor: sensor, cityLookup: lookup, now: { [unowned self] in now })

  private func receiveFix(metersNorth: Double = 0, horizontalAccuracy: Double = 5) {
    sensor.receive?(
      .location(
        CLLocation(
          coordinate: .init(latitude: 12 + metersNorth / 111_000, longitude: -78), altitude: 0,
          horizontalAccuracy: horizontalAccuracy, verticalAccuracy: 5, timestamp: now)))
  }

  private func findFirstCity() {
    controller.start()
    receiveFix()
    lookup.completions[0]("First City")
    #expect(controller.city == "First City")
  }

  private func reopen(after seconds: Double) {
    controller.stop(preservingLastReading: true)
    now += seconds
    controller.start()
    #expect(controller.city == nil)
  }

  @Test func returnsWithTheFirstNearbyFixAfterReopening() {
    findFirstCity()
    reopen(after: 20)
    receiveFix(metersNorth: 450)
    #expect(controller.city == "First City")
    #expect(lookup.completions.count == 1)
  }

  @Test func returnsAfterAPoorFixOrALocationFailure() {
    findFirstCity()
    receiveFix(horizontalAccuracy: 150)
    #expect(controller.city == nil)
    receiveFix()
    #expect(controller.city == "First City")
    sensor.receive?(.unavailable)
    #expect(controller.city == nil)
    receiveFix()
    #expect(controller.city == "First City")
    now += 31
    controller.tick()
    #expect(controller.city == nil)
    receiveFix()
    #expect(controller.city == "First City")
    #expect(lookup.completions.count == 1)
  }

  @Test func refreshesTenMinutesAfterTheLastLookup() {
    findFirstCity()
    reopen(after: 599)
    receiveFix()
    #expect(lookup.completions.count == 1)
    now += 1
    receiveFix()
    #expect(lookup.completions.count == 2)
    #expect(controller.city == "First City")
    lookup.completions[1]("Renamed City")
    #expect(controller.city == "Renamed City")
  }

  @Test func staysHiddenWhereThePhoneHasLeftIt() throws {
    findFirstCity()
    reopen(after: 20)
    receiveFix(metersNorth: 550)
    #expect(controller.city == nil)
    #expect(lookup.completions.count == 1)
    now += 40
    receiveFix(metersNorth: 550)
    #expect(controller.city == nil)
    try #require(lookup.completions.count == 2)
    receiveFix(metersNorth: 900)
    lookup.completions[1]("Second City")
    #expect(controller.city == "Second City")
    receiveFix(metersNorth: 1_100)
    #expect(controller.city == "Second City")
  }

  @Test func staysWhileMovingUntilTheNextLookupAnswers() throws {
    findFirstCity()
    now += 20
    receiveFix(metersNorth: 550)
    #expect(lookup.completions.count == 1)
    #expect(controller.city == "First City")
    now += 40
    receiveFix(metersNorth: 1_100)
    #expect(controller.city == "First City")
    try #require(lookup.completions.count == 2)
    lookup.completions[1]("Second City")
    #expect(controller.city == "Second City")
  }

  @Test(arguments: [false, true])
  func clearsWhenTheNextLookupElsewhereFailsOrIsOvertaken(overtaken: Bool) throws {
    findFirstCity()
    now += 60
    receiveFix(metersNorth: 550)
    #expect(controller.city == "First City")
    try #require(lookup.completions.count == 2)
    if overtaken {
      receiveFix(metersNorth: 1_100)
    } else {
      lookup.completions[1](nil)
    }
    #expect(controller.city == nil)
    receiveFix()
    #expect(controller.city == "First City")
    #expect(lookup.completions.count == 2)
  }

  @Test func staysAgainAfterALookupSucceedsOnceOneHasFailed() throws {
    findFirstCity()
    now += 60
    receiveFix(metersNorth: 550)
    try #require(lookup.completions.count == 2)
    lookup.completions[1](nil)
    now += 60
    receiveFix(metersNorth: 550)
    try #require(lookup.completions.count == 3)
    lookup.completions[2]("Second City")
    receiveFix(metersNorth: 1_100)
    #expect(controller.city == "Second City")
  }

  @Test func outlastsAFailedRefreshOnlyNearWhereItWasFound() throws {
    findFirstCity()
    now += 600
    receiveFix(metersNorth: 450)
    try #require(lookup.completions.count == 2)
    lookup.completions[1](nil)
    #expect(controller.city == "First City")
    receiveFix(metersNorth: 550)
    #expect(controller.city == nil)
  }

  @Test(arguments: Loss.allCases, [true, false])
  func isForgottenWhenAccessOrPrecisionIsLost(_ loss: Loss, whileOpen: Bool) {
    findFirstCity()
    if !whileOpen { controller.stop(preservingLastReading: true) }
    loss.set(false, on: sensor)
    #expect(controller.city == nil)
    loss.set(true, on: sensor)
    if !whileOpen { controller.start() }
    receiveFix()
    #expect(controller.location != nil)
    #expect(controller.city == nil)
  }
}
