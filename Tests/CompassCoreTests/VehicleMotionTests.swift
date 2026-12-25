import CompassCore
import Foundation
import Testing

struct VehicleMotionTests {
  private let time = Date(timeIntervalSince1970: 100)
  private let later = Date(timeIntervalSince1970: 160)

  private let driving = MotionActivityReading(automotive: true)
  private let stoppedAtALight = MotionActivityReading(stationary: true, automotive: true)
  private let standing = MotionActivityReading(stationary: true)
  private let walking = MotionActivityReading(walking: true)

  private var everyState: [VehicleMotion] {
    [.unknown, .inVehicle(moving: true), .inVehicle(moving: false), .onFoot(since: time)]
  }

  @Test func aVehicleShowsWhetherItMovesOrHasStopped() {
    for start in everyState {
      #expect(start.after(driving, now: later) == .inVehicle(moving: true))
      #expect(start.after(stoppedAtALight, now: later) == .inVehicle(moving: false))
    }
  }

  @Test func aVehicleShowsWithMediumConfidenceButNotLow() {
    let fairlySure = MotionActivityReading(automotive: true, confidence: .medium)
    let unsure = MotionActivityReading(automotive: true, confidence: .low)
    #expect(VehicleMotion.unknown.after(fairlySure, now: later) == .inVehicle(moving: true))
    for start in everyState { #expect(start.after(unsure, now: later) == start) }
  }

  @Test func walkingOrRunningAfterAVehicleIsLeavingIt() {
    for activity in [walking, MotionActivityReading(running: true)] {
      for moving in [false, true] {
        let inVehicle = VehicleMotion.inVehicle(moving: moving)
        #expect(inVehicle.after(activity, now: later) == .onFoot(since: later))
      }
    }
  }

  @Test func leavingAVehicleTakesHighConfidence() {
    let inVehicle = VehicleMotion.inVehicle(moving: true)
    let unsure = MotionActivityReading(walking: true, confidence: .low)
    #expect(inVehicle.after(unsure, now: later) == inVehicle)
    for activity in [
      MotionActivityReading(walking: true, confidence: .medium),
      MotionActivityReading(running: true, confidence: .medium),
    ] {
      #expect(inVehicle.after(activity, now: later) == .inVehicle(moving: false))
      #expect(VehicleMotion.unknown.after(activity, now: later) == .unknown)
      let onFoot = VehicleMotion.onFoot(since: time)
      #expect(onFoot.after(activity, now: later) == onFoot)
    }
  }

  /// Core Motion can report cycling from a slow car, so it never counts as leaving one.
  @Test func cyclingChangesNothing() {
    let cycling = MotionActivityReading(cycling: true)
    for start in everyState { #expect(start.after(cycling, now: later) == start) }
  }

  @Test func walkingBeforeAnyVehicleHasShownIsNotLeavingOne() {
    #expect(VehicleMotion.unknown.after(walking, now: later) == .unknown)
  }

  @Test func beingOnFootKeepsItsStartThroughMoreWalkingAndStanding() {
    let onFoot = VehicleMotion.onFoot(since: time)
    #expect(onFoot.after(walking, now: later) == onFoot)
    #expect(onFoot.after(standing, now: later) == onFoot)
  }

  @Test func standingStillStopsAVehicleCountingAsMovingAndChangesNothingElse() {
    let moving = VehicleMotion.inVehicle(moving: true)
    #expect(moving.after(standing, now: later) == .inVehicle(moving: false))
    for start in [VehicleMotion.unknown, .inVehicle(moving: false), .onFoot(since: time)] {
      #expect(start.after(standing, now: later) == start)
    }
  }

  @Test func aReadingThatNamesNoActivityChangesNothing() {
    for start in everyState {
      #expect(start.after(MotionActivityReading(), now: later) == start)
    }
  }

  @Test func aVehicleAndWalkingTogetherIsAVehicle() {
    let both = MotionActivityReading(walking: true, automotive: true)
    #expect(VehicleMotion.onFoot(since: time).after(both, now: later) == .inVehicle(moving: true))
  }
}
