import Foundation
import XCTest

@testable import StepCo

/// Tests for `GoalApplicator.enrich`, ported from the old
/// StepDataClientTests per-date goal mapping expectations.
final class GoalApplicatorTests: XCTestCase {
  private var calendar: Calendar { Fixtures.utcCalendar }

  private func days(_ start: CalendarDay, _ end: CalendarDay) throws -> [CalendarDay] {
    CalendarDay.days(from: start.date, through: end.date, calendar: calendar)
  }

  // MUTATION: only the latest snapshot is ever applied (all goals 9_000), or
  // the May-10 boundary lands a day late (May 10 goal stays 6_000).
  func testEnrichMapsMultipleHistoryBoundariesToPerDayGoals() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let raws =
      try days(Fixtures.day(2026, 4, 30), Fixtures.day(2026, 5, 12))
      .map { Fixtures.raw($0, 1_000, 0.75) }

    let enriched = GoalApplicator.enrich(raws, using: history)

    XCTAssertEqual(enriched.map(\.day), raws.map(\.day))
    XCTAssertEqual(
      enriched.map(\.goal.targetSteps),
      [5_000] + Array(repeating: 6_000, count: 9) + Array(repeating: 9_000, count: 3))
    XCTAssertTrue(enriched.allSatisfy { $0.steps == 1_000 && $0.distanceKilometers == 0.75 })
  }

  // MUTATION: empty history crashes or defaults to 7_500 instead of the
  // pre-install 5_000 fallback.
  func testEnrichWithEmptyHistoryUsesPreInstallGoal() throws {
    let raws =
      try days(Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3))
      .map { Fixtures.raw($0, 1_000, 0.75) }

    let enriched = GoalApplicator.enrich(raws, using: GoalHistory())

    XCTAssertEqual(enriched.map(\.goal.targetSteps), [5_000, 5_000, 5_000])
    XCTAssertEqual(enriched.map(\.goal), Array(repeating: StepGoal.preInstallGoal, count: 3))
  }

  // MUTATION: client applies a single `current` goal to every day (all
  // 6_000) instead of the goal active on each day.
  func testEnrichBeforeFirstSnapshotUsesPreInstallGoal() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 2), 6_000)])
    let raws = [
      Fixtures.raw(Fixtures.day(2026, 1, 1), 1_000, 0.75),
      Fixtures.raw(Fixtures.day(2026, 1, 2), 1_000, 0.75),
      Fixtures.raw(Fixtures.day(2026, 1, 3), 1_000, 0.75),
    ]

    let enriched = GoalApplicator.enrich(raws, using: history)

    XCTAssertEqual(enriched.map(\.goal.targetSteps), [5_000, 6_000, 6_000])
  }

  func testEnrichSingleRawAppliesGoalActiveOnThatDay() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])

    XCTAssertEqual(
      GoalApplicator.enrich(
        Fixtures.raw(Fixtures.day(2026, 5, 9), 2_000, 1.5), using: history),
      Fixtures.daily(Fixtures.day(2026, 5, 9), 2_000, 6_000, 1.5))
  }

  // Landed `enrich` is a plain `map`: it preserves input order and does not
  // sort or dedupe (sorting/merging is `StepsFeature`'s job).
  func testEnrichPreservesInputOrder() {
    let history = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let raws = [
      Fixtures.raw(Fixtures.day(2026, 5, 12), 100, 0.1),
      Fixtures.raw(Fixtures.day(2026, 4, 30), 200, 0.2),
      Fixtures.raw(Fixtures.day(2026, 5, 1), 300, 0.3),
    ]

    let enriched = GoalApplicator.enrich(raws, using: history)

    XCTAssertEqual(enriched.map(\.day), raws.map(\.day))
    XCTAssertEqual(enriched.map(\.steps), [100, 200, 300])
  }
}
