import CompassCore
import Foundation
import Observation

struct CarPlayPresentation: Equatable {
  let bearing: String
  private(set) var courseDegrees: Double?
  private(set) var sampleTimestamp: Date?
  let status: String

  init(
    presentation: TravelPresentation, setup: DriveSessionController.SetupStatus,
    driving: Bool, now: Date
  ) {
    var bearing = "—"
    switch setup {
    case .permissionRequired, .denied: status = "Allow location on iPhone while parked."
    case .restricted: status = "Location access is restricted on iPhone."
    case .servicesDisabled: status = "Turn on Location Services on iPhone while parked."
    case .preciseLocationRequired: status = "Enable Precise Location on iPhone while parked."
    case .ready where !driving: status = "Reopen Compasslet on CarPlay to show your direction."
    case .ready:
      switch presentation.status {
      case .waiting: status = "Start moving"
      case .slow: status = "Stopped or moving too slowly"
      case .unreliable: status = "Direction unreliable"
      case .unavailable: status = "Direction unavailable"
      case .usable:
        if let sample = presentation.sample, sample.isCurrent(at: now) {
          courseDegrees = sample.angle.degrees
          sampleTimestamp = sample.timestamp
          let degrees = sample.angle.roundedDegrees
          bearing = "\(degrees)° \(CompassPoint(angle: sample.angle).abbreviation)"
          status = "Updates every 10 seconds"
        } else {
          status = "Direction unavailable"
        }
      }
    }
    self.bearing = bearing
  }

}

struct CarPlayUpdateGate {
  /// How long a shown bearing stays before another bearing may replace it.
  static let slot: TimeInterval = 10
  private var latest: CarPlayPresentation?
  private var lastBearingUpdate: Date?
  /// When the slot that held back the last value passed in ends, or nil when that value was
  /// shown or already showing. A held value shows only when it is passed in again from then.
  private(set) var heldUntil: Date?

  mutating func update(_ value: CarPlayPresentation, now: Date) -> CarPlayPresentation? {
    heldUntil = nil
    guard value != latest else { return nil }
    // A clock set back before the last bearing ends its slot, rather than lengthening the wait.
    if value.courseDegrees != nil, let lastBearingUpdate, now >= lastBearingUpdate {
      // The same date is compared and reported, so a pass at `heldUntil` is never held again.
      let slotEnd = lastBearingUpdate.addingTimeInterval(Self.slot)
      if now < slotEnd {
        heldUntil = slotEnd
        return nil
      }
    }
    latest = value
    if value.courseDegrees != nil { lastBearingUpdate = now }
    return value
  }
}

/// The slot timer shows a held bearing even when the drive doesn't change again.
@MainActor
final class CarPlayTemplateUpdates {
  private let drive: DriveSessionController
  private let clock: any DriveClock
  private let pass: @MainActor (CarPlayPresentation?) -> Void
  private var gate = CarPlayUpdateGate()
  private var observing: Task<Void, Never>?
  private var slotEnd: (date: Date, timer: DriveTimer)?

  /// `pass` runs on every pass, with the value to show or nil when the template keeps its own.
  init(
    drive: DriveSessionController, clock: any DriveClock = SystemDriveClock(),
    pass: @escaping @MainActor (CarPlayPresentation?) -> Void
  ) {
    self.drive = drive
    self.clock = clock
    self.pass = pass
  }

  isolated deinit { stop() }

  /// The first pass comes once the task starts, after any pass the caller made itself.
  func start() {
    guard observing == nil else { return }
    let drive = drive
    let changes = Observations { @MainActor in
      // Reading everything `update` reads from the drive ends each wait at the next change.
      _ = (drive.presentation, drive.setupStatus, drive.isDriving)
    }
    observing = Task { [weak self] in
      for await _ in changes {
        guard let self, !Task.isCancelled else { return }
        self.update()
      }
    }
  }

  func update() {
    let now = clock.now
    let value = CarPlayPresentation(
      presentation: drive.presentation, setup: drive.setupStatus, driving: drive.isDriving,
      now: now)
    let next = gate.update(value, now: now)
    armSlotEnd()
    pass(next)
  }

  /// A new bearing still waits for the slot of the last one shown.
  func resume() {
    guard observing == nil else { return }
    update()
    start()
  }

  func stop() {
    observing?.cancel()
    observing = nil
    cancelSlotEnd()
  }

  private func armSlotEnd() {
    guard let date = gate.heldUntil else {
      cancelSlotEnd()
      return
    }
    guard slotEnd?.date != date else { return }
    cancelSlotEnd()
    let timer = clock.timer(at: date) { [weak self] in
      guard let self else { return }
      self.slotEnd = nil
      self.update()
    }
    slotEnd = (date, timer)
  }

  private func cancelSlotEnd() {
    slotEnd?.timer.cancel()
    slotEnd = nil
  }
}

/// Lifecycle events never wait behind ActivityKit startup.
@MainActor
final class CarPlayLifecycleBridge {
  private let drive: DriveSessionController
  private var generation = UUID()

  init(drive: DriveSessionController) { self.drive = drive }

  func activate() {
    let token = UUID()
    generation = token
    Task { @MainActor in
      guard generation == token else { return }
      await drive.carPlayActivated()
    }
  }

  func resign() {
    generation = UUID()
    drive.carPlayResignedActive()
  }

  func disconnect() {
    resign()
    drive.carPlayDisconnected()
  }
}
