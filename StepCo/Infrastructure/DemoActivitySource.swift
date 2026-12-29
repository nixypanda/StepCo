import Foundation

/// Simulator/demo activity source.
///
/// Returns raw activity only; goal enrichment happens in Core via `GoalApplicator`.
@MainActor
final class DemoActivitySource: ActivitySource {
  private static let todaySteps = 5_500
  private static let highRecentHistoricalSteps = 21_500
  private static let minimumHistoricalSteps = 3_000
  private static let maximumHistoricalSteps = 10_000

  private let currentCalendar: () -> Calendar

  init(currentCalendar: @escaping () -> Calendar = { .current }) {
    self.currentCalendar = currentCalendar
  }

  func requestAuthorization() async throws {}

  func observeChanges(onChange: @escaping @MainActor () async -> Void) async throws {}

  func rawDailyActivity(from startDate: Date, through endDate: Date) async throws
    -> [RawDailyActivity]
  {
    let calendar = currentCalendar()
    return CalendarDay.days(from: startDate, through: endDate, calendar: calendar).map(\.date).map {
      date in
      let steps = stepsForDemoDay(date, calendar: calendar)

      return RawDailyActivity(
        day: CalendarDay(date, calendar: calendar),
        steps: steps,
        distanceKilometers: distanceKilometers(for: steps)
      )
    }
  }

  private func stepsForDemoDay(_ date: Date, calendar: Calendar) -> Int {
    if calendar.isDateInToday(date) {
      return Self.todaySteps
    }

    if let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()),
      calendar.isDate(date, inSameDayAs: yesterday)
    {
      return Self.highRecentHistoricalSteps
    }

    let day =
      calendar.ordinality(of: .day, in: .era, for: date) ?? calendar.component(.day, from: date)
    let range = Self.maximumHistoricalSteps - Self.minimumHistoricalSteps
    let offset = (day * 1_103 + 7_917) % (range + 1)
    return Self.minimumHistoricalSteps + offset
  }

  private func distanceKilometers(for steps: Int) -> Double {
    Double(steps) * 0.00075
  }

}
