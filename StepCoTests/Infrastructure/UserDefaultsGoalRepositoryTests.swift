import XCTest

@testable import StepCo

/// Tests for `UserDefaultsGoalRepository` (Infrastructure), driven against a
/// unique per-test `UserDefaults(suiteName:)` removed in `tearDown` — never
/// `UserDefaults.standard`. On-disk contract pinned: key `"settingsHistory"`,
/// new `GoalHistory` object bytes via `GoalHistoryCodec`, legacy array bytes
/// still decode via the codec fallback.
///
/// Landed repository API is only `loadOrSeed() -> GoalHistory` (non-optional,
/// seeds + persists when storage is missing/corrupt) and `save(_:)`, with the
/// seed date read from wall-clock `Date()`/`.current` internally — there is
/// no injectable clock, so cross-day stability is pinned by asserting a
/// second `loadOrSeed()` returns the seeded value unchanged (see
/// `testLoadOrSeedSeedIsStableAcrossCalls`).
final class UserDefaultsGoalRepositoryTests: XCTestCase {
  private var suiteName: String!
  private var defaults: UserDefaults!
  private var repository: UserDefaultsGoalRepository!

  override func setUpWithError() throws {
    try super.setUpWithError()
    suiteName = "com.nixypanda.StepCo.UserDefaultsGoalRepositoryTests.\(UUID().uuidString)"
    defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    repository = UserDefaultsGoalRepository(defaults: defaults)
  }

  override func tearDownWithError() throws {
    defaults.removePersistentDomain(forName: suiteName)
    defaults = nil
    repository = nil
    suiteName = nil
    try super.tearDownWithError()
  }

  /// The seed goals `loadOrSeed()` persists on a fresh suite: the demo seed
  /// on simulator, `GoalHistory.defaultInitial` (single 7500) elsewhere.
  private var expectedSeedGoals: [Int] {
    #if targetEnvironment(simulator)
      return [7_500, 6_000, 8_000, 5_000, 9_000, 10_000]
    #else
      return [7_500]
    #endif
  }

  /// Fixtures are built in UTC (`Fixtures.utcCalendar`), but codec decode
  /// renormalizes effective dates in `.current` (F2), so a stored UTC
  /// history loads back as its `.current`-normalized rebuild
  /// (`GoalHistory(snapshots:)` defaults to `.current`).
  private func normalized(_ history: GoalHistory) -> GoalHistory {
    GoalHistory(snapshots: history.snapshots)
  }

  // MUTATION: save/load use different keys or formats (loadOrSeed reseeds
  // instead of returning the saved history), or save does not write the new
  // `GoalHistory` object bytes under "settingsHistory".
  func testSaveThenLoadOrSeedRoundTrips() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    repository.save(history)

    XCTAssertEqual(repository.loadOrSeed(), normalized(history))
    let stored = try XCTUnwrap(defaults.data(forKey: "settingsHistory"))
    XCTAssertEqual(GoalHistoryCodec.decode(stored), normalized(history))
    let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
    XCTAssertNotNil(object["snapshots"])
  }

  // MUTATION: missing storage returns an empty/fabricated history without
  // persisting, so every launch reseeds (seed date would shift daily).
  func testLoadOrSeedSeedsAndPersistsWhenMissing() throws {
    XCTAssertNil(defaults.data(forKey: "settingsHistory"))

    let seeded = repository.loadOrSeed()

    XCTAssertEqual(seeded.snapshots.map(\.goal.targetSteps), expectedSeedGoals)
    let stored = try XCTUnwrap(defaults.data(forKey: "settingsHistory"))
    XCTAssertEqual(GoalHistoryCodec.decode(stored), seeded)
    XCTAssertEqual(repository.loadOrSeed(), seeded)
  }

  // MUTATION: corrupt bytes crash the decode or are returned as-is instead
  // of reseeding and overwriting.
  func testLoadOrSeedSeedsWhenCorrupt() throws {
    defaults.set(Data("invalid".utf8), forKey: "settingsHistory")

    let seeded = repository.loadOrSeed()

    XCTAssertEqual(seeded.snapshots.map(\.goal.targetSteps), expectedSeedGoals)
    XCTAssertEqual(
      GoalHistoryCodec.decode(try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      seeded)
  }

  // MUTATION (legacy `[]` pin): stored legacy empty array decodes to an
  // empty history that is returned as-is (settings wiped) instead of
  // reseeding.
  func testLoadOrSeedSeedsWhenStoredLegacyEmptyArray() throws {
    defaults.set(Data("[]".utf8), forKey: "settingsHistory")

    let seeded = repository.loadOrSeed()

    XCTAssertEqual(seeded.snapshots.map(\.goal.targetSteps), expectedSeedGoals)
    XCTAssertEqual(
      GoalHistoryCodec.decode(try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      seeded)
  }

  // MUTATION: stored new-format empty object (`{"snapshots":[]}`) decodes
  // to an empty history returned as-is instead of reseeding (new-format
  // empty == missing, like legacy `[]`).
  func testLoadOrSeedSeedsWhenStoredNewFormatEmpty() throws {
    defaults.set(Data(#"{"snapshots":[]}"#.utf8), forKey: "settingsHistory")

    let seeded = repository.loadOrSeed()

    XCTAssertEqual(seeded.snapshots.map(\.goal.targetSteps), expectedSeedGoals)
    XCTAssertEqual(
      GoalHistoryCodec.decode(try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      seeded)
  }

  // MUTATION: legacy bytes under "settingsHistory" are not decoded (upgrade
  // silently resets to the seed), or loadOrSeed rewrites/reseeds them.
  func testLoadOrSeedDecodesLegacyLiteralVerbatim() throws {
    // Exactly what the old store wrote: seconds since 2001-01-01
    // (788950800 = 2026-01-01T09:00Z, 791596800 = 2026-02-01T00:00Z).
    let legacyJSON =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    let legacyData = Data(legacyJSON.utf8)
    defaults.set(legacyData, forKey: "settingsHistory")

    let expected = try XCTUnwrap(GoalHistoryCodec.decode(legacyData))
    XCTAssertEqual(repository.loadOrSeed(), expected)
    XCTAssertEqual(repository.loadOrSeed().snapshots.map(\.goal.targetSteps), [7_500, 8_000])
    // Stored verbatim (no reseed/rewrite): bytes unchanged after loading.
    XCTAssertEqual(defaults.data(forKey: "settingsHistory"), legacyData)
  }

  // MUTATION: append/merge semantics in storage (loadOrSeed returns H1+H2
  // or H1 after the second save).
  func testSaveOverwritesPreviousHistory() throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    repository.save(h1)
    repository.save(h2)

    XCTAssertEqual(repository.loadOrSeed(), normalized(h2))
    XCTAssertEqual(
      GoalHistoryCodec.decode(try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      normalized(h2))
  }

  // MUTATION: loadOrSeed reseeds/rewrites even when a valid history is
  // stored (bytes change, or a shifted seed replaces the stored history).
  func testLoadOrSeedReturnsStoredVerbatimWithoutReseeding() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])
    repository.save(history)
    let bytesBefore = try XCTUnwrap(defaults.data(forKey: "settingsHistory"))

    XCTAssertEqual(repository.loadOrSeed(), normalized(history))
    XCTAssertEqual(defaults.data(forKey: "settingsHistory"), bytesBefore)
  }

  // Install-date stability pin (adapted): the landed repository reads
  // `Date()` internally with no injectable clock, so a "next day" relaunch
  // cannot be simulated here; instead pin that repeated loadOrSeed calls
  // return the persisted seed unchanged and never rewrite the bytes. The
  // cross-day scenario lives at the codec/repository-bytes level: once
  // seeded, the persisted bytes decode to the same history on every call.
  func testLoadOrSeedSeedIsStableAcrossCalls() throws {
    let first = repository.loadOrSeed()
    let bytesAfterFirst = try XCTUnwrap(defaults.data(forKey: "settingsHistory"))

    let second = repository.loadOrSeed()

    XCTAssertEqual(second, first)
    XCTAssertEqual(defaults.data(forKey: "settingsHistory"), bytesAfterFirst)
  }

  // MUTATION: `SettingsStorageClient.live(repository:)` wires load/save
  // to anything other than the injected repository's
  // `loadOrSeed()`/`save(_:)`, or the round-trip drops the history.
  func testSettingsStorageClientWiringRoundTripsThroughRepository() {
    let repository = self.repository!
    let client = SettingsStorageClient.live(repository: repository)
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    client.save(history)

    XCTAssertEqual(client.load(), normalized(history))
  }
}
