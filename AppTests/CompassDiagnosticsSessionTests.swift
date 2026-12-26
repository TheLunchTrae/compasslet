import Foundation
import Testing
@testable import Compass

@Suite
struct CompassDiagnosticsSessionTests {
  @Test(arguments: CompassDiagnostics.Surface.allCases)
  func aLateCallAfterARepeatKeepsTheSession(_ surface: CompassDiagnostics.Surface) throws {
    let store = try Store()
    try store.diagnostics.setEnabled(true)
    try store.observe(surface, active: true, at: 101.25)
    try store.observe(surface, active: true, at: 102)
    try store.observe(surface, active: true, at: 103.5)
    try store.observe(surface, active: true, at: 104.5)
    try store.observe(surface, active: true, at: 105.5)
    try store.observe(surface, active: false, at: 106)
    let snapshot = try store.diagnostics.snapshot()
    let events = snapshot.events.filter { $0.surface == surface }
    #expect(events.map(\.kind) == [.started, .paused])
    #expect(events.map(\.activeSeconds) == [0, 4.75])
    #expect(Set(events.map(\.session)).count == 1)
    #expect(snapshot.surfaces.first { $0.surface == surface }?.activeSeconds == 4.75)
  }

  @Test func aGapOverTwoSecondsAfterARepeatStartsANewSession() throws {
    let store = try Store()
    try store.diagnostics.setEnabled(true)
    try store.observe(.activity, active: true, at: 100)
    try store.observe(.activity, active: true, at: 100.5)
    try store.observe(.activity, active: true, at: 102.75)
    let events = try store.diagnostics.snapshot().events
    #expect(events.map(\.kind) == [.started, .started])
    #expect(events.map(\.activeSeconds) == [0, 0.5])
    #expect(Set(events.map(\.session)).count == 2)
  }

  @Test func eventsRecordUntilTwoSecondsAfterTheLastCallSeen() throws {
    let store = try Store()
    try store.diagnostics.setEnabled(true)
    try store.observe(.activity, active: true, at: 100)
    try store.observe(.activity, active: true, at: 100.75)
    #expect(try store.record(.activity, at: 99.5) == false)
    #expect(try store.record(.activity, at: 102.5))
    #expect(try store.record(.activity, at: 103) == false)
  }
}

private final class Store {
  let diagnostics: CompassDiagnostics
  private let directory: URL

  init() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    diagnostics = try CompassDiagnostics(directory: directory)
  }

  deinit { try? FileManager.default.removeItem(at: directory) }

  func observe(_ surface: CompassDiagnostics.Surface, active: Bool, at seconds: Double) throws {
    try diagnostics.observe(surface, active: active, wall: seconds, uptime: seconds)
  }

  func record(_ surface: CompassDiagnostics.Surface, at seconds: Double) throws -> Bool {
    try diagnostics.record(surface, kind: .updateCompleted, wall: seconds, uptime: seconds)
  }
}
