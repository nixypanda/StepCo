import ComposableArchitecture
import XCTest

@testable import StepCo

/// TestStore tests for `SettingsFeature` (TEST_PLAN_1 §4, T1–T12).
/// Exhaustive (default `.on`); no `exhaustivity = .off`, no sleeps.
/// Stream tests end per plan §0.7: finish boxes, then `store.finish()`.
@MainActor
final class SettingsFeatureTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private func makeDate(
    year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0
  ) throws -> Date {
    try XCTUnwrap(
      calendar.date(
        from: DateComponents(
          year: year, month: month, day: day, hour: hour, minute: minute, second: second)))
  }

  private func snap(
    year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, targetSteps: Int
  ) throws -> StepSettingsSnapshot {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day, hour: hour, minute: minute),
      targetSteps: targetSteps)
  }

  /// Builds a store overriding every dependency (§0.2/§0.4): fixed gregorian-UTC
  /// calendar, fixed `date.now = NOW0`, fake storage/sync recorders, inert
  /// stepData/snapshotCache (unused by SettingsFeature but never left testValue).
  private func makeStore(
    initialState: SettingsFeature.State,
    loadResult: [StepSettingsSnapshot]?,
    box: AsyncStreamBox<SettingsSyncEvent>,
    saveCalls: LockIsolated<[[StepSettingsSnapshot]]>,
    publishCalls: LockIsolated<[[StepSettingsSnapshot]]>
  ) throws -> TestStore<SettingsFeature.State, SettingsFeature.Action> {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let calendar = calendar
    return TestStore(initialState: initialState) {
      SettingsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = calendar
      dependencies.date.now = now0
      dependencies.stepData.requestAuthorization = {}
      dependencies.stepData.summaries = { _, _, _ in [] }
      dependencies.stepData.observeChanges = { AsyncThrowingStream { _ in } }
      dependencies.snapshotCache.save = { _, _ in }
      dependencies.settingsStorage.load = { loadResult }
      dependencies.settingsStorage.save = { history in
        saveCalls.withValue { $0.append(history) }
      }
      dependencies.settingsSync.events = { box.make() }
      dependencies.settingsSync.publish = { history in
        publishCalls.withValue { $0.append(history) }
      }
    }
  }

  private func makeRelaunchStore(
    now: Date,
    storage: SettingsStorageClient,
    box: AsyncStreamBox<SettingsSyncEvent>,
    publishCalls: LockIsolated<[[StepSettingsSnapshot]]>
  ) -> TestStore<SettingsFeature.State, SettingsFeature.Action> {
    let calendar = calendar
    return TestStore(initialState: SettingsFeature.State()) {
      SettingsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = calendar
      dependencies.date.now = now
      dependencies.stepData.requestAuthorization = {}
      dependencies.stepData.summaries = { _, _, _ in [] }
      dependencies.stepData.observeChanges = { AsyncThrowingStream { _ in } }
      dependencies.snapshotCache.save = { _, _ in }
      dependencies.settingsStorage = storage
      dependencies.settingsSync.events = { box.make() }
      dependencies.settingsSync.publish = { history in
        publishCalls.withValue { $0.append(history) }
      }
    }
  }

  private func recorders() -> (
    saveCalls: LockIsolated<[[StepSettingsSnapshot]]>,
    publishCalls: LockIsolated<[[StepSettingsSnapshot]]>
  ) {
    (
      LockIsolated<[[StepSettingsSnapshot]]>([]),
      LockIsolated<[[StepSettingsSnapshot]]>([])
    )
  }

  // MUTATION: nil storage falls back to something other than `defaultHistory`,
  // `.task` does not persist the normalized default exactly once, or `.task` publishes.
  func testTaskUsesDefaultHistoryWhenStorageIsEmpty() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let expected = StepSettingsHistory.normalized(
      StepSettingsHistory.defaultHistory(now: now0, calendar: calendar), calendar: calendar)
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task) { $0.history = expected }
    await store.receive(.delegate(.loaded(expected)))
    XCTAssertEqual(saveCalls.value, [expected])
    XCTAssertTrue(publishCalls.value.isEmpty)

    box.finishAll()
    await store.finish()
  }

  // MUTATION: `.task` does not persist the normalized default on first launch,
  // so a next-day relaunch recomputes a shifted default instead of loading it.
  func testDefaultHistoryPersistedOnFirstLaunchIsLoadedUnchangedOnNextDayRelaunch() async throws {
    let suiteName = "com.nixypanda.StepCo.SettingsFeatureRelaunchTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let storage = SettingsStorageClient.live(defaults: defaults)
    XCTAssertNil(storage.load())

    let dayN = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let dayNPlus1 = try makeDate(year: 2026, month: 5, day: 21, hour: 12)
    let expected = StepSettingsHistory.normalized(
      StepSettingsHistory.defaultHistory(now: dayN, calendar: calendar), calendar: calendar)
    let publishCalls = LockIsolated<[[StepSettingsSnapshot]]>([])

    let firstBox = AsyncStreamBox<SettingsSyncEvent>()
    let firstStore = makeRelaunchStore(
      now: dayN, storage: storage, box: firstBox, publishCalls: publishCalls)
    await firstStore.send(.task) { $0.history = expected }
    await firstStore.receive(.delegate(.loaded(expected)))
    XCTAssertEqual(storage.load(), expected)
    firstBox.finishAll()
    await firstStore.finish()

    let secondBox = AsyncStreamBox<SettingsSyncEvent>()
    let secondStore = makeRelaunchStore(
      now: dayNPlus1, storage: storage, box: secondBox, publishCalls: publishCalls)
    await secondStore.send(.task) { $0.history = expected }
    await secondStore.receive(.delegate(.loaded(expected)))
    XCTAssertEqual(storage.load(), expected)
    let firstEntry = try XCTUnwrap(expected.first)
    XCTAssertEqual(
      secondStore.state.targetSteps(now: firstEntry.effectiveDate, calendar: calendar),
      firstEntry.targetSteps)
    XCTAssertTrue(publishCalls.value.isEmpty)
    secondBox.finishAll()
    await secondStore.finish()
  }

  // MUTATION: edit does not persist, does not publish, or emits `loaded` —
  // each recorder/payload assertion fails independently.
  func testTargetStepsChangedPersistsPublishesAndEmitsHistoryChanged() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let h2 = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
    ]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(history: h1), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.targetStepsChanged(8_000)) { $0.history = h2 }
    await store.receive(.delegate(.historyChanged(h2)))
    XCTAssertEqual(saveCalls.value, [h2])
    XCTAssertEqual(publishCalls.value, [h2])

    await store.finish()
  }

  // MUTATION: dedupes no-change edits (old `SettingsView.onChange` fired on
  // every change; CONTRACT keeps always-emit) → no delegate/save/publish.
  func testTargetStepsChangedWithSameValueStillPersistsPublishesAndEmits() async throws {
    let today8000 = [try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000)]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(history: today8000), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.targetStepsChanged(8_000))
    await store.receive(.delegate(.historyChanged(today8000)))
    XCTAssertEqual(saveCalls.value, [today8000])
    XCTAssertEqual(publishCalls.value, [today8000])

    await store.finish()
  }

  // MUTATION: clamp lives only in the pure layer but feature bypasses
  // `updating()` (target 0 persists). (P6 pins the pure layer; this pins the
  // feature using it.)
  func testTargetStepsChangedClampsToOne() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let expected = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 1),
    ]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(history: h1), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.targetStepsChanged(0)) { $0.history = expected }
    await store.receive(.delegate(.historyChanged(expected)))
    XCTAssertEqual(saveCalls.value, [expected])
    XCTAssertEqual(publishCalls.value, [expected])

    await store.finish()
  }

  // MUTATION: received history applied but not persisted, or not republished,
  // or emits `loaded`, or compares raw (unsorted) input and stores it unnormalized.
  func testReceivedDifferentHistoryPersistsRepublishesAndEmits() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let normalizedNew = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_000),
    ]
    let receivedUnsorted = [
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_000),
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
    ]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(history: h1), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received(receivedUnsorted))) { $0.history = normalizedNew }
    await store.receive(.delegate(.historyChanged(normalizedNew)))
    XCTAssertEqual(saveCalls.value, [normalizedNew])
    XCTAssertEqual(publishCalls.value, [normalizedNew])

    await store.finish()
  }

  // MUTATION: empty received history clears settings (history → [], delegate
  // emitted) — the old `replace(history:)` empty guard.
  func testReceivedEmptyHistoryIsNoOp() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(history: h1), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received([])))
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)

    await store.finish()
  }

  // MUTATION: compares raw received array to `history` before normalizing
  // (15:00 ≠ 00:00 → spurious persist/publish/delegate). Or normalizes but
  // persist-on-identical.
  func testReceivedIdenticalHistoryIsNoOp() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let sameDayDifferentTime = [
      try snap(year: 2026, month: 5, day: 1, hour: 15, targetSteps: 6_000)
    ]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(history: h1), loadResult: nil, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received(sameDayDifferentTime)))
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)

    await store.finish()
  }

  // MUTATION: `.task` never subscribes to `events()` (receives time out),
  // subscribes but drops `.activated` (last publish assertion), or maps events
  // to wrong actions.
  func testTaskForwardsSyncStreamEvents() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let newHistory = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_000),
    ]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(), loadResult: h1, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task) { $0.history = h1 }
    await store.receive(.delegate(.loaded(h1)))
    box.yield(.received(newHistory))
    await store.receive(.syncEvent(.received(newHistory))) { $0.history = newHistory }
    await store.receive(.delegate(.historyChanged(newHistory)))
    box.yield(.activated)
    await store.receive(.syncEvent(.activated))
    XCTAssertEqual(publishCalls.value.last, newHistory)
    XCTAssertEqual(publishCalls.value, [newHistory, newHistory])
    XCTAssertEqual(saveCalls.value, [newHistory])

    box.finishAll()
    await store.finish()
  }

  // MUTATION: missing `cancelInFlight` on `.syncEvents` → active 2, and the
  // double-yield produces two `.activated` (second receive unexpected /
  // publishCalls count 2).
  func testTaskRepeatedDoesNotDuplicateSyncListener() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(), loadResult: h1, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task) { $0.history = h1 }
    await store.receive(.delegate(.loaded(h1)))
    XCTAssertEqual(box.invocationCount, 1)
    XCTAssertEqual(box.activeCount, 1)

    await store.send(.task)
    await store.receive(.delegate(.loaded(h1)))
    XCTAssertEqual(box.invocationCount, 2)
    XCTAssertEqual(box.activeCount, 1)
    XCTAssertEqual(box.terminatedCount, 1)

    box.yield(.activated, to: 0)
    box.yield(.activated, to: 1)
    await store.receive(.syncEvent(.activated))
    XCTAssertEqual(publishCalls.value, [h1])
    XCTAssertTrue(saveCalls.value.isEmpty)

    box.finishAll()
    await store.finish()
  }

  // Plan 2 P1 variant: MUTATION: `.task` keeps the first duplicate-day entry
  // (9_000) instead of the last stored one (9_500), or persists when a stored history is present.
  func testTaskLoadsStoredHistoryWithDuplicateDayKeepsLastEntry() async throws {
    let stored = [
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_000),
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_500),
    ]
    let expected = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_500),
    ]
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<SettingsSyncEvent>()
    let store = try makeStore(
      initialState: SettingsFeature.State(), loadResult: stored, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task) { $0.history = expected }
    await store.receive(.delegate(.loaded(expected)))
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
    XCTAssertEqual(box.invocationCount, 1)

    box.finishAll()
    await store.finish()
  }

  // MUTATION: helpers call `Date()`/`.current` instead of their parameters
  // (Jan-15 now would resolve to Feb 9_000 with real today 2026-12-09).
  func testStateHelpersUseInjectedNowAndCalendar() throws {
    let state = SettingsFeature.State(
      history: [
        try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000),
        try snap(year: 2026, month: 2, day: 1, targetSteps: 9_000),
      ])
    let now = try makeDate(year: 2026, month: 1, day: 15, hour: 12)

    XCTAssertEqual(
      state.current(now: now, calendar: calendar),
      try snap(year: 2026, month: 1, day: 1, targetSteps: 6_000))
    XCTAssertEqual(state.targetSteps(now: now, calendar: calendar), 6_000)
    XCTAssertEqual(state.displayHistory().map(\.targetSteps), [5_000, 6_000, 9_000])
    XCTAssertTrue(try XCTUnwrap(state.displayHistory().last).isCurrent)
  }

  /// Synchronous `SettingsFeature.initialState()` under fixed dependencies
  /// (gregorian UTC calendar, NOW0), recording save/publish/events calls.
  private func makeInitialState(
    loadResult: [StepSettingsSnapshot]?,
    saveCalls: LockIsolated<[[StepSettingsSnapshot]]>,
    publishCalls: LockIsolated<[[StepSettingsSnapshot]]>,
    eventsCallCount: LockIsolated<Int>
  ) throws -> SettingsFeature.State {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let calendar = calendar
    return withDependencies {
      $0.calendar = calendar
      $0.date.now = now0
      $0.settingsStorage.load = { loadResult }
      $0.settingsStorage.save = { history in
        saveCalls.withValue { $0.append(history) }
      }
      $0.settingsSync.publish = { history in
        publishCalls.withValue { $0.append(history) }
      }
      $0.settingsSync.events = {
        eventsCallCount.withValue { $0 += 1 }
        return AsyncStream { $0.finish() }
      }
    } operation: {
      SettingsFeature.initialState()
    }
  }

  // MUTATION: `initialState()` returns the raw stored array (unsorted /
  // duplicate-day entries survive), an empty history, or persists/publishes
  // on launch (save/publish/events recorders non-empty).
  func testInitialStateLoadsNormalizedStoredHistorySynchronously() throws {
    let stored = [
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_000),
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_500),
    ]
    let expected = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_500),
    ]
    let (saveCalls, publishCalls) = recorders()
    let eventsCallCount = LockIsolated(0)

    let state = try makeInitialState(
      loadResult: stored, saveCalls: saveCalls, publishCalls: publishCalls,
      eventsCallCount: eventsCallCount)

    XCTAssertEqual(state.history, expected)
    XCTAssertEqual(state, SettingsFeature.State(history: expected))
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
    XCTAssertEqual(eventsCallCount.value, 0)
  }

  // MUTATION: nil storage falls back to `[]` (empty initial history) or a
  // hardcoded single snapshot instead of `defaultHistory` (normalized), so
  // the equality with the helper-derived expectation fails; or
  // `targetSteps(now:)` does not resolve to the last default entry's target.
  func testInitialStateFallsBackToDefaultHistoryWhenStorageEmpty() throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let expected = StepSettingsHistory.normalized(
      StepSettingsHistory.defaultHistory(now: now0, calendar: calendar), calendar: calendar)
    let (saveCalls, publishCalls) = recorders()
    let eventsCallCount = LockIsolated(0)

    let state = try makeInitialState(
      loadResult: nil, saveCalls: saveCalls, publishCalls: publishCalls,
      eventsCallCount: eventsCallCount)

    XCTAssertEqual(state.history, expected)
    XCTAssertEqual(
      state.targetSteps(now: now0, calendar: calendar), expected.last?.targetSteps)
    // Regression: an empty initial history would resolve through the pre-install fallback.
    XCTAssertFalse(state.history.isEmpty)
    XCTAssertNotEqual(
      state.targetSteps(now: now0, calendar: calendar),
      StepSettingsHistory.preInstallTargetSteps)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
    XCTAssertEqual(eventsCallCount.value, 0)
  }
}

/// Settings flavour of the plan §0.5 controllable-stream box:
/// `AsyncStream<Event>` with continuation recording + termination counting.
final class AsyncStreamBox<Event>: @unchecked Sendable {
  typealias Continuation = AsyncStream<Event>.Continuation
  private let continuations = LockIsolated<[Continuation]>([])
  private let active = LockIsolated(0)
  private let terminated = LockIsolated(0)
  var invocationCount: Int { continuations.value.count }
  var activeCount: Int { active.value }
  var terminatedCount: Int { terminated.value }

  func make() -> AsyncStream<Event> {
    active.withValue { $0 += 1 }
    return AsyncStream { continuation in
      continuations.withValue { $0.append(continuation) }
      continuation.onTermination = { _ in
        self.active.withValue { $0 -= 1 }
        self.terminated.withValue { $0 += 1 }
      }
    }
  }

  func yield(_ event: Event, to index: Int = -1) {
    let list = continuations.value
    list[index < 0 ? list.count - 1 : index].yield(event)
  }

  func finishAll() {
    for continuation in continuations.value { continuation.finish() }
  }
}
