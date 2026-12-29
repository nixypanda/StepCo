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

  struct WeekDay: Equatable, Identifiable, Sendable {
    let day: CalendarDay
    /// Nil when the snapshot doesn't know this day, such as today in yesterday's snapshot.
    let activity: DailyActivity?

    var id: CalendarDay { day }
  }

  /// Always seven days ending on `date`, oldest first.
  func week(endingOn date: Date, calendar: Calendar = .current) -> [WeekDay] {
    let last = CalendarDay(date, calendar: calendar)
    return (-6...0).compactMap { last.adding(days: $0, calendar: calendar) }.map { day in
      // The same source as the headline, even if the clock was set back since saving.
      let activity =
        day == last
        ? today(at: date, calendar: calendar) : recentDays.first { $0.day == day }
      return WeekDay(day: day, activity: activity)
    }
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
