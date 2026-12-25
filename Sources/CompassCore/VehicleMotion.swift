import Foundation

/// The kinds, as Core Motion reports them, aren't exclusive: a car stopped at a light is
/// `automotive` and `stationary`.
public struct MotionActivityReading: Sendable, Equatable {
  public enum Confidence: Sendable, Equatable { case low, medium, high }

  public var stationary: Bool
  public var walking: Bool
  public var running: Bool
  public var cycling: Bool
  public var automotive: Bool
  public var confidence: Confidence

  public init(
    stationary: Bool = false, walking: Bool = false, running: Bool = false, cycling: Bool = false,
    automotive: Bool = false, confidence: Confidence = .high
  ) {
    self.stationary = stationary
    self.walking = walking
    self.running = running
    self.cycling = cycling
    self.automotive = automotive
    self.confidence = confidence
  }
}

public enum VehicleMotion: Sendable, Equatable {
  /// Motion hasn't shown a vehicle yet, or isn't being read.
  case unknown
  /// `moving` is false at a stop, as at a traffic light or once parked.
  case inVehicle(moving: Bool)
  /// On foot after having been in a vehicle, since this time: its owner left the vehicle.
  case onFoot(since: Date)

  public var isInVehicle: Bool {
    if case .inVehicle = self { return true }
    return false
  }

  /// Leaving a vehicle takes high confidence, because a wrong reading of walking would end a drive
  /// early. Cycling never counts as leaving, since Core Motion can report it from a slow car.
  /// Someone who walks before any vehicle has shown is walking to the car.
  public func after(_ activity: MotionActivityReading, now: Date) -> VehicleMotion {
    guard activity.confidence != .low else { return self }
    if activity.automotive { return .inVehicle(moving: !activity.stationary) }
    guard isInVehicle else { return self }
    if activity.walking || activity.running {
      return activity.confidence == .high ? .onFoot(since: now) : .inVehicle(moving: false)
    }
    return activity.stationary ? .inVehicle(moving: false) : self
  }
}
