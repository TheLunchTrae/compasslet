import Foundation

public enum Website {
  private static let address = "https://compasslet.traejks.dev"

  /// Published from `website/docs/shortcuts.md`.
  public static var shortcutsURL: URL? { URL(string: "\(address)/shortcuts/") }
}
