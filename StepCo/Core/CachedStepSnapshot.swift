import Foundation

struct CachedStepSnapshot: Codable, Equatable, Sendable {
  let updatedAt: Date
  let today: DailyActivity
  /// Up to seven days ending with `today`, oldest first.
  let recentDays: [DailyActivity]

  init(updatedAt: Date, today: DailyActivity, recentDays: [DailyActivity]? = nil) {
    self.updatedAt = updatedAt
    self.today = today
    self.recentDays = recentDays ?? [today]
  }

  /// Nil once the day the snapshot was saved on is over.
  func today(at date: Date, calendar: Calendar = .current) -> DailyActivity? {
    let isSameDay =
      calendar.isDate(updatedAt, inSameDayAs: date)
      && today.day == CalendarDay(date, calendar: calendar)
    return isSameDay ? today : nil
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    // Snapshots saved before the medium widget showed the week have no `recentDays`.
    self.init(
      updatedAt: try container.decode(Date.self, forKey: .updatedAt),
      today: try container.decode(DailyActivity.self, forKey: .today),
      recentDays: try container.decodeIfPresent([DailyActivity].self, forKey: .recentDays))
  }
}
