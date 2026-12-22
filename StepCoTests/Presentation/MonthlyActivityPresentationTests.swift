import Foundation
import Testing

@testable import StepCo

struct MonthlyActivityPresentationTests {
  private func calendar(firstWeekday: Int) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.firstWeekday = firstWeekday
    return calendar
  }

  private func monthlyActivity(day: CalendarDay) -> MonthlyActivity {
    MonthlyActivity(
      month: day.startOfMonth(calendar: Fixtures.utcCalendar),
      days: [Fixtures.daily(day, 1_000, 5_000)]
    )
  }

  @Test func leadingBlankCountMondayFirstAndSundayFirst() {
    let jan1 = Fixtures.day(2026, 1, 1)
    let thursday = 5  // Calendar weekday: Sunday == 1.

    let mondayFirst = calendar(firstWeekday: 2)
    #expect(mondayFirst.component(.weekday, from: jan1.date) == thursday)
    #expect(monthlyActivity(day: jan1).leadingBlankCount(calendar: mondayFirst) == 3)

    let sundayFirst = calendar(firstWeekday: 1)
    #expect(sundayFirst.component(.weekday, from: jan1.date) == thursday)
    #expect(monthlyActivity(day: jan1).leadingBlankCount(calendar: sundayFirst) == 4)
  }

  @Test func leadingBlankCountSaturdayFirstWraps() {
    let saturdayFirst = calendar(firstWeekday: 7)

    let feb1 = Fixtures.day(2026, 2, 1)
    #expect(saturdayFirst.component(.weekday, from: feb1.date) == 1)
    #expect(monthlyActivity(day: feb1).leadingBlankCount(calendar: saturdayFirst) == 1)

    let aug1 = Fixtures.day(2026, 8, 1)
    #expect(saturdayFirst.component(.weekday, from: aug1.date) == 7)
    #expect(monthlyActivity(day: aug1).leadingBlankCount(calendar: saturdayFirst) == 0)
  }

  @Test func leadingBlankCountEmptyDaysIsZero() {
    let empty = MonthlyActivity(month: Fixtures.day(2026, 1, 1), days: [])
    #expect(empty.leadingBlankCount(calendar: calendar(firstWeekday: 2)) == 0)
  }

  @Test(
    "Weekday symbols rotate by first weekday",
    arguments: [
      (firstWeekday: 1, index: 0),
      (firstWeekday: 2, index: 1),
      (firstWeekday: 7, index: 6),
    ])
  func weekdaySymbolsRotateByFirstWeekday(firstWeekday: Int, index: Int) {
    let monthly = monthlyActivity(day: Fixtures.day(2026, 1, 1))
    let calendar = calendar(firstWeekday: firstWeekday)
    let symbols = calendar.veryShortStandaloneWeekdaySymbols
    let rotated = monthly.weekdaySymbols(calendar: calendar)
    #expect(symbols.count == 7)
    #expect(rotated.first == symbols[index])
    #expect(rotated == Array(symbols[index...] + symbols[..<index]))
  }

  @Test(arguments: [
    ([1_000, 2_000], nil as String?), ([5_000, 2_000], "Goal reached on 1 day"),
    ([5_000, 4_999, 9_000], "Goal reached on 2 days"),
  ])
  func goalReachedText(steps: [Int], text: String?) {
    let days = steps.enumerated().map {
      Fixtures.daily(Fixtures.day(2026, 1, $0.offset + 1), $0.element, 5_000)
    }
    #expect(MonthlyActivity(month: Fixtures.day(2026, 1, 1), days: days).goalReachedText == text)
  }
}
