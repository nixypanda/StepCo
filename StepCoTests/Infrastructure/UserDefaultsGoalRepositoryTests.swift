import Foundation
import Testing

@testable import StepCo

final class UserDefaultsGoalRepositoryTests {
  private let suiteName: String
  private let defaults: UserDefaults
  private let repository: UserDefaultsGoalRepository

  init() throws {
    suiteName = "com.nixypanda.StepCo.UserDefaultsGoalRepositoryTests.\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: suiteName))
    repository = UserDefaultsGoalRepository(defaults: defaults)
  }

  deinit { defaults.removePersistentDomain(forName: suiteName) }

  private var expectedSeedGoals: [Int] {
    #if targetEnvironment(simulator)
      return [7_500, 6_000, 8_000, 5_000, 9_000, 10_000]
    #else
      return [7_500]
    #endif
  }

  private func storedHistory() throws -> GoalHistory? {
    let data = try #require(defaults.data(forKey: "settingsHistory"))
    return GoalHistoryCodec.decode(data)
  }

  @Test func saveThenLoadOrSeedRoundTrips() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    repository.save(history)

    #expect(repository.loadOrSeed() == history)
    let stored = try #require(defaults.data(forKey: "settingsHistory"))
    #expect(GoalHistoryCodec.decode(stored) == history)
    let object = try #require(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
    #expect(object["snapshots"] != nil)
  }

  @Test func loadOrSeedSeedsAndPersistsWhenMissingAndIsStableAcrossCalls() throws {
    #expect(defaults.data(forKey: "settingsHistory") == nil)

    let seeded = repository.loadOrSeed()

    #expect(seeded.snapshots.map(\.goal.targetSteps) == expectedSeedGoals)
    let stored = try #require(defaults.data(forKey: "settingsHistory"))
    #expect(GoalHistoryCodec.decode(stored) == seeded)
    let bytesAfterFirst = stored
    #expect(repository.loadOrSeed() == seeded)
    #expect(defaults.data(forKey: "settingsHistory") == bytesAfterFirst)
  }

  /// Corrupt and empty stored payloads reseed and overwrite storage.
  @Test func loadOrSeedSeedsAndOverwritesWhenStoredHistoryUnusable() throws {
    let payloads = [
      Data("invalid".utf8),
      Data("[]".utf8),
      Data(#"{"snapshots":[]}"#.utf8),
    ]
    for payload in payloads {
      defaults.set(payload, forKey: "settingsHistory")
      let seeded = repository.loadOrSeed()
      #expect(seeded.snapshots.map(\.goal.targetSteps) == expectedSeedGoals)
      #expect(try storedHistory() == seeded)
      #expect(defaults.data(forKey: UserDefaultsGoalRepository.backupKey) == payload)
    }
  }

  @Test func loadOrSeedConvertsALegacyLiteralOnce() throws {
    let legacyJSON =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    let legacyData = Data(legacyJSON.utf8)
    defaults.set(legacyData, forKey: "settingsHistory")

    let expected = try #require(GoalHistoryCodec.decode(legacyData))
    #expect(repository.loadOrSeed() == expected)
    #expect(repository.loadOrSeed().snapshots.map(\.goal.targetSteps) == [7_500, 8_000])
    let stored = try #require(defaults.data(forKey: "settingsHistory"))
    #expect(stored != legacyData)
    #expect(GoalHistoryCodec.read(stored)?.convertedDates == false)
    #expect(repository.loadOrSeed() == expected)
    #expect(defaults.data(forKey: "settingsHistory") == stored)
  }

  @Test func saveOverwritesPreviousHistory() throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    repository.save(h1)
    repository.save(h2)

    #expect(repository.loadOrSeed() == h2)
    #expect(try storedHistory() == h2)
  }

  @Test func loadOrSeedReturnsStoredVerbatimWithoutReseeding() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])
    repository.save(history)
    let bytesBefore = try #require(defaults.data(forKey: "settingsHistory"))

    #expect(repository.loadOrSeed() == history)
    #expect(defaults.data(forKey: "settingsHistory") == bytesBefore)
  }

  @Test func settingsStorageClientWiringRoundTripsThroughRepository() {
    let client = SettingsStorageClient.live(repository: repository)
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])

    client.save(history)

    #expect(client.load() == history)
  }
}
