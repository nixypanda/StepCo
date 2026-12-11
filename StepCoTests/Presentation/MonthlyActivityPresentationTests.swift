import Foundation
import XCTest

@testable import StepCo

/// Tests for the `MonthlyActivity` presentation helpers in
/// `StepCo/Presentation/Formatters.swift`, ported from the old
/// `StepSummaryModelsTests` leading-blank/symbol expectations.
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

  // Jan 1, 2026 is a Thursday. Monday-first => Thu is the 4th column
  // (index 3); Sunday-first => index 4.
  // MUTATION: ignores `calendar.firstWeekday` (one of the two counts flips).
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

  // Saturday-first wraps: Feb 1, 2026 is a Sunday ((1 - 7 + 7) % 7 == 1)
  // and Aug 1, 2026 is a Saturday ((7 - 7) % 7 == 0).
  // MUTATION: modulo removed (negative/underflow for Feb) or firstWeekday
  // off by one (both counts shift).
  func testLeadingBlankCountSaturdayFirstWraps() {
    let saturdayFirst = calendar(firstWeekday: 7)

    let feb1 = Fixtures.day(2026, 2, 1)
    XCTAssertEqual(saturdayFirst.component(.weekday, from: feb1.date), 1)  // Sunday
    XCTAssertEqual(monthlyActivity(day: feb1).leadingBlankCount(calendar: saturdayFirst), 1)

    let aug1 = Fixtures.day(2026, 8, 1)
    XCTAssertEqual(saturdayFirst.component(.weekday, from: aug1.date), 7)  // Saturday
    XCTAssertEqual(monthlyActivity(day: aug1).leadingBlankCount(calendar: saturdayFirst), 0)
  }

  func testLeadingBlankCountEmptyDaysIsZero() {
    let empty = MonthlyActivity(month: Fixtures.day(2026, 1, 1), days: [])
    XCTAssertEqual(empty.leadingBlankCount(calendar: calendar(firstWeekday: 2)), 0)
  }

  // MUTATION: symbols not rotated by `firstWeekday` (Monday-first still
  // starts with Sunday's symbol).
  func testWeekdaySymbolsRotateByFirstWeekday() {
    let monthly = monthlyActivity(day: Fixtures.day(2026, 1, 1))

    let sundayFirst = calendar(firstWeekday: 1)
    let sundaySymbols = sundayFirst.veryShortStandaloneWeekdaySymbols
    XCTAssertEqual(
      monthly.weekdaySymbols(calendar: sundayFirst), sundaySymbols)
    XCTAssertEqual(monthly.weekdaySymbols(calendar: sundayFirst).first, sundaySymbols[0])

    let mondayFirst = calendar(firstWeekday: 2)
    let mondaySymbols = mondayFirst.veryShortStandaloneWeekdaySymbols
    XCTAssertEqual(
      monthly.weekdaySymbols(calendar: mondayFirst).first, mondaySymbols[1])
    XCTAssertEqual(
      monthly.weekdaySymbols(calendar: mondayFirst),
      Array(mondaySymbols[1...] + mondaySymbols[..<1]))

    let saturdayFirst = calendar(firstWeekday: 7)
    let saturdaySymbols = saturdayFirst.veryShortStandaloneWeekdaySymbols
    XCTAssertEqual(saturdaySymbols.count, 7)
    XCTAssertEqual(
      monthly.weekdaySymbols(calendar: saturdayFirst).first, saturdaySymbols[6])
    XCTAssertEqual(
      monthly.weekdaySymbols(calendar: saturdayFirst),
      Array(saturdaySymbols[6...] + saturdaySymbols[..<6]))
  }
}
