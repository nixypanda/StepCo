import ComposableArchitecture
import Foundation
import Testing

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
  var state = SettingsFeature.State(history: history, currentGoal: Fixtures.goal(goal))
  state.today = Fixtures.goalDay
  return state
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
      $0.today = Fixtures.goalDay
    }
  } else {
    await store.receive(.historyLoaded(h))
  }
  await store.receive(.delegate(.loaded(h)))
}

@MainActor
struct SettingsFeatureTests {
  /// `.task` reloads storage, emits `.loaded`, and subscribes to sync without saving/publishing.
  @Test
  func taskEmitsLoadedForSeededHistoryWithoutSavingOrPublishing() async throws {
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

    #expect(recorders.saveCalls.value.isEmpty)
    #expect(recorders.publishCalls.value.isEmpty)
    #expect(recorders.box.invocationCount == 1)
  }

  /// Valid target changes (including same-value and boundaries) persist, publish, and emit historyChanged.
  @Test
  func targetStepsChangedPersistsPublishesAndEmitsHistoryChanged() async throws {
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
      #expect(recorders.saveCalls.value == [item.expected])
      #expect(recorders.publishCalls.value == [item.expected])
      await store.finish()
    }
  }

  /// Out-of-range target steps are rejected without state change, save, publish, or delegate.
  @Test("Target steps changed rejects out-of-range values", arguments: [0, 999, 50_001, -1])
  func targetStepsChangedRejectsOutOfRangeValues(value: Int) async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: settingsState(h1, goal: 6_000), recorders: recorders)
    await store.send(.targetStepsChanged(value))
    await store.finish()

    #expect(store.state.history == h1, "value \(value) mutated history")
    #expect(store.state.currentGoal == Fixtures.goal(6_000))
    #expect(recorders.saveCalls.value.isEmpty, "value \(value) saved")
    #expect(recorders.publishCalls.value.isEmpty, "value \(value) published")
  }

  /// Received history persists, republishes, emits historyChanged, and recomputes currentGoal.
  @Test
  func receivedDifferentHistoryPersistsRepublishesAndEmits() async throws {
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
    #expect(recorders.saveCalls.value == [hNew])
    #expect(recorders.publishCalls.value == [hNew])
    await store.finish()
  }

  /// Empty or already-current received history is a no-op.
  @Test
  func receivedEmptyOrIdenticalHistoryIsNoOp() async throws {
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
    #expect(reordered == multi)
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

      #expect(store.state.history == item.history)
      #expect(recorders.saveCalls.value.isEmpty)
      #expect(recorders.publishCalls.value.isEmpty)
    }
  }

  /// `.task` forwards sync events: received applies; activated republishes without save or delegate.
  @Test
  func taskForwardsSyncStreamEvents() async throws {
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

    #expect(recorders.publishCalls.value == [hNew, hNew])
    #expect(recorders.saveCalls.value == [hNew])
  }

  /// Repeated `.task` cancels the prior sync listener.
  @Test
  func taskRepeatedDoesNotDuplicateSyncListener() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let recorders = SettingsRecorders()
    let store = makeSettingsStore(
      initialState: SettingsFeature.State(history: GoalHistory()),
      loadResult: h1, recorders: recorders)
    await expectSettingsTaskLoad(store, loaded: h1)
    #expect(recorders.box.invocationCount == 1)
    #expect(recorders.box.activeCount == 1)

    await expectSettingsTaskLoad(store, loaded: h1, changesHistory: false)
    #expect(recorders.box.invocationCount == 2)
    #expect(recorders.box.activeCount == 1)
    #expect(recorders.box.terminatedCount == 1)

    recorders.box.yield(.activated, to: 0)
    recorders.box.yield(.activated, to: 1)
    await store.receive(.syncEvent(.activated))

    recorders.box.finishAll()
    await store.finish()

    #expect(recorders.publishCalls.value == [h1])
    #expect(recorders.saveCalls.value.isEmpty)
  }

  /// Received history recomputes currentGoal with the injected now, not wall-clock time.
  @Test
  func syncReceivedRecomputesStoredCurrentGoalWithInjectedNow() async throws {
    let jan15Noon = try #require(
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
      $0.today = GoalDay("2026-01-15")
    }
    await store.receive(.delegate(.historyChanged(received)))
    #expect(store.state.currentGoal == Fixtures.goal(6_000))
    #expect(recorders.saveCalls.value == [received])
    #expect(recorders.publishCalls.value == [received])
    await store.finish()
  }
}
