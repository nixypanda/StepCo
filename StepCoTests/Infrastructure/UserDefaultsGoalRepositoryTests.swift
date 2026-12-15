import XCTest

@testable import StepCo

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

  private var expectedSeedGoals: [Int] {
    #if targetEnvironment(simulator)
      return [7_500, 6_000, 8_000, 5_000, 9_000, 10_000]
    #else
      return [7_500]
    #endif
  }

  /// Codec decode renormalizes fixture days from UTC into `.current`.
  private func normalized(_ history: GoalHistory) -> GoalHistory {
    GoalHistory(snapshots: history.snapshots)
  }

  private func storedHistory() throws -> GoalHistory? {
    let data = try XCTUnwrap(defaults.data(forKey: "settingsHistory"))
    return GoalHistoryCodec.decode(data)
  }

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

  func testLoadOrSeedSeedsAndPersistsWhenMissingAndIsStableAcrossCalls() throws {
    XCTAssertNil(defaults.data(forKey: "settingsHistory"))

    let seeded = repository.loadOrSeed()

    XCTAssertEqual(seeded.snapshots.map(\.goal.targetSteps), expectedSeedGoals)
    let stored = try XCTUnwrap(defaults.data(forKey: "settingsHistory"))
    XCTAssertEqual(GoalHistoryCodec.decode(stored), seeded)
    let bytesAfterFirst = stored
    XCTAssertEqual(repository.loadOrSeed(), seeded)
    XCTAssertEqual(defaults.data(forKey: "settingsHistory"), bytesAfterFirst)
  }

  /// Corrupt and empty stored payloads reseed and overwrite storage.
  func testLoadOrSeedSeedsAndOverwritesWhenStoredHistoryUnusable() throws {
    let payloads = [
      Data("invalid".utf8),
      Data("[]".utf8),
      Data(#"{"snapshots":[]}"#.utf8),
    ]
    for payload in payloads {
      defaults.set(payload, forKey: "settingsHistory")
      let seeded = repository.loadOrSeed()
      XCTAssertEqual(seeded.snapshots.map(\.goal.targetSteps), expectedSeedGoals)
      XCTAssertEqual(try storedHistory(), seeded)
    }
  }

  func testLoadOrSeedDecodesLegacyLiteralVerbatim() throws {
    let legacyJSON =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    let legacyData = Data(legacyJSON.utf8)
    defaults.set(legacyData, forKey: "settingsHistory")

    let expected = try XCTUnwrap(GoalHistoryCodec.decode(legacyData))
    XCTAssertEqual(repository.loadOrSeed(), expected)
    XCTAssertEqual(repository.loadOrSeed().snapshots.map(\.goal.targetSteps), [7_500, 8_000])
    XCTAssertEqual(defaults.data(forKey: "settingsHistory"), legacyData)
  }

  func testSaveOverwritesPreviousHistory() throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    repository.save(h1)
    repository.save(h2)

    XCTAssertEqual(repository.loadOrSeed(), normalized(h2))
    XCTAssertEqual(try storedHistory(), normalized(h2))
  }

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
