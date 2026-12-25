import CompassCore
import CoreLocation
import Foundation
import Observation

enum HeadingEvent {
  case reading(degrees: Double, accuracy: Double, timestamp: Date)
  case denied
  case interrupted
}

@MainActor
protocol HeadingSensor: AnyObject {
  var available: Bool { get }
  var receive: ((HeadingEvent) -> Void)? { get set }
  func start()
  func stop()
}

// Made on the main actor, the manager calls back there, which its delegate protocol can't express.
@MainActor
final class DeviceHeadingSensor: NSObject, HeadingSensor, @preconcurrency CLLocationManagerDelegate
{
  /// Made on the first start, because views build sensors they discard.
  private var manager: CLLocationManager?
  var receive: ((HeadingEvent) -> Void)?
  var available: Bool { CLLocationManager.headingAvailable() }

  func start() {
    if manager == nil {
      let manager = CLLocationManager()
      manager.delegate = self
      manager.headingFilter = 1
      self.manager = manager
    }
    manager?.startUpdatingHeading()
  }
  func stop() { manager?.stopUpdatingHeading() }

  func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
    receive?(
      .reading(
        degrees: newHeading.magneticHeading, accuracy: newHeading.headingAccuracy,
        timestamp: newHeading.timestamp))
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
    let code = (error as? CLError)?.code
    receive?(code == .denied ? .denied : .interrupted)
  }

  #if os(iOS)
    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
      true
    }
  #endif
}

@MainActor @Observable
final class HeadingController {
  enum Status: Equatable {
    case inactive, waiting, live, stale, calibration, unavailable, denied, interrupted
  }

  /// Set through `setStatus(_:)`, only when it changes, so a status that holds across readings
  /// doesn't redraw the views that show it at the heading rate.
  private(set) var status: Status = .inactive
  /// Changes at the heading rate, so views that don't draw it read `hasSample`.
  private(set) var sample: CompassSample?
  private(set) var hasSample = false
  private let sensor: any HeadingSensor
  private let now: () -> Date
  /// The sensor reports only changes, so nothing moves the shown heading once the phone is held
  /// still. Tracking fully from 8° leaves it at most a quarter of that, 2°, from the last reading.
  @ObservationIgnored private var smoother = CompassSmoother(
    fraction: 0.25, fullTrackingDelta: 8)
  @ObservationIgnored private var active = false
  @ObservationIgnored private var reducedMotion = false
  @ObservationIgnored private var session: UUID?
  static let maximumAge: TimeInterval = 5
  /// How far the sensor moves before a stepped dial does, so it doesn't drift with every small
  /// sample. A settled reading can differ from the sensor by up to this many degrees.
  static let reducedMotionStep: Double = 4

  init(sensor: any HeadingSensor, now: @escaping () -> Date = Date.init) {
    self.sensor = sensor
    self.now = now
    sensor.receive = { [weak self] event in self?.receive(event) }
  }

  /// Pass true only while a dial rotates; a text reading is more accurate when smoothed.
  func setReducedMotion(_ value: Bool) {
    reducedMotion = value
    smoother?.reset()
  }

  func start() {
    stop()
    active = true
    guard sensor.available else {
      setStatus(.unavailable)
      return
    }
    setStatus(.waiting)
    sensor.start()
  }

  func stop(preservingLastReading: Bool = false) {
    if preservingLastReading { tick() }
    active = false
    sensor.stop()
    if preservingLastReading {
      smoother?.reset()
      if sample != nil || status == .waiting { setStatus(.inactive) }
    } else {
      clear(.inactive)
    }
  }

  func run(preservingLastReadingOnStop: Bool = false) async {
    guard !Task.isCancelled else { return }
    let token = UUID()
    session = token
    start()
    defer {
      if session == token {
        stop(preservingLastReading: preservingLastReadingOnStop)
        session = nil
      }
    }
    while !Task.isCancelled {
      do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
      guard session == token else { break }
      tick()
    }
  }

  func tick() {
    guard active, let sample else { return }
    if !sample.isFresh(now: now(), maximumAge: Self.maximumAge) { clear(.stale) }
  }

  private func receive(_ event: HeadingEvent) {
    guard active else {
      if case .denied = event { clear(.denied) }
      return
    }
    switch event {
    case .denied: clear(.denied)
    case .interrupted: clear(.interrupted)
    case .reading(let degrees, let accuracy, let timestamp):
      guard
        let reading = CompassSample(
          degrees: degrees, source: .deviceHeading, reference: .magnetic,
          accuracyDegrees: accuracy, timestamp: timestamp)
      else {
        clear(.calibration)
        return
      }
      guard reading.isFresh(now: now(), maximumAge: Self.maximumAge) else {
        clear(.stale)
        return
      }
      if reducedMotion {
        smoother?.reset()
        if let held = heldReading(for: reading) {
          setSample(held)
          setStatus(.live)
          return
        }
      }
      setSample(smoother?.update(reading, now: now(), maximumAge: Self.maximumAge))
      setStatus(sample == nil ? .interrupted : .live)
    }
  }

  /// Holds the angle but adopts the new metadata, so freshness and accuracy stay current.
  private func heldReading(for reading: CompassSample) -> CompassSample? {
    guard let current = sample, reading.timestamp >= current.timestamp,
      abs(current.angle.shortestDelta(to: reading.angle)) < Self.reducedMotionStep
    else { return nil }
    return CompassSample(
      degrees: current.angle.degrees, source: reading.source, reference: reading.reference,
      accuracyDegrees: reading.accuracyDegrees, timestamp: reading.timestamp)
  }

  private func setStatus(_ next: Status) {
    if status != next { status = next }
  }

  private func setSample(_ next: CompassSample?) {
    sample = next
    if hasSample != (next != nil) { hasSample = next != nil }
  }

  private func clear(_ next: Status) {
    setSample(nil)
    smoother?.reset()
    setStatus(next)
  }
}
