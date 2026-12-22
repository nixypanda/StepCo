import Foundation
import Testing

@testable import StepCo

final class WidgetSnapshotStoreTests {
  private let suiteName: String
  private let defaults: UserDefaults
  private let store: WidgetSnapshotStore

  init() throws {
    suiteName = "com.nixypanda.StepCo.WidgetSnapshotStoreTests.\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: suiteName))
    store = WidgetSnapshotStore(defaults: defaults)
  }

  deinit { defaults.removePersistentDomain(forName: suiteName) }

  /// `load()` renormalizes `today.day` from the fixture's UTC day into `.current`.
  private var loadedSnapshot: CachedStepSnapshot {
    let s = snapshot
    return CachedStepSnapshot(
      updatedAt: s.updatedAt,
      today: DailyActivity(
        day: CalendarDay(s.today.day.date, calendar: .current),
        steps: s.today.steps,
        distanceKilometers: s.today.distanceKilometers,
        goal: s.today.goal))
  }

  private var snapshot: CachedStepSnapshot {
    CachedStepSnapshot(
      updatedAt: Date(timeIntervalSinceReferenceDate: 788_918_400),
      today: DailyActivity(
        day: Fixtures.day(2026, 1, 1),
        steps: 4_200,
        distanceKilometers: 3.15,
        goal: Fixtures.goal(9_000)))
  }

  @Test func saveThenLoadRoundTripsAndWritesDirectlyDecodableSnapshot() throws {
    store.save(snapshot, reloadWidgets: false)

    #expect(store.load() == loadedSnapshot)
    let stored = try #require(defaults.data(forKey: "cachedStepSnapshot"))
    #expect(WidgetSnapshotStore.key == "cachedStepSnapshot")
    #expect(try JSONDecoder().decode(CachedStepSnapshot.self, from: stored) == snapshot)
  }

  @Test func recentDaysRoundTrip() {
    let days = [3, 4, 5].map {
      DailyActivity(
        day: CalendarDay(Fixtures.day(2026, 1, $0, calendar: .current).date), steps: $0 * 1_000,
        distanceKilometers: 1, goal: Fixtures.goal(9_000))
    }
    let week = CachedStepSnapshot(updatedAt: Fixtures.now, today: days[2], recentDays: days)
    store.save(week, reloadWidgets: false)
    #expect(store.load() == week)
  }

  @Test func snapshotSavedBeforeRecentDaysExistedStillLoads() {
    let literal =
      #"{"updatedAt":788918400,"today":{"day":{"date":788918400},"steps":4200,"distanceKilometers":3.15,"goal":9000}}"#
    defaults.set(Data(literal.utf8), forKey: "cachedStepSnapshot")
    let loaded = store.load()
    #expect(loaded?.today.steps == 4_200)
    #expect(loaded?.recentDays.map(\.steps) == [4_200])
  }

  @Test func loadReturnsNilWhenMissing() {
    #expect(defaults.data(forKey: "cachedStepSnapshot") == nil)
    #expect(store.load() == nil)
  }

  @Test func loadReturnsNilForInvalidStoredData() {
    defaults.set(Data("invalid".utf8), forKey: "cachedStepSnapshot")

    #expect(store.load() == nil)
  }

  @Test func saveReloadFlagControlsWidgetReload() {
    let spy = SpyWidgetTimelineReloader()
    let spyStore = WidgetSnapshotStore(defaults: defaults, reloader: spy)

    spyStore.save(snapshot, reloadWidgets: false)
    #expect(spy.reloadCount == 0)
    #expect(spyStore.load() == loadedSnapshot)

    spyStore.save(snapshot, reloadWidgets: true)
    #expect(spy.reloadCount == 1)
    #expect(spyStore.load() == loadedSnapshot)
  }

  @Test func loadDecodesLegacyJSONLiteral() {
    let legacyJSON =
      #"{"updatedAt":788918400,"today":{"date":788918400,"steps":4200,"distanceKilometers":3.15,"goal":9000}}"#
    defaults.set(Data(legacyJSON.utf8), forKey: "cachedStepSnapshot")

    let expected = CachedStepSnapshot(
      updatedAt: Date(timeIntervalSinceReferenceDate: 788_918_400),
      today: DailyActivity(
        day: CalendarDay(Date(timeIntervalSinceReferenceDate: 788_918_400)),
        steps: 4_200,
        distanceKilometers: 3.15,
        goal: Fixtures.goal(9_000)))
    #expect(store.load() == expected)
  }

  /// New-format out-of-range goals fail to nil; legacy ones map to the default goal.
  @Test func loadOutOfRangeGoals() {
    let newLiteral =
      #"{"updatedAt":788918400,"today":{"day":{"date":788918400},"steps":4200,"distanceKilometers":3.15,"goal":999}}"#
    defaults.set(Data(newLiteral.utf8), forKey: "cachedStepSnapshot")
    #expect(store.load() == nil)

    let legacyLiteral =
      #"{"updatedAt":788918400,"today":{"date":788918400,"steps":4200,"distanceKilometers":3.15,"goal":999}}"#
    defaults.set(Data(legacyLiteral.utf8), forKey: "cachedStepSnapshot")
    let loaded = store.load()
    #expect(loaded?.today.goal == .defaultGoal)
    #expect(loaded?.today.steps == 4_200)
  }
}

private final class SpyWidgetTimelineReloader: WidgetTimelineReloading {
  private(set) var reloadCount = 0

  func reloadStepWidgets() {
    reloadCount += 1
  }
}
