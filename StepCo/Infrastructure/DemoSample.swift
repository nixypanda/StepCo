import Foundation

enum DemoSample {
  private static let todaySteps = 5_500

  static func snapshot() -> CachedStepSnapshot {
    let now = Date()
    let today = DailyActivity(
      day: CalendarDay(now),
      steps: todaySteps,
      distanceKilometers: Double(todaySteps) * 0.00075,
      goal: .defaultGoal
    )
    return CachedStepSnapshot(updatedAt: now, today: today)
  }
}
