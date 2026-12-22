import Foundation

/// Remembers the last day the goal celebration played on this device.
///
/// `@unchecked Sendable`: the only state is an immutable `UserDefaults` reference, which is
/// thread-safe for the calls used here.
final class UserDefaultsCelebrationStore: CelebrationStoring, @unchecked Sendable {
  static let key = "stepco.lastCelebratedDay"
  static let live = UserDefaultsCelebrationStore()

  private let defaults: UserDefaults
  private let calendar: Calendar

  init(defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent) {
    self.defaults = defaults
    self.calendar = calendar
  }

  // Stored as year-month-day so changing time zone doesn't celebrate the same date twice.
  func lastCelebratedDay() -> CalendarDay? {
    let parts = (defaults.string(forKey: Self.key) ?? "").split(separator: "-").compactMap {
      Int($0)
    }
    guard parts.count == 3 else { return nil }
    return CalendarDay(year: parts[0], month: parts[1], day: parts[2], calendar: calendar)
  }

  func record(_ day: CalendarDay) {
    let parts = calendar.dateComponents([.year, .month, .day], from: day.date)
    guard let year = parts.year, let month = parts.month, let day = parts.day else { return }
    defaults.set("\(year)-\(month)-\(day)", forKey: Self.key)
  }
}
