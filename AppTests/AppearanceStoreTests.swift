import AVFoundation
import CoreLocation
import CoreMotion
import QuartzCore
import os
import CompassCore
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Compass

// Two of these tests show a window in the app's one scene and wait, against a deadline, for it to
// draw, and one also makes its window key. Swift Testing runs a suite's tests in parallel, and
// main-actor tests still interleave at each await, so run them one at a time: neither then shares
// the scene, key status or the main actor's drawing time with the other while it waits.
@Suite(.serialized) @MainActor
struct AppearanceStoreTests {
  @Test func readoutPickerFillsFormRowAndFallsBackWhenNeeded() async throws {
    let name = "readout-layout-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = AppearanceStore(defaults: defaults)
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)

    func segments(in view: UIView) -> [UISegmentedControl] {
      (view as? UISegmentedControl).map { [$0] }
        ?? view.subviews.flatMap { segments(in: $0) }
    }

    for (width, textSize, hidden, expectsSegments) in [
      (390.0, DynamicTypeSize.large, false, true),
      (744.0, .large, false, true),
      (150.0, .large, false, false),
      (390.0, .accessibility5, false, false),
      (390.0, .large, true, false),
    ] {
      store.update { preferences in
        var value = preferences.values(for: .phone)
        value.showDirection = !hidden
        value.showDegrees = !hidden
        preferences.setValues(value, for: .phone)
      }
      let host = UIHostingController(
        rootView: Form {
          Section {
            Picker("Reference", selection: .constant(0)) {
              Text("First").tag(0)
              Text("Second").tag(1)
            }
            .pickerStyle(.segmented)
          }
          Section {
            AppearanceReadoutControl(surface: .phone, store: store)
          }
        }
        .environment(\.dynamicTypeSize, textSize))
      let window = UIWindow(windowScene: scene)
      window.frame = CGRect(x: 0, y: 0, width: width, height: 1000)
      window.rootViewController = host
      window.isHidden = false
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }
      let deadline = ContinuousClock.now + .seconds(3)
      while segments(in: host.view).count != (expectsSegments ? 2 : 1),
        ContinuousClock.now < deadline
      {
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      }
      host.view.layoutIfNeeded()
      let controls = segments(in: host.view)
      let reference = try #require(controls.first { $0.numberOfSegments == 2 })
      let readout = controls.first { $0.numberOfSegments == 3 }
      #expect((readout != nil) == expectsSegments)
      if expectsSegments {
        let readout = try #require(readout)
        #expect(abs(readout.bounds.width - reference.bounds.width) < 1)
        #expect(readout.bounds.width > 0)
      }
      #expect(store.preferences.values(for: .phone).hasReadout == !hidden)
    }
  }

  @Test func activityCardsFollowTheLastUpdatedChoice() throws {
    let sample = Date(timeIntervalSince1970: 100)
    func render(_ appearance: AppearanceValues, small: Bool, stale: Bool = false) throws
      -> RenderedPixels
    {
      let state = CompassActivityAttributes.ContentState(
        bearing: 45, status: .usable, sampleTime: sample, expiry: nil, appearance: appearance)
      let renderer = ImageRenderer(
        content: CompassActivityCard(state: state, isStale: stale, isSmall: small)
          .frame(width: 300, height: 160)
          .environment(\.dynamicTypeSize, .large)
          .environment(\.colorScheme, .light))
      return try #require(renderer.renderedPixels)
    }
    let original = AppearanceValues()
    var hidden = original
    hidden.lastUpdated = .hidden
    #expect(try render(original, small: false) != render(hidden, small: false))
    #expect(try render(original, small: true) != render(hidden, small: true))
    // A status has no line beneath it, so the Last Updated setting never changes its card.
    for small in [false, true] {
      #expect(
        try render(original, small: small, stale: true) == render(hidden, small: small, stale: true)
      )
    }
    var elapsed = original
    elapsed.lastUpdated = .elapsed
    for small in [false, true] {
      #expect(try render(elapsed, small: small) != render(hidden, small: small))
      // Unavailable cards must never expose a timestamp from a stale payload.
      #expect(
        try render(original, small: small, stale: true)
          == render(elapsed, small: small, stale: true)
      )
    }
  }

  @Test func hiddenTimestampCardsShowOnlyTheReading() throws {
    var appearance = AppearanceValues()
    appearance.lastUpdated = .hidden
    let state = CompassActivityAttributes.ContentState(
      bearing: 45, status: .usable, sampleTime: Date(timeIntervalSince1970: 100),
      expiry: nil, appearance: appearance)
    func render(_ view: some View) throws -> RenderedPixels {
      let renderer = ImageRenderer(
        content: view.frame(width: 300, height: 160)
          .environment(\.dynamicTypeSize, .large)
          .environment(\.colorScheme, .light))
      return try #require(renderer.renderedPixels)
    }
    for small in [false, true] {
      let card = CompassActivityCard(state: state, isSmall: small)
      // Match the card's text proposal and placement; a bare Text can rasterize its trailing
      // degree symbol differently even when the visible content and center are identical.
      let expected: AnyView
      if small {
        // With no line beneath it, the reading fills the card's height alone.
        let reading = GeometryReader { geometry in
          CarPlayReading(
            presentation: CompassActivityReading(state: state, isStale: false),
            size: geometry.size, showsTimestamp: false
          ) {
            Text(verbatim: "Last Updated")
          }
          .frame(width: geometry.size.width, height: geometry.size.height)
        }
        expected = AnyView(
          reading.padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity))
      } else {
        // With no line beneath it, the reading may fill the card's whole height.
        let insets = CompassActivityCard.lockScreenInsets
        let height = LockScreenHeight.heights.upperBound - insets.top - insets.bottom
        let reading = ActivityReading(
          presentation: CompassActivityReading(state: state, isStale: false),
          maximumHeight: height
        )
        .frame(maxWidth: .infinity)
        expected = AnyView(
          LockScreenHeight {
            reading.padding(insets).frame(maxWidth: .infinity)
          })
      }
      let cardPixels = try render(card)
      let expectedPixels = try render(expected)
      #expect(
        cardPixels == expectedPixels,
        "small=\(small): \(cardPixels.difference(from: expectedPixels))")
    }
  }

  @Test func lockScreenCardStaysWithinTheLiveActivityHeightLimits() {
    struct Case {
      var textSize: DynamicTypeSize
      var appearance = AppearanceValues()
      var status = TravelStatus.usable
      var stale = false
      var diagnostics = false
    }
    var cases: [Case] = []
    for textSize in [DynamicTypeSize.xSmall, .large, .accessibility5] {
      for mode in [ActivityTimestampMode.time, .elapsed, .hidden] {
        // "Travel unavailable" is the longest status.
        for status in [TravelStatus.usable, .unavailable] {
          for diagnostics in [false, true] {
            var appearance = AppearanceValues()
            appearance.lastUpdated = mode
            cases.append(
              Case(
                textSize: textSize, appearance: appearance, status: status,
                diagnostics: diagnostics))
          }
        }
      }
    }
    for mode in [ReadoutMode.direction, .degrees] {
      for diagnostics in [false, true] {
        var appearance = AppearanceValues()
        appearance.setReadoutMode(mode)
        cases.append(Case(textSize: .large, appearance: appearance, diagnostics: diagnostics))
      }
    }
    for status in [TravelStatus.waiting, .unreliable, .unavailable] {
      cases.append(Case(textSize: .accessibility5, status: status))
    }
    cases.append(Case(textSize: .accessibility5, stale: true))

    let sample = Date(timeIntervalSince1970: 100)
    let host = UIHostingController(rootView: AnyView(EmptyView()))
    for test in cases {
      let state = CompassActivityAttributes.ContentState(
        bearing: 359, status: test.status, sampleTime: sample, expiry: nil,
        debugUpdateTime: test.diagnostics ? sample : nil, appearance: test.appearance)
      for weight in [LegibilityWeight.regular, .bold] {
        host.rootView = AnyView(
          CompassActivityCard(state: state, isStale: test.stale)
            .environment(\.dynamicTypeSize, test.textSize)
            .environment(\.legibilityWeight, weight))
        // Narrower than any supported banner (a 375-point screen less 22), for margin, and the
        // widest iPhone banners, where the reading is limited by the card's height, not width.
        for width in [298.0, 380, 418] {
          let size = host.sizeThatFits(in: CGSize(width: width, height: 1000))
          // The card reports its full height above 160 points, so an overflow shows here.
          #expect(size.height <= 160, "\(test) \(weight) \(width): \(size.height)")
        }
      }
    }
  }

  /// A status shrinks to fit its two lines rather than growing its card, so the height tests
  /// can't show one that's cut off. At its card's text size with Bold Text, each must fit its
  /// two lines, and its card's height, at the smallest size its card allows, and never break a
  /// word across its lines at full size instead of shrinking.
  @Test func activityStatusesFitTheirCards() {
    let states = [TravelStatus.waiting, .slow, .unreliable, .unavailable].map {
      CompassActivityAttributes.ContentState(bearing: nil, status: $0, sampleTime: nil, expiry: nil)
    }
    let statuses =
      states.map { CompassActivityReading(state: $0, isStale: false).status }
      + [CompassActivityReading(state: states[0], isStale: true).status]
    func width(_ text: Substring, _ font: UIFont) -> CGFloat {
      (String(text) as NSString).size(withAttributes: [.font: font]).width
    }
    func height(_ text: String, _ font: UIFont, width: CGFloat) -> CGFloat {
      let bounds = (text as NSString).boundingRect(
        with: CGSize(width: width, height: .greatestFiniteMagnitude),
        options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil)
      return bounds.height
    }
    // CarPlay's cards less their insets, and the Lock Screen cards less theirs, where the height
    // tests already hold the card to 160 points.
    let insets = CompassActivityCard.lockScreenInsets
    let pointSize = LiveActivityTextSize.status.font(for: .title2).pointSize
    var cards: [(width: CGFloat, height: CGFloat, scale: CGFloat)] = Self.carPlayCards.map {
      ($0.width - 16, $0.height - 8, CompassActivityCard.carPlayStatusScale)
    }
    for width: CGFloat in [298, 380, 418] {
      cards.append(
        (
          width - insets.leading - insets.trailing, .greatestFiniteMagnitude,
          CompassActivityCard.lockScreenStatusScale
        ))
    }
    // Bold Text makes semibold at least bold; heavy leaves margin.
    for weight in [UIFont.Weight.semibold, .bold, .heavy] {
      for card in cards {
        let fullSize = UIFont.systemFont(ofSize: pointSize, weight: weight)
        let font = UIFont.systemFont(ofSize: pointSize * card.scale, weight: weight)
        for status in statuses {
          let words = status.split(separator: " ")
          for word in words {
            #expect(width(word, font) <= card.width, "\(word) \(weight) \(card)")
          }
          let lines = height(status, font, width: card.width)
          #expect(lines <= font.lineHeight * 2 + 1, "\(status) \(weight) \(card): \(lines)")
          #expect(lines <= card.height, "\(status) \(weight) \(card): \(lines)")
          // A word too wide at full size is broken across the lines unless the status then needs
          // more than two lines, or more than its card's height, anyway, which makes it shrink.
          if words.contains(where: { width($0, fullSize) > card.width }) {
            let unscaled = height(status, fullSize, width: card.width)
            #expect(
              unscaled > min(fullSize.lineHeight * 2 + 1, card.height),
              "\(status) \(weight) \(card): \(unscaled)")
          }
        }
      }
    }
  }

  @Test func lockScreenReadingAlwaysShowsItsLine() throws {
    let sample = Date(timeIntervalSince1970: 100)
    func render(_ mode: ActivityTimestampMode, width: CGFloat, textSize: DynamicTypeSize) throws
      -> RenderedPixels
    {
      var appearance = AppearanceValues()
      appearance.lastUpdated = mode
      let state = CompassActivityAttributes.ContentState(
        bearing: 315, status: .usable, sampleTime: sample, expiry: nil, appearance: appearance)
      // At its own height.
      let renderer = ImageRenderer(
        content: CompassActivityCard(state: state)
          .frame(width: width)
          .environment(\.dynamicTypeSize, textSize)
          .environment(\.colorScheme, .light))
      renderer.scale = 3
      return try #require(renderer.renderedPixels)
    }
    for textSize in [DynamicTypeSize.large, .accessibility5] {
      for width in [298.0, 380, 418] {
        // A card without its line would look the same whichever time it shows.
        #expect(
          try render(.time, width: width, textSize: textSize)
            != render(.elapsed, width: width, textSize: textSize), "\(textSize) \(width)")
      }
    }
  }

  @Test func lockScreenReadingLeavesRoomForDiagnosticTimes() throws {
    let sample = Date(timeIntervalSince1970: 100)
    func render(update: Date, width: CGFloat) throws -> RenderedPixels {
      let state = CompassActivityAttributes.ContentState(
        bearing: 315, status: .usable, sampleTime: sample, expiry: nil, debugUpdateTime: update)
      let renderer = ImageRenderer(
        content: CompassActivityCard(state: state)
          .frame(width: width)
          .environment(\.dynamicTypeSize, .large)
          .environment(\.colorScheme, .light))
      renderer.scale = 3
      return try #require(renderer.renderedPixels)
    }
    for width in [298.0, 380, 418] {
      // A card without its diagnostic times would look the same whichever time they show.
      #expect(
        try render(update: sample, width: width)
          != render(update: sample.addingTimeInterval(1), width: width), "\(width)")
    }
  }

  @Test func carPlayCardStaysWithinItsSize() {
    let sample = Date(timeIntervalSince1970: 100)
    let host = UIHostingController(rootView: AnyView(EmptyView()))
    for weight in [LegibilityWeight.regular, .bold] {
      for mode in [ActivityTimestampMode.time, .elapsed, .hidden] {
        for status in [
          TravelStatus.usable, .slow, .waiting, .unreliable, .unavailable,
        ] {
          var appearance = AppearanceValues()
          appearance.lastUpdated = mode
          let state = CompassActivityAttributes.ContentState(
            bearing: 359, status: status, sampleTime: sample, expiry: nil,
            appearance: appearance)
          host.rootView = AnyView(
            CompassActivityCard(state: state, isSmall: true)
              .environment(\.legibilityWeight, weight))
          // The card reports its full height when its content is taller, so an overflow shows here.
          for card in Self.carPlayCards {
            let size = host.sizeThatFits(in: card)
            #expect(size.height <= card.height, "\(card) \(weight) \(mode) \(status): \(size)")
          }
        }
      }
    }
  }

  /// CarPlay Dashboard's Live Activity sizes.
  private static let carPlayCards = [
    CGSize(width: 240, height: 78), CGSize(width: 240, height: 100), CGSize(width: 170, height: 78),
  ]
  /// CarPlay Dashboard's Live Activity card inside its insets.
  private static let carPlayContent = CGSize(width: 224, height: 70)

  /// The size of a CarPlay reading laid out for the card's content size.
  private func carPlayReadingSize(
    bearing: Double = 315, appearance: AppearanceValues = AppearanceValues(),
    textSize: DynamicTypeSize = .large, weight: LegibilityWeight = .regular,
    showsTimestamp: Bool = true
  ) -> CGSize {
    let state = CompassActivityAttributes.ContentState(
      bearing: bearing, status: .usable, sampleTime: nil, expiry: nil, appearance: appearance)
    let host = UIHostingController(
      rootView: CarPlayReading(
        presentation: CompassActivityReading(state: state, isStale: false),
        size: Self.carPlayContent, showsTimestamp: showsTimestamp
      ) {
        Text("Last Updated 12:58 PM").font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
      }
      .environment(\.locale, Locale(identifier: "en_US"))
      .environment(\.dynamicTypeSize, textSize)
      .environment(\.legibilityWeight, weight))
    return host.sizeThatFits(in: CGSize(width: Self.carPlayContent.width, height: 1000))
  }

  @Test func carPlayReadingFillsItsCardWithoutOutgrowingIt() {
    var directionFirst = AppearanceValues()
    directionFirst.shortReadout = .direction
    for appearance in [AppearanceValues(), directionFirst] {
      let textSizes: [DynamicTypeSize] = [
        .xSmall, .large, .xxxLarge, .accessibility3, .accessibility5,
      ]
      for textSize in textSizes {
        for weight in [LegibilityWeight.regular, .bold] {
          for showsTimestamp in [true, false] {
            let size = carPlayReadingSize(
              appearance: appearance, textSize: textSize, weight: weight,
              showsTimestamp: showsTimestamp)
            #expect(
              size.height <= Self.carPlayContent.height + 0.5,
              "\(textSize) \(weight) \(showsTimestamp): \(size)")
            #expect(size.width <= Self.carPlayContent.width + 0.5, "\(textSize) \(weight)")
          }
        }
      }
    }
    // The widest reading sets the reading's width, so a reading as large as the card allows spans
    // it, less the step between sizes, whether or not its line is beneath it.
    for showsTimestamp in [true, false] {
      let width = carPlayReadingSize(showsTimestamp: showsTimestamp).width
      #expect(width > Self.carPlayContent.width * 0.95, "\(showsTimestamp): \(width)")
    }
  }

  @Test func carPlayReadingShowsItsLineOnlyWhenItFits() {
    let height = Self.carPlayContent.height
    let standard = CarPlayReading<EmptyView>.sizing(height: height, showsTimestamp: true)
    #expect(standard.showsLine)
    #expect(standard.readingHeight < height)

    let hidden = CarPlayReading<EmptyView>.sizing(height: height, showsTimestamp: false)
    #expect(!hidden.showsLine)
    #expect(hidden.readingHeight == height)

    // A card too short for the smallest reading and its line keeps the reading alone.
    let short = CarPlayReading<EmptyView>.sizing(height: 40, showsTimestamp: true)
    #expect(!short.showsLine)
    #expect(short.readingHeight == 40)
  }

  /// The Live Activity is laid out for its space alone: the system text size changes nothing in
  /// it, on the Lock Screen, in CarPlay or in the expanded Dynamic Island.
  @Test func liveActivityIgnoresTheSystemTextSize() throws {
    let sample = Date(timeIntervalSince1970: 100)
    var appearance = AppearanceValues()
    appearance.lastUpdated = .time
    let reading = CompassActivityAttributes.ContentState(
      bearing: 315, status: .usable, sampleTime: sample, expiry: nil, appearance: appearance)
    let status = CompassActivityAttributes.ContentState(
      bearing: nil, status: .waiting, sampleTime: nil, expiry: nil, appearance: appearance)
    func render(_ view: some View, textSize: DynamicTypeSize) throws -> RenderedPixels {
      let renderer = ImageRenderer(
        content:
          view
          .environment(\.locale, Locale(identifier: "en_US"))
          .environment(\.dynamicTypeSize, textSize)
          .environment(\.colorScheme, .light))
      return try #require(renderer.renderedPixels)
    }
    for state in [reading, status] {
      let views: [(String, AnyView)] = [
        ("Lock Screen", AnyView(CompassActivityCard(state: state).frame(width: 380))),
        (
          "CarPlay",
          AnyView(CompassActivityCard(state: state, isSmall: true).frame(width: 240, height: 78))
        ),
        (
          "Dynamic Island",
          AnyView(CompassActivityView(state: state).frame(width: 300, height: 120))
        ),
      ]
      for (name, view) in views {
        let standard = try render(view, textSize: .large)
        for textSize in [DynamicTypeSize.xSmall, .xxxLarge, .accessibility5] {
          let pixels = try render(view, textSize: textSize)
          #expect(
            pixels == standard,
            "\(name) \(state.status) \(textSize): \(pixels.difference(from: standard))")
        }
      }
    }
  }

  @Test func activityReadingAlwaysTriesItsMinimumSize() {
    for minimum: CGFloat in [28, 34, 50, 51, 56] {
      for maximum: CGFloat in [40, 57, 58, 96] {
        let sizes = ActivityReading.sizes(minimum: minimum, maximum: maximum)
        #expect(sizes.last == minimum, "\(minimum) \(maximum): \(sizes)")
        #expect(zip(sizes, sizes.dropFirst()).allSatisfy { $0 > $1 }, "\(sizes)")
      }
    }
  }

  @Test func carPlayReadingKeepsOneSizeForEveryDirection() {
    let bearings = Array(stride(from: 0.0, to: 360, by: 22.5)) + [7, 359]
    for textSize in [DynamicTypeSize.large, .accessibility5] {
      let sizes = bearings.map { carPlayReadingSize(bearing: $0, textSize: textSize) }
      let heights = Set(sizes.map(\.height))
      #expect(heights.count == 1, "\(textSize): \(heights)")
    }
  }

  /// The narrowest Lock Screen card's content: a 375-point iPhone with Display Zoom is 320
  /// points wide, less 22 points for the banner and 28 for the card's side insets.
  private static let narrowestLine: CGFloat = 270
  /// A 402-point iPhone's Lock Screen card content, less the same banner and insets.
  private static let typicalLine: CGFloat = 352

  /// The height of a Lock Screen reading on a line of the given width, with room for any size.
  private func readingHeight(
    bearing: Double, appearance: AppearanceValues = AppearanceValues(), width: CGFloat,
    textSize: DynamicTypeSize = .large, weight: LegibilityWeight = .regular
  ) -> CGFloat {
    let state = CompassActivityAttributes.ContentState(
      bearing: bearing, status: .usable, sampleTime: nil, expiry: nil, appearance: appearance)
    let host = UIHostingController(
      rootView: ActivityReading(
        presentation: CompassActivityReading(state: state, isStale: false), maximumHeight: 200
      )
      .environment(\.locale, Locale(identifier: "en_US"))
      .environment(\.dynamicTypeSize, textSize)
      .environment(\.legibilityWeight, weight))
    return host.sizeThatFits(in: CGSize(width: width, height: 1000)).height
  }

  @Test func lockScreenReadingKeepsOneSizeForEveryDirection() {
    // Every point, and one-, two- and three-digit angles.
    let bearings = Array(stride(from: 0.0, to: 360, by: 22.5)) + [7, 359]
    var degreesOnly = AppearanceValues()
    degreesOnly.showDirection = false
    var directionOnly = AppearanceValues()
    directionOnly.showDegrees = false
    for appearance in [AppearanceValues(), degreesOnly, directionOnly] {
      for weight in [LegibilityWeight.regular, .bold] {
        for width in [Self.narrowestLine, Self.typicalLine] {
          let heights = Set(
            bearings.map {
              readingHeight(bearing: $0, appearance: appearance, width: width, weight: weight)
            })
          #expect(heights.count == 1, "\(appearance) \(weight) \(width): \(heights)")
        }
      }
    }
  }

  @Test func widestBearingIsAtLeastAsWideAsEveryReading() {
    func width(_ text: String, weight: LegibilityWeight) -> CGFloat {
      let host = UIHostingController(
        rootView: Text(verbatim: text)
          .font(.system(size: 100, weight: .semibold)).monospacedDigit()
          .environment(\.legibilityWeight, weight))
      let unbounded = CGFloat.greatestFiniteMagnitude
      return host.sizeThatFits(in: CGSize(width: unbounded, height: unbounded)).width
    }
    let state = CompassActivityAttributes.ContentState(
      bearing: 0, status: .usable, sampleTime: nil, expiry: nil)
    let widest = CompassActivityReading(state: state, isStale: false).widestBearing
    for weight in [LegibilityWeight.regular, .bold] {
      let limit = width(widest, weight: weight)
      for point in CompassPoint.allCases {
        for degrees in ["0°", "111°", "359°", "888°"] {
          let reading = "\(point.abbreviation) \(degrees)"
          #expect(width(reading, weight: weight) <= limit + 0.5, "\(reading) \(weight)")
        }
      }
    }
  }

  @Test func lockScreenReadingIsFarLargerThanTheLargeTitle() {
    let host = UIHostingController(
      rootView: Text(verbatim: "NE 47°").font(.largeTitle.weight(.semibold)).monospacedDigit()
        .environment(\.dynamicTypeSize, .large))
    let title = host.sizeThatFits(in: CGSize(width: Self.typicalLine, height: 1000)).height
    let reading = readingHeight(bearing: 47, width: Self.typicalLine)
    #expect(reading >= title * 1.6, "\(reading) vs \(title)")
  }

  /// Degrees on their own leave more of the line free, so they're larger than beside a direction.
  @Test func lockScreenReadingOfOneFieldIsLarger() {
    var degreesOnly = AppearanceValues()
    degreesOnly.setReadoutMode(.degrees)
    let both = readingHeight(bearing: 315, width: Self.typicalLine)
    let degrees = readingHeight(bearing: 315, appearance: degreesOnly, width: Self.typicalLine)
    #expect(degrees > both * 1.5, "\(degrees) vs \(both)")
  }

  /// The reading is always as large as its line allows: a smaller text size doesn't shrink it,
  /// and a larger one can't widen the line.
  @Test func lockScreenReadingIgnoresTheTextSize() {
    let heights = Set(
      [DynamicTypeSize.xSmall, .small, .large, .xxxLarge, .accessibility5].map {
        readingHeight(bearing: 47, width: Self.typicalLine, textSize: $0)
      })
    #expect(heights.count == 1, "\(heights)")
  }

  /// A custom text size saved for the Live Activity before it was removed changes nothing.
  @Test func lockScreenCardIgnoresASavedCustomTextSize() {
    func height(_ appearance: AppearanceValues) -> CGFloat {
      var appearance = appearance
      appearance.lastUpdated = .hidden
      let state = CompassActivityAttributes.ContentState(
        bearing: 47, status: .usable, sampleTime: nil, expiry: nil, appearance: appearance)
      let host = UIHostingController(
        rootView: CompassActivityCard(state: state).environment(\.dynamicTypeSize, .large))
      return host.sizeThatFits(in: CGSize(width: Self.typicalLine + 28, height: 1000)).height
    }
    for size in [ReadoutTextSize.xSmall, .accessibility5] {
      var custom = AppearanceValues()
      custom.useSystemTextSize = false
      custom.customTextSize = size
      #expect(height(custom) == height(AppearanceValues()), "\(size)")
    }
  }

  private func idealWidth(_ view: some View) -> CGFloat {
    let styled = view.font(.caption2).monospacedDigit()
      .environment(\.locale, Locale(identifier: "en_US"))
      .environment(\.dynamicTypeSize, LiveActivityTextSize.lockScreenLine)
      .environment(\.legibilityWeight, .bold)
    let host = UIHostingController(rootView: styled)
    let unbounded = CGFloat.greatestFiniteMagnitude
    return host.sizeThatFits(in: CGSize(width: unbounded, height: unbounded)).width
  }

  @Test func shortLastUpdatedTimeFitsTheNarrowestLockScreenCard() throws {
    // A two-digit hour is the widest 12-hour time, which US English uses.
    let sample = try #require(
      Calendar.current.date(bySettingHour: 12, minute: 58, second: 0, of: .now))
    let width = idealWidth(Text("Updated \(sample, style: .time)"))
    #expect(width * CompassActivityCard.captionScale <= Self.narrowestLine, "\(width)")
  }

  @Test func widestElapsedTimerFitsTheNarrowestLockScreenCard() {
    // The timer never shrinks, and the line drops its label before it would truncate.
    let width = idealWidth(Text(verbatim: ActivityTimestamp.widestTimer))
    #expect(width <= Self.narrowestLine, "\(width)")
  }

  @Test func elapsedTimerStopsWithinTheWidthItsLineLeavesIt() throws {
    func render(age: TimeInterval) throws -> RenderedPixels {
      var appearance = AppearanceValues()
      appearance.lastUpdated = .elapsed
      let state = CompassActivityAttributes.ContentState(
        bearing: 45, status: .usable, sampleTime: .now.addingTimeInterval(-age), expiry: nil,
        appearance: appearance)
      let renderer = ImageRenderer(
        content: CompassActivityCard(state: state)
          .frame(width: 380)
          .environment(\.dynamicTypeSize, .large)
          .environment(\.colorScheme, .light))
      return try #require(renderer.renderedPixels)
    }
    // A Live Activity stays on the Lock Screen for at most 12 hours, so the timers of older
    // readings have stopped at the same value, and a younger reading's is still counting.
    let stopped = try render(age: 13 * 60 * 60)
    #expect(try render(age: 40 * 60 * 60) == stopped)
    #expect(try render(age: 60 * 60) != stopped)
    // The line is laid out once with the widest timer, and the system advances the timer
    // without laying it out again, so the time it stops at must fit that width.
    let interval = ActivityTimestamp.elapsedInterval(since: .now)
    let style = Duration.TimeFormatStyle(pattern: .hourMinuteSecond)
      .locale(Locale(identifier: "en_US"))
    let last = Duration.seconds(interval.upperBound.timeIntervalSince(interval.lowerBound))
      .formatted(style)
    #expect(
      idealWidth(Text(verbatim: last))
        <= idealWidth(Text(verbatim: ActivityTimestamp.widestTimer)), "\(last)")
  }

  @Test func elapsedLineIsCenteredLikeTheLastUpdatedTime() throws {
    // The same space on each side of what the line draws, at a short time and past an hour.
    for age: TimeInterval in [12, 3_723] {
      let renderer = ImageRenderer(
        content: ActivityTimestamp(sample: .now.addingTimeInterval(-age), mode: .elapsed)
          .font(.caption2)
          .frame(width: 300)
          .environment(\.dynamicTypeSize, .large)
          .environment(\.colorScheme, .light))
      renderer.scale = 3
      let pixels = try #require(renderer.renderedPixels)
      let drawnColumns = (0..<pixels.width).filter { column in
        (0..<pixels.height).contains { row in
          pixels.bytes[(row * pixels.width + column) * 4 + 3] > 0
        }
      }
      let leading = try #require(drawnColumns.first)
      let trailing = pixels.width - 1 - (try #require(drawnColumns.last))
      // Within about a point and a half, which pixel rounding and the glyphs' side bearings
      // can account for; a time left off center is out by at least a digit's width.
      #expect(abs(leading - trailing) <= 5, "\(age): \(leading), \(trailing)")
    }
  }

  @Test func phonePreviewRendersDialChoicesAndReducedMotionFallback() throws {
    func render(_ value: AppearanceValues, reduceMotion: Bool = false) throws -> RenderedPixels {
      let renderer = ImageRenderer(
        content: AppearancePreview(appearance: value, reduceMotion: reduceMotion)
          .frame(width: 280)
          .environment(\.dynamicTypeSize, .large)
          .environment(\.colorScheme, .light))
      renderer.scale = 1
      return try #require(renderer.renderedPixels)
    }
    let initial = AppearanceValues()
    let original = try render(initial)
    var changed = initial
    changed.minorTicks = .none
    #expect(try render(changed) != original)
    changed = initial
    changed.cardinalLabels = .hidden
    #expect(try render(changed) != original)
    changed = initial
    changed.rotation = .arrow
    #expect(try render(changed) != original)
    changed.showDirection = false
    changed.showDegrees = false
    let steady = try render(changed, reduceMotion: true)
    let restored = try render(changed.requiringReadout(), reduceMotion: true)
    #expect(steady == restored)
    changed.reducedMotionDial = .rotatingDial
    let dial = try render(changed, reduceMotion: true)
    #expect(dial.height > steady.height)
    // Keep the Dial is a static example, identical to the ordinary dial preview.
    #expect(try render(changed) == dial)
  }

  @Test func readoutSelectionPreservesHiddenLegacyValuesUntilExplicitChoice() throws {
    let name = "readout-editor-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = AppearanceStore(defaults: defaults)
    store.update { preferences in
      var hidden = preferences.values(for: .phone)
      hidden.showDirection = false
      hidden.showDegrees = false
      hidden.rotation = .arrow
      preferences.setValues(hidden, for: .phone)
    }
    let phone = AppearanceReadoutControl(surface: .phone, store: store)
    #expect(phone.selection == nil)
    #expect(!AppearanceStore.read(from: defaults).values(for: .phone).hasReadout)
    for mode in ReadoutMode.allCases {
      phone.select(mode)
      #expect(phone.selection == mode)
      let saved = AppearanceStore.read(from: defaults)
      #expect(saved.values(for: .phone).readoutMode == mode)
      #expect(saved.values(for: .phone).rotation == .arrow)
      #expect(saved.values(for: .activity) == AppearanceValues())
    }
    let activity = AppearanceReadoutControl(surface: .activity, store: store)
    activity.select(.degrees)
    #expect(activity.selection == .degrees)
    #expect(phone.selection == .both)
    phone.select(.direction)
    #expect(phone.selection == .direction)
    #expect(activity.selection == .degrees)
  }

  @Test func editorSelectionsPersistImmediatelyAndReadCurrentStoreValues() throws {
    let name = "appearance-editor-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = AppearanceStore(defaults: defaults)
    let ticks = AppearanceOptionEditor(option: .minorTicks, store: store)
    let rotation = AppearanceOptionEditor(option: .rotation, store: store)
    ticks.binding(\.minorTicks).wrappedValue = .five
    #expect(rotation.value.minorTicks == .five)
    rotation.binding(\.rotation).wrappedValue = .arrow
    rotation.binding(\.cardinalLabels).wrappedValue = .outside
    rotation.binding(\.reducedMotionDial).wrappedValue = .rotatingDial
    let saved = AppearanceStore.read(from: defaults)
    #expect(saved.values(for: .phone).rotation == .arrow)
    #expect(saved.values(for: .phone).cardinalLabels == .outside)
    #expect(saved.values(for: .phone).reducedMotionDial == .rotatingDial)
    #expect(saved.values(for: .phone).minorTicks == .five)
    // The dial belongs to the In-App Compass, so the Live Activity's values stay as they were.
    #expect(saved.values(for: .activity) == AppearanceValues())
    // A binding made before a later store update must preserve the newer fields.
    let labels = rotation.binding(\.cardinalLabels)
    ticks.binding(\.minorTicks).wrappedValue = .none
    labels.wrappedValue = .hidden
    #expect(rotation.value.minorTicks == .none)
    #expect(rotation.value.cardinalLabels == .hidden)
    #expect(rotation.value.rotation == .arrow)
    store.update { $0.reset(.phone) }
    #expect(rotation.value == AppearanceValues())
    #expect(AppearanceStore(defaults: defaults).preferences == store.preferences)
  }

  @Test func savesChangesAndPreservesUnchangedPreferences() throws {
    let name = "appearance-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = AppearanceStore(defaults: defaults)
    store.update { preferences in
      var activity = preferences.values(for: .activity)
      activity.showDegrees = false
      preferences.setValues(activity, for: .activity)
    }
    #expect(!AppearanceStore.read(from: defaults).values(for: .activity).showDegrees)
    let saved = store.preferences
    store.update { _ in }
    #expect(store.preferences == saved)
    let reopened = AppearanceStore(defaults: defaults)
    #expect(reopened.preferences == saved)
  }

  @Test func appThemePersistsAndUpdatesTheAppAndSettingsPresentation() async throws {
    let name = "theme-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = AppearanceStore(defaults: defaults)
    #expect(store.preferences.theme == .system)
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    window.overrideUserInterfaceStyle = .dark
    var observed: [String: ColorScheme] = [:]
    let host = UIHostingController(
      rootView:
        ZStack {
          ThemeProbe { observed["compass"] = $0 }
          NavigationStack {
            Form { ThemeProbe { observed["settings"] = $0 } }
          }
        }
        .modifier(AppThemeModifier(store: store)))
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer {
      window.isHidden = true
      window.rootViewController = nil
      previousKeyWindow?.makeKey()
    }
    // The window's first draw can take several seconds on a cold simulator, so wait for both
    // probes to report before timing how quickly each theme change reaches them.
    try await waitUntil(.seconds(30), layingOut: host.view) {
      observed["compass"] != nil && observed["settings"] != nil
    }
    try #require(observed["compass"] != nil, "The test window never drew")
    try #require(observed["settings"] != nil, "The test window never drew its Form")
    for (theme, expected) in [
      (AppTheme.dark, ColorScheme.dark), (.light, .light), (.system, .dark),
    ] {
      store.update { $0.theme = theme }
      try await waitUntil(.seconds(10), layingOut: host.view) {
        observed["compass"] == expected && observed["settings"] == expected
      }
      #expect(observed["compass"] == expected)
      #expect(observed["settings"] == expected)
      #expect(AppearanceStore(defaults: defaults).preferences.theme == theme)
    }
    // System must release the override, including subsequent host appearance changes.
    window.overrideUserInterfaceStyle = .light
    try await waitUntil(.seconds(10), layingOut: host.view) {
      observed["compass"] == .light && observed["settings"] == .light
    }
    #expect(observed["compass"] == .light)
    #expect(observed["settings"] == .light)
  }

  @Test func everyReadoutSizeMapsToItsDynamicTypeCategoryInOrder() {
    // Choosing a larger custom size must render larger, and the accessibility boundary the
    // slider shows must be the one the system applies.
    let mapped = ReadoutTextSize.allCases.map(\.dynamicTypeSize)
    #expect(mapped == mapped.sorted())
    #expect(Set(mapped).count == mapped.count)
    #expect(ReadoutTextSize.xxxLarge.dynamicTypeSize == .xxxLarge)
    #expect(ReadoutTextSize.accessibility5.dynamicTypeSize == .accessibility5)
    #expect(
      ReadoutTextSize.allCases.allSatisfy {
        $0.isAccessibilitySize == $0.dynamicTypeSize.isAccessibilitySize
      })
    // Every slider step announces a distinct value.
    let titles = ReadoutTextSize.allCases.map(\.title)
    #expect(Set(titles).count == titles.count)
  }

  @Test func liveActivitySettingsStartStandardAndPersistOnlyAChange() throws {
    let name = "live-activity-settings-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = LiveActivitySettingsStore(defaults: defaults)
    #expect(store.preferences == LiveActivityPreferences())
    // Nothing is saved until a choice changes, so a later standard still applies until then.
    store.update { _ in }
    #expect(defaults.object(forKey: "liveActivitySettings") == nil)
    store.update {
      $0.updateFrequency = .everyFifteenSeconds
      $0.autoStop = .never
    }
    #expect(store.preferences.updateFrequency == .everyFifteenSeconds)
    // A relaunch reads the saved choices.
    let reopened = LiveActivitySettingsStore(defaults: defaults)
    #expect(reopened.preferences == store.preferences)
    #expect(reopened.preferences.autoStop == .never)
    // Every choice reads differently, and the standard ones are the first listed.
    let rates = LiveActivityUpdateFrequency.allCases.map(\.title)
    let stops = LiveActivityAutoStop.allCases.map(\.title)
    #expect(Set(rates).count == rates.count)
    #expect(Set(stops).count == stops.count)
    #expect(LiveActivityUpdateFrequency.allCases.first == LiveActivityPreferences().updateFrequency)
    #expect(LiveActivityAutoStop.allCases.first == LiveActivityPreferences().autoStop)
  }

  /// Test builds of 1.1.0 saved a Shortcut Wait Time choice, which the Start shortcut's Wait Time
  /// option replaced. The first launch saves the other choices again without it.
  @Test func liveActivitySettingsDropTheWithdrawnShortcutWaitTime() throws {
    let name = "live-activity-settings-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let saved = Data(#"{"refreshRate":5,"autoStop":0,"shortcutWait":60}"#.utf8)
    defaults.set(saved, forKey: "liveActivitySettings")
    let store = LiveActivitySettingsStore(defaults: defaults)
    #expect(store.preferences.updateFrequency == .everyFiveSeconds)
    #expect(store.preferences.autoStop == .never)
    let rewritten = try #require(defaults.data(forKey: "liveActivitySettings"))
    let stored = try #require(
      try JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
    #expect(stored.keys.sorted() == ["autoStop", "refreshRate"])
    #expect(stored["refreshRate"] as? Int == 5)
    #expect(stored["autoStop"] as? Int == 0)
    // Saved choices without it are left as they are.
    let current = Data(#"{"refreshRate":15,"autoStop":300}"#.utf8)
    defaults.set(current, forKey: "liveActivitySettings")
    _ = LiveActivitySettingsStore(defaults: defaults)
    #expect(defaults.data(forKey: "liveActivitySettings") == current)
  }

  /// Earlier versions saved a summary of the car's CarPlay screen that nothing reads any more.
  /// Removing it deletes that value and leaves the other saved values as they are.
  @Test func withdrawnCarPlayDisplaySummaryIsDeleted() throws {
    let name = "withdrawn-carplay-display-summary-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set("2× display · 300×300 pt thumbnail · dark style", forKey: "carPlayDisplaySummary")
    // The welcome tour's completion is saved beside it.
    defaults.set(true, forKey: OnboardingState.tourCompletedKey)
    WithdrawnCarPlayDisplaySummary.remove(from: defaults)
    #expect(defaults.object(forKey: "carPlayDisplaySummary") == nil)
    #expect(defaults.bool(forKey: OnboardingState.tourCompletedKey))
  }
}

/// Lays `view` out every 10 ms until `condition` holds or `timeout` passes.
@MainActor
private func waitUntil(
  _ timeout: Duration, layingOut view: UIView, _ condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + timeout
  while !condition(), ContinuousClock.now < deadline {
    view.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(10))
  }
}

private struct ThemeProbe: View {
  @Environment(\.colorScheme) private var scheme
  let observed: (ColorScheme) -> Void

  var body: some View {
    Color.clear.frame(width: 1, height: 1)
      .onChange(of: scheme, initial: true) { _, value in observed(value) }
  }
}

// MARK: - Proposed implementation

/// `ActivityReading.lineHeight`, which its own isolation keeps from `ReadingFit`.
private let readingLineHeight: CGFloat = 1.22

/// Picks a reading's size from its widest text's measured width, so only one size is laid out.
struct ReadingFit: Sendable {
  let widest: String
  let sizes: [CGFloat]
  /// The reading's font as this environment draws it, Bold Text included.
  let font: Font.Resolved
  let pixelLength: CGFloat

  private func font(at size: CGFloat) -> UIFont { (font.ctFont as UIFont).withSize(size) }
  private func toWholePixels(_ value: CGFloat) -> CGFloat {
    (value / pixelLength - 0.001).rounded(.up) * pixelLength
  }

  private struct Measured: Hashable {
    let text: String
    let font: Font.Resolved
    let size: CGFloat
  }
  /// Kept for the life of the process: at most three texts, regular and bold, a few sizes each.
  private static let widths = OSAllocatedUnfairLock(initialState: [Measured: CGFloat]())

  func width(at size: CGFloat) -> CGFloat {
    let key = Measured(text: widest, font: font, size: size)
    let known = Self.widths.withLock { $0[key] }
    if let known { return toWholePixels(known) }
    let width = (widest as NSString).size(withAttributes: [.font: font(at: size)]).width
    Self.widths.withLock { $0[key] = width }
    return toWholePixels(width)
  }

  func height(at size: CGFloat, maximumHeight: CGFloat) -> CGFloat {
    size * readingLineHeight > maximumHeight
      ? maximumHeight : toWholePixels(font(at: size).lineHeight)
  }

  /// The largest size whose widest reading fits, or nil when even the smallest doesn't. Widths
  /// grow with size, so a binary search over the sizes gives the first one that fits.
  func size(fitting available: CGFloat?) -> CGFloat? {
    guard let available, available.isFinite else { return sizes.first }
    var low = 0
    var high = sizes.count
    while low < high {
      let middle = (low + high) / 2
      // Half a pixel absorbs floating-point error; one size step is several points wide.
      if width(at: sizes[middle]) <= available + pixelLength / 2 {
        high = middle
      } else {
        low = middle + 1
      }
    }
    return low < sizes.count ? sizes[low] : nil
  }
}

/// Reports the size of the reading that fits the proposed width, before anything is drawn.
struct ReadingFitLayout: Layout {
  let fit: ReadingFit
  let maximumHeight: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let size = fit.size(fitting: proposal.width) else {
      let smallest = fit.sizes.last ?? 0
      return CGSize(
        width: proposal.width ?? 0, height: fit.height(at: smallest, maximumHeight: .infinity))
    }
    return CGSize(
      width: fit.width(at: size), height: fit.height(at: size, maximumHeight: maximumHeight))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
}

struct DirectActivityReading: View {
  let presentation: CompassActivityReading
  let maximumHeight: CGFloat
  var minimumSize: CGFloat = 34
  @Environment(\.fontResolutionContext) private var fontContext
  @Environment(\.pixelLength) private var pixelLength

  private var maximumSize: CGFloat {
    let size = maximumHeight / ActivityReading.characterHeight
    return presentation.appearance.readoutMode == .both
      ? min(size, ActivityReading.largestSizeForBothFields) : size
  }

  var body: some View {
    let fit = ReadingFit(
      widest: presentation.widestBearing,
      sizes: ActivityReading.sizes(minimum: minimumSize, maximum: maximumSize),
      font: Font.system(size: minimumSize, weight: .semibold).monospacedDigit()
        .resolve(in: fontContext),
      pixelLength: pixelLength)
    ReadingFitLayout(fit: fit, maximumHeight: maximumHeight) {
      GeometryReader { geometry in
        Group {
          if let size = fit.size(fitting: geometry.size.width) {
            // The same views as before, at the one size chosen.
            VStack(spacing: 0) {
              text(presentation.bearing, size: size)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                  height: size * ActivityReading.lineHeight > maximumHeight ? maximumHeight : nil)
              text(presentation.widestBearing, size: size).fixedSize().hidden().frame(height: 0)
            }
          } else {
            let shorter = Array(presentation.bearingCandidates.dropFirst())
            ViewThatFits(in: .horizontal) {
              ForEach(shorter.isEmpty ? [presentation.bearing] : shorter, id: \.self) { candidate in
                text(candidate, size: minimumSize).minimumScaleFactor(0.8)
              }
            }
          }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
      }
    }
    .contentTransition(.identity)
  }

  private func text(_ text: String, size: CGFloat) -> some View {
    Text(verbatim: text)
      .font(.system(size: size, weight: .semibold)).monospacedDigit()
      .lineLimit(1)
  }
}

// MARK: - Temporary timing test, removed before review ends

/// Each test ends in a recorded issue so its numbers show in the job's log.
@Suite(.serialized) @MainActor
struct TemporaryTimings {
  private struct Surface {
    let name: String
    let width: CGFloat
    let maximumHeight: CGFloat
    let minimumSize: CGFloat
  }

  private static let surfaces: [Surface] = {
    let line = LiveActivityTextSize.lockScreenLine.font(for: .caption2).lineHeight.rounded(.up) + 2
    var all = [
      Surface(name: "Lock 390", width: 340, maximumHeight: 144 - line, minimumSize: 34),
      Surface(name: "Lock 402", width: 352, maximumHeight: 144 - line, minimumSize: 34),
    ]
    for card in [
      CGSize(width: 240, height: 78), .init(width: 240, height: 100), .init(width: 170, height: 78),
    ] {
      let sizing = CarPlayReading<EmptyView>.sizing(height: card.height - 8, showsTimestamp: true)
      all.append(
        Surface(
          name: "CarPlay \(Int(card.width))x\(Int(card.height))", width: card.width - 16,
          maximumHeight: sizing.readingHeight, minimumSize: CarPlayReading<EmptyView>.minimumSize))
    }
    all.append(
      Surface(
        name: "Island", width: 331, maximumHeight: CompassActivityView.maximumReadingHeight,
        minimumSize: 28))
    return all
  }()

  private static func state(_ degrees: Double, _ mode: ReadoutMode)
    -> CompassActivityAttributes.ContentState
  {
    var appearance = AppearanceValues()
    appearance.setReadoutMode(mode)
    return .init(
      bearing: degrees, status: .usable, sampleTime: Date(timeIntervalSince1970: 100), expiry: nil,
      appearance: appearance)
  }

  private func framed(_ reading: some View, _ surface: Surface, bold: Bool = false) -> some View {
    VStack(spacing: 2) {
      reading
      Text(verbatim: "Last Updated 12:58 PM").font(.caption2).lineLimit(1)
    }
    .frame(width: surface.width)
    .environment(\.locale, Locale(identifier: "en_US"))
    .environment(\.dynamicTypeSize, .xxxLarge)
    .environment(\.legibilityWeight, bold ? .bold : .regular)
    .environment(\.colorScheme, .light)
  }

  private func today(_ degrees: Double, _ mode: ReadoutMode, _ surface: Surface) -> ActivityReading
  {
    ActivityReading(
      presentation: CompassActivityReading(state: Self.state(degrees, mode), isStale: false),
      maximumHeight: surface.maximumHeight, minimumSize: surface.minimumSize)
  }

  private func direct(_ degrees: Double, _ mode: ReadoutMode, _ surface: Surface)
    -> DirectActivityReading
  {
    DirectActivityReading(
      presentation: CompassActivityReading(state: Self.state(degrees, mode), isStale: false),
      maximumHeight: surface.maximumHeight, minimumSize: surface.minimumSize)
  }

  private func pixels(_ view: some View) throws -> RenderedPixels {
    let renderer = ImageRenderer(content: view)
    renderer.scale = 3
    return try #require(renderer.renderedPixels)
  }

  private func milliseconds(_ work: () throws -> Void) rethrows -> Double {
    let start = CACurrentMediaTime()
    try work()
    return (CACurrentMediaTime() - start) * 1000
  }

  private func summary(_ values: [Double]) -> String {
    let sorted = values.sorted()
    return String(
      format: "median %.4f p95 %.4f max %.4f ms", sorted[sorted.count / 2],
      sorted[sorted.count * 95 / 100], sorted[sorted.count - 1])
  }

  @Test func systemQuestions() {
    let manager = CLLocationManager()
    func time(_ name: String, _ work: () -> Void) -> String {
      work()
      return "\(name): " + summary((0..<500).map { _ in milliseconds(work) })
    }
    let lines = [
      time("locationServicesEnabled") { _ = CLLocationManager.locationServicesEnabled() },
      time("authorizationStatus") { _ = manager.authorizationStatus },
      time("accuracyAuthorization") { _ = manager.accuracyAuthorization },
      time("audio route") { _ = AVAudioSession.sharedInstance().currentRoute.outputs.count },
      time("motion status") { _ = CMMotionActivityManager.authorizationStatus() },
    ]
    Issue.record("TIMINGS\n\(lines.joined(separator: "\n"))")
  }

  @Test func liveActivityReading() throws {
    var lines: [String] = []
    for surface in Self.surfaces {
      for mode in [ReadoutMode.both, .degrees] {
        var old: [Double] = [], new: [Double] = []
        for index in 0..<70 {
          let degrees = Double((index * 37) % 360)
          func measureOld() throws -> Double {
            try milliseconds { _ = try pixels(framed(today(degrees, mode, surface), surface)) }
          }
          func measureNew() throws -> Double {
            try milliseconds { _ = try pixels(framed(direct(degrees, mode, surface), surface)) }
          }
          let oldFirst = index.isMultiple(of: 2)
          let first = try oldFirst ? measureOld() : measureNew()
          let second = try oldFirst ? measureNew() : measureOld()
          guard index >= 10 else { continue }
          old.append(oldFirst ? first : second)
          new.append(oldFirst ? second : first)
        }
        lines.append("\(surface.name) \(mode) today \(summary(old)) | direct \(summary(new))")
      }
    }
    Issue.record("TIMINGS\n\(lines.joined(separator: "\n"))")
  }

  @Test func wholeCards() throws {
    var lines: [String] = []
    for (name, isSmall, size) in [
      ("Lock 402", false, CGSize(width: 380, height: 160)),
      ("CarPlay 240x78", true, CGSize(width: 240, height: 78)),
    ] {
      var values: [Double] = []
      for index in 0..<70 {
        let card = CompassActivityCard(
          state: Self.state(Double((index * 37) % 360), .both), isSmall: isSmall
        )
        .frame(width: size.width, height: size.height)
        let time = try milliseconds { _ = try pixels(card) }
        if index >= 10 { values.append(time) }
      }
      lines.append("whole card \(name) \(summary(values))")
    }
    var dials: [Double] = []
    for index in 0..<60 {
      dials.append(
        milliseconds {
          _ = CarPlayCompassTemplate.dialImage(
            course: Double(index * 6), traits: UITraitCollection(displayScale: 2))
        })
    }
    lines.append("CarPlay dial image \(summary(dials))")
    Issue.record("TIMINGS\n\(lines.joined(separator: "\n"))")
  }

  @Test func samePixels() throws {
    var compared = 0
    var different: [String] = []
    for surface in Self.surfaces {
      for mode in [ReadoutMode.both, .degrees, .direction] {
        for bold in [false, true] {
          for degrees in [0.0, 7, 45, 98, 135, 222, 270, 315] {
            let old = try pixels(framed(today(degrees, mode, surface), surface, bold: bold))
            let new = try pixels(framed(direct(degrees, mode, surface), surface, bold: bold))
            compared += 1
            if old != new {
              different.append(
                "\(surface.name) \(mode) bold=\(bold) \(degrees): \(old.difference(from: new))")
            }
          }
        }
      }
    }
    Issue.record(
      "PIXELS compared \(compared), different \(different.count)\n\(different.prefix(12).joined(separator: "\n"))"
    )
  }

  @Test func candidatesBuilt() throws {
    let counts = CandidateCounts()
    let view = ViewThatFits(in: .horizontal) {
      ForEach(0..<32, id: \.self) { index in
        CountedCandidate(index: index, counts: counts)
      }
    }
    .frame(width: 352)
    _ = try pixels(view)
    let (built, measured) = counts.values
    Issue.record("VIEWTHATFITS built \(built.count) of 32, measured \(measured)")
  }
}

private final class CandidateCounts: Sendable {
  private let state = OSAllocatedUnfairLock(
    initialState: (built: Set<Int>(), measured: [Int: Int]()))
  var values: (Set<Int>, [Int: Int]) { state.withLock { ($0.built, $0.measured) } }
  func built(_ index: Int) { state.withLock { _ = $0.built.insert(index) } }
  func measured(_ index: Int) { state.withLock { $0.measured[index, default: 0] += 1 } }
}

private struct CountedCandidate: View {
  let index: Int
  let counts: CandidateCounts
  var body: some View {
    let _ = counts.built(index)
    CountedLayout(index: index, counts: counts) {
      // 366, 364, ... points wide: the eighth, at index 7, is the first within 352.
      Color.black.frame(width: 366 - CGFloat(index) * 2, height: 20)
    }
  }
}

private struct CountedLayout: Layout {
  let index: Int
  let counts: CandidateCounts
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    counts.measured(index)
    return subviews.first?.sizeThatFits(proposal) ?? .zero
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
}
