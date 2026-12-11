import Foundation
import XCTest

@testable import StepCo

/// Pure-function tests for `GoalHistory`, ported from the old
/// `StepSettingsHistoryTests` onto the landed Core types. Duplicates at
/// different times of day collapse to one `CalendarDay` (normalization
/// itself is covered in CalendarDayTests); the old hour-23 and
/// clamp-to-1 assertions are dropped (clamping is now `StepGoal`
/// validation, covered in StepGoalTests).
final class GoalHistoryTests: XCTestCase {
  private var calendar: Calendar { Fixtures.utcCalendar }

  private func date(
    year: Int,
    month: Int,
    day: Int,
    hour: Int = 0,
    minute: Int = 0
  ) throws -> Date {
    try XCTUnwrap(
      calendar.date(
        from: DateComponents(
          year: year, month: month, day: day, hour: hour, minute: minute)))
  }

  private func dayAt(
    year: Int,
    month: Int,
    day: Int,
    hour: Int = 0,
    minute: Int = 0
  ) throws -> CalendarDay {
    CalendarDay(
      try date(year: year, month: month, day: day, hour: hour, minute: minute),
      calendar: calendar)
  }

  // MUTATION: fallback uses `defaultGoal` (7_500) instead of
  // `preInstallGoal` (5_000), or `<` instead of `<=` on effective dates
  // (the exact-first-day case fails).
  func testGoalOnBeforeFirstSnapshotUsesPreInstallGoalAndExactDayUsesSnapshot() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), 7_500)])

    XCTAssertEqual(
      history.goal(on: Fixtures.day(2025, 12, 31)), StepGoal.preInstallGoal)
    XCTAssertEqual(history.goal(on: Fixtures.day(2025, 12, 31)).targetSteps, 5_000)
    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 1, 1)), Fixtures.goal(7_500))
  }

  // MUTATION: picks the first instead of last matching snapshot.
  func testGoalOnBoundariesAndEmptyHistory() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 1, 15)), Fixtures.goal(6_000))
    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 2, 1)), Fixtures.goal(9_000))
    XCTAssertEqual(history.goal(on: Fixtures.day(2026, 3, 1)), Fixtures.goal(9_000))
    XCTAssertEqual(
      GoalHistory().goal(on: Fixtures.day(2026, 1, 15)), StepGoal.preInstallGoal)
  }

  // MUTATION: returns input order, or winner is max-time-of-day instead of
  // last-in-array (Feb result would be 9_000 from the 06:00 entry).
  func testInitSortsDedupesLastInArrayWinsAndNormalizes() throws {
    let history = GoalHistory(
      snapshots: [
        Fixtures.snapshot(try dayAt(year: 2026, month: 2, day: 1, hour: 6), 9_000),
        Fixtures.snapshot(try dayAt(year: 2026, month: 1, day: 1, hour: 12), 6_000),
        Fixtures.snapshot(try dayAt(year: 2026, month: 2, day: 1), 7_000),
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

  // MUTATION: appends without removing the same-day entry (count 3 in the
  // first assertion), emits `now` un-normalized, or returns input order
  // when `now` is earlier than existing snapshots.
  func testUpdatingReplacesSameDayAppendsSeedsEmptyAndSorts() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 7_000),
    ])

    XCTAssertEqual(
      history.updating(goal: Fixtures.goal(8_000), now: Fixtures.now, calendar: calendar)
        .snapshots,
      [
        Fixtures.snapshot(Fixtures.day(2026, 5, 1), 6_000),
        Fixtures.snapshot(Fixtures.day(2026, 5, 20), 8_000),
      ])
    XCTAssertEqual(
      history.updating(
        goal: Fixtures.goal(8_000),
        now: try date(year: 2026, month: 5, day: 21, hour: 9),
        calendar: calendar
      ).snapshots,
      [
        Fixtures.snapshot(Fixtures.day(2026, 5, 1), 6_000),
        Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_000),
        Fixtures.snapshot(Fixtures.day(2026, 5, 21), 8_000),
      ])
    XCTAssertEqual(
      GoalHistory().updating(goal: Fixtures.goal(8_000), now: Fixtures.now, calendar: calendar)
        .snapshots,
      [Fixtures.snapshot(Fixtures.day(2026, 5, 20), 8_000)])

    // An earlier `now` still lands in sorted position.
    XCTAssertEqual(
      history.updating(
        goal: Fixtures.goal(5_500),
        now: try date(year: 2026, month: 4, day: 15, hour: 12),
        calendar: calendar
      ).snapshots,
      [
        Fixtures.snapshot(Fixtures.day(2026, 4, 15), 5_500),
        Fixtures.snapshot(Fixtures.day(2026, 5, 1), 6_000),
        Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_000),
      ])
  }

  // MUTATION: `current` ignores its `now` argument and calls `Date()`
  // (the Jan-15 assertion returns 9_000), or the synthetic fallback uses
  // the raw query date instead of its start of day.
  func testCurrentUsesLatestSnapshotOnOrBeforeNow() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    XCTAssertEqual(
      history.current(
        now: try date(year: 2026, month: 1, day: 15), calendar: calendar
      ).goal,
      Fixtures.goal(6_000))
    XCTAssertEqual(
      history.current(now: try date(year: 2026, month: 1, day: 15), calendar: calendar),
      Fixtures.snapshot(Fixtures.day(2026, 1, 1), 6_000))
    XCTAssertEqual(
      history.current(
        now: try date(year: 2025, month: 12, day: 15, hour: 8), calendar: calendar),
      Fixtures.snapshot(Fixtures.day(2025, 12, 15), 5_000))
  }

  // MUTATION: pre-install period omitted or given `isCurrent == true`, or
  // the `endDate` chain is off by one.
  func testPeriodsIncludePreInstallAndCurrentPeriod() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 1, 3), 6_000),
    ])

    let periods = history.periods()

    XCTAssertEqual(periods.map(\.goal.targetSteps), [5_000, 7_500, 6_000])
    XCTAssertEqual(periods.count, 3)
    XCTAssertNil(periods[0].startDate)
    XCTAssertEqual(periods[0].endDate, Fixtures.day(2026, 1, 1))
    XCTAssertFalse(periods[0].isCurrent)
    // Stored `GoalPeriod.id`: sentinel for the pre-install period, the
    // period's own startDate otherwise.
    XCTAssertEqual(
      periods[0].id, CalendarDay(Date.distantPast, calendar: .current))
    XCTAssertEqual(periods[1].id, Fixtures.day(2026, 1, 1))
    XCTAssertEqual(periods[2].id, Fixtures.day(2026, 1, 3))
    XCTAssertEqual(periods[1].startDate, Fixtures.day(2026, 1, 1))
    XCTAssertEqual(periods[1].endDate, Fixtures.day(2026, 1, 3))
    XCTAssertFalse(periods[1].isCurrent)
    XCTAssertEqual(periods[2].startDate, Fixtures.day(2026, 1, 3))
    XCTAssertNil(periods[2].endDate)
    XCTAssertTrue(periods[2].isCurrent)

    // Empty history has no periods (no pre-install period either).
    XCTAssertEqual(GoalHistory().periods(), [])
  }

  func testPeriodsForSingleSnapshot() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), 7_500)])

    let periods = history.periods()

    XCTAssertEqual(periods.count, 2)
    XCTAssertEqual(periods.map(\.goal.targetSteps), [5_000, 7_500])
    XCTAssertEqual(
      periods[0].id, CalendarDay(Date.distantPast, calendar: .current))
    XCTAssertEqual(periods[1].id, Fixtures.day(2026, 1, 1))
    XCTAssertNil(periods[0].startDate)
    XCTAssertEqual(periods[0].endDate, Fixtures.day(2026, 1, 1))
    XCTAssertFalse(periods[0].isCurrent)
    XCTAssertEqual(periods[1].startDate, Fixtures.day(2026, 1, 1))
    XCTAssertNil(periods[1].endDate)
    XCTAssertTrue(periods[1].isCurrent)
  }

  // MUTATION: implementation calls `Date()` instead of the `now:` parameter.
  func testDefaultInitialIsSingleTodaySnapshotWithDefaultGoal() {
    let history = GoalHistory.defaultInitial(now: Fixtures.now, calendar: calendar)

    XCTAssertEqual(
      history.snapshots,
      [Fixtures.snapshot(Fixtures.day(2026, 5, 20), 7_500)])
  }

  // MUTATION: top-level key renamed, or `StepGoal` encoded as a nested
  // object instead of a bare Int (legacy payloads depend on the bare form).
  func testCodableRoundTripWithSnapshotsKeyAndBareIntGoal() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])

    let data = try JSONEncoder().encode(history)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: data) as? [String: Any])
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
