import XCTest

@testable import StepCo

/// Pure-function tests for `StepSettingsHistory` (TEST_PLAN_1 §2, P1–P11).
/// Ports the intent of the deleted `StepSettingsStoreTests` (old `replace(history:)`
/// / `settings(for:)` / `displayHistory` behavior) onto the pure functions.
final class StepSettingsHistoryTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private func makeDate(
    year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0
  ) throws -> Date {
    try XCTUnwrap(
      calendar.date(
        from: DateComponents(
          year: year, month: month, day: day, hour: hour, minute: minute, second: second)))
  }

  private func snap(
    year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, targetSteps: Int
  ) throws -> StepSettingsSnapshot {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day, hour: hour, minute: minute),
      targetSteps: targetSteps)
  }

  // MUTATION: fallback uses `defaultTargetSteps` (7_500) instead of
  // `preInstallTargetSteps` (5_000), or fallback `effectiveDate` is the raw
  // query date instead of `startOfDay(query)`.
  func testSettingsBeforeFirstSnapshotUsesPreInstallDefault() throws {
    let history = [try snap(year: 2026, month: 1, day: 1, targetSteps: 7_500)]

    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2025, month: 12, day: 31), in: history, calendar: calendar),
      try snap(year: 2025, month: 12, day: 31, targetSteps: 5_000))
    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2026, month: 1, day: 1), in: history, calendar: calendar),
      try snap(year: 2026, month: 1, day: 1, targetSteps: 7_500))
  }

  // MUTATION: uses `<` instead of `<=` on effective dates (exact-day case
  // fails), or picks first instead of last matching snapshot.
  func testSettingsForDateBoundariesAndEmptyHistory() throws {
    let history = [
      try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 2, day: 1, targetSteps: 9_000),
    ]

    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2026, month: 1, day: 15), in: history, calendar: calendar),
      try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000))
    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2026, month: 2, day: 1), in: history, calendar: calendar),
      try snap(year: 2026, month: 2, day: 1, targetSteps: 9_000))
    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2026, month: 3, day: 1), in: history, calendar: calendar),
      try snap(year: 2026, month: 2, day: 1, targetSteps: 9_000))
    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2025, month: 6, day: 15, hour: 23, minute: 30), in: [],
        calendar: calendar),
      try snap(year: 2025, month: 6, day: 15, targetSteps: 5_000))
  }

  // MUTATION: dedupe keeps first occurrence per day, or does not
  // `startOfDay`-normalize `effectiveDate` (both entries survive / date keeps 09:00).
  func testNormalizedSameDaySnapshotsKeepLatest() throws {
    let input = [
      try snap(year: 2026, month: 1, day: 10, hour: 9, targetSteps: 5_000),
      try snap(year: 2026, month: 1, day: 10, hour: 18, targetSteps: 10_000),
    ]

    let result = StepSettingsHistory.normalized(input, calendar: calendar)

    XCTAssertEqual(result.count, 1)
    XCTAssertEqual(
      result, [try snap(year: 2026, month: 1, day: 10, targetSteps: 10_000)])
  }

  // MUTATION: returns input order, or winner is max-time-of-day instead of
  // last-in-array (Feb result would be 9_000).
  func testNormalizedSortsDedupesAndNormalizes() throws {
    let input = [
      try snap(year: 2026, month: 2, day: 1, hour: 6, targetSteps: 9_000),
      try snap(year: 2026, month: 1, day: 1, hour: 12, targetSteps: 6_000),
      try snap(year: 2026, month: 2, day: 1, targetSteps: 7_000),
    ]

    XCTAssertEqual(
      StepSettingsHistory.normalized(input, calendar: calendar),
      [
        try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000),
        try snap(year: 2026, month: 2, day: 1, targetSteps: 7_000),
      ])
    XCTAssertEqual(StepSettingsHistory.normalized([], calendar: calendar), [])
  }

  // MUTATION: appends without removing same-day entry (count 3 in first
  // assertion), or uses `now` un-normalized as `effectiveDate`.
  func testUpdatingReplacesSameDayAndAppendsNewDay() throws {
    let history = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 7_000),
    ]
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)

    XCTAssertEqual(
      StepSettingsHistory.updating(
        history, targetSteps: 8_000, now: now0, calendar: calendar),
      [
        try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
        try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
      ])
    XCTAssertEqual(
      StepSettingsHistory.updating(
        history, targetSteps: 8_000,
        now: try makeDate(year: 2026, month: 5, day: 21, hour: 9), calendar: calendar),
      [
        try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
        try snap(year: 2026, month: 5, day: 20, targetSteps: 7_000),
        try snap(year: 2026, month: 5, day: 21, targetSteps: 8_000),
      ])
    XCTAssertEqual(
      StepSettingsHistory.updating([], targetSteps: 8_000, now: now0, calendar: calendar),
      [try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000)])
  }

  // MUTATION: `max(1, …)` clamp removed (old `update` had it) → 0 / −42 leak
  // into history.
  func testUpdatingClampsTargetStepsToAtLeastOne() throws {
    let history = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)

    XCTAssertEqual(
      StepSettingsHistory.updating(history, targetSteps: 0, now: now0, calendar: calendar)
        .last?.targetSteps,
      1)
    XCTAssertEqual(
      StepSettingsHistory.updating(history, targetSteps: -42, now: now0, calendar: calendar)
        .last?.targetSteps,
      1)
    XCTAssertEqual(
      StepSettingsHistory.updating(history, targetSteps: 1, now: now0, calendar: calendar)
        .last?.targetSteps,
      1)
  }

  // MUTATION: `current` ignores its `now` argument and calls `Date()`
  // (Jan-15 assertion returns 9_000).
  func testCurrentUsesLatestSnapshotOnOrBeforeNow() throws {
    let history = [
      try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 2, day: 1, targetSteps: 9_000),
    ]

    XCTAssertEqual(
      StepSettingsHistory.current(
        in: history, now: try makeDate(year: 2026, month: 1, day: 15), calendar: calendar),
      try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000))
    XCTAssertEqual(
      StepSettingsHistory.current(
        in: history, now: try makeDate(year: 2025, month: 12, day: 15), calendar: calendar),
      try snap(year: 2025, month: 12, day: 15, targetSteps: 5_000))
  }

  // MUTATION: pre-install period omitted or given `isCurrent == true`, or
  // `endDate` chain off by one.
  func testDisplayHistoryIncludesPreInstallPeriodAndCurrentPeriod() throws {
    let history = [
      try snap(year: 2026, month: 1, day: 1, targetSteps: 7_500),
      try snap(year: 2026, month: 1, day: 3, targetSteps: 6_000),
    ]

    let periods = StepSettingsHistory.displayHistory(history)

    XCTAssertEqual(periods.map(\.targetSteps), [5_000, 7_500, 6_000])
    XCTAssertEqual(periods.count, 3)
    XCTAssertNil(periods[0].startDate)
    XCTAssertEqual(periods[0].endDate, try makeDate(year: 2026, month: 1, day: 1))
    XCTAssertFalse(periods[0].isCurrent)
    XCTAssertEqual(periods[0].id, .distantPast)
    XCTAssertEqual(periods[1].startDate, try makeDate(year: 2026, month: 1, day: 1))
    XCTAssertEqual(periods[1].endDate, try makeDate(year: 2026, month: 1, day: 3))
    XCTAssertFalse(periods[1].isCurrent)
    XCTAssertEqual(periods[2].startDate, try makeDate(year: 2026, month: 1, day: 3))
    XCTAssertNil(periods[2].endDate)
    XCTAssertTrue(periods[2].isCurrent)
  }

  // MUTATION: emits the pre-install period even for empty history (count 1).
  func testDisplayHistoryEmptyHistoryIsEmpty() {
    XCTAssertEqual(StepSettingsHistory.displayHistory([]), [])
  }

  // MUTATION: implementation calls `Date()` instead of the `now:` parameter
  // (dates are 2026-12-based, all assertions fail), or simulator branch dropped.
  func testDefaultHistoryUsesInjectedNow() throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)

    let history = StepSettingsHistory.defaultHistory(now: now0, calendar: calendar)

    #if targetEnvironment(simulator)
      XCTAssertEqual(history.count, 7)
      XCTAssertEqual(
        history.map(\.effectiveDate),
        [
          try makeDate(year: 2026, month: 3, day: 20),
          try makeDate(year: 2026, month: 3, day: 28),
          try makeDate(year: 2026, month: 4, day: 7),
          try makeDate(year: 2026, month: 4, day: 20),
          try makeDate(year: 2026, month: 5, day: 3),
          try makeDate(year: 2026, month: 5, day: 13),
          try makeDate(year: 2026, month: 5, day: 13),
        ])
      XCTAssertEqual(
        history.map(\.targetSteps), [7_500, 6_000, 8_000, 5_000, 9_000, 6_500, 10_000])
    #else
      XCTAssertEqual(
        history, [try snap(year: 2026, month: 5, day: 20, targetSteps: 7_500)])
    #endif
  }

  // MUTATION: compares raw instants instead of `startOfDay` on both sides.
  func testSettingsForDateIgnoresTimeOfDay() throws {
    let history = [try snap(year: 2026, month: 5, day: 10, targetSteps: 8_000)]

    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2026, month: 5, day: 10, hour: 23), in: history,
        calendar: calendar
      ).targetSteps,
      8_000)
    XCTAssertEqual(
      StepSettingsHistory.settings(
        for: try makeDate(year: 2026, month: 5, day: 9, hour: 23), in: history,
        calendar: calendar
      ).targetSteps,
      5_000)
  }

  // Plan 2 H4 (legacy quirk pin): MUTATION: winner is max-time-of-day instead
  // of last-in-array (result would be 10_000).
  func testNormalizedKeepsLastArrayEntryWithinADay() throws {
    let history = [
      try snap(year: 2026, month: 1, day: 10, hour: 18, targetSteps: 10_000),
      try snap(year: 2026, month: 1, day: 10, hour: 9, targetSteps: 5_000),
    ]

    XCTAssertEqual(
      StepSettingsHistory.normalized(history, calendar: calendar),
      [try snap(year: 2026, month: 1, day: 10, targetSteps: 5_000)])
  }

  // Plan 2 H8 (literal pin, not computed via production functions):
  // MUTATION: simulator default-history offsets/targets changed, or
  // normalization keeps the wrong duplicate-day entry (6_500 vs 10_000).
  func testDefaultHistoryNormalizedMatchesLiteralExpectedHistory() throws {
    #if targetEnvironment(simulator)
      let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)

      XCTAssertEqual(
        StepSettingsHistory.normalized(
          StepSettingsHistory.defaultHistory(now: now0, calendar: calendar),
          calendar: calendar),
        [
          try snap(year: 2026, month: 3, day: 20, targetSteps: 7_500),
          try snap(year: 2026, month: 3, day: 28, targetSteps: 6_000),
          try snap(year: 2026, month: 4, day: 7, targetSteps: 8_000),
          try snap(year: 2026, month: 4, day: 20, targetSteps: 5_000),
          try snap(year: 2026, month: 5, day: 3, targetSteps: 9_000),
          try snap(year: 2026, month: 5, day: 13, targetSteps: 10_000),
        ])
    #endif
  }
}
