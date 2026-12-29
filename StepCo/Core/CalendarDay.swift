import Foundation

struct CalendarDay: Hashable, Comparable, Equatable, Codable, Sendable, Identifiable {
  let date: Date

  var id: Date { date }

  init(_ date: Date, calendar: Calendar = .current) {
    self.date = calendar.startOfDay(for: date)
  }

  init?(year: Int, month: Int, day: Int, calendar: Calendar = .current) {
    let components = DateComponents(year: year, month: month, day: day)
    guard let date = calendar.date(from: components) else { return nil }

    let resolved = calendar.dateComponents([.year, .month, .day], from: date)
    guard resolved.year == year, resolved.month == month, resolved.day == day else {
      return nil
    }

    self.date = calendar.startOfDay(for: date)
  }

  func adding(days: Int, calendar: Calendar = .current) -> CalendarDay? {
    guard let date = calendar.date(byAdding: .day, value: days, to: date) else {
      return nil
    }

    return CalendarDay(date, calendar: calendar)
  }

  func startOfMonth(calendar: Calendar = .current) -> CalendarDay {
    // Rebuilding the date from year and month would lose the era: Heisei 31 became Reiwa 31.
    let monthStart = calendar.dateInterval(of: .month, for: date)?.start ?? date
    return CalendarDay(monthStart, calendar: calendar)
  }

  static func days(
    from start: Date,
    through end: Date,
    calendar: Calendar = .current
  ) -> [CalendarDay] {
    let startDay = CalendarDay(start, calendar: calendar)
    let endDay = CalendarDay(end, calendar: calendar)

    var result: [CalendarDay] = []
    var cursor = startDay

    while cursor <= endDay {
      result.append(cursor)
      guard let next = cursor.adding(days: 1, calendar: calendar) else { break }
      cursor = next
    }

    return result
  }

  static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
    lhs.date < rhs.date
  }
}
