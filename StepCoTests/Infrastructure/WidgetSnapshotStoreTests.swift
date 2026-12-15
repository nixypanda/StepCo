import XCTest

@testable import StepCo

final class WidgetSnapshotStoreTests: XCTestCase {
  private var suiteName: String!
  private var defaults: UserDefaults!
  private var store: WidgetSnapshotStore!

  override func setUpWithError() throws {
    try super.setUpWithError()
    suiteName = "com.nixypanda.StepCo.WidgetSnapshotStoreTests.\(UUID().uuidString)"
    defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    store = WidgetSnapshotStore(defaults: defaults)
  }

  override func tearDownWithError() throws {
    defaults.removePersistentDomain(forName: suiteName)
    defaults = nil
    store = nil
    suiteName = nil
    try super.tearDownWithError()
  }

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

  func testSaveThenLoadRoundTripsAndWritesDirectlyDecodableSnapshot() throws {
    store.save(snapshot, reloadWidgets: false)

    XCTAssertEqual(store.load(), loadedSnapshot)
    let stored = try XCTUnwrap(defaults.data(forKey: "cachedStepSnapshot"))
    XCTAssertEqual(WidgetSnapshotStore.key, "cachedStepSnapshot")
    XCTAssertEqual(try JSONDecoder().decode(CachedStepSnapshot.self, from: stored), snapshot)
  }

  func testLoadReturnsNilWhenMissing() {
    XCTAssertNil(defaults.data(forKey: "cachedStepSnapshot"))
    XCTAssertNil(store.load())
  }

  func testLoadReturnsNilForInvalidStoredData() {
    defaults.set(Data("invalid".utf8), forKey: "cachedStepSnapshot")

    XCTAssertNil(store.load())
  }

  func testSaveReloadFlagControlsWidgetReload() {
    let spy = SpyWidgetTimelineReloader()
    let spyStore = WidgetSnapshotStore(defaults: defaults, reloader: spy)

    spyStore.save(snapshot, reloadWidgets: false)
    XCTAssertEqual(spy.reloadCount, 0)
    XCTAssertEqual(spyStore.load(), loadedSnapshot)

    spyStore.save(snapshot, reloadWidgets: true)
    XCTAssertEqual(spy.reloadCount, 1)
    XCTAssertEqual(spyStore.load(), loadedSnapshot)
  }

  func testLoadDecodesLegacyJSONLiteral() {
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
    XCTAssertEqual(store.load(), expected)
  }

  /// New-format out-of-range goals fail to nil; legacy ones map to the default goal.
  func testLoadOutOfRangeGoals() {
    let newLiteral =
      #"{"updatedAt":788918400,"today":{"day":{"date":788918400},"steps":4200,"distanceKilometers":3.15,"goal":999}}"#
    defaults.set(Data(newLiteral.utf8), forKey: "cachedStepSnapshot")
    XCTAssertNil(store.load())

    let legacyLiteral =
      #"{"updatedAt":788918400,"today":{"date":788918400,"steps":4200,"distanceKilometers":3.15,"goal":999}}"#
    defaults.set(Data(legacyLiteral.utf8), forKey: "cachedStepSnapshot")
    let loaded = store.load()
    XCTAssertEqual(loaded?.today.goal, .defaultGoal)
    XCTAssertEqual(loaded?.today.steps, 4_200)
  }
}

private final class SpyWidgetTimelineReloader: WidgetTimelineReloading {
  private(set) var reloadCount = 0

  func reloadStepWidgets() {
    reloadCount += 1
  }
}
