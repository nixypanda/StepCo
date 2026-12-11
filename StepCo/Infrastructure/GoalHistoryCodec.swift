import Foundation

enum GoalHistoryCodec {
  static let settingsHistoryKey = "settingsHistory"

  static func encode(_ history: GoalHistory) -> Data? {
    try? JSONEncoder().encode(history)
  }

  static func encodeLegacy(_ history: GoalHistory) -> Data? {
    let legacy = history.snapshots.map {
      LegacyGoalSnapshot(effectiveDate: $0.effectiveDate.date, targetSteps: $0.goal.targetSteps)
    }
    return try? JSONEncoder().encode(legacy)
  }

  static func decode(_ data: Data) -> GoalHistory? {
    if let history = try? JSONDecoder().decode(GoalHistory.self, from: data) {
      guard !history.snapshots.isEmpty else { return nil }
      // Synthesized decode bypasses normalization; GoalHistory init rebuilds
      // each effectiveDate into `.current` start-of-day, dedupes last-wins, sorts.
      return GoalHistory(snapshots: history.snapshots, calendar: .current)
    }

    guard let legacy = try? JSONDecoder().decode([LegacyGoalSnapshot].self, from: data),
      !legacy.isEmpty
    else {
      return nil
    }

    let snapshots = legacy.map { snapshot in
      GoalSnapshot(
        effectiveDate: CalendarDay(snapshot.effectiveDate),
        goal: StepGoal(targetSteps: snapshot.targetSteps) ?? .defaultGoal
      )
    }

    return GoalHistory(snapshots: snapshots)
  }

  /// Legacy persisted/wire shape: `[{"effectiveDate": <Date double>, "targetSteps": <Int>}]`.
  private struct LegacyGoalSnapshot: Codable {
    let effectiveDate: Date
    let targetSteps: Int
  }
}
