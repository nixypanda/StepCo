import Foundation

struct GoalSnapshot: Codable, Equatable, Hashable, Sendable {
  let effectiveDate: CalendarDay
  let goal: StepGoal
}

struct GoalHistory: Equatable, Codable, Sendable {
  let snapshots: [GoalSnapshot]

  init(snapshots: [GoalSnapshot], calendar: Calendar = .current) {
    let byDay = snapshots.reduce(into: [CalendarDay: GoalSnapshot]()) { result, snapshot in
      let day = CalendarDay(snapshot.effectiveDate.date, calendar: calendar)
      result[day] = GoalSnapshot(effectiveDate: day, goal: snapshot.goal)
    }

    self.snapshots = byDay.values.sorted { $0.effectiveDate < $1.effectiveDate }
  }

  init() {
    snapshots = []
  }

  var isEmpty: Bool {
    snapshots.isEmpty
  }

  func goal(on day: CalendarDay) -> StepGoal {
    guard let snapshot = snapshots.last(where: { $0.effectiveDate <= day }) else {
      return .preInstallGoal
    }

    return snapshot.goal
  }

  func current(now: Date, calendar: Calendar = .current) -> GoalSnapshot {
    let day = CalendarDay(now, calendar: calendar)

    guard let snapshot = snapshots.last(where: { $0.effectiveDate <= day }) else {
      return GoalSnapshot(effectiveDate: day, goal: .preInstallGoal)
    }

    return snapshot
  }

  func updating(
    goal: StepGoal,
    now: Date,
    calendar: Calendar = .current
  ) -> GoalHistory {
    let today = CalendarDay(now, calendar: calendar)
    let next = GoalSnapshot(effectiveDate: today, goal: goal)

    var updated = snapshots.filter {
      !calendar.isDate($0.effectiveDate.date, inSameDayAs: today.date)
    }
    updated.append(next)

    return GoalHistory(snapshots: updated, calendar: calendar)
  }

  static func defaultInitial(
    now: Date,
    calendar: Calendar = .current
  ) -> GoalHistory {
    let today = CalendarDay(now, calendar: calendar)
    return GoalHistory(
      snapshots: [
        GoalSnapshot(effectiveDate: today, goal: .defaultGoal)
      ],
      calendar: calendar
    )
  }
}
