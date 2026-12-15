import ComposableArchitecture
import XCTest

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
    await store.receive(.settings(.historyLoaded(h)))
  } else {
    await store.receive(.settings(.historyLoaded(h))) {
      $0.settings.history = h
      $0.settings.currentGoal = h.current(now: appNow, calendar: Fixtures.utcCalendar).goal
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
    .steps(.summariesLoaded([rawToday], start: appInitialStart, forceWidgetReload: true))
  ) {
    $0.steps.rawDays = [rawToday]
    $0.steps.days = [enrichedToday]
    $0.steps.today = enrichedToday
    $0.steps.isLoading = false
    $0.steps.lastUpdated = appNow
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
final class AppFeatureTests: XCTestCase {
  /// `.task` loads settings before the first refresh, including with preseeded settings.
  func testTaskLoadsSettingsBeforeFirstStepsRefresh() async throws {
    let rawToday = appRawDay(appToday, steps: 4_200)
    let enrichedToday = appDaily(appToday, steps: 4_200, goal: 9_000)
    let preseeded = AppFeature.State(
      settings: SettingsFeature.State(
        history: appStoredHistory, currentGoal: Fixtures.goal(9_000)))
    for isPreseeded in [false, true] {
      let initialState = isPreseeded ? preseeded : AppFeature.State()
      let recorders = AppRecorders()
      recorders.rawResult.withValue { $0 = [rawToday] }
      let store = makeAppStore(
        initialState: initialState, recorders: recorders, stored: appStoredHistory)
      await expectAppStartup(
        store, history: appStoredHistory, rawToday: rawToday, enrichedToday: enrichedToday,
        preseeded: isPreseeded)
      await finishAppStore(store, recorders: recorders)

      XCTAssertEqual(
        recorders.rawCalls.value, [AppRawCall(start: appInitialStart.date, end: appNow)])
      XCTAssertEqual(recorders.authCount.value, 1)
      XCTAssertTrue(recorders.storageSaveCalls.value.isEmpty)
      XCTAssertTrue(recorders.publishCalls.value.isEmpty)
      XCTAssertEqual(recorders.saveCalls.value, [appSave(enrichedToday)])
    }
  }

  /// Local edits and remote sync both forward historyChanged and re-enrich without refetch.
  func testHistoryChangedReenrichesStepsWithoutRefetch() async throws {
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

      XCTAssertEqual(recorders.rawCalls.value.count, 1)
      XCTAssertEqual(recorders.authCount.value, 1)
      XCTAssertEqual(store.state.steps.today.steps, 4_200)
      XCTAssertEqual(store.state.steps.today.goal, Fixtures.goal(path.goal))
      XCTAssertEqual(recorders.storageSaveCalls.value, [path.history])
      XCTAssertEqual(recorders.publishCalls.value, [path.history])
      XCTAssertEqual(recorders.saveCalls.value, [appSave(enrichedToday), appSave(reenriched)])
    }
  }

  /// Steps actions never save/publish settings or mutate settings state.
  func testStepsActionsDoNotTouchSettings() async throws {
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
      .steps(.summariesLoaded([rawToday], start: appInitialStart, forceWidgetReload: true))
    ) {
      $0.steps.isLoading = false
    }
    await finishAppStore(store, recorders: recorders)

    XCTAssertTrue(recorders.storageSaveCalls.value.isEmpty)
    XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    XCTAssertEqual(store.state.settings.history, appStoredHistory)
  }

  /// Goal history change recomputes fallback today when rawDays has no today entry.
  func testSettingsHistoryChangedRecomputesFallbackTodayWhenNoTodayInDays() async throws {
    let hOld = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 9_000),
    ])
    let rawYesterday = appRawDay(Fixtures.day(2026, 5, 19), steps: 3_000)
    let yesterdayEnriched = appDaily(Fixtures.day(2026, 5, 19), steps: 3_000, goal: 6_000)
    let fallbackToday = appDaily(appToday, steps: 0, goal: 9_000)
    var stepsState = StepsFeature.State(
      goalHistory: hOld, today: appDaily(appToday, steps: 0, goal: 6_000))
    stepsState.rawDays = [rawYesterday]
    stepsState.days = [yesterdayEnriched]
    stepsState.lastUpdated = appNow
    let recorders = AppRecorders()
    let store = makeAppStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(history: hOld, currentGoal: Fixtures.goal(6_000)),
        steps: stepsState),
      recorders: recorders,
      stored: hOld)

    await store.send(.settings(.targetStepsChanged(9_000))) {
      $0.settings.history = hNew
      $0.settings.currentGoal = Fixtures.goal(9_000)
    }
    await store.receive(.settings(.delegate(.historyChanged(hNew))))
    await store.receive(.steps(.goalHistoryChanged(hNew))) {
      $0.steps.goalHistory = hNew
      $0.steps.today = fallbackToday
      $0.steps.lastWidgetReload = appNow
    }
    await finishAppStore(store, recorders: recorders)

    XCTAssertFalse(store.state.steps.isLoading)
    XCTAssertEqual(store.state.steps.rawDays, [rawYesterday])
    XCTAssertEqual(store.state.steps.days, [yesterdayEnriched])
    XCTAssertTrue(recorders.rawCalls.value.isEmpty)
    XCTAssertEqual(recorders.authCount.value, 0)
    XCTAssertEqual(recorders.storageSaveCalls.value, [hNew])
    XCTAssertEqual(recorders.publishCalls.value, [hNew])
    XCTAssertEqual(recorders.saveCalls.value, [appSave(fallbackToday)])
  }
}
