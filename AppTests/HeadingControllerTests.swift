import ActivityKit
import CompassCore
import CoreLocation
import CoreMotion
import Observation
import QuartzCore
import SwiftUI
import Synchronization
import UIKit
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
    sensor.receive?(.reading(degrees: 19, accuracy: 1, timestamp: time))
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

// MARK: - Temporary timing test, removed after one run

/// Each test ends in a failure so its numbers show in the job's log.
@MainActor
final class TemporaryRuntimeTimings: XCTestCase {
  private static let suiteName = "temporary.runtime.timings"

  private struct HeadingInput {
    let sensor: TestHeadingSensor
    let controller: HeadingController
    let clock: TimingClock
    let counter: TimingCounter
  }

  // MARK: The phone's compass, for each heading

  func testHeadingUpdate() throws {
    var lines = ["Reduce Motion \(UIAccessibility.isReduceMotionEnabled)"]
    defer {
      restoreCompassView()
      report("heading update", lines)
    }
    let appearance = AppearanceStore.shared.preferences.values(for: .phone)
    let sizes: [(String, UIContentSizeCategory)] = [
      ("standard text", .large), ("largest text", .accessibilityExtraExtraExtraLarge),
    ]
    for (sizeName, size) in sizes {
      let input = makeHeadingInput()
      let controller = input.controller
      CompassView.makeHeadingController = { controller }
      CompassView.makeLocationController = {
        PhoneLocationController(sensor: TestPhoneLocationSensor(), cityLookup: TestCityLookup())
      }
      let screen = CompassView(drive: makeDrive(), onboarding: try makeOnboarding(touring: false))
        .overlay { TimingProbe(compass: controller, counter: input.counter) }
      let window = try show(AnyView(screen), textSize: size)
      let deadline = CACurrentMediaTime() + 3
      while input.sensor.starts == 0, CACurrentMediaTime() < deadline { settle(window, 0.05) }
      let started = input.sensor.starts > 0
      lines.append("\(sizeName), window \(window.bounds.size), sensor started \(started)")
      if input.sensor.starts == 0 { controller.start() }
      settle(window, 0.3)
      lines += headingUpdates("\(sizeName), whole screen", input, in: window, seconds: 4)
      close(window)
      for part in TimingPart.allCases {
        let input = makeHeadingInput()
        let view = TimingHeadingView(
          compass: input.controller, appearance: appearance, part: part, counter: input.counter)
        let window = try show(AnyView(view), textSize: size)
        input.controller.start()
        settle(window, 0.1)
        lines += headingUpdates("\(sizeName), \(part.rawValue)", input, in: window, seconds: 2)
        close(window)
      }
    }
  }

  private func makeHeadingInput() -> HeadingInput {
    let sensor = TestHeadingSensor()
    let clock = TimingClock()
    return HeadingInput(
      sensor: sensor, controller: HeadingController(sensor: sensor, now: { clock.now }),
      clock: clock, counter: TimingCounter())
  }

  private func headingUpdates(
    _ name: String, _ input: HeadingInput, in window: UIWindow, seconds: Double
  ) -> [String] {
    var degrees = 0.0
    func send() {
      degrees = (degrees + 3).truncatingRemainder(dividingBy: 360)
      input.clock.now += 0.1
      input.sensor.receive?(
        .reading(degrees: degrees, accuracy: 5, timestamp: input.clock.now))
    }
    for _ in 0..<20 {
      send()
      pump(window)
    }
    input.counter.count = 0
    var totals: [Double] = []
    var models: [Double] = []
    let deadline = CACurrentMediaTime() + seconds
    let processorStart = threadProcessorMilliseconds()
    while totals.count < 150, CACurrentMediaTime() < deadline {
      let start = CACurrentMediaTime()
      send()
      models.append(milliseconds(since: start))
      pump(window)
      totals.append(milliseconds(since: start))
    }
    let processor = threadProcessorMilliseconds() - processorStart
    let updates = Double(max(1, totals.count))
    let draws = Double(input.counter.count) / updates
    let idleStart = threadProcessorMilliseconds()
    var idles: [Double] = []
    for _ in 0..<50 {
      let start = CACurrentMediaTime()
      pump(window)
      idles.append(milliseconds(since: start))
    }
    let idleProcessor = threadProcessorMilliseconds() - idleStart
    let means = String(
      format: "  main thread CPU mean %.4f ms, with no update %.4f ms, draws per update %.2f",
      processor / updates, idleProcessor / 50, draws)
    return [
      timingSummary(name, totals),
      means,
      "  status \(input.controller.status)",
      timingSummary("  of which the controller alone", models),
      timingSummary("  with no update", idles),
    ]
  }

  // MARK: Opening screens

  func testOpeningScreens() throws {
    var lines: [String] = []
    defer {
      restoreCompassView()
      report("opening screens", lines)
    }
    CompassView.makeHeadingController = { HeadingController(sensor: TestHeadingSensor()) }
    CompassView.makeLocationController = {
      PhoneLocationController(sensor: TestPhoneLocationSensor(), cityLookup: TestCityLookup())
    }
    lines += try opening("empty view") { AnyView(Color.clear) }
    lines += try opening("compass") {
      AnyView(
        CompassView(drive: makeDrive(), onboarding: try makeOnboarding(touring: false)))
    }
    lines += try opening(
      "compass, largest text", textSize: .accessibilityExtraExtraExtraLarge
    ) {
      AnyView(
        CompassView(drive: makeDrive(), onboarding: try makeOnboarding(touring: false)))
    }
    lines += try opening("compass with the welcome tour") {
      AnyView(
        CompassView(drive: makeDrive(), onboarding: try makeOnboarding(touring: true)))
    }
    lines += try opening("Settings") {
      AnyView(CompassSettingsView(drive: makeDrive(), showTour: {}))
    }
    lines += try opening("Settings > Appearance") {
      AnyView(NavigationStack { AppearanceSettingsView() })
    }
    lines += try opening("Appearance > In-App Compass") {
      AnyView(NavigationStack { AppearanceDetailView(surface: .phone) })
    }
    lines += try opening("Appearance > Live Activity") {
      AnyView(NavigationStack { AppearanceDetailView(surface: .activity) })
    }
    lines += try opening("Settings > Live Activity") {
      AnyView(NavigationStack { LiveActivitySettingsView() })
    }
    lines.append(try tourSteps())
  }

  private func opening(
    _ name: String, textSize: UIContentSizeCategory = .large, _ make: () throws -> AnyView
  ) throws -> [String] {
    var layouts: [Double] = []
    var settling: [Double] = []
    for _ in 0..<6 {
      let start = CACurrentMediaTime()
      let window = try show(try make(), textSize: textSize)
      window.layoutIfNeeded()
      CATransaction.flush()
      layouts.append(milliseconds(since: start))
      let processorStart = threadProcessorMilliseconds()
      settle(window, 0.15)
      settling.append(threadProcessorMilliseconds() - processorStart)
      close(window)
    }
    let firstTime = String(
      format: "  the first time %.2f ms, then %.2f ms", layouts.first ?? 0, settling.first ?? 0)
    return [
      timingSummary("\(name), first layout", Array(layouts.dropFirst())),
      timingSummary("  main thread CPU in the 0.15 s after", Array(settling.dropFirst())),
      firstTime,
    ]
  }

  private func tourSteps() throws -> String {
    var values: [Double] = []
    for _ in 0..<3 {
      let onboarding = try makeOnboarding(touring: true)
      let window = try show(AnyView(CompassView(drive: makeDrive(), onboarding: onboarding)))
      settle(window, 0.2)
      for _ in 0..<2 {
        let start = CACurrentMediaTime()
        onboarding.advance(carPlayConnected: false)
        pump(window)
        values.append(milliseconds(since: start))
        settle(window, 0.1)
      }
      close(window)
    }
    return timingSummary("welcome tour, next step", values)
  }

  // MARK: What a launch creates

  func testLaunchPieces() throws {
    var lines: [String] = []
    defer { report("launch pieces", lines) }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let defaults = try makeDefaults()
    defer { try? FileManager.default.removeItem(at: directory) }
    lines.append(timing("CLLocationManager()", count: 40) { _ = CLLocationManager() })
    lines.append(
      timing("CMMotionActivityManager()", count: 40) { _ = CMMotionActivityManager() })
    lines.append(
      timing("CMMotionActivityManager.isActivityAvailable()") {
        _ = CMMotionActivityManager.isActivityAvailable()
      })
    lines.append(
      timing("DeviceTravelLocationSensor()", count: 40) { _ = DeviceTravelLocationSensor() })
    lines.append(
      timing("SetupStatus from a new device sensor", count: 40) {
        _ = DriveSessionController.SetupStatus(sensor: DeviceTravelLocationSensor())
      })
    lines.append(
      timing("CompassActivityController()", count: 40) {
        _ = CompassActivityController(refreshInterval: { 1 })
      })
    lines.append(
      timing("CarAudioRouteMonitor()", count: 40) { _ = CarAudioRouteMonitor { _ in } })
    lines.append(
      timing("DriveSessionController with device sensors", count: 40) {
        _ = DriveSessionController(
          sensor: DeviceTravelLocationSensor(),
          activity: CompassActivityController(refreshInterval: { 1 }),
          carAudioRoute: { CarAudioRouteMonitor.isConnected },
          motionSensor: DeviceMotionActivitySensor())
      })
    lines.append(
      timing("DriveSessionController with test sensors", count: 40) { _ = makeDrive() })
    lines.append(
      timing("CompassDiagnostics, empty store") {
        _ = try? CompassDiagnostics(directory: directory)
      })
    lines.append(timing("AppearanceStore(), App Group") { _ = AppearanceStore() })
    lines.append(
      timing("LiveActivitySettingsStore(), App Group") { _ = LiveActivitySettingsStore() })
    lines.append(timing("OnboardingState()") { _ = OnboardingState(defaults: defaults) })
    lines.append(
      timing("PhoneLocationController with a device sensor") { _ = PhoneLocationController() })
    lines.append(
      timing("HeadingController with a device sensor") {
        _ = HeadingController(sensor: DeviceHeadingSensor())
      })
  }

  // MARK: Saving and encoding

  func testStorage() throws {
    var lines: [String] = []
    defer { report("storage", lines) }
    let defaults = try makeDefaults()
    let group = try XCTUnwrap(UserDefaults(suiteName: AppearanceStore.suiteName))
    let key = "temporaryRuntimeTimings"
    defer { group.removeObject(forKey: key) }
    let store = AppearanceStore(defaults: defaults)
    let data = try JSONEncoder().encode(store.preferences)
    lines.append("saved appearance is \(data.count) bytes")
    lines.append(
      timing("UserDefaults(suiteName: App Group)") {
        _ = UserDefaults(suiteName: AppearanceStore.suiteName)
      })
    lines.append(
      timing("App Group read") { _ = group.data(forKey: "compassAppearance") })
    lines.append(timing("AppearanceStore.read") { _ = AppearanceStore.read() })
    var flips = 0
    lines.append(
      timing("App Group write of changed data") {
        flips += 1
        group.set(data + Data("\(flips)".utf8), forKey: key)
      })
    lines.append(
      timing("AppearanceStore.update, a change") {
        store.update { $0.theme = $0.theme == .dark ? .light : .dark }
      })
    lines.append(timing("AppearanceStore.update, no change") { store.update { _ in } })
    let activityStore = LiveActivitySettingsStore(defaults: defaults)
    lines.append(
      timing("LiveActivitySettingsStore.update, a change") {
        activityStore.update { $0.autoStop = $0.autoStop == .never ? .oneMinute : .never }
      })
    let state = timingState(47)
    let encoded = try JSONEncoder().encode(state)
    lines.append("Live Activity content is \(encoded.count) bytes")
    lines.append(
      try timing("Live Activity content encoded") { _ = try JSONEncoder().encode(state) })
    lines.append(
      try timing("Live Activity content decoded") {
        _ = try JSONDecoder().decode(CompassActivityAttributes.ContentState.self, from: encoded)
      })
  }

  // MARK: CarPlay

  func testCarPlayTemplate() throws {
    var lines: [String] = []
    defer { report("CarPlay template", lines) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let car = UITraitCollection(displayScale: 2)
    var degrees = 0.0
    func nextValue() throws -> CarPlayPresentation {
      degrees = (degrees + 7).truncatingRemainder(dividingBy: 360)
      let sample = try XCTUnwrap(
        CompassSample(
          degrees: degrees, source: .vehicleCourse, reference: .trueNorth, accuracyDegrees: 2,
          timestamp: now))
      return CarPlayPresentation(
        presentation: TravelPresentation(sample: sample, status: .usable), setup: .ready,
        driving: true, now: now)
    }
    lines.append(timing("CarPlayCompassTemplate()", count: 40) { _ = CarPlayCompassTemplate() })
    lines.append(try timing("CarPlayPresentation") { _ = try nextValue() })
    let screen = CarPlayCompassTemplate()
    lines.append(
      try timing("whole template update") { screen.update(try nextValue(), traits: car) })
    lines.append(
      timing("  of which the dial image") {
        _ = CarPlayCompassTemplate.dialImage(course: 59, traits: car)
      })
    lines.append(
      timing("  of which the time") { _ = now.formatted(date: .omitted, time: .standard) })
    lines.append(
      timing("style check with no change") { _ = screen.refresh(traits: car) })
  }

  // MARK: Colors and appearance

  func testColors() throws {
    var lines: [String] = []
    defer { report("colors and appearance", lines) }
    let store = AppearanceStore.shared
    let appearance = store.preferences.values(for: .phone)
    let environment = EnvironmentValues()
    let traits = UITraitCollection(displayScale: 3)
    let accent = try XCTUnwrap(UIColor(named: "AccentColor"))
    lines.append(
      timing("PhoneCompassPresentation from the store") {
        _ = PhoneCompassPresentation(
          appearance: store.preferences.values(for: .phone), reduceMotion: false)
      })
    lines.append(timing("dial tick angles") { _ = appearance.minorTicks.angles })
    lines.append(
      timing("CompassActivityReading") {
        _ = CompassActivityReading(state: timingState(47), isStale: false).bearing
      })
    lines.append(timing("UIColor(named:)") { _ = UIColor(named: "AccentColor") })
    lines.append(timing("UIColor resolved") { _ = accent.resolvedColor(with: traits) })
    lines.append(
      timing("Color.accentColor resolved") { _ = Color.accentColor.resolve(in: environment) })
    lines.append(
      timing("Color of a system color resolved") {
        _ = Color(uiColor: .systemBackground).resolve(in: environment)
      })
    var degrees = 0.0
    lines.append(
      timing("phone dial drawn whole to a bitmap", count: 40) {
        degrees = (degrees + 7).truncatingRemainder(dividingBy: 360)
        let renderer = ImageRenderer(
          content: CompassDial(bearing: degrees, appearance: appearance)
            .frame(width: 300, height: 300))
        renderer.scale = 3
        _ = renderer.renderedPixels
      })
    lines.append(
      timing("phone readout drawn whole to a bitmap", count: 40) {
        degrees = (degrees + 7).truncatingRemainder(dividingBy: 360)
        let renderer = ImageRenderer(
          content: PhoneCompassReadout(bearing: degrees, appearance: appearance))
        renderer.scale = 3
        _ = renderer.renderedPixels
      })
  }

  // MARK: ActivityKit

  /// Runs away from the main actor with a limit, so a call that never returns can't hold the run.
  func testSystemLiveActivity() async {
    let log = TimingLog()
    Task.detached {
      await timeActivityKit(log)
      log.finish()
    }
    let deadline = ContinuousClock.now + .seconds(15)
    while !log.isFinished, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(50))
    }
    if !log.isFinished { log.add("stopped waiting after 15 seconds") }
    report("ActivityKit", log.lines)
  }

  // MARK: Helpers

  private func report(_ title: String, _ lines: [String]) {
    XCTFail("TIMINGS \(title)\n" + lines.joined(separator: "\n"))
  }

  private func restoreCompassView() {
    CompassView.makeHeadingController = { HeadingController(sensor: DeviceHeadingSensor()) }
    CompassView.makeLocationController = { PhoneLocationController() }
  }

  private func makeDefaults() throws -> UserDefaults {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suiteName))
    defaults.removePersistentDomain(forName: Self.suiteName)
    return defaults
  }

  private func makeOnboarding(touring: Bool) throws -> OnboardingState {
    let defaults = try makeDefaults()
    defaults.set(!touring, forKey: OnboardingState.tourCompletedKey)
    return OnboardingState(defaults: defaults)
  }

  private func makeDrive() -> DriveSessionController {
    DriveSessionController(
      sensor: TestTravelSensor(), activity: TestActivityPresenter(),
      clock: TestDriveClock(now: Date()))
  }

  private func show(_ view: AnyView, textSize: UIContentSizeCategory = .large) throws -> UIWindow {
    let scene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.overrideUserInterfaceStyle = .light
    window.traitOverrides.preferredContentSizeCategory = textSize
    window.windowLevel = .alert + 1
    window.rootViewController = UIHostingController(
      rootView: view.environment(\.scenePhase, .active).tint(Color.accentColor))
    window.isHidden = false
    return window
  }

  private func close(_ window: UIWindow) {
    window.isHidden = true
    window.rootViewController = nil
    settle(window, 0.02)
  }

  /// One pass of the run loop, then the layout and commit that a change asked for.
  private func pump(_ window: UIWindow) {
    _ = CFRunLoopRunInMode(.defaultMode, 0, false)
    window.layoutIfNeeded()
    CATransaction.flush()
  }

  private func settle(_ window: UIWindow, _ seconds: Double) {
    _ = CFRunLoopRunInMode(.defaultMode, seconds, false)
    pump(window)
  }
}

private func timeActivityKit(_ log: TimingLog) async {
  log.add(
    timing("areActivitiesEnabled") { _ = ActivityAuthorizationInfo().areActivitiesEnabled })
  log.add(
    timing("activities, none of ours running") {
      _ = Activity<CompassActivityAttributes>.activities.count
    })
  let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
  log.add("enabled \(enabled), running \(Activity<CompassActivityAttributes>.activities.count)")
  guard enabled else { return }
  for round in 1...3 {
    do {
      var state = timingState(47)
      var start = CACurrentMediaTime()
      let activity = try Activity.request(
        attributes: CompassActivityAttributes(),
        content: ActivityContent(state: state, staleDate: state.expiry), pushType: nil)
      log.add(String(format: "round \(round) request %.4f ms", milliseconds(since: start)))
      let activityID = activity.id
      log.add(
        timing("  activities.first(where:) with one running") {
          _ = Activity<CompassActivityAttributes>.activities.first(where: { $0.id == activityID })
        })
      var updates: [Double] = []
      for index in 0..<30 {
        state = timingState(Double(index * 11 % 360))
        start = CACurrentMediaTime()
        await activity.update(ActivityContent(state: state, staleDate: state.expiry))
        updates.append(milliseconds(since: start))
      }
      log.add(timingSummary("  update", updates))
      let finalState = CompassActivityAttributes.ContentState(bearing: nil, status: .unavailable)
      start = CACurrentMediaTime()
      await activity.end(
        ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
      log.add(String(format: "  end %.4f ms", milliseconds(since: start)))
    } catch {
      log.add("round \(round) refused: \(error)")
      return
    }
  }
}

private func timingState(_ degrees: Double) -> CompassActivityAttributes.ContentState {
  let now = Date()
  return CompassActivityAttributes.ContentState(
    bearing: degrees, status: .usable, sampleTime: now, expiry: now.addingTimeInterval(300),
    appearance: AppearanceValues())
}

private func milliseconds(since start: CFTimeInterval) -> Double {
  (CACurrentMediaTime() - start) * 1_000
}

private func threadProcessorMilliseconds() -> Double {
  Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000
}

private func timingSummary(_ name: String, _ values: [Double]) -> String {
  guard !values.isEmpty else { return "\(name): nothing timed" }
  let sorted = values.sorted()
  let numbers = String(
    format: "median %.4f p95 %.4f max %.4f ms", sorted[sorted.count / 2],
    sorted[sorted.count * 95 / 100], sorted[sorted.count - 1])
  return "\(name): n \(sorted.count) \(numbers)"
}

/// Times `work` up to `count` times after the first call and three more, for at most a second.
private func timing(_ name: String, count: Int = 100, _ work: () throws -> Void) rethrows
  -> String
{
  let firstStart = CACurrentMediaTime()
  try work()
  let first = milliseconds(since: firstStart)
  let deadline = CACurrentMediaTime() + 1
  for _ in 0..<3 { try work() }
  var values: [Double] = []
  while values.count < count, values.isEmpty || CACurrentMediaTime() < deadline {
    let start = CACurrentMediaTime()
    try work()
    values.append(milliseconds(since: start))
  }
  let firstCall = String(format: "%.4f", first)
  return "\(timingSummary(name, values)), first call \(firstCall) ms"
}

@MainActor private final class TimingClock {
  var now = Date(timeIntervalSince1970: 1_800_000_000)
}

@MainActor private final class TimingCounter {
  var count = 0
  func add(_ sample: CompassSample?) { if sample != nil { count += 1 } }
}

private final class TimingLog: Sendable {
  private struct State {
    var lines: [String] = []
    var finished = false
  }
  private let state = Mutex(State())
  var lines: [String] { state.withLock { $0.lines } }
  var isFinished: Bool { state.withLock { $0.finished } }
  func add(_ line: String) { state.withLock { $0.lines.append(line) } }
  func finish() { state.withLock { $0.finished = true } }
}

private enum TimingPart: String, CaseIterable {
  case dial = "dial only"
  case readout = "readout only"
  case both = "dial and readout, laid out once"
}

/// Counts how many times SwiftUI redraws for a new heading.
private struct TimingProbe: View {
  let compass: HeadingController
  let counter: TimingCounter

  var body: some View {
    let _ = counter.add(compass.sample)
    Color.clear.frame(width: 1, height: 1)
  }
}

private struct TimingHeadingView: View {
  let compass: HeadingController
  let appearance: AppearanceValues
  let part: TimingPart
  let counter: TimingCounter

  var body: some View {
    let _ = counter.add(compass.sample)
    VStack(spacing: 24) {
      if part != .readout {
        CompassDial(bearing: compass.sample?.angle.degrees, appearance: appearance)
          .frame(width: 300, height: 300)
      }
      if part != .dial {
        PhoneCompassReadout(
          bearing: compass.sample?.angle.degrees ?? 0, appearance: appearance)
      }
    }
  }
}
