import Foundation
import XCTest

@testable import StepCo

final class GoalHistoryTests: XCTestCase {
  private var calendar: Calendar { Fixtures.utcCalendar }

  private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
    try XCTUnwrap(
      calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
  }

  private func dayAt(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> CalendarDay {
    CalendarDay(try date(year, month, day, hour: hour), calendar: calendar)
  }

  func testGoalOnBeforeFirstSnapshotUsesPreInstallGoalAndExactDayUsesSnapshot() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), 7_500)])

    XCTAssertEqual(history.goal(on: Fixtures.day(2025, 12, 31)), StepGoal.preInstallGoal)
    XCTAssertEqual(history.goal(on: Fixtures.day(2025, 12, 31)).targetSteps, 5_000)
    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 1, 1)), Fixtures.goal(7_500))
  }

  func testGoalOnBoundariesAndEmptyHistory() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 1, 15)), Fixtures.goal(6_000))
    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 2, 1)), Fixtures.goal(9_000))
    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 3, 1)), Fixtures.goal(9_000))
    XCTAssertEqual(GoalHistory().goal(on: Fixtures.day(2026, 1, 15)), StepGoal.preInstallGoal)
  }

  func testInitSortsDedupesLastInArrayWinsAndNormalizes() throws {
    let history = GoalHistory(
      snapshots: [
        Fixtures.snapshot(try dayAt(2026, 2, 1, hour: 6), 9_000),
        Fixtures.snapshot(try dayAt(2026, 1, 1, hour: 12), 6_000),
        Fixtures.snapshot(try dayAt(2026, 2, 1), 7_000),
      ],
      calendar: calendar
    )

    XCTAssertEqual(
      history.snapshots,
      [
        Fixtures.snapshot(Fixtures.day(2026, 1, 1), 6_000),
        Fixtures.snapshot(Fixtures.day(2026, 2, 1), 7_000),
      ])
    XCTAssertEqual(GoalHistory(snapshots: [], calendar: calendar).snapshots, [])
    XCTAssertTrue(GoalHistory().isEmpty)
  }

  func testUpdatingReplacesSameDayAppendsSeedsEmptyAndSorts() throws {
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
      XCTAssertEqual(
        base.updating(goal: Fixtures.goal(goal), now: now, calendar: calendar).snapshots,
        expected)
    }
  }

  func testCurrentUsesLatestSnapshotOnOrBeforeNow() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])
    let jan15 = try date(2026, 1, 15)

    XCTAssertEqual(history.current(now: jan15, calendar: calendar).goal, Fixtures.goal(6_000))
    XCTAssertEqual(
      history.current(now: jan15, calendar: calendar),
      Fixtures.snapshot(Fixtures.day(2026, 1, 1), 6_000))
    XCTAssertEqual(
      history.current(now: try date(2025, 12, 15, hour: 8), calendar: calendar),
      Fixtures.snapshot(Fixtures.day(2025, 12, 15), 5_000))
  }

  func testPeriodsIncludePreInstallAndCurrentPeriod() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 1, 3), 6_000),
    ])
    let preInstallID = CalendarDay(Date.distantPast, calendar: .current)
    let periods = history.periods()

    XCTAssertEqual(periods.count, 3)
    XCTAssertEqual(periods.map(\.goal.targetSteps), [5_000, 7_500, 6_000])
    XCTAssertEqual(
      periods.map(\.id), [preInstallID, Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3)])
    XCTAssertEqual(
      periods.map(\.startDate) as [CalendarDay?],
      [nil, Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3)])
    XCTAssertEqual(
      periods.map(\.endDate) as [CalendarDay?],
      [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3), nil])
    XCTAssertEqual(periods.map(\.isCurrent), [false, false, true])
    XCTAssertEqual(GoalHistory().periods(), [])
  }

  func testPeriodsForSingleSnapshot() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), 7_500)])
    let preInstallID = CalendarDay(Date.distantPast, calendar: .current)
    let periods = history.periods()

    XCTAssertEqual(periods.count, 2)
    XCTAssertEqual(periods.map(\.goal.targetSteps), [5_000, 7_500])
    XCTAssertEqual(periods.map(\.id), [preInstallID, Fixtures.day(2026, 1, 1)])
    XCTAssertEqual(
      periods.map(\.startDate) as [CalendarDay?], [nil, Fixtures.day(2026, 1, 1)])
    XCTAssertEqual(
      periods.map(\.endDate) as [CalendarDay?], [Fixtures.day(2026, 1, 1), nil])
    XCTAssertEqual(periods.map(\.isCurrent), [false, true])
  }

  func testDefaultInitialIsSingleTodaySnapshotWithDefaultGoal() {
    let history = GoalHistory.defaultInitial(now: Fixtures.now, calendar: calendar)

    XCTAssertEqual(history.snapshots, [Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_500)])
  }

  func testCodableRoundTripWithSnapshotsKeyAndBareIntGoal() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    let data = try JSONEncoder().encode(history)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(Set(object.keys), ["snapshots"])

    let snapshots = try XCTUnwrap(object["snapshots"] as? [[String: Any]])
    XCTAssertEqual(snapshots.count, 2)
    for (snapshot, expectedGoal) in zip(snapshots, [6_000, 9_000]) {
      XCTAssertEqual(Set(snapshot.keys), ["effectiveDate", "goal"])
      XCTAssertEqual((snapshot["goal"] as? NSNumber)?.intValue, expectedGoal)
    }
    XCTAssertEqual(try JSONDecoder().decode(GoalHistory.self, from: data), history)
  }
}
