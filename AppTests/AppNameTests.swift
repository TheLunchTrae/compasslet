import Foundation
import Testing

struct AppNameTests {
  /// Apple rejects an upload whose bundle name another app has, and "Compass" is taken.
  @Test(arguments: ["CFBundleName", "CFBundleDisplayName"])
  func builtAppIsNamedCompasslet(nameKey: String) {
    #expect(Bundle.main.infoDictionary?[nameKey] as? String == "Compasslet")
  }
}
