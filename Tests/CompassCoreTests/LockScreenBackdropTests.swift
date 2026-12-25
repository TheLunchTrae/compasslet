import CompassCore
import Foundation
import Testing

/// WCAG 2 relative luminance of a gray from 0 (black) to 1 (white).
private func luminance(_ gray: Double) -> Double {
  gray <= 0.04045 ? gray / 12.92 : pow((gray + 0.055) / 1.055, 2.4)
}

private func contrast(_ first: Double, _ second: Double) -> Double {
  let (a, b) = (luminance(first), luminance(second))
  return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

/// `top` at `opacity` over `bottom`.
private func blend(_ top: Double, _ opacity: Double, over bottom: Double) -> Double {
  top * opacity + bottom * (1 - opacity)
}

/// The dark look tints black and draws white text, so a white wallpaper is its worst case; the
/// light look is the reverse.
@Test(arguments: [true, false])
func lockScreenTextStaysLegibleOnAnyWallpaper(darkLook: Bool) {
  let (ink, tint, faintestWallpaper) = darkLook ? (1.0, 0.0, 1.0) : (0.0, 1.0, 0.0)
  for (reduceTransparency, increaseContrast) in [(false, false), (false, true), (true, false)] {
    let backdrop = LockScreenBackdrop.opacity(
      reduceTransparency: reduceTransparency, increaseContrast: increaseContrast)
    let card = blend(tint, backdrop, over: faintestWallpaper)
    let text = blend(ink, LockScreenBackdrop.secondaryTextOpacity, over: card)
    let ratio = contrast(text, card)
    #expect(ratio >= 4.5, "\(ratio) on backdrop \(backdrop)")
  }
}

@Test func lockScreenBackdropFollowsAccessibilitySettings() {
  #expect(LockScreenBackdrop.opacity(reduceTransparency: true, increaseContrast: true) == 1)
  let standard = LockScreenBackdrop.opacity(reduceTransparency: false, increaseContrast: false)
  let increased = LockScreenBackdrop.opacity(reduceTransparency: false, increaseContrast: true)
  // Still see-through with Increase Contrast, but more opaque.
  #expect(standard < increased && increased < 1)
}
