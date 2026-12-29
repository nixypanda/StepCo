import Foundation

/// Both formats carry each date twice: `effectiveDay` ("2026-05-20") is the one that counts, and
/// `effectiveDate` is its local midnight, which is all that older app versions read.
enum GoalHistoryCodec {
  static let settingsHistoryKey = "settingsHistory"

  struct Decoded: Equatable {
    let history: GoalHistory
    /// Some entries were invalid and are missing from `history`.
    let skippedEntries: Bool
    /// Some dates were guessed from an instant, so the history should be saved again.
    let convertedDates: Bool
  }

  static func encode(_ history: GoalHistory) -> Data? {
    let stored = history.snapshots.map {
      StoredSnapshot(
        effectiveDate: $0.effectiveDay.calendarDay(calendar: .current),
        effectiveDay: $0.effectiveDay.text, goal: $0.goal)
    }
    return try? encoder.encode(StoredHistory(snapshots: stored.map(Lossy.init)))
  }

  static func encodeLegacy(_ history: GoalHistory) -> Data? {
    let legacy = history.snapshots.map {
      LegacyGoalSnapshot(
        effectiveDate: $0.effectiveDay.calendarDay(calendar: .current).date,
        effectiveDay: $0.effectiveDay.text, targetSteps: $0.goal.targetSteps)
    }
    return try? encoder.encode(legacy)
  }

  static func decode(_ data: Data) -> GoalHistory? {
    read(data)?.history
  }

  /// Nil when there is no valid entry.
  static func read(_ data: Data, calendar: Calendar = .current) -> Decoded? {
    let decoder = JSONDecoder()
    if let stored = try? decoder.decode(StoredHistory.self, from: data) {
      return decoded(
        stored.snapshots.map { entry in
          entry.value.map { ($0.effectiveDay, $0.effectiveDate.date, $0.goal) }
        }, calendar: calendar)
    }
    if let legacy = try? decoder.decode([Lossy<LegacyGoalSnapshot>].self, from: data) {
      return decoded(
        legacy.map { entry in
          entry.value.map {
            (
              $0.effectiveDay, $0.effectiveDate,
              StepGoal(targetSteps: $0.targetSteps) ?? .defaultGoal
            )
          }
        }, calendar: calendar)
    }
    return nil
  }

  private static func decoded(
    _ entries: [(day: String?, date: Date, goal: StepGoal)?], calendar: Calendar
  ) -> Decoded? {
    let valid = entries.compactMap { $0 }
    guard !valid.isEmpty else { return nil }
    let snapshots = valid.map { entry in
      GoalSnapshot(
        effectiveDay: entry.day.flatMap { GoalDay($0) }
          ?? GoalDay(savedMidnight: entry.date, calendar: calendar),
        goal: entry.goal)
    }
    return Decoded(
      history: GoalHistory(snapshots: snapshots),
      skippedEntries: valid.count < entries.count,
      convertedDates: valid.contains { $0.day.flatMap { GoalDay($0) } == nil })
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return encoder
  }

  /// Decodes to nil instead of failing the array around it.
  private struct Lossy<Value: Codable>: Codable {
    let value: Value?

    init(_ value: Value) { self.value = value }

    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }

    func encode(to encoder: Encoder) throws { try value?.encode(to: encoder) }
  }

  private struct StoredHistory: Codable {
    let snapshots: [Lossy<StoredSnapshot>]
  }

  private struct StoredSnapshot: Codable {
    let effectiveDate: CalendarDay
    let effectiveDay: String?
    let goal: StepGoal
  }

  /// Legacy persisted shape, still used to sync with the watch.
  private struct LegacyGoalSnapshot: Codable {
    let effectiveDate: Date
    let effectiveDay: String?
    let targetSteps: Int
  }
}
