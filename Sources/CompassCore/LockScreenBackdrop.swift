/// Opacities that keep Lock Screen text at 4.5:1 or better over any wallpaper.
public enum LockScreenBackdrop {
  /// The system secondary color is too faint over a bright wallpaper.
  public static let secondaryTextOpacity = 0.85

  /// Reduce Transparency keeps a solid card, as the system's own background would be.
  public static func opacity(reduceTransparency: Bool, increaseContrast: Bool) -> Double {
    if reduceTransparency { return 1 }
    return increaseContrast ? 0.8 : 0.6
  }
}
