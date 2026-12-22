import Foundation

#if canImport(WidgetKit)
  import WidgetKit
#endif

protocol WidgetTimelineReloading {
  func reloadStepWidgets()
}

struct WidgetTimelineReloader: WidgetTimelineReloading {
  func reloadStepWidgets() {
    #if canImport(WidgetKit)
      WidgetCenter.shared.reloadTimelines(ofKind: "StepCoWidget")
      WidgetCenter.shared.reloadTimelines(ofKind: "StepCoWatchWidget")
    #endif
  }
}

/// `@unchecked Sendable`: the only state is an immutable `UserDefaults` reference and an
/// immutable `WidgetTimelineReloading` value; `UserDefaults` is thread-safe for the calls used here.
final class WidgetSnapshotStore: @unchecked Sendable {
  static let key = "cachedStepSnapshot"

  /// Resolved at access time via `AppGroupProvider` (GatePass renames the group at signing time).
  static var suiteName: String {
    AppGroupProvider.current
  }

  /// Computed on each access so the suite name resolves at access time, never captured stale.
  static var live: WidgetSnapshotStore {
    WidgetSnapshotStore()
  }

  private let defaults: UserDefaults
  private let reloader: any WidgetTimelineReloading

  init(
    defaults: UserDefaults = UserDefaults(suiteName: AppGroupProvider.current) ?? .standard,
    reloader: any WidgetTimelineReloading = WidgetTimelineReloader()
  ) {
    self.defaults = defaults
    self.reloader = reloader
  }

  func save(_ snapshot: CachedStepSnapshot, reloadWidgets: Bool) {
    guard let data = try? JSONEncoder().encode(snapshot) else { return }
    defaults.set(data, forKey: Self.key)

    if reloadWidgets {
      reloader.reloadStepWidgets()
    }
  }

  func load() -> CachedStepSnapshot? {
    guard let data = defaults.data(forKey: Self.key) else { return nil }

    if let snapshot = try? JSONDecoder().decode(CachedStepSnapshot.self, from: data) {
      // Synthesized `CalendarDay` decode bypasses start-of-day normalization;
      // rebuild the day in `.current` (out-of-range goals already fail decode).
      return CachedStepSnapshot(
        updatedAt: snapshot.updatedAt,
        today: Self.normalized(snapshot.today),
        recentDays: snapshot.recentDays.map(Self.normalized))
    }

    return try? JSONDecoder()
      .decode(LegacyCachedStepSnapshot.self, from: data).snapshot
  }

  private static func normalized(_ activity: DailyActivity) -> DailyActivity {
    DailyActivity(
      day: CalendarDay(activity.day.date, calendar: .current),
      steps: activity.steps,
      distanceKilometers: activity.distanceKilometers,
      goal: activity.goal)
  }

  /// Legacy persisted shape:
  /// `{updatedAt: Date, today: {date: Date, steps: Int, distanceKilometers: Double, goal: Int}}`.
  private struct LegacyCachedStepSnapshot: Decodable {
    let updatedAt: Date
    let today: LegacyDayActivity

    var snapshot: CachedStepSnapshot {
      CachedStepSnapshot(updatedAt: updatedAt, today: today.activity)
    }
  }

  private struct LegacyDayActivity: Decodable {
    let date: Date
    let steps: Int
    let distanceKilometers: Double
    let goal: Int

    var activity: DailyActivity {
      DailyActivity(
        day: CalendarDay(date),
        steps: steps,
        distanceKilometers: distanceKilometers,
        goal: StepGoal(targetSteps: goal) ?? .defaultGoal
      )
    }
  }
}
