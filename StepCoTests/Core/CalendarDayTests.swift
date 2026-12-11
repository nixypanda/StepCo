import Foundation
import XCTest

@testable import StepCo

final class CalendarDayTests: XCTestCase {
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

  // MUTATION: init stores the raw date instead of `startOfDay` (the 15:30
  // instant survives, equality/hash against May 20 midnight fail).
  func testInitNormalizesToStartOfDayInGivenCalendar() throws {
    let afternoon = CalendarDay(
      try date(year: 2026, month: 5, day: 20, hour: 15, minute: 30), calendar: calendar)
    let midnight = Fixtures.day(2026, 5, 20)

    XCTAssertEqual(afternoon, midnight)
    XCTAssertEqual(afternoon.date, try date(year: 2026, month: 5, day: 20))
    XCTAssertEqual(Set([afternoon, midnight]).count, 1)
    XCTAssertEqual(afternoon.hashValue, midnight.hashValue)
  }

  // MUTATION: init ignores the injected calendar and uses `.current`
  // (the GMT+14 day is misread, or the UTC day stops being May 20).
  // The instant is 2026-05-21 02:00 in GMT+14, i.e. 2026-05-20 12:00 UTC:
  // May 21 in GMT+14, still May 20 in UTC.
  func testInitUsesInjectedCalendarTimeZone() throws {
    var plus14 = Calendar(identifier: .gregorian)
    plus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!

    let instant = try XCTUnwrap(
      plus14.date(
        from: DateComponents(year: 2026, month: 5, day: 21, hour: 2)))
    XCTAssertEqual(
      calendar.component(.day, from: instant), 20)

    let inPlus14 = CalendarDay(instant, calendar: plus14)
    let plus14Components = plus14.dateComponents([.year, .month, .day], from: inPlus14.date)
    XCTAssertEqual(plus14Components.year, 2026)
    XCTAssertEqual(plus14Components.month, 5)
    XCTAssertEqual(plus14Components.day, 21)

    let inUTC = CalendarDay(instant, calendar: calendar)
    XCTAssertEqual(inUTC, Fixtures.day(2026, 5, 20))
    XCTAssertNotEqual(inPlus14, inUTC)
  }

  // MUTATION: end date excluded, loop never terminates on reversed input,
  // or single-day range comes back empty.
  func testDaysFromThroughIsInclusiveAndHandlesSingleAndReversed() throws {
    XCTAssertEqual(
      CalendarDay.days(
        from: try date(year: 2026, month: 5, day: 1, hour: 12),
        through: try date(year: 2026, month: 5, day: 3, hour: 9),
        calendar: calendar),
      [
        Fixtures.day(2026, 5, 1),
        Fixtures.day(2026, 5, 2),
        Fixtures.day(2026, 5, 3),
      ])

    XCTAssertEqual(
      CalendarDay.days(
        from: try date(year: 2026, month: 5, day: 1),
        through: try date(year: 2026, month: 5, day: 1, hour: 23),
        calendar: calendar),
      [Fixtures.day(2026, 5, 1)])

    XCTAssertEqual(
      CalendarDay.days(
        from: try date(year: 2026, month: 5, day: 3),
        through: try date(year: 2026, month: 5, day: 1),
        calendar: calendar),
      [])
  }

  // MUTATION: day addition uses fixed 86_400-second arithmetic or ignores
  // the sign (leap day, month/year rollover, or negative steps break).
  func testAddingDaysHandlesLeapMonthYearAndNegative() throws {
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2024, 2, 28).adding(days: 1, calendar: calendar)),
      Fixtures.day(2024, 2, 29))
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2024, 2, 29).adding(days: 1, calendar: calendar)),
      Fixtures.day(2024, 3, 1))
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2026, 1, 31).adding(days: 1, calendar: calendar)),
      Fixtures.day(2026, 2, 1))
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2025, 12, 31).adding(days: 1, calendar: calendar)),
      Fixtures.day(2026, 1, 1))
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2024, 3, 1).adding(days: -1, calendar: calendar)),
      Fixtures.day(2024, 2, 29))
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2026, 5, 20).adding(days: -20, calendar: calendar)),
      Fixtures.day(2026, 4, 30))
    XCTAssertEqual(
      try XCTUnwrap(Fixtures.day(2026, 5, 20).adding(days: -365, calendar: calendar)),
      Fixtures.day(2025, 5, 20))
  }

  // MUTATION: returns the date itself / startOfDay instead of month's first day.
  func testStartOfMonth() {
    XCTAssertEqual(
      Fixtures.day(2026, 5, 20).startOfMonth(calendar: calendar),
      Fixtures.day(2026, 5, 1))
    XCTAssertEqual(
      Fixtures.day(2026, 5, 1).startOfMonth(calendar: calendar),
      Fixtures.day(2026, 5, 1))
    XCTAssertEqual(
      Fixtures.day(2024, 2, 29).startOfMonth(calendar: calendar),
      Fixtures.day(2024, 2, 1))
  }

  func testFailableInitRejectsNonexistentDates() {
    XCTAssertNil(CalendarDay(year: 2026, month: 2, day: 30, calendar: calendar))
    XCTAssertNil(CalendarDay(year: 2024, month: 2, day: 30, calendar: calendar))
    XCTAssertNil(CalendarDay(year: 2026, month: 13, day: 1, calendar: calendar))
    XCTAssertNotNil(CalendarDay(year: 2024, month: 2, day: 29, calendar: calendar))
  }

  func testCodableRoundTripAndComparable() throws {
    let day = Fixtures.day(2026, 5, 20)
    let data = try JSONEncoder().encode(day)
    XCTAssertEqual(try JSONDecoder().decode(CalendarDay.self, from: data), day)

    XCTAssertTrue(Fixtures.day(2026, 5, 1) < Fixtures.day(2026, 5, 2))
    XCTAssertTrue(Fixtures.day(2026, 5, 2) > Fixtures.day(2026, 5, 1))
    XCTAssertFalse(Fixtures.day(2026, 5, 1) < Fixtures.day(2026, 5, 1))
    XCTAssertEqual(
      [Fixtures.day(2026, 5, 3), Fixtures.day(2026, 5, 1), Fixtures.day(2026, 5, 2)].sorted(),
      [
        Fixtures.day(2026, 5, 1),
        Fixtures.day(2026, 5, 2),
        Fixtures.day(2026, 5, 3),
      ])
  }
}
