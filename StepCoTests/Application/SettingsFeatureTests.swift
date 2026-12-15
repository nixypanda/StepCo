import ComposableArchitecture
import XCTest

@testable import StepCo

private let settingsNow = Fixtures.now

private final class SettingsRecorders: @unchecked Sendable {
  let saveCalls = LockIsolated<[GoalHistory]>([])
  let publishCalls = LockIsolated<[GoalHistory]>([])
  let box = AsyncStreamBox<GoalSyncEvent>()
}

@MainActor
private func makeSettingsStore(
  initialState: SettingsFeature.State,
  loadResult: GoalHistory = GoalHistory(),
  now: Date = settingsNow,
  recorders: SettingsRecorders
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
      recorders.saveCalls.withValue { $0.append(history) }
    }
    dependencies.settingsSync.events = { recorders.box.make() }
    dependencies.settingsSync.publish = { history in
      recorders.publishCalls.withValue { $0.append(history) }
    }
  }
}

private func settingsState(_ history: GoalHistory, goal: Int) -> SettingsFeature.State {
  SettingsFeature.State(history: history, currentGoal: Fixtures.goal(goal))
}

@MainActor
private func expectSettingsTaskLoad(
  _ store: TestStoreOf<SettingsFeature>,
  loaded h: GoalHistory,
  changesHistory: Bool = true
) async {
  await store.send(.task)
  if changesHistory {
    await store.receive(.historyLoaded(h)) {
      $0.history = h
      $0.currentGoal = h.current(now: settingsNow, calendar: Fixtures.utcCalendar).goal
    }
  } else {
    await store.receive(.historyLoaded(h))
  }
  await store.receive(.delegate(.loaded(h)))
}

@MainActor
final class SettingsFeatureTests: XCTestCase {
  /// `.task` reloads storage, emits `.loaded`, and subscribes to sync without saving/publishing.
  func testTaskEmitsLoadedForSeededHistoryWithoutSavingOrPublishing() async throws {
    let seeded = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: seeded, recorders: recorders)
    await expectSettingsTaskLoad(store, loaded: seeded)
    recorders.box.finishAll()
    await store.finish()

    XCTAssertTrue(recorders.saveCalls.value.isEmpty)
    XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    XCTAssertEqual(recorders.box.invocationCount, 1)
  }

  /// Valid target changes (including same-value and boundaries) persist, publish, and emit historyChanged.
  func testTargetStepsChangedPersistsPublishesAndEmitsHistoryChanged() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let sameDay = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    typealias Case = (
      initial: GoalHistory, initialGoal: Int, value: Int,
      expected: GoalHistory, expectedGoal: Int
    )
    let cases: [Case] = [
      (
        h1, 6_000, 8_000,
        Fixtures.history([
          (Fixtures.day(2026, 5, 1), 6_000), (Fixtures.day(2026, 5, 20), 8_000),
        ]), 8_000
      ),
      (sameDay, 8_000, 8_000, sameDay, 8_000),
      (
        h1, 6_000, 1_000,
        Fixtures.history([
          (Fixtures.day(2026, 5, 1), 6_000), (Fixtures.day(2026, 5, 20), 1_000),
        ]), 1_000
      ),
      (
        h1, 6_000, 50_000,
        Fixtures.history([
          (Fixtures.day(2026, 5, 1), 6_000), (Fixtures.day(2026, 5, 20), 50_000),
        ]), 50_000
      ),
    ]
    for item in cases {
      let recorders = SettingsRecorders()
      let store = makeSettingsStore(
        initialState: settingsState(item.initial, goal: item.initialGoal), recorders: recorders)
      if item.expected == item.initial && item.expectedGoal == item.initialGoal {
        await store.send(.targetStepsChanged(item.value))
      } else {
        await store.send(.targetStepsChanged(item.value)) {
          $0.history = item.expected
          $0.currentGoal = Fixtures.goal(item.expectedGoal)
        }
      }
      await store.receive(.delegate(.historyChanged(item.expected)))
      XCTAssertEqual(recorders.saveCalls.value, [item.expected])
      XCTAssertEqual(recorders.publishCalls.value, [item.expected])
      await store.finish()
    }
  }

  /// Out-of-range target steps are rejected without state change, save, publish, or delegate.
  func testTargetStepsChangedRejectsOutOfRangeValues() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    for value in [0, 999, 50_001, -1] {
      let recorders = SettingsRecorders()
      let store = makeSettingsStore(
        initialState: settingsState(h1, goal: 6_000), recorders: recorders)
      await store.send(.targetStepsChanged(value))
      await store.finish()

      XCTAssertEqual(store.state.history, h1, "value \(value) mutated history")
      XCTAssertEqual(store.state.currentGoal, Fixtures.goal(6_000))
      XCTAssertTrue(recorders.saveCalls.value.isEmpty, "value \(value) saved")
      XCTAssertTrue(recorders.publishCalls.value.isEmpty, "value \(value) published")
    }
  }

  /// Received history persists, republishes, emits historyChanged, and recomputes currentGoal.
  func testReceivedDifferentHistoryPersistsRepublishesAndEmits() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: settingsState(h1, goal: 6_000), recorders: recorders)

    await store.send(.syncEvent(.received(hNew))) {
      $0.history = hNew
      $0.currentGoal = Fixtures.goal(9_000)
    }
    await store.receive(.delegate(.historyChanged(hNew)))
    XCTAssertEqual(recorders.saveCalls.value, [hNew])
    XCTAssertEqual(recorders.publishCalls.value, [hNew])
    await store.finish()
  }

  /// Empty or already-current received history is a no-op.
  func testReceivedEmptyOrIdenticalHistoryIsNoOp() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let multi = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let reordered = Fixtures.history([
      (Fixtures.day(2026, 5, 10), 9_000),
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    XCTAssertEqual(reordered, multi)
    let cases: [(history: GoalHistory, goal: Int, received: GoalHistory)] = [
      (h1, 6_000, GoalHistory()),
      (multi, 9_000, reordered),
    ]
    for item in cases {
      let recorders = SettingsRecorders()
      let store = makeSettingsStore(
        initialState: settingsState(item.history, goal: item.goal), recorders: recorders)
      await store.send(.syncEvent(.received(item.received)))
      await store.finish()

      XCTAssertEqual(store.state.history, item.history)
      XCTAssertTrue(recorders.saveCalls.value.isEmpty)
      XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    }
  }

  /// `.task` forwards sync events: received applies, activated publishes without saving/delegating.
  func testTaskForwardsSyncStreamEvents() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: h1, recorders: recorders)
    await expectSettingsTaskLoad(store, loaded: h1)

    recorders.box.yield(.received(hNew))
    await store.receive(.syncEvent(.received(hNew))) {
      $0.history = hNew
      $0.currentGoal = Fixtures.goal(9_000)
    }
    await store.receive(.delegate(.historyChanged(hNew)))
    recorders.box.yield(.activated)
    await store.receive(.syncEvent(.activated))

    recorders.box.finishAll()
    await store.finish()

    XCTAssertEqual(recorders.publishCalls.value.last, hNew)
    XCTAssertEqual(recorders.publishCalls.value, [hNew, hNew])
    XCTAssertEqual(recorders.saveCalls.value, [hNew])
  }

  /// `.activated` only republishes current history via effect.
  func testSyncActivatedPublishesViaEffectWithoutSaveOrDelegate() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: settingsState(h1, goal: 6_000), recorders: recorders)
    await store.send(.syncEvent(.activated))
    await store.finish()

    XCTAssertEqual(recorders.publishCalls.value, [h1])
    XCTAssertTrue(recorders.saveCalls.value.isEmpty)
  }

  /// Repeated `.task` cancels the prior sync listener.
  func testTaskRepeatedDoesNotDuplicateSyncListener() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: h1, recorders: recorders)
    await expectSettingsTaskLoad(store, loaded: h1)
    XCTAssertEqual(recorders.box.invocationCount, 1)
    XCTAssertEqual(recorders.box.activeCount, 1)

    await expectSettingsTaskLoad(store, loaded: h1, changesHistory: false)
    XCTAssertEqual(recorders.box.invocationCount, 2)
    XCTAssertEqual(recorders.box.activeCount, 1)
    XCTAssertEqual(recorders.box.terminatedCount, 1)

    recorders.box.yield(.activated, to: 0)
    recorders.box.yield(.activated, to: 1)
    await store.receive(.syncEvent(.activated))

    recorders.box.finishAll()
    await store.finish()

    XCTAssertEqual(recorders.publishCalls.value, [h1])
    XCTAssertTrue(recorders.saveCalls.value.isEmpty)
  }

  /// Received history recomputes currentGoal with the injected now, not wall-clock time.
  func testSyncReceivedRecomputesStoredCurrentGoalWithInjectedNow() async throws {
    let jan15Noon = try XCTUnwrap(
      Fixtures.utcCalendar.date(
        from: DateComponents(year: 2026, month: 1, day: 15, hour: 12)))
    let h1 = Fixtures.history([(Fixtures.day(2026, 1, 1), 6_000)])
    let received = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 6_000),
      (Fixtures.day(2026, 2, 1), 9_000),
    ])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: settingsState(h1, goal: 6_000),
      now: jan15Noon, recorders: recorders)

    await store.send(.syncEvent(.received(received))) {
      $0.history = received
      $0.currentGoal = Fixtures.goal(6_000)
    }
    await store.receive(.delegate(.historyChanged(received)))
    XCTAssertEqual(store.state.currentGoal, Fixtures.goal(6_000))
    XCTAssertEqual(recorders.saveCalls.value, [received])
    XCTAssertEqual(recorders.publishCalls.value, [received])
    await store.finish()
  }
}
