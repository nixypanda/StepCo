import Foundation
import Testing

@testable import StepCo

struct ProjectionsTests {
  private var calendar: Calendar { Fixtures.utcCalendar }

  @Test func recentDaysKeepsLatestSevenDaysAscending() {
    let days = (1...9).reversed().map { day in
      Fixtures.daily(Fixtures.day(2026, 1, day), day * 1_000, 10_000)
    }
    let projection = RecentDaysProjection(days: days)

    #expect(
      projection.days.map(\.day)
        == (3...9).map { Fixtures.day(2026, 1, $0) })
    #expect(projection.maximumSteps == 9_000)
  }

  @Test func recentDaysComputesTotalsPercentAndLevel() {
    let projection = RecentDaysProjection(days: [
      Fixtures.daily(Fixtures.day(2026, 1, 1), 5_000, 10_000),
      Fixtures.daily(Fixtures.day(2026, 1, 2), 8_000, 10_000),
    ])

    #expect(projection.totalSteps == 13_000)
    #expect(projection.totalGoal == 20_000)
    #expect(projection.percent == 65)
    #expect(projection.level == .approachingGoal)
  }

  @Test func emptyRecentDaysUsesZeroTotalsAndLowLevel() {
    let projection = RecentDaysProjection(days: [])

    #expect(projection.days.isEmpty)
    #expect(projection.maximumSteps == 0)
    #expect(projection.totalSteps == 0)
    #expect(projection.totalGoal == 0)
    #expect(projection.percent == 0)
    #expect(projection.level == .belowHalf)
  }

  @Test("Recent days percent rounds to nearest", arguments: zip([1_250, 625], [13, 6]))
  func recentDaysPercentRoundsToNearest(steps: Int, percent: Int) {
    let projection = RecentDaysProjection(days: [
      Fixtures.daily(Fixtures.day(2026, 1, 1), steps, 10_000)
    ])
    #expect(projection.percent == percent)
  }

  @Test func recentDaysLevelUsesAggregateNotPerDay() {
    let projection = RecentDaysProjection(days: [
      Fixtures.daily(Fixtures.day(2026, 1, 1), 6_000, 10_000),
      Fixtures.daily(Fixtures.day(2026, 1, 2), 0, 10_000),
    ])

    #expect(projection.totalSteps == 6_000)
    #expect(projection.totalGoal == 20_000)
    #expect(projection.percent == 30)
    #expect(projection.level == .belowHalf)
  }

  @Test func monthlySummariesGroupByMonthAndSortNewestFirst() {
    let summaries = MonthlyActivity.summaries(
      from: [
        Fixtures.daily(Fixtures.day(2026, 1, 2), 2_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 2, 1), 3_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 1), 1_000, 5_000),
      ],
      calendar: calendar
    )

    #expect(
      summaries.map(\.month)
        == [Fixtures.day(2026, 2, 1), Fixtures.day(2026, 1, 1)])
    #expect(
      summaries[1].days.map(\.day)
        == [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 2)])
    #expect(summaries[1].totalSteps == 3_000)
    #expect(summaries[1].totalGoal == 10_000)
    #expect(summaries[1].level == .belowHalf)
  }

  @Test func monthlyActivityComputesMetLevel() {
    let monthly = monthlyActivity(steps: [5_000, 6_000])
    #expect(monthly.totalSteps == 11_000)
    #expect(monthly.totalGoal == 10_000)
    #expect(monthly.level == .met)
  }

  @Test func monthlyActivityComputesApproachingLevelFromAggregate() {
    let monthly = monthlyActivity(steps: [3_000, 3_000])
    #expect(monthly.totalSteps == 6_000)
    #expect(monthly.totalGoal == 10_000)
    #expect(monthly.level == .approachingGoal)
  }

  private func monthlyActivity(steps: [Int]) -> MonthlyActivity {
    MonthlyActivity(
      month: Fixtures.day(2026, 1, 1),
      days: [
        Fixtures.daily(Fixtures.day(2026, 1, 1), steps[0], 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 2), steps[1], 5_000),
      ])
  }

  @Test func monthlyActivityInitSortsDaysAndEmptyGroupsToNothing() {
    let monthly = MonthlyActivity(
      month: Fixtures.day(2026, 1, 1),
      days: [
        Fixtures.daily(Fixtures.day(2026, 1, 2), 2_000, 5_000),
        Fixtures.daily(Fixtures.day(2026, 1, 1), 1_000, 5_000),
      ])

    #expect(
      monthly.days.map(\.day)
        == [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 2)])
    #expect(MonthlyActivity.summaries(from: [], calendar: calendar) == [])
  }
}
