import CompassCore
import Foundation
import Testing

@Test func liveActivityPreferencesStartAsTheBehaviourBeforeTheSettings() {
  let standard = LiveActivityPreferences()
  #expect(standard.updateFrequency == .everySecond)
  #expect(standard.autoStop == .oneMinute)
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
