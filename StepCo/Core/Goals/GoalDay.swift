import Foundation

/// A date as written on a calendar, always Gregorian. Unlike `CalendarDay`, which is an instant,
/// it stays the same date after changing time zone.
struct GoalDay: Hashable, Comparable, Sendable {
  let year: Int
  let month: Int
  let day: Int

  init(_ date: Date, timeZone: TimeZone) {
    let parts = Self.gregorian(timeZone).dateComponents([.year, .month, .day], from: date)
    year = parts.year ?? 1
    month = parts.month ?? 1
    day = parts.day ?? 1
  }

  init?(_ text: String) {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else {
      return nil
    }
    (year, month, day) = (parts[0], parts[1], parts[2])
  }

  /// For dates saved as the midnight that began them, in an unknown time zone.
  init(savedMidnight date: Date, calendar: Calendar) {
    if calendar.startOfDay(for: date) == date {
      self.init(date, timeZone: calendar.timeZone)
    } else {
      // Noon UTC falls on the same date as the midnight for zones from UTC-11 to UTC+12.
      self.init(date.addingTimeInterval(12 * 3_600), timeZone: .gmt)
    }
  }

  var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

  func calendarDay(calendar: Calendar) -> CalendarDay {
    // Noon exists on every date; midnight doesn't where clocks change at midnight.
    let noon = DateComponents(year: year, month: month, day: day, hour: 12)
    let date = Self.gregorian(calendar.timeZone).date(from: noon) ?? .distantPast
    return CalendarDay(date, calendar: calendar)
  }

  static func < (lhs: GoalDay, rhs: GoalDay) -> Bool {
    (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
  }

  private static func gregorian(_ timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }
}
