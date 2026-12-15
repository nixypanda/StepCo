import Foundation
import Testing

@testable import StepCo

struct GoalHistoryTests {
  private var calendar: Calendar { Fixtures.utcCalendar }

  private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
    try #require(
      calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
  }

  private func dayAt(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> CalendarDay {
    CalendarDay(try date(year, month, day, hour: hour), calendar: calendar)
  }

  @Test func goalOnBeforeFirstSnapshotUsesPreInstallGoalAndExactDayUsesSnapshot() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), 7_500)])

    #expect(history.goal(on: Fixtures.day(2025, 12, 31)) == StepGoal.preInstallGoal)
    #expect(history.goal(on: Fixtures.day(2025, 12, 31)).targetSteps == 5_000)
    #expect(history.goal(on: Fixtures.day(2026, 1, 1)) == Fixtures.goal(7_500))
  }

  @Test func goalOnBoundariesAndEmptyHistory() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    #expect(history.goal(on: Fixtures.day(2026, 1, 15)) == Fixtures.goal(6_000))
    #expect(history.goal(on: Fixtures.day(2026, 2, 1)) == Fixtures.goal(9_000))
    #expect(history.goal(on: Fixtures.day(2026, 3, 1)) == Fixtures.goal(9_000))
    #expect(GoalHistory().goal(on: Fixtures.day(2026, 1, 15)) == StepGoal.preInstallGoal)
  }

  @Test func initSortsDedupesLastInArrayWinsAndNormalizes() throws {
    let history = GoalHistory(
      snapshots: [
        Fixtures.snapshot(try dayAt(2026, 2, 1, hour: 6), 9_000),
        Fixtures.snapshot(try dayAt(2026, 1, 1, hour: 12), 6_000),
        Fixtures.snapshot(try dayAt(2026, 2, 1), 7_000),
      ],
      calendar: calendar
    )

    #expect(
      history.snapshots == [
        Fixtures.snapshot(Fixtures.day(2026, 1, 1), 6_000),
        Fixtures.snapshot(Fixtures.day(2026, 2, 1), 7_000),
      ])
    #expect(GoalHistory(snapshots: [], calendar: calendar).snapshots == [])
    #expect(GoalHistory().isEmpty)
  }

  @Test func updatingReplacesSameDayAppendsSeedsEmptyAndSorts() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 7_000),
    ])
    let cases: [(GoalHistory, Int, Date, [GoalSnapshot])] = [
      (
        history, 8_000, Fixtures.now,
        [
          Fixtures.snapshot(Fixtures.day(2026, 5, 1), 6_000),
          Fixtures.snapshot(Fixtures.day(2026, 5, 20), 8_000),
        ]
      ),
      (
        history, 8_000, try date(2026, 5, 21, hour: 9),
        [
          Fixtures.snapshot(Fixtures.day(2026, 5, 1), 6_000),
          Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_000),
          Fixtures.snapshot(Fixtures.day(2026, 5, 21), 8_000),
        ]
      ),
      (
        GoalHistory(), 8_000, Fixtures.now,
        [
          Fixtures.snapshot(Fixtures.day(2026, 5, 20), 8_000)
        ]
      ),
      (
        history, 5_500, try date(2026, 4, 15, hour: 12),
        [
          Fixtures.snapshot(Fixtures.day(2026, 4, 15), 5_500),
          Fixtures.snapshot(Fixtures.day(2026, 5, 1), 6_000),
          Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_000),
        ]
      ),
    ]
    for (base, goal, now, expected) in cases {
      #expect(
        base.updating(goal: Fixtures.goal(goal), now: now, calendar: calendar).snapshots
          == expected)
    }
  }

  @Test func currentUsesLatestSnapshotOnOrBeforeNow() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])
    let jan15 = try date(2026, 1, 15)

    #expect(history.current(now: jan15, calendar: calendar).goal == Fixtures.goal(6_000))
    #expect(
      history.current(now: jan15, calendar: calendar)
        == Fixtures.snapshot(Fixtures.day(2026, 1, 1), 6_000))
    #expect(
      try history.current(now: date(2025, 12, 15, hour: 8), calendar: calendar)
        == Fixtures.snapshot(Fixtures.day(2025, 12, 15), 5_000))
  }

  @Test func periodsIncludePreInstallAndCurrentPeriod() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 1, 3), 6_000),
    ])
    let preInstallID = CalendarDay(Date.distantPast, calendar: .current)
    let periods = history.periods()

    #expect(periods.count == 3)
    #expect(periods.map(\.goal.targetSteps) == [5_000, 7_500, 6_000])
    #expect(
      periods.map(\.id)
        == [preInstallID, Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3)])
    #expect(
      periods.map(\.startDate) as [CalendarDay?]
        == [nil, Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3)])
    #expect(
      periods.map(\.endDate) as [CalendarDay?]
        == [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3), nil])
    #expect(periods.map(\.isCurrent) == [false, false, true])
    #expect(GoalHistory().periods() == [])
  }

  @Test func periodsForSingleSnapshot() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), 7_500)])
    let preInstallID = CalendarDay(Date.distantPast, calendar: .current)
    let periods = history.periods()

    #expect(periods.count == 2)
    #expect(periods.map(\.goal.targetSteps) == [5_000, 7_500])
    #expect(
      periods.map(\.id) == [preInstallID, Fixtures.day(2026, 1, 1)])
    #expect(
      periods.map(\.startDate) as [CalendarDay?] == [nil, Fixtures.day(2026, 1, 1)])
    #expect(
      periods.map(\.endDate) as [CalendarDay?] == [Fixtures.day(2026, 1, 1), nil])
    #expect(periods.map(\.isCurrent) == [false, true])
  }

  @Test func defaultInitialIsSingleTodaySnapshotWithDefaultGoal() {
    let history = GoalHistory.defaultInitial(now: Fixtures.now, calendar: calendar)

    #expect(history.snapshots == [Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_500)])
  }

  @Test func codableRoundTripWithSnapshotsKeyAndBareIntGoal() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    let data = try JSONEncoder().encode(history)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(object.keys) == ["snapshots"])

    let snapshots = try #require(object["snapshots"] as? [[String: Any]])
    #expect(snapshots.count == 2)
    for (snapshot, expectedGoal) in zip(snapshots, [6_000, 9_000]) {
      #expect(Set(snapshot.keys) == ["effectiveDate", "goal"])
      #expect((snapshot["goal"] as? NSNumber)?.intValue == expectedGoal)
    }
    #expect(try JSONDecoder().decode(GoalHistory.self, from: data) == history)
  }
}
