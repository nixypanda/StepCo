import Foundation

enum GoalApplicator {
  static func enrich(
    _ raw: RawDailyActivity,
    using history: GoalHistory
  ) -> DailyActivity {
    DailyActivity(
      day: raw.day,
      steps: raw.steps,
      distanceKilometers: raw.distanceKilometers,
      goal: history.goal(on: raw.day)
    )
  }

  static func enrich(
    _ raws: [RawDailyActivity],
    using history: GoalHistory
  ) -> [DailyActivity] {
    raws.map { enrich($0, using: history) }
  }
}
