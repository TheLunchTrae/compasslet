import CompassCore
import Foundation
import Testing

@Test func eachSurfaceKeepsItsOwnValuesAndResetsAlone() {
  var preferences = AppearancePreferences()
  #expect(preferences.values(for: .phone) == AppearanceValues())
  #expect(preferences.values(for: .activity) == AppearanceValues())
  var phone = preferences.values(for: .phone)
  phone.rotation = .arrow
  phone.showDegrees = false
  preferences.setValues(phone, for: .phone)
  #expect(preferences.values(for: .phone) == phone)
  #expect(preferences.values(for: .activity) == AppearanceValues())
  var activity = preferences.values(for: .activity)
  activity.lastUpdated = .elapsed
  preferences.setValues(activity, for: .activity)
  preferences.theme = .dark
  preferences.reset(.phone)
  #expect(preferences.values(for: .phone) == AppearanceValues())
  #expect(preferences.values(for: .activity) == activity)
  #expect(preferences.theme == .dark)
  preferences.reset(.activity)
  #expect(preferences.values(for: .activity) == AppearanceValues())
}

@Test func thePhoneCanHideItsReadoutButTheActivityKeepsAReading() {
  var preferences = AppearancePreferences()
  var hidden = AppearanceValues()
  hidden.showDirection = false
  hidden.showDegrees = false
  preferences.setValues(hidden, for: .phone)
  #expect(!preferences.values(for: .phone).hasReadout)
  preferences.setValues(hidden, for: .activity)
  #expect(preferences.values(for: .activity) == hidden.requiringReadout())
  #expect(preferences.values(for: .activity).showDirection)
  #expect(!preferences.values(for: .activity).showDegrees)
}

@Test func surfacesSavedFollowingSharedValuesKeepTheirLook() throws {
  // Earlier versions saved shared values under "global", and a surface's own values only once
  // it stopped following them.
  let shared = Data(#"{"global":{"showDegrees":false,"minorTicks":8},"theme":"dark"}"#.utf8)
  let following = AppearancePreferences.decode(shared)
  for surface in AppearanceSurface.allCases {
    #expect(!following.values(for: surface).showDegrees)
    #expect(following.values(for: surface).minorTicks == .eight)
  }
  #expect(following.theme == .dark)
  let mixed = Data(
    #"{"global":{"showDegrees":false,"labels":"outside"},"phone":{"rotation":"arrow"}}"#.utf8)
  let preferences = AppearancePreferences.decode(mixed)
  #expect(preferences.values(for: .phone).rotation == .arrow)
  #expect(preferences.values(for: .phone).showDegrees)
  #expect(preferences.values(for: .phone).cardinalLabels == .inside)
  #expect(!preferences.values(for: .activity).showDegrees)
  #expect(preferences.values(for: .activity).cardinalLabels == .outside)
  // Shared values with the readout hidden showed a direction on every surface that followed them.
  let hidden = AppearancePreferences.decode(
    Data(#"{"global":{"showDirection":false,"showDegrees":false}}"#.utf8))
  for surface in AppearanceSurface.allCases {
    #expect(hidden.values(for: surface).showDirection)
    #expect(!hidden.values(for: surface).showDegrees)
  }
  // A phone that had hidden its own readout keeps it hidden.
  let hiddenPhone = AppearancePreferences.decode(
    Data(#"{"global":{},"phone":{"showDirection":false,"showDegrees":false}}"#.utf8))
  #expect(!hiddenPhone.values(for: .phone).hasReadout)
  #expect(hiddenPhone.values(for: .activity) == AppearanceValues())
  // Saved again, each surface keeps what it showed.
  let saved = try JSONEncoder().encode(preferences)
  #expect(AppearancePreferences.decode(saved) == preferences)
}

@Test func everyChoiceSurvivesSavingOnItsOwnSurface() throws {
  let saved = Data(
    #"""
    {"theme":"dark",
    "phone":{"showDirection":false,"useSystemTextSize":false,"customTextSize":6,"minorTicks":8,
    "labels":"outside","rotation":"arrow","reducedMotionDial":"rotatingDial"},
    "activity":{"showDegrees":false,"labels":"hidden","lockScreenTimestamp":"elapsed",
    "shortReadout":"direction"}}
    """#.utf8)
  var preferences = AppearancePreferences()
  preferences.theme = .dark
  var phone = AppearanceValues()
  phone.showDirection = false
  phone.useSystemTextSize = false
  phone.customTextSize = .xxxLarge
  phone.minorTicks = .eight
  phone.cardinalLabels = .outside
  phone.rotation = .arrow
  phone.reducedMotionDial = .rotatingDial
  preferences.setValues(phone, for: .phone)
  var activity = AppearanceValues()
  activity.showDegrees = false
  activity.cardinalLabels = .hidden
  activity.lastUpdated = .elapsed
  activity.shortReadout = .direction
  preferences.setValues(activity, for: .activity)
  #expect(AppearancePreferences.decode(saved) == preferences)
  #expect(AppearancePreferences.decode(try JSONEncoder().encode(preferences)) == preferences)
}

@Test func theStandardValuesVersion1SavedWithTheDarkThemeKeepTheirMeaning() {
  let saved = Data(
    #"""
    {"global":{"showDirection":true,"showDegrees":true,"useSystemTextSize":true,
    "customTextSize":3,"minorTicks":17,"labels":"inside","rotation":"dial",
    "reducedMotionDial":"steadyReadout","lockScreenTimestamp":"time",
    "smallActivityTimestamp":"time","shortReadout":"degrees"},"theme":"dark"}
    """#.utf8)
  var preferences = AppearancePreferences()
  preferences.theme = .dark
  #expect(AppearancePreferences.decode(saved) == preferences)
}

@Test func malformedStorageRecovers() {
  #expect(AppearancePreferences.decode(Data("bad json".utf8)) == AppearancePreferences())
  #expect(AppearancePreferences.decode(nil) == AppearancePreferences())
  // Keep a structurally valid stored document so normalization, not decoder fallback, is tested.
  let normalized = AppearancePreferences.decode(
    Data(#"{"activity":{"showDirection":false,"showDegrees":false,"minorTicks":8}}"#.utf8))
  #expect(normalized.values(for: .activity).hasReadout)
  #expect(normalized.values(for: .activity).minorTicks == .eight)
}

@Test func tickChoicesDivideEveryQuadrantWithoutDuplicatedEndpoints() {
  for choice in MinorTicks.allCases {
    let angles = choice.angles
    #expect(angles.count == 4 * (choice.rawValue + 1))
    #expect(Set(angles).count == angles.count)
    #expect(angles.filter { $0.truncatingRemainder(dividingBy: 90) == 0 } == [0, 90, 180, 270])
    #expect(angles.allSatisfy { (0..<360).contains($0) })
  }
}

@Test func readoutSizesExtendToAccessibilityCategoriesWithStableStorage() {
  #expect(ReadoutTextSize(rawValue: 0) == .xSmall)
  #expect(ReadoutTextSize(rawValue: 6) == .xxxLarge)
  #expect(ReadoutTextSize(rawValue: 11) == .accessibility5)
  #expect(!ReadoutTextSize.xxxLarge.isAccessibilitySize)
  #expect(ReadoutTextSize.accessibility1.isAccessibilitySize)
}

@Test func anUnknownThemeFollowsTheSystemWithoutResettingSavedAppearances() {
  let preferences = AppearancePreferences.decode(
    Data(#"{"phone":{"rotation":"arrow"},"theme":"unsupported-future-theme"}"#.utf8))
  #expect(preferences.theme == .system)
  #expect(preferences.values(for: .phone).rotation == .arrow)
}

@Test func phonePresentationOnlyHidesDialForSteadyReadingWithReduceMotion() {
  for reduceMotion in [false, true] {
    for mode in ReducedMotionDial.allCases {
      for direction in [false, true] {
        for degrees in [false, true] {
          var appearance = AppearanceValues()
          appearance.reducedMotionDial = mode
          appearance.showDirection = direction
          appearance.showDegrees = degrees
          appearance.minorTicks = .five
          appearance.cardinalLabels = .outside
          appearance.rotation = .arrow
          let state = PhoneCompassPresentation(appearance: appearance, reduceMotion: reduceMotion)
          let steady = reduceMotion && mode == .steadyReadout
          #expect(state.showsDial == !steady)
          #expect(state.appearance.showDirection == (direction || (steady && !degrees)))
          #expect(state.appearance.showDegrees == degrees)
          #expect(state.appearance.minorTicks == .five)
          #expect(state.appearance.cardinalLabels == .outside)
          #expect(state.appearance.rotation == .arrow)
        }
      }
    }
  }
}

@Test func readoutModesMapVisibleFieldsAndPreserveOtherAppearanceChoices() {
  for mode in ReadoutMode.allCases {
    var value = AppearanceValues()
    value.rotation = .arrow
    value.cardinalLabels = .hidden
    value.setReadoutMode(mode)
    #expect(value.readoutMode == mode)
    #expect(value.showDirection == (mode != .degrees))
    #expect(value.showDegrees == (mode != .direction))
    #expect(value.rotation == .arrow)
    #expect(value.cardinalLabels == .hidden)
  }
  var hidden = AppearanceValues()
  hidden.showDirection = false
  hidden.showDegrees = false
  #expect(hidden.readoutMode == nil)
  #expect(!hidden.hasReadout)
}

@Test func separateLockScreenAndCarPlayChoicesBecomeTheLockScreenChoice() {
  // Earlier versions saved one choice for the Lock Screen and one for CarPlay.
  let data = Data(
    #"{"activity":{"lockScreenTimestamp":"hidden","smallActivityTimestamp":"elapsed"}}"#.utf8)
  let preferences = AppearancePreferences.decode(data)
  #expect(preferences.values(for: .activity).lastUpdated == .hidden)
  let carPlayOnly = AppearancePreferences.decode(
    Data(#"{"activity":{"smallActivityTimestamp":"elapsed"}}"#.utf8))
  #expect(carPlayOnly.values(for: .activity).lastUpdated == .time)
}
