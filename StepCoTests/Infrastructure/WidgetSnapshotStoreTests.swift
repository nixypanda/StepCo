import XCTest

@testable import StepCo

/// Tests for `WidgetSnapshotStore` (Infrastructure), driven against a unique
/// per-test `UserDefaults(suiteName:)` removed in `tearDown`. On-disk
/// contract pinned: key `"cachedStepSnapshot"`, new `CachedStepSnapshot`
/// JSON first, legacy shape
/// `{updatedAt, today:{date, steps, distanceKilometers, goal:Int}}` decoded
/// as a fallback.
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

  /// `load()` renormalizes `today.day` in `.current` (F2); the fixture
  /// snapshot uses a UTC day, so loaded snapshots equal this rebuild.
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

  // MUTATION: save/load use different keys or formats (load nil or a
  // different snapshot), or save does not write under
  // "cachedStepSnapshot" (direct suite read fails).
  func testSaveThenLoadRoundTripsSnapshot() throws {
    store.save(snapshot, reloadWidgets: false)

    XCTAssertEqual(store.load(), loadedSnapshot)
    let stored = try XCTUnwrap(defaults.data(forKey: "cachedStepSnapshot"))
    XCTAssertFalse(stored.isEmpty)
  }

  // MUTATION: saved bytes are not directly decodable as the new
  // `CachedStepSnapshot` (e.g. wrapped in an envelope), so other readers
  // decoding the new shape would miss them.
  func testSavedBytesDecodeDirectlyAsCachedStepSnapshot() throws {
    store.save(snapshot, reloadWidgets: false)

    let stored = try XCTUnwrap(defaults.data(forKey: WidgetSnapshotStore.key))
    XCTAssertEqual(WidgetSnapshotStore.key, "cachedStepSnapshot")
    XCTAssertEqual(try JSONDecoder().decode(CachedStepSnapshot.self, from: stored), snapshot)
  }

  // MUTATION: fabricates a demo/default snapshot instead of nil.
  func testLoadReturnsNilWhenMissing() {
    XCTAssertNil(defaults.data(forKey: "cachedStepSnapshot"))
    XCTAssertNil(store.load())
  }

  // MUTATION: force-decodes/crashes, or returns a partially decoded
  // snapshot when neither the new nor the legacy shape matches.
  func testLoadReturnsNilForInvalidStoredData() {
    defaults.set(Data("invalid".utf8), forKey: "cachedStepSnapshot")

    XCTAssertNil(store.load())
  }

  // MUTATION: `reloadWidgets: false` still reloads widgets (reloadCount
  // must stay 0), `true` does not reload (count must reach 1), or either
  // save fails to persist the snapshot.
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

  // MUTATION (legacy literal pin): legacy shape no longer decodes — existing
  // installs' cached snapshots would vanish on upgrade. Seconds are since
  // 2001-01-01: 788918400 == 2026-01-01T00:00Z. Landed legacy decoding
  // normalizes `today.date` to a `CalendarDay` in `.current`, hence the
  // expectation is built the same way (literal JSON, not a new-encoder
  // round-trip).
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

  // MUTATION: out-of-range new-format goal is salvaged/mapped instead of
  // failing the whole decode to nil (StepGoal's throwing Decodable), or
  // the legacy fallback "rescues" it into a default-goal snapshot.
  func testLoadNewFormatOutOfRangeGoalReturnsNil() {
    let literal =
      #"{"updatedAt":788918400,"today":{"day":{"date":788918400},"steps":4200,"distanceKilometers":3.15,"goal":999}}"#
    defaults.set(Data(literal.utf8), forKey: "cachedStepSnapshot")

    XCTAssertNil(store.load())
  }

  // DEVIATION (landed): an out-of-range legacy goal maps to `.defaultGoal`
  // (`StepGoal(targetSteps:) ?? .defaultGoal` in the legacy decoder) rather
  // than failing the decode to nil. Pins landed behavior.
  func testLoadLegacyOutOfRangeGoalMapsToDefaultGoal() {
    let legacyJSON =
      #"{"updatedAt":788918400,"today":{"date":788918400,"steps":4200,"distanceKilometers":3.15,"goal":999}}"#
    defaults.set(Data(legacyJSON.utf8), forKey: "cachedStepSnapshot")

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
