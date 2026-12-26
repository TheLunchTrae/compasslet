import Foundation

public enum SourceRepository {
  private static let address = "https://github.com/lunchbox-labs/compasslet"

  public static var url: URL? { URL(string: address) }

  static func commitURL(_ commit: String) -> URL? {
    URL(string: "\(address)/commit/\(commit)")
  }
}
