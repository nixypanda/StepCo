import Foundation

enum StepSettingsHistory {
  static let defaultTargetSteps = 7_500
  static let preInstallTargetSteps = 5_000

  static func defaultHistory(now: Date, calendar: Calendar) -> [StepSettingsSnapshot] {
    #if targetEnvironment(simulator)
      let today = calendar.startOfDay(for: now)
      guard
        let first = calendar.date(byAdding: .month, value: -2, to: today),
        let second = calendar.date(byAdding: .day, value: 8, to: first),
        let third = calendar.date(byAdding: .day, value: 18, to: first),
        let fourth = calendar.date(byAdding: .day, value: 31, to: first),
        let fifth = calendar.date(byAdding: .day, value: 44, to: first),
        let sixth = calendar.date(byAdding: .day, value: 54, to: first),
        let seventh = calendar.date(byAdding: .day, value: 54, to: first)
      else {
        return [
          StepSettingsSnapshot(effectiveDate: today, targetSteps: defaultTargetSteps)
        ]
      }

      return [
        StepSettingsSnapshot(
          effectiveDate: calendar.startOfDay(for: first), targetSteps: defaultTargetSteps),
        StepSettingsSnapshot(effectiveDate: calendar.startOfDay(for: second), targetSteps: 6_000),
        StepSettingsSnapshot(effectiveDate: calendar.startOfDay(for: third), targetSteps: 8_000),
        StepSettingsSnapshot(effectiveDate: calendar.startOfDay(for: fourth), targetSteps: 5_000),
        StepSettingsSnapshot(effectiveDate: calendar.startOfDay(for: fifth), targetSteps: 9_000),
        StepSettingsSnapshot(effectiveDate: calendar.startOfDay(for: sixth), targetSteps: 6_500),
        StepSettingsSnapshot(effectiveDate: calendar.startOfDay(for: seventh), targetSteps: 10_000),
      ]
    #else
      return [
        StepSettingsSnapshot(
          effectiveDate: calendar.startOfDay(for: now),
          targetSteps: defaultTargetSteps
        )
      ]
    #endif
  }

  static func normalized(
    _ history: [StepSettingsSnapshot],
    calendar: Calendar
  ) -> [StepSettingsSnapshot] {
    let byDay = history.reduce(into: [Date: StepSettingsSnapshot]()) { result, snapshot in
      result[calendar.startOfDay(for: snapshot.effectiveDate)] = StepSettingsSnapshot(
        effectiveDate: calendar.startOfDay(for: snapshot.effectiveDate),
        targetSteps: snapshot.targetSteps
      )
    }

    return byDay.values.sorted { $0.effectiveDate < $1.effectiveDate }
  }

  static func settings(
    for date: Date,
    in history: [StepSettingsSnapshot],
    calendar: Calendar
  ) -> StepSettingsSnapshot {
    let day = calendar.startOfDay(for: date)

    guard let snapshot = history.last(where: { $0.effectiveDate <= day }) else {
      return StepSettingsSnapshot(effectiveDate: day, targetSteps: preInstallTargetSteps)
    }

    return snapshot
  }

  static func current(
    in history: [StepSettingsSnapshot],
    now: Date,
    calendar: Calendar
  ) -> StepSettingsSnapshot {
    settings(for: now, in: history, calendar: calendar)
  }

  static func updating(
    _ history: [StepSettingsSnapshot],
    targetSteps: Int,
    now: Date,
    calendar: Calendar
  ) -> [StepSettingsSnapshot] {
    let today = calendar.startOfDay(for: now)
    let next = StepSettingsSnapshot(
      effectiveDate: today,
      targetSteps: max(1, targetSteps)
    )

    var updated = history.filter { !calendar.isDate($0.effectiveDate, inSameDayAs: today) }
    updated.append(next)
    return normalized(updated, calendar: calendar)
  }

  static func displayHistory(_ history: [StepSettingsSnapshot]) -> [StepSettingsPeriod] {
    guard let first = history.first else {
      return []
    }

    var periods = [
      StepSettingsPeriod(
        startDate: nil,
        endDate: first.effectiveDate,
        targetSteps: preInstallTargetSteps,
        isCurrent: false
      )
    ]

    for index in history.indices {
      periods.append(
        StepSettingsPeriod(
          startDate: history[index].effectiveDate,
          endDate: history.indices.contains(index + 1) ? history[index + 1].effectiveDate : nil,
          targetSteps: history[index].targetSteps,
          isCurrent: index == history.index(before: history.endIndex)
        )
      )
    }

    return periods
  }
}

struct StepSettingsPeriod: Identifiable, Equatable {
  var id: Date { startDate ?? .distantPast }

  let startDate: Date?
  let endDate: Date?
  let targetSteps: Int
  let isCurrent: Bool
}
