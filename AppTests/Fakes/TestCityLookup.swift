import CoreLocation
@testable import Compass

/// A city lookup that holds each lookup for the test to answer, or, given a city, answers each
/// lookup with it at once.
@MainActor
final class TestCityLookup: PhoneCityLookup {
  var city: String?
  var completions: [@MainActor (String?) -> Void] = []

  init(city: String? = nil) { self.city = city }

  func lookup(_ location: CLLocation, completion: @escaping @MainActor (String?) -> Void) {
    if let city {
      completion(city)
    } else {
      completions.append(completion)
    }
  }

  func cancel() {}
}
