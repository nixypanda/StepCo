import ComposableArchitecture
import XCTest

@testable import StepCo

/// TestStore tests for `SettingsFeature` (Application), exhaustive
/// (default `.on`); no `exhaustivity = .off`, no sleeps. Stream tests end
/// by finishing the sync box, then `store.finish()`.
///
/// Landed deltas vs the old suite: storage `load` is a non-optional
/// `() -> GoalHistory` fake (the repository seeds, the feature just loads),
/// `.task` routes through `.historyLoaded` before emitting
/// `.delegate(.loaded)`, out-of-range target steps are rejected by the
/// `StepGoal` failable init (no clamping), and `SettingsFeature.State`
/// carries a stored `currentGoal` recomputed with the injected
/// `now`/`calendar` on load/receive.
///
/// Sync-stream boxes come from `StepCoTests/Support` (`AsyncStreamBox`).
@MainActor
final class SettingsFeatureTests: XCTestCase {
  private func makeSettingsState(
    _ history: GoalHistory,
    currentGoal: StepGoal
  ) -> SettingsFeature.State {
    SettingsFeature.State(history: history, currentGoal: currentGoal)
  }

  /// Builds a store overriding every dependency the reducer (or a future
  /// exhaustive check) could touch: fixed utc calendar, fixed `date.now`,
  /// fake storage/sync recorders, inert activity/snapshotCache.
  private func makeStore(
    initialState: SettingsFeature.State,
    loadResult: GoalHistory = GoalHistory(),
    now: Date = Fixtures.now,
    box: AsyncStreamBox<GoalSyncEvent>,
    saveCalls: LockIsolated<[GoalHistory]>,
    publishCalls: LockIsolated<[GoalHistory]>
  ) -> TestStoreOf<SettingsFeature> {
    TestStore(initialState: initialState) {
      SettingsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = Fixtures.utcCalendar
      dependencies.date.now = now
      dependencies.activity.requestAuthorization = {}
      dependencies.activity.rawSummaries = { _, _ in [] }
      dependencies.activity.observeChanges = { AsyncThrowingStream { _ in } }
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

  private func recorders() -> (
    saveCalls: LockIsolated<[GoalHistory]>,
    publishCalls: LockIsolated<[GoalHistory]>
  ) {
    (LockIsolated<[GoalHistory]>([]), LockIsolated<[GoalHistory]>([]))
  }

  // MUTATION: `.task` does not reload via `settingsStorage.load()`, does not
  // emit `.loaded`, saves/publishes on load, or never subscribes to sync.
  // (Seeding-on-empty coverage now lives in
  // `UserDefaultsGoalRepositoryTests.loadOrSeed*`.)
  func testTaskEmitsLoadedForSeededHistoryWithoutSavingOrPublishing() async throws {
    let seeded = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: seeded, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task)
    await store.receive(.historyLoaded(seeded)) {
      $0.history = seeded
      $0.currentGoal = Fixtures.goal(9_000)
    }
    await store.receive(.delegate(.loaded(seeded)))

    box.finishAll()
    await store.finish()

    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
    XCTAssertEqual(box.invocationCount, 1)
  }

  // MUTATION: edit does not persist, does not publish, or emits `loaded` —
  // each recorder/payload assertion fails independently. Recorder
  // assertions run AFTER the delegate receive (the save/publish runs are
  // concatenated before the delegate send); `currentGoal` is asserted via
  // the send mutation (landed state carries a stored `currentGoal`).
  func testTargetStepsChangedPersistsPublishesAndEmitsHistoryChanged() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
      box: box, saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.targetStepsChanged(8_000)) {
      $0.history = h2
      $0.currentGoal = Fixtures.goal(8_000)
    }
    await store.receive(.delegate(.historyChanged(h2)))
    XCTAssertEqual(saveCalls.value, [h2])
    XCTAssertEqual(publishCalls.value, [h2])

    await store.finish()
  }

  // MUTATION: dedupes no-change edits -> no delegate/save/publish. (Kept
  // deliberately: always-emit is the contract.)
  func testTargetStepsChangedWithSameValueStillPersistsPublishesAndEmits() async throws {
    let today8000 = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(today8000, currentGoal: Fixtures.goal(8_000)),
      box: box, saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.targetStepsChanged(8_000))
    await store.receive(.delegate(.historyChanged(today8000)))
    XCTAssertEqual(saveCalls.value, [today8000])
    XCTAssertEqual(publishCalls.value, [today8000])

    await store.finish()
  }

  // MUTATION: feature clamps (old behaviour: 0 -> 1) or accepts out-of-range
  // values instead of the `StepGoal` guard returning `.none`. Fresh store
  // per value; exhaustive send with empty mutation closure + finish pins
  // "no delegate, no state change".
  func testTargetStepsChangedRejectsOutOfRangeValues() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    for value in [0, 999, 50_001, -1] {
      let (saveCalls, publishCalls) = recorders()
      let box = AsyncStreamBox<GoalSyncEvent>()
      let store = makeStore(
        initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
        box: box, saveCalls: saveCalls, publishCalls: publishCalls)

      await store.send(.targetStepsChanged(value))
      await store.finish()

      XCTAssertEqual(store.state.history, h1, "value \(value) mutated history")
      XCTAssertEqual(store.state.currentGoal, Fixtures.goal(6_000))
      XCTAssertTrue(saveCalls.value.isEmpty, "value \(value) saved")
      XCTAssertTrue(publishCalls.value.isEmpty, "value \(value) published")
    }
  }

  // MUTATION: valid range shrinks (e.g. exclusive bounds) so 1000 or 50000
  // is rejected. Fresh store per boundary value.
  func testTargetStepsChangedValidBoundariesPersistPublishAndEmit() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    for value in [1_000, 50_000] {
      let expected = Fixtures.history([
        (Fixtures.day(2026, 5, 1), 6_000),
        (Fixtures.day(2026, 5, 20), value),
      ])
      let (saveCalls, publishCalls) = recorders()
      let box = AsyncStreamBox<GoalSyncEvent>()
      let store = makeStore(
        initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
        box: box, saveCalls: saveCalls, publishCalls: publishCalls)

      await store.send(.targetStepsChanged(value)) {
        $0.history = expected
        $0.currentGoal = Fixtures.goal(value)
      }
      await store.receive(.delegate(.historyChanged(expected)))
      XCTAssertEqual(saveCalls.value, [expected])
      XCTAssertEqual(publishCalls.value, [expected])

      await store.finish()
    }
  }

  // MUTATION: received history applied but not persisted, or not
  // republished, or emits `loaded`, or `currentGoal` not recomputed at the
  // injected now. (Normalization of the received value is Core's pin.)
  func testReceivedDifferentHistoryPersistsRepublishesAndEmits() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
      box: box, saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received(hNew))) {
      $0.history = hNew
      $0.currentGoal = Fixtures.goal(9_000)
    }
    await store.receive(.delegate(.historyChanged(hNew)))
    XCTAssertEqual(saveCalls.value, [hNew])
    XCTAssertEqual(publishCalls.value, [hNew])

    await store.finish()
  }

  // MUTATION: empty received history clears settings (history -> empty,
  // delegate emitted).
  func testReceivedEmptyHistoryIsNoOp() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
      box: box, saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received(GoalHistory())))
    await store.finish()

    XCTAssertEqual(store.state.history, h1)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
  }

  // MUTATION: the `history != state.history` guard is dropped (identical
  // received history would spuriously persist/publish/delegate). The
  // received value here is already a normalized `GoalHistory` (built via
  // `Fixtures.history`, whose init sorts/dedupes), so this pins the `!=`
  // guard in the reducer, not codec normalization.
  func testReceivedIdenticalHistoryIsNoOp() async throws {
    let h1 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    // Same normalized history, expressed with different order and a
    // duplicate day.
    let received = Fixtures.history([
      (Fixtures.day(2026, 5, 10), 9_000),
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    XCTAssertEqual(received, h1)
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(9_000)),
      box: box, saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received(received)))
    await store.finish()

    XCTAssertEqual(store.state.history, h1)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
  }

  // MUTATION: `.task` never subscribes to `events()` (receives time out),
  // subscribes but drops `.activated` (publish assertions), or maps events
  // to wrong actions.
  func testTaskForwardsSyncStreamEvents() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: h1, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task)
    await store.receive(.historyLoaded(h1)) {
      $0.history = h1
      $0.currentGoal = Fixtures.goal(6_000)
    }
    await store.receive(.delegate(.loaded(h1)))
    box.yield(.received(hNew))
    await store.receive(.syncEvent(.received(hNew))) {
      $0.history = hNew
      $0.currentGoal = Fixtures.goal(9_000)
    }
    await store.receive(.delegate(.historyChanged(hNew)))
    box.yield(.activated)
    await store.receive(.syncEvent(.activated))

    box.finishAll()
    await store.finish()

    XCTAssertEqual(publishCalls.value.last, hNew)
    XCTAssertEqual(publishCalls.value, [hNew, hNew])
    XCTAssertEqual(saveCalls.value, [hNew])
  }

  // MUTATION: `.activated` persists or emits a delegate instead of only
  // republishing the current history (stand-alone pin; the effect is
  // asserted after finish since no action follows it).
  func testSyncActivatedPublishesViaEffectWithoutSaveOrDelegate() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
      box: box, saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.activated))
    await store.finish()

    XCTAssertEqual(publishCalls.value, [h1])
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // MUTATION: missing `cancelInFlight` on `.syncEvents` → active 2, and the
  // double-yield produces two `.activated` publishes.
  func testTaskRepeatedDoesNotDuplicateSyncListener() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: h1, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.task)
    await store.receive(.historyLoaded(h1)) {
      $0.history = h1
      $0.currentGoal = Fixtures.goal(6_000)
    }
    await store.receive(.delegate(.loaded(h1)))
    XCTAssertEqual(box.invocationCount, 1)
    XCTAssertEqual(box.activeCount, 1)

    await store.send(.task)
    await store.receive(.historyLoaded(h1))
    await store.receive(.delegate(.loaded(h1)))
    XCTAssertEqual(box.invocationCount, 2)
    XCTAssertEqual(box.activeCount, 1)
    XCTAssertEqual(box.terminatedCount, 1)

    box.yield(.activated, to: 0)
    box.yield(.activated, to: 1)
    await store.receive(.syncEvent(.activated))

    box.finishAll()
    await store.finish()

    XCTAssertEqual(publishCalls.value, [h1])
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // MUTATION: `currentGoal` recomputed with wall-clock `Date()` instead of
  // the injected `@Dependency(\.date.now)` (Jan-15 now would resolve to the
  // Feb 9_000 snapshot with real today 2026-12-10).
  func testSyncReceivedRecomputesStoredCurrentGoalWithInjectedNow() async throws {
    let jan15Noon = try XCTUnwrap(
      Fixtures.utcCalendar.date(
        from: DateComponents(year: 2026, month: 1, day: 15, hour: 12)))
    let h1 = Fixtures.history([(Fixtures.day(2026, 1, 1), 6_000)])
    let received = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])
    let (saveCalls, publishCalls) = recorders()
    let box = AsyncStreamBox<GoalSyncEvent>()
    let store = makeStore(
      initialState: makeSettingsState(h1, currentGoal: Fixtures.goal(6_000)),
      now: jan15Noon, box: box,
      saveCalls: saveCalls, publishCalls: publishCalls)

    await store.send(.syncEvent(.received(received))) {
      $0.history = received
      $0.currentGoal = Fixtures.goal(6_000)
    }
    await store.receive(.delegate(.historyChanged(received)))
    XCTAssertEqual(store.state.currentGoal, Fixtures.goal(6_000))
    XCTAssertEqual(saveCalls.value, [received])
    XCTAssertEqual(publishCalls.value, [received])

    await store.finish()
  }
}
