import Foundation

enum DemoGoalHistory {
  /// Simulator seed.
  ///
  /// Note the sixth and seventh entries share the +54d offset (as in the original code);
  /// normalization dedupes by day keeping the last value (10000).
  static func seed(now: Date, calendar: Calendar) -> GoalHistory {
    let today = calendar.startOfDay(for: now)
    guard
      let first = calendar.date(byAdding: .month, value: -2, to: today),
      let second = calendar.date(byAdding: .day, value: 8, to: first),
      let third = calendar.date(byAdding: .day, value: 18, to: first),
      let fourth = calendar.date(byAdding: .day, value: 31, to: first),
      let fifth = calendar.date(byAdding: .day, value: 44, to: first),
      let sixth = calendar.date(byAdding: .day, value: 54, to: first),
      let seventh = calendar.date(byAdding: .day, value: 54, to: first)
    else {
      return GoalHistory.defaultInitial(now: now, calendar: calendar)
    }

    return GoalHistory(
      snapshots: [
        GoalSnapshot(
          effectiveDate: CalendarDay(first, calendar: calendar),
          goal: StepGoal(targetSteps: 7_500) ?? .defaultGoal, calendar: calendar
        ),
        GoalSnapshot(
          effectiveDate: CalendarDay(second, calendar: calendar),
          goal: StepGoal(targetSteps: 6_000) ?? .defaultGoal, calendar: calendar
        ),
        GoalSnapshot(
          effectiveDate: CalendarDay(third, calendar: calendar),
          goal: StepGoal(targetSteps: 8_000) ?? .defaultGoal, calendar: calendar
        ),
        GoalSnapshot(
          effectiveDate: CalendarDay(fourth, calendar: calendar),
          goal: StepGoal(targetSteps: 5_000) ?? .defaultGoal, calendar: calendar
        ),
        GoalSnapshot(
          effectiveDate: CalendarDay(fifth, calendar: calendar),
          goal: StepGoal(targetSteps: 9_000) ?? .defaultGoal, calendar: calendar
        ),
        GoalSnapshot(
          effectiveDate: CalendarDay(sixth, calendar: calendar),
          goal: StepGoal(targetSteps: 6_500) ?? .defaultGoal, calendar: calendar
        ),
        GoalSnapshot(
          effectiveDate: CalendarDay(seventh, calendar: calendar),
          goal: StepGoal(targetSteps: 10_000) ?? .defaultGoal, calendar: calendar
        ),
      ])
  }
}
