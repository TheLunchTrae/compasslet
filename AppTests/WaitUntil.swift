import Testing

/// Lets other tasks run until `condition` holds. Throws after 30 seconds, since the rest of a test
/// often waits for the same thing and would never finish.
@MainActor
func waitUntil(
  sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
) async throws {
  let deadline = ContinuousClock.now + .seconds(30)
  var isMet = condition()
  while !isMet, ContinuousClock.now < deadline {
    await Task.yield()
    isMet = condition()
  }
  try #require(isMet, "Gave up waiting after 30 seconds", sourceLocation: sourceLocation)
}
