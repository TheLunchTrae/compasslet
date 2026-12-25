import CompassCore
import Foundation
import Testing

@Test func liveActivityPreferencesStartAsTheBehaviourBeforeTheSettings() {
  let standard = LiveActivityPreferences()
  #expect(standard.updateFrequency == .everySecond)
  #expect(standard.updateFrequency.interval == 1)
  #expect(standard.autoStop == .oneMinute)
  #expect(standard.autoStop.delay == 60)
  // Nothing saved yet, as for everyone before the settings existed.
  #expect(LiveActivityPreferences.decode(nil) == standard)
}

@Test func liveActivityChoicesGiveTheirIntervalsAndDelays() {
  #expect(LiveActivityUpdateFrequency.allCases.map(\.interval) == [1, 5, 15])
  #expect(LiveActivityAutoStop.allCases.map(\.delay) == [60, 300, 900, nil])
}

@Test func liveActivityPreferencesRoundTripAndRecoverFromBadStorage() throws {
  var chosen = LiveActivityPreferences()
  chosen.updateFrequency = .everyFifteenSeconds
  chosen.autoStop = .never
  let data = try JSONEncoder().encode(chosen)
  #expect(LiveActivityPreferences.decode(data) == chosen)
  // The stored form keeps its raw values, so saved choices keep their meaning.
  let stored = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(stored.keys.sorted() == ["autoStop", "updateFrequency"])
  #expect(stored["updateFrequency"] as? Int == 15)
  #expect(stored["autoStop"] as? Int == 0)
  // A missing key, or a value this version doesn't know, keeps the standard choice for it alone.
  #expect(
    LiveActivityPreferences.decode(Data(#"{"autoStop":300}"#.utf8)).updateFrequency == .everySecond)
  let unknown = LiveActivityPreferences.decode(
    Data(#"{"updateFrequency":2,"autoStop":300}"#.utf8))
  #expect(unknown.updateFrequency == .everySecond)
  #expect(unknown.autoStop == .fiveMinutes)
  #expect(LiveActivityPreferences.decode(Data("not json".utf8)) == LiveActivityPreferences())
  #expect(LiveActivityPreferences.decode(Data("[]".utf8)) == LiveActivityPreferences())
}

/// Test builds of 1.1.0 saved a Shortcut Wait Time, which the Start shortcut's Wait Time option
/// replaced. The other choices saved beside it keep their meaning, and the data is marked to be
/// saved again without it.
@Test func liveActivityPreferencesSpotTheWithdrawnShortcutWaitTime() {
  let saved = Data(#"{"updateFrequency":5,"autoStop":0,"shortcutWait":60}"#.utf8)
  let read = LiveActivityPreferences.decode(saved)
  #expect(read.updateFrequency == .everyFiveSeconds)
  #expect(read.autoStop == .never)
  #expect(LiveActivityPreferences.holdsWithdrawnKeys(saved))
  #expect(LiveActivityPreferences.holdsWithdrawnKeys(Data(#"{"shortcutWait":900}"#.utf8)))
  #expect(!LiveActivityPreferences.holdsWithdrawnKeys(Data(#"{"updateFrequency":5}"#.utf8)))
  #expect(!LiveActivityPreferences.holdsWithdrawnKeys(nil))
  #expect(!LiveActivityPreferences.holdsWithdrawnKeys(Data("not json".utf8)))
  #expect(!LiveActivityPreferences.holdsWithdrawnKeys(Data("[]".utf8)))
}

/// Builds before Motion & Fitness became a permission saved a Motion Detection choice. The other
/// choices saved beside it keep their meaning, and the data is marked to be saved again without
/// it.
@Test func liveActivityPreferencesSpotTheWithdrawnMotionDetectionChoice() {
  let saved = Data(#"{"updateFrequency":15,"autoStop":300,"motionDetection":true}"#.utf8)
  let read = LiveActivityPreferences.decode(saved)
  #expect(read.updateFrequency == .everyFifteenSeconds)
  #expect(read.autoStop == .fiveMinutes)
  #expect(LiveActivityPreferences.holdsWithdrawnKeys(saved))
  #expect(LiveActivityPreferences.holdsWithdrawnKeys(Data(#"{"motionDetection":false}"#.utf8)))
}
