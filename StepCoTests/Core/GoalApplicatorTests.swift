import Foundation
import Testing

@testable import StepCo

struct GoalApplicatorTests {
  private var calendar: Calendar { Fixtures.utcCalendar }

  private func raws(_ start: CalendarDay, _ end: CalendarDay) -> [RawDailyActivity] {
    CalendarDay.days(from: start.date, through: end.date, calendar: calendar)
      .map { Fixtures.raw($0, 1_000, 0.75) }
  }

  @Test func enrichMapsMultipleHistoryBoundariesToPerDayGoals() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let raws = raws(Fixtures.day(2026, 4, 30), Fixtures.day(2026, 5, 12))
    let enriched = GoalApplicator.enrich(raws, using: history, calendar: calendar)

    #expect(enriched.map(\.day) == raws.map(\.day))
    #expect(
      enriched.map(\.goal.targetSteps)
        == [5_000] + Array(repeating: 6_000, count: 9) + Array(repeating: 9_000, count: 3))
    #expect(enriched.allSatisfy { $0.steps == 1_000 && $0.distanceKilometers == 0.75 })
  }

  @Test func enrichWithEmptyHistoryUsesPreInstallGoal() {
    let raws = raws(Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 3))
    let enriched = GoalApplicator.enrich(raws, using: GoalHistory(), calendar: calendar)

    #expect(enriched.map(\.goal.targetSteps) == [5_000, 5_000, 5_000])
    #expect(enriched.map(\.goal) == Array(repeating: StepGoal.preInstallGoal, count: 3))
  }

  @Test func enrichBeforeFirstSnapshotUsesPreInstallGoal() {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 2), 6_000)])
    let raws = [
      Fixtures.raw(Fixtures.day(2026, 1, 1), 1_000, 0.75),
      Fixtures.raw(Fixtures.day(2026, 1, 2), 1_000, 0.75),
      Fixtures.raw(Fixtures.day(2026, 1, 3), 1_000, 0.75),
    ]
    let enriched = GoalApplicator.enrich(raws, using: history, calendar: calendar)

    #expect(enriched.map(\.goal.targetSteps) == [5_000, 6_000, 6_000])
  }

  @Test func enrichSingleRawAppliesGoalActiveOnThatDay() {
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])

    #expect(
      GoalApplicator.enrich(
        [Fixtures.raw(Fixtures.day(2026, 5, 9), 2_000, 1.5)], using: history, calendar: calendar)
        == [Fixtures.daily(Fixtures.day(2026, 5, 9), 2_000, 6_000, 1.5)])
  }

  /// `enrich` is a plain map and preserves input order.
  @Test func enrichPreservesInputOrder() {
    let history = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let raws = [
      Fixtures.raw(Fixtures.day(2026, 5, 12), 100, 0.1),
      Fixtures.raw(Fixtures.day(2026, 4, 30), 200, 0.2),
      Fixtures.raw(Fixtures.day(2026, 5, 1), 300, 0.3),
    ]
    let enriched = GoalApplicator.enrich(raws, using: history, calendar: calendar)

    #expect(enriched.map(\.day) == raws.map(\.day))
    #expect(enriched.map(\.steps) == [100, 200, 300])
  }
}
