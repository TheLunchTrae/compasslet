import CompassCore
import Foundation
import Testing

private func point(_ degrees: Double) -> CompassPoint? {
  CompassAngle(degrees: degrees).map(CompassPoint.init(angle:))
}

@Test func compassPointsCoverEverySectorWithCenteredBoundaries() throws {
  #expect(point(0) == .north)
  #expect(point(22.4) == .north)
  #expect(point(22.5) == .northeast)
  #expect(point(45) == .northeast)
  #expect(point(90) == .east)
  #expect(point(135) == .southeast)
  #expect(point(180) == .south)
  #expect(point(225) == .southwest)
  #expect(point(270) == .west)
  #expect(point(315) == .northwest)
  #expect(point(337.4) == .northwest)
  #expect(point(337.5) == .north)
  #expect(point(359.999) == .north)
  #expect(point(360) == .north)
  #expect(point(-45) == .northwest)
}

@Test func compassPointLabelsAndSpokenNamesIdentifyEachDirection() {
  #expect(point(0)?.abbreviation == "N")
  #expect(point(0)?.name == "north")
  #expect(point(45)?.abbreviation == "NE")
  #expect(point(45)?.name == "northeast")
  #expect(point(225)?.abbreviation == "SW")
  #expect(point(225)?.name == "southwest")
  let abbreviations = CompassPoint.allCases.map(\.abbreviation)
  #expect(Set(abbreviations).count == abbreviations.count)
}
