import Foundation

struct GoalSnapshot: Equatable, Hashable, Sendable {
  let effectiveDay: GoalDay
  let goal: StepGoal

  init(effectiveDay: GoalDay, goal: StepGoal) {
    self.effectiveDay = effectiveDay
    self.goal = goal
  }

  init(effectiveDate: CalendarDay, goal: StepGoal, calendar: Calendar = .current) {
    self.init(
      effectiveDay: GoalDay(effectiveDate.date, timeZone: calendar.timeZone), goal: goal)
  }
}

struct GoalHistory: Equatable, Sendable {
  let snapshots: [GoalSnapshot]

  init(snapshots: [GoalSnapshot] = []) {
    let byDay = snapshots.reduce(into: [GoalDay: GoalSnapshot]()) { result, snapshot in
      result[snapshot.effectiveDay] = snapshot
    }

    self.snapshots = byDay.values.sorted { $0.effectiveDay < $1.effectiveDay }
  }

  var isEmpty: Bool {
    snapshots.isEmpty
  }

  func goal(on day: CalendarDay, calendar: Calendar = .current) -> StepGoal {
    goals(calendar: calendar)(day)
  }

  /// Places the dates in `calendar` once, for looking up many days.
  func goals(calendar: Calendar) -> (CalendarDay) -> StepGoal {
    let starts = snapshots.map {
      (day: $0.effectiveDay.calendarDay(calendar: calendar), goal: $0.goal)
    }
    return { day in starts.last { $0.day <= day }?.goal ?? .preInstallGoal }
  }

  func current(now: Date, calendar: Calendar = .current) -> GoalSnapshot {
    let today = GoalDay(now, timeZone: calendar.timeZone)
    return snapshots.last { $0.effectiveDay <= today }
      ?? GoalSnapshot(effectiveDay: today, goal: .preInstallGoal)
  }

  func updating(
    goal: StepGoal,
    now: Date,
    calendar: Calendar = .current
  ) -> GoalHistory {
    let today = GoalDay(now, timeZone: calendar.timeZone)
    // Later dates come from a clock that ran ahead, or from a zone where it is already tomorrow.
    let earlier = snapshots.filter { $0.effectiveDay < today }
    if earlier.last?.goal == goal { return GoalHistory(snapshots: earlier) }
    return GoalHistory(snapshots: earlier + [GoalSnapshot(effectiveDay: today, goal: goal)])
  }

  static func defaultInitial(
    now: Date,
    calendar: Calendar = .current
  ) -> GoalHistory {
    let today = GoalDay(now, timeZone: calendar.timeZone)
    return GoalHistory(snapshots: [GoalSnapshot(effectiveDay: today, goal: .defaultGoal)])
  }
}
