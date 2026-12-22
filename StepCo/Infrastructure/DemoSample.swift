import Foundation

enum DemoSample {
  private static let todaySteps = 5_500
  private static let earlierSteps = [7_240, 11_480, 4_120, 10_120, 6_210, 2_900]

  static func snapshot(todaySteps: Int = todaySteps) -> CachedStepSnapshot {
    let now = Date()
    let today = CalendarDay(now)
    let week = (earlierSteps + [todaySteps]).enumerated().map { index, steps in
      DailyActivity(
        day: today.adding(days: index - earlierSteps.count) ?? today,
        steps: steps,
        distanceKilometers: Double(steps) * 0.00075,
        goal: .defaultGoal
      )
    }
    return CachedStepSnapshot(updatedAt: now, today: week[week.count - 1], recentDays: week)
  }
}
