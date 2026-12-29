import Foundation

enum WidgetSchedule {
  static let refreshInterval: TimeInterval = 30 * 60

  /// Now and midnight, so today's steps don't stay up as tomorrow's if the reload is late.
  static func entryDates(now: Date, calendar: Calendar = .current) -> [Date] {
    let midnight = CalendarDay(now, calendar: calendar).adding(days: 1, calendar: calendar)?.date
    return [now, midnight].compactMap { $0 }
  }

  static func nextReload(after now: Date) -> Date {
    now.addingTimeInterval(refreshInterval)
  }
}
