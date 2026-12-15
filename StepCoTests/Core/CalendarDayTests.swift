import Foundation
import Testing

@testable import StepCo

struct CalendarDayTests {
  private var calendar: Calendar { Fixtures.utcCalendar }

  private func date(
    year: Int,
    month: Int,
    day: Int,
    hour: Int = 0,
    minute: Int = 0
  ) throws -> Date {
    try #require(
      calendar.date(
        from: DateComponents(
          year: year, month: month, day: day, hour: hour, minute: minute)))
  }

  @Test
  func initNormalizesToStartOfDayInGivenCalendar() throws {
    let afternoon = CalendarDay(
      try date(year: 2026, month: 5, day: 20, hour: 15, minute: 30), calendar: calendar)
    let midnight = Fixtures.day(2026, 5, 20)

    #expect(afternoon == midnight)
    let expectedDate = try date(year: 2026, month: 5, day: 20)
    #expect(afternoon.date == expectedDate)
    #expect(Set([afternoon, midnight]).count == 1)
    #expect(afternoon.hashValue == midnight.hashValue)
  }

  @Test
  func initUsesInjectedCalendarTimeZone() throws {
    var plus14 = Calendar(identifier: .gregorian)
    plus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!
    let instant = try #require(
      plus14.date(from: DateComponents(year: 2026, month: 5, day: 21, hour: 2)))
    #expect(calendar.component(.day, from: instant) == 20)

    let inPlus14 = CalendarDay(instant, calendar: plus14)
    let components = plus14.dateComponents([.year, .month, .day], from: inPlus14.date)
    #expect(components.year == 2026)
    #expect(components.month == 5)
    #expect(components.day == 21)
    let inUTC = CalendarDay(instant, calendar: calendar)
    #expect(inUTC == Fixtures.day(2026, 5, 20))
    #expect(inPlus14 != inUTC)
  }

  @Test
  func daysFromThroughIsInclusiveAndHandlesSingleAndReversed() throws {
    let rangeStart = try date(year: 2026, month: 5, day: 1, hour: 12)
    let rangeEnd = try date(year: 2026, month: 5, day: 3, hour: 9)
    #expect(
      CalendarDay.days(
        from: rangeStart,
        through: rangeEnd,
        calendar: calendar) == [
          Fixtures.day(2026, 5, 1),
          Fixtures.day(2026, 5, 2),
          Fixtures.day(2026, 5, 3),
        ])

    let singleDayStart = try date(year: 2026, month: 5, day: 1)
    let singleDayEnd = try date(year: 2026, month: 5, day: 1, hour: 23)
    #expect(
      CalendarDay.days(
        from: singleDayStart,
        through: singleDayEnd,
        calendar: calendar) == [Fixtures.day(2026, 5, 1)])

    let reversedStart = try date(year: 2026, month: 5, day: 3)
    let reversedEnd = try date(year: 2026, month: 5, day: 1)
    #expect(
      CalendarDay.days(
        from: reversedStart,
        through: reversedEnd,
        calendar: calendar) == [])
  }

  @Test(
    "Adding days handles leap month, year boundaries and negative offsets",
    arguments: [
      (Fixtures.day(2024, 2, 28), 1, Fixtures.day(2024, 2, 29)),
      (Fixtures.day(2024, 2, 29), 1, Fixtures.day(2024, 3, 1)),
      (Fixtures.day(2026, 1, 31), 1, Fixtures.day(2026, 2, 1)),
      (Fixtures.day(2025, 12, 31), 1, Fixtures.day(2026, 1, 1)),
      (Fixtures.day(2024, 3, 1), -1, Fixtures.day(2024, 2, 29)),
      (Fixtures.day(2026, 5, 20), -20, Fixtures.day(2026, 4, 30)),
      (Fixtures.day(2026, 5, 20), -365, Fixtures.day(2025, 5, 20)),
    ])
  func addingDaysHandlesLeapMonthYearAndNegative(
    start: CalendarDay, offset: Int, expected: CalendarDay
  ) throws {
    let result = try #require(start.adding(days: offset, calendar: calendar))
    #expect(result == expected)
  }

  @Test(
    "Start of month returns the first day of the month",
    arguments: [
      (Fixtures.day(2026, 5, 20), Fixtures.day(2026, 5, 1)),
      (Fixtures.day(2026, 5, 1), Fixtures.day(2026, 5, 1)),
      (Fixtures.day(2024, 2, 29), Fixtures.day(2024, 2, 1)),
    ])
  func startOfMonth(input: CalendarDay, expected: CalendarDay) {
    #expect(input.startOfMonth(calendar: calendar) == expected)
  }

  @Test(
    "Failable init rejects nonexistent dates",
    arguments: [
      (2026, 2, 30),
      (2024, 2, 30),
      (2026, 13, 1),
    ])
  func failableInitRejectsNonexistentDates(year: Int, month: Int, day: Int) {
    #expect(CalendarDay(year: year, month: month, day: day, calendar: calendar) == nil)
  }

  @Test
  func failableInitAcceptsFebruary29InLeapYear() {
    #expect(CalendarDay(year: 2024, month: 2, day: 29, calendar: calendar) != nil)
  }

  @Test
  func codableRoundTripAndComparable() throws {
    let day = Fixtures.day(2026, 5, 20)
    let data = try JSONEncoder().encode(day)
    let decodedDay = try JSONDecoder().decode(CalendarDay.self, from: data)
    #expect(decodedDay == day)

    #expect(Fixtures.day(2026, 5, 1) < Fixtures.day(2026, 5, 2))
    #expect(Fixtures.day(2026, 5, 2) > Fixtures.day(2026, 5, 1))
    #expect(!(Fixtures.day(2026, 5, 1) < Fixtures.day(2026, 5, 1)))
    #expect(
      [Fixtures.day(2026, 5, 3), Fixtures.day(2026, 5, 1), Fixtures.day(2026, 5, 2)].sorted()
        == [
          Fixtures.day(2026, 5, 1),
          Fixtures.day(2026, 5, 2),
          Fixtures.day(2026, 5, 3),
        ])
  }
}
