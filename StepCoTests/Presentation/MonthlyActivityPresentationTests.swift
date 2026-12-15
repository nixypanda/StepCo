import Foundation
import XCTest

@testable import StepCo

final class MonthlyActivityPresentationTests: XCTestCase {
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

  func testLeadingBlankCountMondayFirstAndSundayFirst() {
    let jan1 = Fixtures.day(2026, 1, 1)
    let thursday = 5  // Calendar weekday: Sunday == 1.

    let mondayFirst = calendar(firstWeekday: 2)
    XCTAssertEqual(mondayFirst.component(.weekday, from: jan1.date), thursday)
    XCTAssertEqual(monthlyActivity(day: jan1).leadingBlankCount(calendar: mondayFirst), 3)

    let sundayFirst = calendar(firstWeekday: 1)
    XCTAssertEqual(sundayFirst.component(.weekday, from: jan1.date), thursday)
    XCTAssertEqual(monthlyActivity(day: jan1).leadingBlankCount(calendar: sundayFirst), 4)
  }

  func testLeadingBlankCountSaturdayFirstWraps() {
    let saturdayFirst = calendar(firstWeekday: 7)

    let feb1 = Fixtures.day(2026, 2, 1)
    XCTAssertEqual(saturdayFirst.component(.weekday, from: feb1.date), 1)
    XCTAssertEqual(monthlyActivity(day: feb1).leadingBlankCount(calendar: saturdayFirst), 1)

    let aug1 = Fixtures.day(2026, 8, 1)
    XCTAssertEqual(saturdayFirst.component(.weekday, from: aug1.date), 7)
    XCTAssertEqual(monthlyActivity(day: aug1).leadingBlankCount(calendar: saturdayFirst), 0)
  }

  func testLeadingBlankCountEmptyDaysIsZero() {
    let empty = MonthlyActivity(month: Fixtures.day(2026, 1, 1), days: [])
    XCTAssertEqual(empty.leadingBlankCount(calendar: calendar(firstWeekday: 2)), 0)
  }

  func testWeekdaySymbolsRotateByFirstWeekday() {
    let monthly = monthlyActivity(day: Fixtures.day(2026, 1, 1))
    for (firstWeekday, index) in [(1, 0), (2, 1), (7, 6)] {
      let calendar = calendar(firstWeekday: firstWeekday)
      let symbols = calendar.veryShortStandaloneWeekdaySymbols
      let rotated = monthly.weekdaySymbols(calendar: calendar)
      XCTAssertEqual(symbols.count, 7)
      XCTAssertEqual(rotated.first, symbols[index])
      XCTAssertEqual(rotated, Array(symbols[index...] + symbols[..<index]))
    }
  }
}
