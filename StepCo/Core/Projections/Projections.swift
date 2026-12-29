import Foundation

struct RecentDaysProjection: Equatable, Sendable {
  let days: [DailyActivity]

  init(days: [DailyActivity]) {
    self.days = Array(days.sorted { $0.day < $1.day }.suffix(7))
  }

  var maximumSteps: Int {
    days.map(\.steps).max() ?? 0
  }

  var totalSteps: Int {
    days.reduce(0) { $0 + $1.steps }
  }

  var totalGoal: Int {
    days.reduce(0) { $0 + $1.goal.targetSteps }
  }

  var percent: Int {
    guard totalGoal > 0 else { return 0 }
    return Int((Double(totalSteps) / Double(totalGoal) * 100).rounded())
  }

  var level: GoalLevel {
    GoalLevel.level(steps: totalSteps, goal: totalGoal)
  }
}

struct MonthlyActivity: Equatable, Sendable {
  let month: CalendarDay
  let days: [DailyActivity]

  init(month: CalendarDay, days: [DailyActivity]) {
    self.month = month
    self.days = days.sorted { $0.day < $1.day }
  }

  static func summaries(
    from days: [DailyActivity],
    calendar: Calendar = .current
  ) -> [MonthlyActivity] {
    let grouped = Dictionary(grouping: days) { day in
      day.day.startOfMonth(calendar: calendar)
    }

    return
      grouped
      .map { MonthlyActivity(month: $0.key, days: $0.value) }
      .sorted { $0.month > $1.month }
  }

  var totalSteps: Int {
    days.reduce(0) { $0 + $1.steps }
  }

  var totalGoal: Int {
    days.reduce(0) { $0 + $1.goal.targetSteps }
  }

  var level: GoalLevel {
    GoalLevel.level(steps: totalSteps, goal: totalGoal)
  }
}

struct GoalPeriod: Identifiable, Equatable, Sendable {
  let id: CalendarDay
  let startDate: CalendarDay?
  let endDate: CalendarDay?
  let goal: StepGoal
  let isCurrent: Bool
}

extension GoalHistory {
  /// `today` picks the current period: later ones exist after crossing the date line westward or
  /// correcting a fast clock.
  func periods(today: GoalDay? = nil, calendar: Calendar = .current) -> [GoalPeriod] {
    let current =
      today.map { today in snapshots.lastIndex { $0.effectiveDay <= today } }
      ?? snapshots.indices.last
    let starts = snapshots.map { $0.effectiveDay.calendarDay(calendar: calendar) }
    guard let first = starts.first else {
      return []
    }

    var periods = [
      GoalPeriod(
        id: CalendarDay(Date.distantPast, calendar: .current),
        startDate: nil,
        endDate: first,
        goal: .preInstallGoal,
        isCurrent: current == nil
      )
    ]

    for index in snapshots.indices {
      periods.append(
        GoalPeriod(
          id: starts[index],
          startDate: starts[index],
          endDate: starts.indices.contains(index + 1) ? starts[index + 1] : nil,
          goal: snapshots[index].goal,
          isCurrent: index == current
        )
      )
    }

    return periods
  }
}
