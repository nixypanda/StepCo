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

  func testInitNormalizesToStartOfDayInGivenCalendar() throws {
    let afternoon = CalendarDay(
      try date(year: 2026, month: 5, day: 20, hour: 15, minute: 30), calendar: calendar)
    let midnight = Fixtures.day(2026, 5, 20)

    XCTAssertEqual(afternoon, midnight)
    XCTAssertEqual(afternoon.date, try date(year: 2026, month: 5, day: 20))
    XCTAssertEqual(Set([afternoon, midnight]).count, 1)
    XCTAssertEqual(afternoon.hashValue, midnight.hashValue)
  }

  func testInitUsesInjectedCalendarTimeZone() throws {
    var plus14 = Calendar(identifier: .gregorian)
    plus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!
    let instant = try XCTUnwrap(
      plus14.date(from: DateComponents(year: 2026, month: 5, day: 21, hour: 2)))
    XCTAssertEqual(calendar.component(.day, from: instant), 20)

    let inPlus14 = CalendarDay(instant, calendar: plus14)
    let components = plus14.dateComponents([.year, .month, .day], from: inPlus14.date)
    XCTAssertEqual(components.year, 2026)
    XCTAssertEqual(components.month, 5)
    XCTAssertEqual(components.day, 21)
    let inUTC = CalendarDay(instant, calendar: calendar)
    XCTAssertEqual(inUTC, Fixtures.day(2026, 5, 20))
    XCTAssertNotEqual(inPlus14, inUTC)
  }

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

  func testAddingDaysHandlesLeapMonthYearAndNegative() throws {
    let cases: [(CalendarDay, Int, CalendarDay)] = [
      (Fixtures.day(2024, 2, 28), 1, Fixtures.day(2024, 2, 29)),
      (Fixtures.day(2024, 2, 29), 1, Fixtures.day(2024, 3, 1)),
      (Fixtures.day(2026, 1, 31), 1, Fixtures.day(2026, 2, 1)),
      (Fixtures.day(2025, 12, 31), 1, Fixtures.day(2026, 1, 1)),
      (Fixtures.day(2024, 3, 1), -1, Fixtures.day(2024, 2, 29)),
      (Fixtures.day(2026, 5, 20), -20, Fixtures.day(2026, 4, 30)),
      (Fixtures.day(2026, 5, 20), -365, Fixtures.day(2025, 5, 20)),
    ]
    for (start, offset, expected) in cases {
      XCTAssertEqual(try XCTUnwrap(start.adding(days: offset, calendar: calendar)), expected)
    }
  }

  func testStartOfMonth() {
    for (input, expected) in [
      (Fixtures.day(2026, 5, 20), Fixtures.day(2026, 5, 1)),
      (Fixtures.day(2026, 5, 1), Fixtures.day(2026, 5, 1)),
      (Fixtures.day(2024, 2, 29), Fixtures.day(2024, 2, 1)),
    ] {
      XCTAssertEqual(input.startOfMonth(calendar: calendar), expected)
    }
  }

  func testFailableInitRejectsNonexistentDates() {
    for day in [(2026, 2, 30), (2024, 2, 30), (2026, 13, 1)] {
      XCTAssertNil(CalendarDay(year: day.0, month: day.1, day: day.2, calendar: calendar))
    }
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
