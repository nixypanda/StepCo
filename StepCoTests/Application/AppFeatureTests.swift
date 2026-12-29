import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

private struct AppRawCall: Equatable {
  let start: Date
  let end: Date
}

private struct AppSaveCall: Equatable {
  let snapshot: CachedStepSnapshot
  let reloadWidgets: Bool
}

private final class AppRecorders: @unchecked Sendable {
  let authCount = LockIsolated(0)
  let rawCalls = LockIsolated<[AppRawCall]>([])
  let saveCalls = LockIsolated<[AppSaveCall]>([])
  let storageSaveCalls = LockIsolated<[GoalHistory]>([])
  let publishCalls = LockIsolated<[GoalHistory]>([])
  let rawResult = LockIsolated<[RawDailyActivity]>([])
  let observeBox = ThrowingVoidStreamBox()
  let syncBox = AsyncStreamBox<GoalSyncEvent>()
}

private let appNow = Fixtures.now
private let appInitialStart = Fixtures.day(2025, 5, 1)
private let appToday = Fixtures.day(2026, 5, 20)
private let appStoredHistory = Fixtures.history([
  (Fixtures.day(2026, 5, 1), 6_000),
  (Fixtures.day(2026, 5, 10), 9_000),
])

private func appRawDay(_ day: CalendarDay, steps: Int) -> RawDailyActivity {
  RawDailyActivity(day: day, steps: steps, distanceKilometers: Double(steps) * 0.00075)
}

private func appDaily(_ day: CalendarDay, steps: Int, goal: Int) -> DailyActivity {
  DailyActivity(
    day: day, steps: steps, distanceKilometers: Double(steps) * 0.00075,
    goal: Fixtures.goal(goal))
}

private func appSave(_ today: DailyActivity) -> AppSaveCall {
  AppSaveCall(snapshot: CachedStepSnapshot(updatedAt: appNow, today: today), reloadWidgets: true)
}

@MainActor
private func makeAppStore(
  initialState: AppFeature.State = AppFeature.State(),
  recorders: AppRecorders,
  stored: GoalHistory
) -> TestStoreOf<AppFeature> {
  TestStore(initialState: initialState) {
    AppFeature()
  } withDependencies: { dependencies in
    dependencies.calendar = Fixtures.utcCalendar
    dependencies.date.now = appNow
    dependencies.settingsStorage.load = { stored }
    dependencies.settingsStorage.save = { history in
      recorders.storageSaveCalls.withValue { $0.append(history) }
    }
    dependencies.settingsSync.events = { recorders.syncBox.make() }
    dependencies.settingsSync.publish = { history in
      recorders.publishCalls.withValue { $0.append(history) }
    }
    dependencies.activity.requestAuthorization = {
      recorders.authCount.withValue { $0 += 1 }
    }
    dependencies.activity.rawSummaries = { start, end in
      recorders.rawCalls.withValue { $0.append(AppRawCall(start: start, end: end)) }
      return recorders.rawResult.value
    }
    dependencies.activity.observeChanges = { recorders.observeBox.make() }
    let today = CalendarDay(dependencies.date.now, calendar: Fixtures.utcCalendar)
    dependencies.celebration.lastCelebratedDay = { today }
    dependencies.snapshotCache.save = { snapshot, reloadWidgets in
      recorders.saveCalls.withValue {
        $0.append(AppSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
      }
    }
  }
}

@MainActor
private func finishAppStore(_ store: TestStoreOf<AppFeature>, recorders: AppRecorders) async {
  recorders.observeBox.finishAll()
  recorders.syncBox.finishAll()
  await store.finish()
}

/// Exhaustive startup: `.task` → settings load → steps goal history + task → summaries.
@MainActor
private func expectAppStartup(
  _ store: TestStoreOf<AppFeature>,
  history h: GoalHistory,
  rawToday: RawDailyActivity,
  enrichedToday: DailyActivity,
  preseeded: Bool = false
) async {
  await store.send(.task)
  await store.receive(.settings(.task))
  if preseeded {
    await store.receive(.settings(.historyLoaded(h))) { $0.settings.today = Fixtures.goalDay }
  } else {
    await store.receive(.settings(.historyLoaded(h))) {
      $0.settings.history = h
      $0.settings.currentGoal = h.current(now: appNow, calendar: Fixtures.utcCalendar).goal
      $0.settings.today = Fixtures.goalDay
    }
  }
  await store.receive(.settings(.delegate(.loaded(h))))
  await store.receive(.steps(.goalHistoryLoaded(h))) {
    $0.steps.goalHistory = h
    $0.steps.today = DailyActivity(
      day: appToday,
      steps: 0,
      distanceKilometers: 0,
      goal: h.current(now: appNow, calendar: Fixtures.utcCalendar).goal)
  }
  await store.receive(.steps(.task)) {
    $0.steps.isLoading = true
    $0.steps.error = nil
  }
  await store.receive(
    .steps(
      .summariesLoaded(
        [rawToday], start: appInitialStart, asOf: Fixtures.today, forceWidgetReload: true))
  ) {
    $0.steps.rawDays = [rawToday]
    $0.steps.days = [enrichedToday]
    $0.steps.today = enrichedToday
    $0.steps.isLoading = false
    $0.steps.isObserving = true
    $0.steps.lastUpdated = appNow
    $0.steps.loadedDay = appToday
    $0.steps.historyStartDate = appInitialStart
    $0.steps.lastWidgetReload = appNow
  }
}

@MainActor
private func makeLoadedAppStore(
  recorders: AppRecorders,
  rawToday: RawDailyActivity,
  enrichedToday: DailyActivity
) async -> TestStoreOf<AppFeature> {
  let store = makeAppStore(recorders: recorders, stored: appStoredHistory)
  await expectAppStartup(
    store, history: appStoredHistory, rawToday: rawToday, enrichedToday: enrichedToday)
  return store
}

@MainActor
private func expectGoalHistoryChanged(
  _ store: TestStoreOf<AppFeature>,
  to h: GoalHistory,
  reenrichedToday: DailyActivity
) async {
  await store.receive(.steps(.goalHistoryChanged(h))) {
    $0.steps.goalHistory = h
    $0.steps.days = [reenrichedToday]
    $0.steps.today = reenrichedToday
    $0.steps.lastWidgetReload = appNow
  }
}

@MainActor
struct AppFeatureTests {
  /// `.task` loads settings before the first refresh, including with preseeded settings.
  @Test("Task loads settings before first steps refresh", arguments: [false, true])
  func taskLoadsSettingsBeforeFirstStepsRefresh(isPreseeded: Bool) async throws {
    let rawToday = appRawDay(appToday, steps: 4_200)
    let enrichedToday = appDaily(appToday, steps: 4_200, goal: 9_000)
    let preseeded = AppFeature.State(
      settings: SettingsFeature.State(
        history: appStoredHistory, currentGoal: Fixtures.goal(9_000)))
    let initialState = isPreseeded ? preseeded : AppFeature.State()
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }
    let store = makeAppStore(
      initialState: initialState, recorders: recorders, stored: appStoredHistory)
    await expectAppStartup(
      store, history: appStoredHistory, rawToday: rawToday, enrichedToday: enrichedToday,
      preseeded: isPreseeded)
    await finishAppStore(store, recorders: recorders)

    #expect(
      recorders.rawCalls.value == [AppRawCall(start: appInitialStart.date, end: appNow)])
    #expect(recorders.authCount.value == 1)
    #expect(recorders.storageSaveCalls.value.isEmpty)
    #expect(recorders.publishCalls.value.isEmpty)
    #expect(recorders.saveCalls.value == [appSave(enrichedToday)])
  }

  /// Local edits and remote sync both forward historyChanged and re-enrich without refetch.
  @Test
  func historyChangedReenrichesStepsWithoutRefetch() async throws {
    let rawToday = appRawDay(appToday, steps: 4_200)
    let enrichedToday = appDaily(appToday, steps: 4_200, goal: 9_000)
    let paths: [(history: GoalHistory, goal: Int, remote: Bool)] = [
      (
        Fixtures.history([
          (Fixtures.day(2026, 5, 1), 6_000),
          (Fixtures.day(2026, 5, 10), 9_000),
          (Fixtures.day(2026, 5, 20), 8_000),
        ]), 8_000, false
      ),
      (
        Fixtures.history([
          (Fixtures.day(2026, 5, 1), 6_000),
          (Fixtures.day(2026, 5, 15), 7_000),
        ]), 7_000, true
      ),
    ]
    for path in paths {
      let recorders = AppRecorders()
      recorders.rawResult.withValue { $0 = [rawToday] }
      let store = await makeLoadedAppStore(
        recorders: recorders, rawToday: rawToday, enrichedToday: enrichedToday)
      let reenriched = appDaily(appToday, steps: 4_200, goal: path.goal)
      if path.remote {
        recorders.syncBox.yield(.received(path.history))
        await store.receive(.settings(.syncEvent(.received(path.history)))) {
          $0.settings.history = path.history
          $0.settings.currentGoal = Fixtures.goal(path.goal)
        }
      } else {
        await store.send(.settings(.targetStepsChanged(path.goal))) {
          $0.settings.history = path.history
          $0.settings.currentGoal = Fixtures.goal(path.goal)
        }
      }
      await store.receive(.settings(.delegate(.historyChanged(path.history))))
      await expectGoalHistoryChanged(store, to: path.history, reenrichedToday: reenriched)
      await finishAppStore(store, recorders: recorders)

      #expect(recorders.rawCalls.value.count == 1)
      #expect(recorders.authCount.value == 1)
      #expect(store.state.steps.today.steps == 4_200)
      #expect(store.state.steps.today.goal == Fixtures.goal(path.goal))
      #expect(recorders.storageSaveCalls.value == [path.history])
      #expect(recorders.publishCalls.value == [path.history])
      #expect(recorders.saveCalls.value == [appSave(enrichedToday), appSave(reenriched)])
    }
  }

  /// Steps actions never save/publish settings or mutate settings state.
  @Test
  func stepsActionsDoNotTouchSettings() async throws {
    let rawToday = appRawDay(appToday, steps: 4_200)
    let enrichedToday = appDaily(appToday, steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }
    let store = await makeLoadedAppStore(
      recorders: recorders, rawToday: rawToday, enrichedToday: enrichedToday)
    recorders.storageSaveCalls.withValue { $0 = [] }
    recorders.publishCalls.withValue { $0 = [] }

    await store.send(.steps(.refreshTapped)) { $0.steps.isLoading = true }
    await store.receive(
      .steps(
        .summariesLoaded(
          [rawToday], start: appInitialStart, asOf: Fixtures.today, forceWidgetReload: true))
    ) {
      $0.steps.isLoading = false
    }
    await finishAppStore(store, recorders: recorders)

    #expect(recorders.storageSaveCalls.value.isEmpty)
    #expect(recorders.publishCalls.value.isEmpty)
    #expect(store.state.settings.history == appStoredHistory)
  }
}
