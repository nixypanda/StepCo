import Foundation

enum GoalApplicator {
  static func enrich(
    _ raws: [RawDailyActivity],
    using history: GoalHistory,
    calendar: Calendar = .current
  ) -> [DailyActivity] {
    let goal = history.goals(calendar: calendar)
    return raws.map { raw in
      DailyActivity(
        day: raw.day,
        steps: raw.steps,
        distanceKilometers: raw.distanceKilometers,
        goal: goal(raw.day)
      )
    }
  }
}
