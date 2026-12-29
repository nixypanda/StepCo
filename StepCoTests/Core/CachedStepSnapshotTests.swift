import Foundation
import Testing

@testable import StepCo

final class CachedStepSnapshotTests {
  @Test func weekEndsOnTheShownDayAndLeavesUnknownDaysEmpty() throws {
    let calendar = Calendar.current
    let days = try (1...3).map { offset in
      DailyActivity(
        day: try #require(CalendarDay(year: 2026, month: 3, day: offset)), steps: offset * 1_000,
        distanceKilometers: 1, goal: Fixtures.goal(9_000))
    }
    let snapshot = CachedStepSnapshot(
      updatedAt: days[2].day.date, today: days[2], recentDays: days)

    let nextDay = try #require(days[2].day.adding(days: 1)).date
    let week = snapshot.week(endingOn: nextDay)

    #expect(week.map { calendar.component(.day, from: $0.day.date) } == [26, 27, 28, 1, 2, 3, 4])
    #expect(week.map(\.activity?.steps) == [nil, nil, nil, 1_000, 2_000, 3_000, nil])

    let clockSetBack = snapshot.week(endingOn: days[1].day.date)
    #expect(clockSetBack.last?.activity == snapshot.today(at: days[1].day.date))
    #expect(clockSetBack.dropLast().last?.activity?.steps == 1_000)
  }
}
