import ComposableArchitecture
import XCTest

@testable import StepCo

/// App-level glue tests for `AppFeature` (Application), exhaustive.
///
/// Landed deltas vs the old suite: the activity client returns
/// `[RawDailyActivity]` (no history capture — enrichment is done in
/// `StepsFeature` via `GoalApplicator`), settings load routes through
/// `.historyLoaded`, and — deliberate semantics change — goal changes do NOT
/// refetch: `historyChanged` maps to `.steps(.goalHistoryChanged)` which
/// re-enriches retained raw days and saves a forced widget snapshot.
///
/// Stream boxes come from `StepCoTests/Support` (`ThrowingVoidStreamBox`,
/// `AsyncStreamBox`); the recorders below are local to this file.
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

/// MUTATION (file-wide): glue sends `.steps(.task)` before
/// `.steps(.goalHistoryLoaded)`, refreshes on `loaded` beyond the single
/// concatenated task, maps `historyChanged` to a refetch/`goalHistoryLoaded`,
/// or drops `historyChanged` — each is caught by the exhaustive receive
/// order and the exact recorder arrays below.
@MainActor
final class AppFeatureTests: XCTestCase {
  private var now: Date { Fixtures.now }

  private var initialStartDay: CalendarDay { Fixtures.day(2025, 5, 1) }

  private func rawDay(_ day: CalendarDay, steps: Int) -> RawDailyActivity {
    RawDailyActivity(
      day: day, steps: steps, distanceKilometers: Double(steps) * 0.00075)
  }

  private func daily(_ day: CalendarDay, steps: Int, goal: Int) -> DailyActivity {
    DailyActivity(
      day: day,
      steps: steps,
      distanceKilometers: Double(steps) * 0.00075,
      goal: Fixtures.goal(goal))
  }

  private func makeSettingsState(
    _ history: GoalHistory,
    currentGoal: StepGoal
  ) -> SettingsFeature.State {
    SettingsFeature.State(history: history, currentGoal: currentGoal)
  }

  private func makeAppStore(
    initialState: AppFeature.State = AppFeature.State(),
    recorders: AppRecorders,
    stored: GoalHistory
  ) -> TestStoreOf<AppFeature> {
    let now = self.now
    return TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = Fixtures.utcCalendar
      dependencies.date.now = now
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
        recorders.rawCalls.withValue {
          $0.append(AppRawCall(start: start, end: end))
        }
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

  private func finishAppStore(
    _ store: TestStoreOf<AppFeature>,
    recorders: AppRecorders
  ) async {
    recorders.observeBox.finishAll()
    recorders.syncBox.finishAll()
    await store.finish()
  }

  /// Startup sequence shared by several tests (exhaustive; no exhaustivity
  /// override): `.task` → settings load → `.loaded(h)` → steps goal-history
  /// load + task → enriched summaries. `enrichedToday` is `rawToday`
  /// enriched by `hStored`.
  private func makeLoadedStore(
    recorders: AppRecorders,
    hStored: GoalHistory,
    rawToday: RawDailyActivity,
    enrichedToday: DailyActivity
  ) async -> TestStoreOf<AppFeature> {
    let now = self.now
    let initialStart = initialStartDay
    let store = makeAppStore(recorders: recorders, stored: hStored)

    await store.send(.task)
    await store.receive(.settings(.task))
    await store.receive(.settings(.historyLoaded(hStored))) {
      $0.settings.history = hStored
      $0.settings.currentGoal =
        hStored.current(now: now, calendar: Fixtures.utcCalendar).goal
    }
    await store.receive(.settings(.delegate(.loaded(hStored))))
    await store.receive(.steps(.goalHistoryLoaded(hStored))) {
      $0.steps.goalHistory = hStored
      $0.steps.today = DailyActivity(
        day: Fixtures.day(2026, 5, 20),
        steps: 0,
        distanceKilometers: 0,
        goal: hStored.current(now: now, calendar: Fixtures.utcCalendar).goal)
    }
    await store.receive(.steps(.task)) {
      $0.steps.isLoading = true
      $0.steps.error = nil
    }
    await store.receive(
      .steps(.summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true))
    ) {
      $0.steps.rawDays = [rawToday]
      $0.steps.days = [enrichedToday]
      $0.steps.today = enrichedToday
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now
      $0.steps.historyStartDate = initialStart
      $0.steps.lastWidgetReload = now
    }
    return store
  }

  // MUTATION: glue sends `.steps(.task)` before/concurrently instead of
  // concatenated after `.steps(.goalHistoryLoaded)` (first fetch would
  // enrich with the empty history — today goal 5000 — caught by the
  // enriched-today goal and the exact receive order).
  func testTaskLoadsSettingsBeforeFirstStepsRefresh() async throws {
    let hStored = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let rawToday = rawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }

    let store = await makeLoadedStore(
      recorders: recorders,
      hStored: hStored,
      rawToday: rawToday,
      enrichedToday: enrichedToday)

    await finishAppStore(store, recorders: recorders)

    XCTAssertEqual(
      recorders.rawCalls.value,
      [AppRawCall(start: initialStartDay.date, end: now)])
    XCTAssertEqual(recorders.authCount.value, 1)
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: enrichedToday),
          reloadWidgets: true)
      ])
  }

  // INVERTED vs the old suite (landed semantics): a local goal edit does NOT
  // refetch. `historyChanged` maps to `.steps(.goalHistoryChanged)`, which
  // re-enriches the retained raw days (steps unchanged, goal updated) and
  // saves a forced widget snapshot. Exhaustive receives prove no
  // `.steps(.task)`/`summariesLoaded` follows; `rawCalls` staying at 1 pins
  // "no refetch" directly.
  func testSettingsHistoryChangedReenrichesStepsWithoutRefetch() async throws {
    let now = self.now
    let hStored = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])
    let rawToday = rawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 9_000)
    let reenrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 8_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }

    let store = await makeLoadedStore(
      recorders: recorders,
      hStored: hStored,
      rawToday: rawToday,
      enrichedToday: enrichedToday)

    await store.send(.settings(.targetStepsChanged(8_000))) {
      $0.settings.history = hNew
      $0.settings.currentGoal = Fixtures.goal(8_000)
    }
    await store.receive(.settings(.delegate(.historyChanged(hNew))))
    await store.receive(.steps(.goalHistoryChanged(hNew))) {
      $0.steps.goalHistory = hNew
      $0.steps.days = [reenrichedToday]
      $0.steps.today = reenrichedToday
      $0.steps.lastWidgetReload = now
    }
    // No further receives: exhaustive mode + finish() fail on any stray
    // `.steps(.task)` / `.summariesLoaded`.

    await finishAppStore(store, recorders: recorders)

    XCTAssertEqual(recorders.rawCalls.value.count, 1)
    XCTAssertEqual(recorders.authCount.value, 1)
    XCTAssertEqual(store.state.steps.today.steps, 4_200)
    XCTAssertEqual(store.state.steps.today.goal, Fixtures.goal(8_000))
    XCTAssertEqual(recorders.storageSaveCalls.value, [hNew])
    XCTAssertEqual(recorders.publishCalls.value, [hNew])
    // Landed: `goalHistoryChanged` saves a forced snapshot (R-1) — exactly
    // one additional save, carrying the re-enriched today.
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: enrichedToday),
          reloadWidgets: true),
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: reenrichedToday),
          reloadWidgets: true),
      ])
  }

  // MUTATION: glue refreshes on `loaded` in addition to the concatenated
  // `.task` (rawCalls == 2), or fetches before `goalHistoryLoaded` lands.
  func testLoadedDelegateDoesNotItselfRefreshSteps() async throws {
    let hStored = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let rawToday = rawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }

    let store = await makeLoadedStore(
      recorders: recorders,
      hStored: hStored,
      rawToday: rawToday,
      enrichedToday: enrichedToday)

    await finishAppStore(store, recorders: recorders)

    XCTAssertEqual(recorders.rawCalls.value.count, 1)
    XCTAssertEqual(
      recorders.rawCalls.value,
      [AppRawCall(start: initialStartDay.date, end: now)])
  }

  // INVERTED vs the old suite (landed semantics, see the local-edit test):
  // a remote sync change flows sync → settings → delegate.changed →
  // `.steps(.goalHistoryChanged)` re-enrichment with NO refetch, plus a
  // forced snapshot save per landed `goalHistoryChanged`.
  func testRemoteSyncHistoryReenrichesStepsWithoutRefetch() async throws {
    let now = self.now
    let hStored = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let hRemote = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 15), 7_000),
    ])
    let rawToday = rawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 9_000)
    let reenrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 7_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }

    let store = await makeLoadedStore(
      recorders: recorders,
      hStored: hStored,
      rawToday: rawToday,
      enrichedToday: enrichedToday)

    recorders.syncBox.yield(.received(hRemote))

    await store.receive(.settings(.syncEvent(.received(hRemote)))) {
      $0.settings.history = hRemote
      $0.settings.currentGoal = Fixtures.goal(7_000)
    }
    await store.receive(.settings(.delegate(.historyChanged(hRemote))))
    await store.receive(.steps(.goalHistoryChanged(hRemote))) {
      $0.steps.goalHistory = hRemote
      $0.steps.days = [reenrichedToday]
      $0.steps.today = reenrichedToday
      $0.steps.lastWidgetReload = now
    }

    await finishAppStore(store, recorders: recorders)

    XCTAssertEqual(recorders.rawCalls.value.count, 1)
    XCTAssertEqual(recorders.storageSaveCalls.value, [hRemote])
    XCTAssertEqual(recorders.publishCalls.value, [hRemote])
    XCTAssertEqual(store.state.steps.today.goal, Fixtures.goal(7_000))
    XCTAssertEqual(store.state.steps.today.steps, 4_200)
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: enrichedToday),
          reloadWidgets: true),
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: reenrichedToday),
          reloadWidgets: true),
      ])
  }

  // MUTATION: glue loops steps→settings (e.g. republishes settings on every
  // steps load).
  func testStepsActionsDoNotTouchSettings() async throws {
    let hStored = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let rawToday = rawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }

    let store = await makeLoadedStore(
      recorders: recorders,
      hStored: hStored,
      rawToday: rawToday,
      enrichedToday: enrichedToday)

    recorders.storageSaveCalls.withValue { $0 = [] }
    recorders.publishCalls.withValue { $0 = [] }

    await store.send(.steps(.refreshTapped)) {
      $0.steps.isLoading = true
    }
    await store.receive(
      .steps(.summariesLoaded([rawToday], start: initialStartDay, forceWidgetReload: true))
    ) {
      $0.steps.isLoading = false
    }

    await finishAppStore(store, recorders: recorders)

    XCTAssertTrue(recorders.storageSaveCalls.value.isEmpty)
    XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    XCTAssertEqual(store.state.settings.history, hStored)
  }

  // MUTATION: steps `goalHistoryChanged` does not recompute the fallback
  // `today` from the new history when `rawDays` contains no today entry —
  // here with NO fetch in this test (landed: isLoading stays false, rawDays
  // unchanged, one forced snapshot save of the fallback today). The fixture
  // seeds `lastUpdated` (representing a prior successful fetch) so the F8
  // placeholder-save guard does not suppress that save.
  func testSettingsHistoryChangedRecomputesFallbackTodayWhenNoTodayInDays() async throws {
    let now = self.now
    let hOld = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let hNew = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 9_000),
    ])
    let rawYesterday = rawDay(Fixtures.day(2026, 5, 19), steps: 3_000)
    let yesterdayEnriched = daily(Fixtures.day(2026, 5, 19), steps: 3_000, goal: 6_000)
    let fallbackToday = DailyActivity(
      day: Fixtures.day(2026, 5, 20),
      steps: 0,
      distanceKilometers: 0,
      goal: Fixtures.goal(9_000))
    let recorders = AppRecorders()

    var stepsState = StepsFeature.State(
      goalHistory: hOld,
      today: DailyActivity(
        day: Fixtures.day(2026, 5, 20),
        steps: 0,
        distanceKilometers: 0,
        goal: Fixtures.goal(6_000)))
    stepsState.rawDays = [rawYesterday]
    stepsState.days = [yesterdayEnriched]
    stepsState.lastUpdated = now

    let initialState = AppFeature.State(
      settings: makeSettingsState(hOld, currentGoal: Fixtures.goal(6_000)),
      steps: stepsState)
    let store = makeAppStore(
      initialState: initialState,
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
      $0.steps.lastWidgetReload = now
    }

    await finishAppStore(store, recorders: recorders)

    XCTAssertFalse(store.state.steps.isLoading)
    XCTAssertEqual(store.state.steps.rawDays, [rawYesterday])
    XCTAssertEqual(store.state.steps.days, [yesterdayEnriched])
    XCTAssertTrue(recorders.rawCalls.value.isEmpty)
    XCTAssertEqual(recorders.authCount.value, 0)
    XCTAssertEqual(recorders.storageSaveCalls.value, [hNew])
    XCTAssertEqual(recorders.publishCalls.value, [hNew])
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: fallbackToday),
          reloadWidgets: true)
      ])
  }

  // MUTATION (preseeded-settings regression pin): `.task` skips emitting
  // `.loaded(h)` when settings were pre-seeded with the same history the
  // storage client returns, so steps never receives its history (or
  // refreshes with an empty history) at startup.
  func testTaskWithPreseededSettingsHistoryStillEmitsLoadedAndRefreshesStepsWithHistory()
    async throws
  {
    let now = self.now
    let initialStartDay = self.initialStartDay
    let h = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let rawToday = rawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = daily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.rawResult.withValue { $0 = [rawToday] }

    let initialState = AppFeature.State(
      settings: makeSettingsState(h, currentGoal: Fixtures.goal(9_000)))
    let store = makeAppStore(
      initialState: initialState,
      recorders: recorders,
      stored: h)

    await store.send(.task)
    await store.receive(.settings(.task))
    await store.receive(.settings(.historyLoaded(h)))
    await store.receive(.settings(.delegate(.loaded(h))))
    await store.receive(.steps(.goalHistoryLoaded(h))) {
      $0.steps.goalHistory = h
      $0.steps.today = DailyActivity(
        day: Fixtures.day(2026, 5, 20),
        steps: 0,
        distanceKilometers: 0,
        goal: Fixtures.goal(9_000))
    }
    await store.receive(.steps(.task)) {
      $0.steps.isLoading = true
      $0.steps.error = nil
    }
    await store.receive(
      .steps(.summariesLoaded([rawToday], start: initialStartDay, forceWidgetReload: true))
    ) {
      $0.steps.rawDays = [rawToday]
      $0.steps.days = [enrichedToday]
      $0.steps.today = enrichedToday
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now
      $0.steps.historyStartDate = initialStartDay
      $0.steps.lastWidgetReload = now
    }

    await finishAppStore(store, recorders: recorders)

    XCTAssertEqual(
      recorders.rawCalls.value,
      [AppRawCall(start: initialStartDay.date, end: now)])
    XCTAssertTrue(recorders.storageSaveCalls.value.isEmpty)
    XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        AppSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now, today: enrichedToday),
          reloadWidgets: true)
      ])
  }
}
