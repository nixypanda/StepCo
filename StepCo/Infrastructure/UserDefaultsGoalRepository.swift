import Foundation

/// Persists `GoalHistory` in `UserDefaults` under the legacy `"settingsHistory"` key.
///
/// `@unchecked Sendable`: the only state is an immutable `UserDefaults` reference, and
/// `UserDefaults` itself is thread-safe for the `data(forKey:)` / `set(_:forKey:)` calls used here.
final class UserDefaultsGoalRepository: GoalHistoryRepository, @unchecked Sendable {
  static let key = GoalHistoryCodec.settingsHistoryKey
  /// What was stored before entries that couldn't be read were dropped.
  static let backupKey = "settingsHistory.unreadable"
  static let live = UserDefaultsGoalRepository()

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  func loadOrSeed() -> GoalHistory {
    if let data = defaults.data(forKey: Self.key) {
      let decoded = GoalHistoryCodec.read(data)
      if decoded?.skippedEntries ?? true { defaults.set(data, forKey: Self.backupKey) }
      if let decoded {
        if decoded.skippedEntries || decoded.convertedDates { save(decoded.history) }
        return decoded.history
      }
    }

    let now = Date()
    let calendar = Calendar.current
    #if targetEnvironment(simulator)
      let seed = DemoGoalHistory.seed(now: now, calendar: calendar)
    #else
      let seed = GoalHistory.defaultInitial(now: now, calendar: calendar)
    #endif

    save(seed)
    return seed
  }

  func save(_ history: GoalHistory) {
    guard let data = GoalHistoryCodec.encode(history) else { return }
    defaults.set(data, forKey: Self.key)
  }
}
