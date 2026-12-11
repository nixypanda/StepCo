import Foundation
import XCTest

@testable import StepCo

/// Ported from the old `StepSummaryModelsTests` onto `RecentDaysProjection`
/// and `MonthlyActivity`.
final class ProjectionsTests: XCTestCase {
  private var calendar: Calendar { Fixtures.utcCalendar }

  // MUTATION: keeps the first seven days instead of the latest seven, or
  // returns them descending.
  func testRecentDaysKeepsLatestSevenDaysAscending() {
    let days = (1...9).reversed().map { day in
      Fixtures.daily(Fixtures.day(2026, 1, day), day * 1_000, 10_000)
    }

    let projection = RecentDaysProjection(days: days)

    XCTAssertEqual(
      projection.days.map(\.day),
      (3...9).map { Fixtures.day(2026, 1, $0) })
    XCTAssertEqual(projection.maximumSteps, 9_000)
  }

  func testRecentDaysComputesTotalsPercentAndLevel() {
    let projection = RecentDaysProjection(days: [
      Fixtures.daily(Fixtures.day(2026, 1, 1), 5_000, 10_000),
      Fixtures.daily(Fixtures.day(2026, 1, 2), 8_000, 10_000),
    ])

    XCTAssertEqual(projection.totalSteps, 13_000)
    XCTAssertEqual(projection.totalGoal, 20_000)
    XCTAssertEqual(projection.percent, 65)
    XCTAssertEqual(projection.level, .approachingGoal)
  }

  func testEmptyRecentDaysUsesZeroTotalsAndLowLevel() {
    let projection = RecentDaysProjection(days: [])

    XCTAssertTrue(projection.days.isEmpty)
    XCTAssertEqual(projection.maximumSteps, 0)
    XCTAssertEqual(projection.totalSteps, 0)
    XCTAssertEqual(projection.totalGoal, 0)
    XCTAssertEqual(projection.percent, 0)
    XCTAssertEqual(projection.level, .belowHalf)
  }

  // MUTATION: percent truncates instead of rounding (12.5 -> 12) or is
  // computed per-day and averaged.
  func testRecentDaysPercentRoundsToNearest() {
    XCTAssertEqual(
      RecentDaysProjection(days: [
        Fixtures.daily(Fixtures.day(2026, 1, 1), 1_250, 10_000)
      ]).percent,
      13)
    XCTAssertEqual(
      RecentDaysProjection(days: [
        Fixtures.daily(Fixtures.day(2026, 1, 1), 625, 10_000)
      ]).percent,
      6)
  }

  // MUTATION: level is the best/last per-day level instead of the aggregate
  // (the 6_000 day alone is approaching, but 6_000/20_000 is below half).
  func testRecentDaysLevelUsesAggregateNotPerDay() {
    let projection = RecentDaysProjection(days: [
      Fixtures.daily(Fixtures.day(2026, 1, 1), 6_000, 10_000),
      Fixtures.daily(Fixtures.day(2026, 1, 2), 0, 10_000),
    ])

    XCTAssertEqual(projection.totalSteps, 6_000)
    XCTAssertEqual(projection.totalGoal, 20_000)
    XCTAssertEqual(projection.percent, 30)
    XCTAssertEqual(projection.level, .belowHalf)
  }

  func testMonthlySummariesGroupByMonthAndSortNewestFirst() {
    let summaries = MonthlyActivity.summaries(
      from: [
        Fixtures.daily(Fixtures.day(2026, 1, 2), 2_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 2, 1), 3_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 1), 1_000, 5_000),
      ],
      calendar: calendar
    )

    XCTAssertEqual(
      summaries.map(\.month),
      [Fixtures.day(2026, 2, 1), Fixtures.day(2026, 1, 1)])
    XCTAssertEqual(
      summaries[1].days.map(\.day),
      [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 2)])
    XCTAssertEqual(summaries[1].totalSteps, 3_000)
    XCTAssertEqual(summaries[1].totalGoal, 10_000)
    XCTAssertEqual(summaries[1].level, .belowHalf)
  }

  func testMonthlyActivityComputesMetLevel() {
    let monthly = MonthlyActivity(
      month: Fixtures.day(2026, 1, 1),
      days: [
        Fixtures.daily(Fixtures.day(2026, 1, 1), 5_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 2), 6_000, 5_000),
      ])

    XCTAssertEqual(monthly.totalSteps, 11_000)
    XCTAssertEqual(monthly.totalGoal, 10_000)
    XCTAssertEqual(monthly.level, .met)
  }

  func testMonthlyActivityComputesApproachingLevelFromAggregate() {
    let monthly = MonthlyActivity(
      month: Fixtures.day(2026, 1, 1),
      days: [
        Fixtures.daily(Fixtures.day(2026, 1, 1), 3_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 2), 3_000, 5_000),
      ])

    XCTAssertEqual(monthly.totalSteps, 6_000)
    XCTAssertEqual(monthly.totalGoal, 10_000)
    XCTAssertEqual(monthly.level, .approachingGoal)
  }

  func testMonthlyActivityInitSortsDaysAndEmptyGroupsToNothing() {
    let monthly = MonthlyActivity(
      month: Fixtures.day(2026, 1, 1),
      days: [
        Fixtures.daily(Fixtures.day(2026, 1, 2), 2_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 1), 1_000, 5_000),
      ])

    XCTAssertEqual(
      monthly.days.map(\.day),
      [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 2)])
    XCTAssertEqual(MonthlyActivity.summaries(from: [], calendar: calendar), [])
  }
}
