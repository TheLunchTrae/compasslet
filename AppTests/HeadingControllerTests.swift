import CompassCore
import Observation
import Testing
import XCTest
@testable import Compass

@MainActor
final class HeadingControllerTests: XCTestCase {
  private typealias Sensor = TestHeadingSensor

  func testWaitingLiveStaleAndRecoveryReset() {
    let sensor = Sensor()
    var time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    XCTAssertEqual(controller.status, .waiting)
    XCTAssertEqual(sensor.starts, 1)
    sensor.receive?(.reading(degrees: 359, accuracy: 3, timestamp: time))
    XCTAssertEqual(controller.status, .live)
    XCTAssertEqual(controller.sample?.source, .deviceHeading)
    XCTAssertEqual(controller.sample?.reference, .magnetic)
    time = time.addingTimeInterval(5)
    controller.tick()
    XCTAssertEqual(controller.status, .live)
    time = time.addingTimeInterval(0.001)
    controller.tick()
    XCTAssertEqual(controller.status, .stale)
    XCTAssertNil(controller.sample)
    sensor.receive?(.reading(degrees: 90, accuracy: 3, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 90)
  }

  func testHeadingRateReadingsChangeOnlyTheSample() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    func read(_ degrees: Double) {
      sensor.receive?(.reading(degrees: degrees, accuracy: 2, timestamp: time))
    }
    controller.start()
    XCTAssertFalse(controller.hasSample)
    XCTAssertTrue(notifies({ _ = controller.hasSample }, when: { read(10) }))
    XCTAssertTrue(controller.hasSample)
    // Later readings change only the sample, so the screen around the dial keeps still.
    XCTAssertFalse(
      notifies({ _ = (controller.hasSample, controller.status) }, when: { read(20) }))
    XCTAssertTrue(notifies({ _ = controller.sample }, when: { read(30) }))
    XCTAssertTrue(notifies({ _ = controller.hasSample }, when: { sensor.receive?(.denied) }))
    XCTAssertFalse(controller.hasSample)
    XCTAssertEqual(controller.status, .denied)
  }

  func testUnavailableDoesNotStartSensor() {
    let sensor = Sensor()
    sensor.available = false
    let controller = HeadingController(sensor: sensor)
    controller.start()
    XCTAssertEqual(controller.status, .unavailable)
    XCTAssertEqual(sensor.starts, 0)
    XCTAssertNil(controller.sample)
  }

  func testInvalidAndDeniedClearReadoutAndRecoveryResetsSmoothing() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    sensor.receive?(.reading(degrees: 180, accuracy: 2, timestamp: time))
    sensor.receive?(.reading(degrees: 0, accuracy: -1, timestamp: time))
    XCTAssertEqual(controller.status, .calibration)
    XCTAssertNil(controller.sample)
    sensor.receive?(.reading(degrees: 0, accuracy: 2, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 0)
    sensor.receive?(.denied)
    XCTAssertEqual(controller.status, .denied)
    XCTAssertNil(controller.sample)
    sensor.receive?(.interrupted)
    XCTAssertEqual(controller.status, .interrupted)
  }

  func testStopClearsAndIgnoresLateCallbacks() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: time))
    let priorStops = sensor.stops
    controller.stop()
    XCTAssertEqual(sensor.stops, priorStops + 1)
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.status, .inactive)
    XCTAssertNil(controller.sample)
    controller.start()
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 180)
  }

  func testInactiveSnapshotStopsSensingAndResumeRequiresFreshReading() {
    let sensor = Sensor()
    var time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: time))
    let stops = sensor.stops
    controller.stop(preservingLastReading: true)
    XCTAssertEqual(sensor.stops, stops + 1)
    XCTAssertEqual(controller.status, .inactive)
    XCTAssertEqual(controller.sample?.angle.degrees, 90)
    time += 60
    controller.stop(preservingLastReading: true)
    controller.tick()
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 90)
    controller.start()
    XCTAssertNil(controller.sample)
    XCTAssertEqual(controller.status, .waiting)
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time - 60))
    XCTAssertEqual(controller.status, .stale)
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 180)
  }

  func testSnapshotNeverResurrectsRejectedOrExpiredReadings() {
    let time = Date(timeIntervalSince1970: 1_000)
    for event in [
      HeadingEvent.denied, .interrupted,
      .reading(degrees: 0, accuracy: -1, timestamp: time),
      .reading(degrees: 90, accuracy: 1, timestamp: time - 6),
    ] {
      let sensor = Sensor()
      let controller = HeadingController(sensor: sensor, now: { time })
      controller.start()
      sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: time))
      sensor.receive?(event)
      let status = controller.status
      controller.stop(preservingLastReading: true)
      XCTAssertNil(controller.sample)
      XCTAssertEqual(controller.status, status)
    }
    let sensor = Sensor()
    var now = time
    let controller = HeadingController(sensor: sensor, now: { now })
    controller.start()
    controller.stop(preservingLastReading: true)
    XCTAssertNil(controller.sample)
    controller.start()
    sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: time))
    now += 6
    controller.stop(preservingLastReading: true)
    XCTAssertNil(controller.sample)
    XCTAssertEqual(controller.status, .stale)
  }

  func testAlreadyCancelledRunDoesNotRestartOrEraseSnapshot() async {
    let sensor = Sensor()
    let controller = HeadingController(sensor: sensor)
    controller.start()
    sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: .now))
    controller.stop(preservingLastReading: true)
    let task = Task { await controller.run(preservingLastReadingOnStop: true) }
    task.cancel()
    await task.value
    XCTAssertEqual(sensor.starts, 1)
    XCTAssertEqual(controller.sample?.angle.degrees, 90)
  }

  func testCancellationRetainsSnapshotAndDenialClearsIt() async {
    let sensor = Sensor()
    let controller = HeadingController(sensor: sensor)
    let task = Task { await controller.run(preservingLastReadingOnStop: true) }
    for _ in 0..<100 where sensor.starts == 0 { await Task.yield() }
    XCTAssertEqual(sensor.starts, 1)
    sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: .now))
    task.cancel()
    await task.value
    XCTAssertEqual(controller.status, .inactive)
    XCTAssertEqual(controller.sample?.angle.degrees, 90)
    sensor.receive?(.denied)
    XCTAssertNil(controller.sample)
    XCTAssertEqual(controller.status, .denied)
  }

  func testReducedMotionHoldsSmallChangeAcrossNorthWithNewestMetadata() {
    let sensor = Sensor()
    var time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.setReducedMotion(true)
    controller.start()
    sensor.receive?(.reading(degrees: 358, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 358)
    time = time.addingTimeInterval(1)
    sensor.receive?(.reading(degrees: 1, accuracy: 2, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 358)
    XCTAssertEqual(controller.sample?.accuracyDegrees, 2)
    XCTAssertEqual(controller.sample?.timestamp, time)
    time = time.addingTimeInterval(4.5)
    controller.tick()
    XCTAssertEqual(controller.status, .live)
  }

  func testReducedMotionShowsChangeOfAtLeastOneStepDirectly() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.setReducedMotion(true)
    controller.start()
    sensor.receive?(.reading(degrees: 358, accuracy: 1, timestamp: time))
    sensor.receive?(.reading(degrees: 3, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 3)
    sensor.receive?(.reading(degrees: 359, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 359)
  }

  func testReducedMotionAdoptsOlderTimestampedSampleInsteadOfHoldingIt() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.setReducedMotion(true)
    controller.start()
    sensor.receive?(.reading(degrees: 359, accuracy: 1, timestamp: time))
    sensor.receive?(.reading(degrees: 1, accuracy: 1, timestamp: time.addingTimeInterval(-1)))
    XCTAssertEqual(controller.sample?.angle.degrees, 1)
    XCTAssertEqual(controller.sample?.timestamp, time.addingTimeInterval(-1))
  }

  func testTurningReducedMotionOffResumesSmoothingFromNextReading() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.setReducedMotion(true)
    controller.start()
    sensor.receive?(.reading(degrees: 1, accuracy: 1, timestamp: time))
    controller.setReducedMotion(false)
    sensor.receive?(.reading(degrees: 11, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 11)
    sensor.receive?(.reading(degrees: 15, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 13)
  }

  func testCircularSmoothingAndReducedMotion() {
    let sensor = Sensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    sensor.receive?(.reading(degrees: 359, accuracy: 1, timestamp: time))
    sensor.receive?(.reading(degrees: 1, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 359.5)
    controller.setReducedMotion(true)
    sensor.receive?(.reading(degrees: 90, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 90)
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time))
    XCTAssertEqual(controller.sample?.angle.degrees, 180)
    sensor.receive?(.reading(degrees: 180, accuracy: 1, timestamp: time.addingTimeInterval(1)))
    XCTAssertEqual(controller.status, .stale)
    XCTAssertNil(controller.sample)
  }
}

@MainActor
struct HeadingAfterATurnTests {
  @Test(arguments: [1.0, 2, 5, 9, 30, -5])
  func headingStaysCloseToTheLastReading(turnPerReading: Double) throws {
    let sensor = TestHeadingSensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    var lastReading = try #require(CompassAngle(degrees: 0))
    for reading in 0..<20 {
      lastReading = try #require(CompassAngle(degrees: turnPerReading * Double(reading)))
      sensor.receive?(.reading(degrees: lastReading.degrees, accuracy: 3, timestamp: time))
    }
    let shown = try #require(controller.sample?.angle)
    #expect(abs(shown.shortestDelta(to: lastReading)) <= 2.001)
  }
}

/// Whether reading what `read` reads is told of a change when `change` runs.
@MainActor
func notifies(_ read: () -> Void, when change: () -> Void) -> Bool {
  let flag = ObservationFlag()
  withObservationTracking {
    read()
  } onChange: {
    flag.raise()
  }
  change()
  return flag.raised
}

/// Records that an observation fired, from its `Sendable` change handler.
final class ObservationFlag: @unchecked Sendable {
  private(set) var raised = false
  func raise() { raised = true }
}

@MainActor
struct HeadingAccessibilityTests {
  @Test func oneDegreeIsSpokenInTheSingular() {
    let sensor = TestHeadingSensor()
    let time = Date(timeIntervalSince1970: 1_000)
    let controller = HeadingController(sensor: sensor, now: { time })
    controller.start()
    sensor.receive?(.reading(degrees: 1, accuracy: 1, timestamp: time))
    #expect(
      controller.accessibilitySummary
        == "1 degree, north, magnetic heading. Accuracy plus or minus 1 degree.")
  }
}
