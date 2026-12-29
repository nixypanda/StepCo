import Foundation
import IssueReporting

@testable import StepCo

/// Shared deterministic fixtures for the Core/Presentation/Application tests.
///
/// Everything is pinned to a gregorian UTC calendar and a fixed "now" of
/// 2026-05-20 12:00:00 UTC so no test depends on the host clock or time zone.
enum Fixtures {
  static var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  static func calendar(in timeZone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZone)!
    return calendar
  }

  /// 2026-05-20 12:00:00 UTC.
  static var now: Date {
    utcCalendar.date(
      from: DateComponents(year: 2026, month: 5, day: 20, hour: 12))!
  }

  static var today: CalendarDay { day(2026, 5, 20) }
  static var goalDay: GoalDay { GoalDay("2026-05-20")! }

  static func day(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    calendar: Calendar = utcCalendar
  ) -> CalendarDay {
    guard let day = CalendarDay(year: year, month: month, day: day, calendar: calendar) else {
      reportIssue("Invalid calendar day \(year)-\(month)-\(day)")
      return CalendarDay(Date.distantPast, calendar: calendar)
    }
    return day
  }

  static func goal(_ targetSteps: Int) -> StepGoal {
    guard let goal = StepGoal(targetSteps: targetSteps) else {
      reportIssue("Invalid step goal \(targetSteps)")
      return .defaultGoal
    }
    return goal
  }

  static func snapshot(_ day: CalendarDay, _ targetSteps: Int) -> GoalSnapshot {
    GoalSnapshot(effectiveDate: day, goal: goal(targetSteps), calendar: utcCalendar)
  }

  static func history(_ pairs: [(CalendarDay, Int)]) -> GoalHistory {
    GoalHistory(snapshots: pairs.map { snapshot($0.0, $0.1) })
  }

  static func raw(
    _ day: CalendarDay,
    _ steps: Int,
    _ distanceKilometers: Double = 1.0
  ) -> RawDailyActivity {
    RawDailyActivity(day: day, steps: steps, distanceKilometers: distanceKilometers)
  }

  static func daily(
    _ day: CalendarDay,
    _ steps: Int,
    _ goal: Int,
    _ distanceKilometers: Double = 1.0
  ) -> DailyActivity {
    DailyActivity(
      day: day,
      steps: steps,
      distanceKilometers: distanceKilometers,
      goal: Fixtures.goal(goal)
    )
  }
}
