import Foundation

/// Publish records the commit only in test builds, so release candidates, App Store downloads and
/// local builds have no identity.
public struct TestBuildIdentity: Hashable, Sendable {
  /// The Info.plist key Publish writes a test build's full commit SHA under.
  public static let commitKey = "CompassletTestBuildCommit"

  public let version: String
  public let build: String
  public let commit: String
  public let commitURL: URL

  public init?(version: String, build: String, commit: String) {
    guard !version.isEmpty, !build.isEmpty, commit.count == 40,
      commit.allSatisfy({ "0123456789abcdef".contains($0) }),
      let commitURL = SourceRepository.commitURL(commit)
    else { return nil }
    self.version = version
    self.build = build
    self.commit = commit
    self.commitURL = commitURL
  }

  public init?(infoDictionary: [String: Any]) {
    guard let version = infoDictionary["CFBundleShortVersionString"] as? String,
      let build = infoDictionary["CFBundleVersion"] as? String,
      let commit = infoDictionary[Self.commitKey] as? String
    else { return nil }
    self.init(version: version, build: build, commit: commit)
  }

  public var versionAndBuild: String { "\(version) (\(build))" }

  public var shortCommit: String { String(commit.prefix(7)) }
}
