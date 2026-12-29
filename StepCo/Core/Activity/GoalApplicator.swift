import Foundation

enum GoalApplicator {
  static func enrich(
    _ raw: RawDailyActivity,
    using history: GoalHistory,
    calendar: Calendar = .current
  ) -> DailyActivity {
    enrich(raw, goal: history.goal(on: raw.day, calendar: calendar))
  }

  static func enrich(
    _ raws: [RawDailyActivity],
    using history: GoalHistory,
    calendar: Calendar = .current
  ) -> [DailyActivity] {
    let goal = history.goals(calendar: calendar)
    return raws.map { enrich($0, goal: goal($0.day)) }
  }

  private static func enrich(_ raw: RawDailyActivity, goal: StepGoal) -> DailyActivity {
    DailyActivity(
      day: raw.day,
      steps: raw.steps,
      distanceKilometers: raw.distanceKilometers,
      goal: goal
    )
  }
}
