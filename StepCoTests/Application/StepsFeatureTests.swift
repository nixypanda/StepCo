import ComposableArchitecture
import XCTest

@testable import StepCo

/// TestStore tests for `StepsFeature` (Application), exhaustive; no sleeps —
/// synchronization is via the gated raw-summaries fake and stream boxes.
///
/// Landed deltas vs the old suite: the activity client returns
/// `[RawDailyActivity]` and `StepsFeature` enriches via
/// `GoalApplicator.enrich` using its own `goalHistory` state (seeded states
/// must therefore be coherent: `days` derived from `rawDays`, or a
/// goal-history action re-enriches and wipes seeded enriched-only days);
/// actions carry typed `StepTrackingError`s (`state.error`); summaries
/// actions carry a `CalendarDay` start; `.goalHistoryLoaded` re-enriches
/// (no snapshot save) and `.goalHistoryChanged` re-enriches + forced
/// snapshot save with NO refetch; `.task` concatenates refresh-then-observe.
///
/// Stream boxes and the gated raw-summaries fake come from
/// `StepCoTests/Support` (`ThrowingVoidStreamBox`, `GatedRawSummaries`);
/// the recorder value types below are local to this file. The F2 test
/// uses two `GatedRawSummaries` instances routed by fetch start for
/// per-start handlers.
private struct StepsRawCall: Equatable {
  let start: Date
  let end: Date
}

private struct StepsSaveCall: Equatable {
  let snapshot: CachedStepSnapshot
  let reloadWidgets: Bool
}

// File-scope builders (not methods) so TestStore mutation closures can use
// them without capturing `self`.
private func stepsRawDay(_ day: CalendarDay, steps: Int) -> RawDailyActivity {
  RawDailyActivity(
    day: day, steps: steps, distanceKilometers: Double(steps) * 0.00075)
}

private func stepsDaily(_ day: CalendarDay, steps: Int, goal: Int) -> DailyActivity {
  DailyActivity(
    day: day,
    steps: steps,
    distanceKilometers: Double(steps) * 0.00075,
    goal: Fixtures.goal(goal))
}

private func stepsFallbackToday(
  goal: Int, day: CalendarDay = Fixtures.day(2026, 5, 20)
) -> DailyActivity {
  DailyActivity(
    day: day, steps: 0, distanceKilometers: 0, goal: Fixtures.goal(goal))
}

/// MUTATION (file-wide): a reducer that appends instead of replacing
/// `days`/`rawDays`, requests the wrong range, drops the force flag,
/// enriches with a stale/empty history, or saves a stale `today` fails the
/// exact send/receive mutations and recorder payloads below.
@MainActor
final class StepsFeatureTests: XCTestCase {
  /// Coherent seeded state: `days` derived from `rawDays` via the same
  /// `GoalApplicator` enrichment the reducer applies.
  private func makeStepsState(
    rawDays: [RawDailyActivity] = [],
    goalHistory: GoalHistory = GoalHistory(),
    today: DailyActivity? = nil,
    historyStartDate: CalendarDay? = nil,
    lastWidgetReload: Date? = nil,
    lastUpdated: Date? = nil
  ) -> StepsFeature.State {
    var state = StepsFeature.State(
      goalHistory: goalHistory,
      today: today
        ?? DailyActivity(
          day: CalendarDay(.distantPast), steps: 0, distanceKilometers: 0,
          goal: .defaultGoal))
    state.rawDays = rawDays
    state.days = GoalApplicator.enrich(rawDays, using: goalHistory)
    state.historyStartDate = historyStartDate
    state.lastWidgetReload = lastWidgetReload
    state.lastUpdated = lastUpdated
    return state
  }

  private func makeStore(
    initialState: StepsFeature.State = StepsFeature.State(),
    now: Date = Fixtures.now,
    configure: @escaping (inout DependencyValues) -> Void = { _ in }
  ) -> TestStoreOf<StepsFeature> {
    TestStore(initialState: initialState) {
      StepsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = Fixtures.utcCalendar
      dependencies.date.now = now
      dependencies.settingsStorage.load = { GoalHistory() }
      dependencies.settingsStorage.save = { _ in }
      dependencies.settingsSync.events = { AsyncStream { $0.finish() } }
      dependencies.settingsSync.publish = { _ in }
      dependencies.activity.requestAuthorization = {}
      dependencies.activity.rawSummaries = { _, _ in [] }
      dependencies.activity.observeChanges = { AsyncThrowingStream { $0.finish() } }
      dependencies.snapshotCache.save = { _, _ in }
      configure(&dependencies)
    }
  }

  // S1
  /// MUTATION: refresh appends instead of replacing `days`, or does not set
  /// `historyStartDate` to the initial start, or requests the wrong range, or
  /// saves the snapshot with a stale `today` / without forcing the widget
  /// reload. With an empty goal history the enriched goal is the pre-install
  /// goal (5000) — the old fake supplied 7500 itself.
  func testRefreshTappedLoadsSummariesAndClearsLoading() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let staleToday = DailyActivity(
      day: Fixtures.day(2020, 1, 1),
      steps: 0,
      distanceKilometers: 0,
      goal: Fixtures.goal(1_000))
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(
      initialState: makeStepsState(today: staleToday),
      now: now0
    ) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return [rawToday]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.error = nil
    }
    // TCA 1.26.2's async `send` drains the effect chain, so the fetch has
    // run (auth + raw call recorded) and `summariesLoaded` is queued for
    // the receive below — asserting the save recorder is still empty here
    // is invalid (the save effect may already have run). The real pin is
    // the post-receive assertion: exactly one save, enriched today,
    // reload forced.
    XCTAssertEqual(authCount.value, 1)
    XCTAssertEqual(
      rawCalls.value,
      [StepsRawCall(start: initialStart.date, end: now0)])
    XCTAssertTrue(store.state.showsActivityPlaceholder)

    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertFalse(store.state.showsActivityPlaceholder)
    XCTAssertEqual(
      saveCalls.value,
      [
        StepsSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: enrichedToday),
          reloadWidgets: true)
      ])
  }

  /// MUTATION: `showsActivityPlaceholder` is keyed on `isLoading` (would
  /// flash skeletons over loaded data on refresh/health change), ignores
  /// `error`, or `hasLoadedActivity` is not exactly `lastUpdated != nil`.
  func testShowsActivityPlaceholder() {
    var state = makeStepsState()
    XCTAssertFalse(state.hasLoadedActivity)
    XCTAssertTrue(state.showsActivityPlaceholder)  // fresh launch

    state.isLoading = true
    XCTAssertTrue(state.showsActivityPlaceholder)  // first fetch in flight

    state.error = .authorizationDenied
    XCTAssertFalse(state.hasLoadedActivity)
    XCTAssertFalse(state.showsActivityPlaceholder)  // error wins before first load

    state.isLoading = false
    XCTAssertFalse(state.hasLoadedActivity)
    XCTAssertFalse(state.showsActivityPlaceholder)  // error wins, idle or loading

    state.error = nil  // retry: beginRefresh clears error
    XCTAssertTrue(state.showsActivityPlaceholder)  // skeleton returns on retry

    state.lastUpdated = Fixtures.now  // days intentionally []: pins lastUpdated, not days.isEmpty
    state.isLoading = true
    XCTAssertTrue(state.hasLoadedActivity)
    XCTAssertFalse(state.showsActivityPlaceholder)  // refresh over loaded data

    state.error = .healthDataUnavailable
    XCTAssertTrue(state.hasLoadedActivity)  // loaded stays loaded despite later error
    XCTAssertFalse(state.showsActivityPlaceholder)

    state.isLoading = false
    XCTAssertTrue(state.hasLoadedActivity)  // loaded stays loaded despite later error
    XCTAssertFalse(state.showsActivityPlaceholder)
  }

  // S2 replacement (old `testRefreshPassesSettingsHistoryToSummaries`
  // deleted: the client no longer takes a history parameter; per-date
  // enrichment is now the reducer's job and is pinned here — broad
  // applicator coverage lives in Core tests).
  /// MUTATION: enrichment applies only the latest goal to every day, or the
  /// fallback today does not use the current goal.
  func testRefreshEnrichesEachDayWithGoalOnThatDate() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let raw1 = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let raw2 = stepsRawDay(Fixtures.day(2026, 5, 10), steps: 2_000)
    let day1 = stepsDaily(Fixtures.day(2026, 5, 1), steps: 1_000, goal: 6_000)
    let day2 = stepsDaily(Fixtures.day(2026, 5, 10), steps: 2_000, goal: 9_000)

    let store = makeStore(
      initialState: makeStepsState(goalHistory: history),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [raw1, raw2] }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([raw1, raw2], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [raw1, raw2]
      $0.days = [day1, day2]
      $0.today = stepsFallbackToday(goal: 9_000)
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
  }

  // T5 (pinned landed behaviour)
  /// MUTATION: `recomputeToday` picks the first same-day raw entry instead
  /// of the last, or `days` dedupes same-day entries (both same-day
  /// entries must survive in `days`/`rawDays`, in fetch order).
  func testRefreshTodayUsesLastSameDayRawEntry() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawYesterday = stepsRawDay(Fixtures.day(2026, 5, 19), steps: 500)
    let rawTodayFirst = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 1_000)
    let rawTodayLast = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 2_000)
    let dayYesterday = stepsDaily(Fixtures.day(2026, 5, 19), steps: 500, goal: 5_000)
    let dayTodayFirst = stepsDaily(Fixtures.day(2026, 5, 20), steps: 1_000, goal: 5_000)
    let dayTodayLast = stepsDaily(Fixtures.day(2026, 5, 20), steps: 2_000, goal: 5_000)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in
        [rawYesterday, rawTodayFirst, rawTodayLast]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [rawYesterday, rawTodayFirst, rawTodayLast], start: initialStart,
        forceWidgetReload: true)
    ) {
      $0.rawDays = [rawYesterday, rawTodayFirst, rawTodayLast]
      $0.days = [dayYesterday, dayTodayFirst, dayTodayLast]
      $0.today = dayTodayLast
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.today.steps, 2_000)
    XCTAssertEqual(store.state.days, [dayYesterday, dayTodayFirst, dayTodayLast])
    XCTAssertEqual(
      saveCalls.value,
      [
        StepsSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: dayTodayLast),
          reloadWidgets: true)
      ])
  }

  // S5b
  /// MUTATION: `WidgetReloadPolicy` treats nil `lastWidgetReload` as "just
  /// reloaded" on an unforced load.
  func testFirstUnforcedLoadReloadsWidgets() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.healthChanged) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: false)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  // S7
  /// MUTATION: failure clears/replaces `days`, leaves `isLoading`, writes a
  /// snapshot, or loses/maps wrongly the untyped error (must land as
  /// `.unknown("Boom")` via `localizedDescription`; typed-error coverage
  /// lives in S7b/S18). A subsequent successful refresh clears the error.
  func testRefreshFailureSetsErrorAndKeepsExistingDays() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawExisting = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 3_000)
    let enrichedExisting = stepsDaily(Fixtures.day(2026, 5, 20), steps: 3_000, goal: 5_000)
    let authCount = LockIsolated(0)
    let shouldThrow = LockIsolated(false)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { _, _ in
        if shouldThrow.value {
          throw NSError(
            domain: "Boom", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Boom"])
        }
        return [rawExisting]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawExisting], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawExisting]
      $0.days = [enrichedExisting]
      $0.today = enrichedExisting
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    shouldThrow.withValue { $0 = true }
    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(.summariesFailed(.unknown("Boom"))) {
      $0.error = .unknown("Boom")
      $0.isLoading = false
    }
    XCTAssertEqual(store.state.days, [enrichedExisting])
    XCTAssertEqual(store.state.rawDays, [rawExisting])
    XCTAssertEqual(saveCalls.value.count, 1)
    XCTAssertEqual(authCount.value, 2)

    // A subsequent successful refresh clears the previous error.
    shouldThrow.withValue { $0 = false }
    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded([rawExisting], start: initialStart, forceWidgetReload: true)
    ) {
      $0.isLoading = false
    }
    XCTAssertNil(store.state.error)
    XCTAssertEqual(authCount.value, 3)
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, true])
  }

  // S7b
  /// MUTATION: summaries fetched before/without authorization, or auth
  /// error swallowed/remapped to `.unknown`.
  func testRefreshAuthorizationFailureSkipsSummaries() async throws {
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore { dependencies in
      dependencies.activity.requestAuthorization = {
        throw StepTrackingError.authorizationDenied
      }
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed(.authorizationDenied)) {
      $0.error = .authorizationDenied
      $0.isLoading = false
    }
    XCTAssertTrue(rawCalls.value.isEmpty)
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // S9
  /// MUTATION: fallback goal hardcoded (7500/pre-install) instead of the
  /// history's current goal, or `goalHistoryLoaded` triggers a refresh/save.
  func testGoalHistoryLoadedTodayFallsBackToCurrentGoal() async throws {
    let midnight = Fixtures.day(2026, 5, 20).date
    let history = Fixtures.history([(Fixtures.day(2026, 5, 1), 8_500)])
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: midnight) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.goalHistoryLoaded(history)) {
      $0.goalHistory = history
      $0.today = stepsFallbackToday(goal: 8_500)
    }
    XCTAssertEqual(authCount.value, 0)
    XCTAssertTrue(rawCalls.value.isEmpty)
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // S10 (INVERTED — deliberate landed semantics change)
  /// MUTATION: `goalHistoryLoaded` keeps the stale enriched `days`/`today`
  /// (old behaviour) instead of re-enriching retained raw days with the new
  /// history; or recompute prefers the fallback goal over the same-day raw
  /// entry.
  func testGoalHistoryLoadedReenrichesTodayFromRaw() async throws {
    let now0 = Fixtures.now
    let oldHistory = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let newHistory = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_000)])
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_000)
    let enrichedOld = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_000, goal: 6_000)
    let enrichedNew = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_000, goal: 9_000)
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawToday],
        goalHistory: oldHistory,
        today: enrichedOld),
      now: now0
    ) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.goalHistoryLoaded(newHistory)) {
      $0.goalHistory = newHistory
      $0.days = [enrichedNew]
      $0.today = enrichedNew
    }
    XCTAssertEqual(authCount.value, 0)
    XCTAssertTrue(rawCalls.value.isEmpty)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertFalse(store.state.isLoading)
  }

  // S11 (INVERTED vs old suite)
  /// MUTATION: `goalHistoryChanged` treated like `goalHistoryLoaded` (no
  /// snapshot save), forces a refetch (old behaviour), or the forced save
  /// respects the 60s throttle instead of advancing `lastWidgetReload`.
  /// Landed: re-enrich + forced save, no fetch, `isLoading` untouched.
  func testGoalHistoryChangedReenrichesWithoutRefetch() async throws {
    let now0 = Fixtures.now
    let tenSecondsAgo = now0.addingTimeInterval(-10)
    let history = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_000)])
    let fallbackBefore = stepsFallbackToday(goal: 5_000)
    let fallbackAfter = stepsFallbackToday(goal: 9_000)
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    // `lastUpdated` seeded: this fixture represents an already-fetched
    // state, so the F8 placeholder-save guard (no save before first fetch)
    // does not suppress the forced save pinned here.
    let store = makeStore(
      initialState: makeStepsState(
        today: fallbackBefore,
        lastWidgetReload: tenSecondsAgo,
        lastUpdated: now0),
      now: now0
    ) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.goalHistoryChanged(history)) {
      $0.goalHistory = history
      $0.today = fallbackAfter
      $0.lastWidgetReload = now0
    }
    await store.finish()

    XCTAssertFalse(store.state.isLoading)
    XCTAssertEqual(authCount.value, 0)
    XCTAssertTrue(rawCalls.value.isEmpty)
    XCTAssertEqual(
      saveCalls.value,
      [
        StepsSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: fallbackAfter),
          reloadWidgets: true)
      ])
    XCTAssertEqual(store.state.lastWidgetReload, now0)
  }

  // S13
  /// MUTATION: guard `!isLoadingMoreHistory` removed → second send queues a
  /// 2nd raw call (and a 2nd authorization).
  func testLoadMoreHistoryReentrancyGuardIgnoresSecondCallWhileLoading() async throws {
    let now0 = Fixtures.now
    let historyStart = Fixtures.day(2026, 5, 1)
    let expectedStart = Fixtures.day(2025, 5, 1)
    let expectedEnd = Fixtures.day(2026, 4, 30)
    let rawSeed = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let daySeed = stepsDaily(Fixtures.day(2026, 5, 1), steps: 1_000, goal: 5_000)
    let rawOlder = stepsRawDay(Fixtures.day(2025, 4, 30), steps: 500)
    let dayOlder = stepsDaily(Fixtures.day(2025, 4, 30), steps: 500, goal: 5_000)
    let gate = GatedRawSummaries()
    let authCount = LockIsolated(0)

    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawSeed],
        today: stepsFallbackToday(goal: 5_000),
        historyStartDate: historyStart),
      now: now0
    ) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        try await gate.call(start: start, end: end)
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
    }
    await gate.waitForCalls(1)
    XCTAssertEqual(gate.calls.map { $0.start }, [expectedStart.date])
    XCTAssertEqual(gate.calls.map { $0.end }, [expectedEnd.date])

    await store.send(.loadMoreHistory)
    XCTAssertEqual(gate.calls.count, 1)
    XCTAssertEqual(authCount.value, 1)

    gate.resumeNext(with: .success([rawOlder]))
    await store.receive(.olderSummariesLoaded([rawOlder], start: expectedStart)) {
      $0.rawDays = [rawOlder, rawSeed]
      $0.days = [dayOlder, daySeed]
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
  }

  // S15
  /// MUTATION: early-returns whenever `rawDays` is empty regardless of
  /// `historyStartDate`.
  func testLoadMoreHistoryWithNoDaysButSeededHistoryStartProceeds() async throws {
    let now0 = Fixtures.now
    let seededStart = Fixtures.day(2025, 5, 1)
    let expectedStart = Fixtures.day(2024, 5, 1)
    let expectedEnd = Fixtures.day(2025, 4, 30)
    let rawOlder = stepsRawDay(Fixtures.day(2024, 5, 1), steps: 700)
    let dayOlder = stepsDaily(Fixtures.day(2024, 5, 1), steps: 700, goal: 5_000)
    let rawCalls = LockIsolated<[StepsRawCall]>([])

    let store = makeStore(
      initialState: makeStepsState(historyStartDate: seededStart),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return [rawOlder]
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
    }
    XCTAssertEqual(
      rawCalls.value,
      [StepsRawCall(start: expectedStart.date, end: expectedEnd.date)])

    await store.receive(.olderSummariesLoaded([rawOlder], start: expectedStart)) {
      $0.rawDays = [rawOlder]
      $0.days = [dayOlder]
      $0.today = stepsFallbackToday(goal: 5_000)
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
  }

  // S16
  /// MUTATION: rolls back `historyStartDate` to nil on failure, clears the
  /// error (untyped fetch error must land as `.unknown("Boom")`), or saves
  /// a snapshot on load-more.
  func testLoadMoreHistoryFailureKeepsDaysAndDerivedHistoryStart() async throws {
    let now0 = Fixtures.now
    let derivedStart = Fixtures.day(2026, 5, 1)
    let expectedStart = Fixtures.day(2025, 5, 1)
    let expectedEnd = Fixtures.day(2026, 4, 30)
    let rawSeed = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let daySeed = stepsDaily(Fixtures.day(2026, 5, 1), steps: 1_000, goal: 5_000)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawSeed],
        today: stepsFallbackToday(goal: 5_000)),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        throw NSError(
          domain: "Boom", code: 1, userInfo: [NSLocalizedDescriptionKey: "Boom"])
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
      $0.historyStartDate = derivedStart
    }
    await store.receive(.olderSummariesFailed(.unknown("Boom"))) {
      $0.error = .unknown("Boom")
      $0.isLoadingMoreHistory = false
    }
    XCTAssertEqual(
      rawCalls.value,
      [StepsRawCall(start: expectedStart.date, end: expectedEnd.date)])
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertEqual(store.state.days, [daySeed])
    XCTAssertEqual(store.state.historyStartDate, derivedStart)
  }

  // S17
  /// MUTATION: missing `cancelInFlight: true` → activeCount 2 and a
  /// duplicate healthChanged cycle.
  func testTaskRepeatedDoesNotDuplicateHealthObservation() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let box = ThrowingVoidStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
      dependencies.activity.observeChanges = { box.make() }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(box.invocationCount, 1)
    XCTAssertEqual(box.activeCount, 1)

    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.isLoading = false
    }
    XCTAssertEqual(box.invocationCount, 2)
    XCTAssertEqual(box.activeCount, 1)
    XCTAssertEqual(box.terminatedCount, 1)

    box.yield(to: 0)
    box.yield(to: 1)
    await store.receive(\.healthChanged) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: false)
    ) {
      $0.isLoading = false
    }

    box.finishAll()
    await store.finish()
    XCTAssertEqual(box.activeCount, 0)
  }

  // S18
  /// MUTATION: typed stream error maps to `.unknown`, is swallowed, or lands
  /// in `summariesFailed` instead of `healthObservationFailed`.
  func testObserveChangesErrorSetsErrorMessage() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let box = ThrowingVoidStreamBox()
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
      dependencies.activity.observeChanges = { box.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.task) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    box.finish(throwing: StepTrackingError.healthDataUnavailable)
    await store.receive(.healthObservationFailed(.healthDataUnavailable)) {
      $0.error = .healthDataUnavailable
    }
    XCTAssertEqual(saveCalls.value.count, 1)

    box.finishAll()
    await store.finish()
  }

  // ADD
  /// MUTATION: untyped stream errors are passed through raw (or swallowed)
  /// instead of mapping to `.unknown(localizedDescription)`.
  func testObserveChangesUntypedErrorMapsToUnknown() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let box = ThrowingVoidStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
      dependencies.activity.observeChanges = { box.make() }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    let untyped = NSError(
      domain: "StepsFeatureTests", code: 1,
      userInfo: [NSLocalizedDescriptionKey: "Boom"])
    box.finish(throwing: untyped)
    await store.receive(.healthObservationFailed(.unknown("Boom"))) {
      $0.error = .unknown("Boom")
    }

    box.finishAll()
    await store.finish()
  }

  // S19
  /// MUTATION: refresh merges/appends, or ignores seeded `historyStartDate`.
  func testRefreshReplacesDaysNotAppends() async throws {
    let now0 = Fixtures.now
    // Seeded start deliberately differs from the recomputed initial start
    // for now0 (2025-05-01), so honouring vs. recomputing it is
    // distinguishable.
    let seededStart = Fixtures.day(2025, 1, 1)
    let rawA = stepsRawDay(Fixtures.day(2026, 5, 18), steps: 1_000)
    let rawB = stepsRawDay(Fixtures.day(2026, 5, 19), steps: 2_000)
    let rawC = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 3_000)
    let dayC = stepsDaily(Fixtures.day(2026, 5, 20), steps: 3_000, goal: 5_000)
    let rawCalls = LockIsolated<[StepsRawCall]>([])

    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawA, rawB],
        today: dayC,
        historyStartDate: seededStart),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return [rawC]
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawC], start: seededStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawC]
      $0.days = [dayC]
      $0.today = dayC
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      rawCalls.value,
      [StepsRawCall(start: seededStart.date, end: now0)])
  }

  // S21 (REPLACED semantics)
  /// MUTATION: `goalHistoryChanged` during an in-flight refresh is dropped,
  /// starts a second fetch, or the in-flight result enriches with the stale
  /// (empty) history instead of the latest state history. Landed: the
  /// change re-enriches synchronously (no second fetch; no snapshot save
  /// yet — `lastUpdated` is still nil, so the F8 guard suppresses the
  /// placeholder save and `lastWidgetReload` is untouched) and
  /// `summariesLoaded` enriches with the latest history and saves.
  func testGoalHistoryChangedDuringInFlightRefreshReenrichesAndResultUsesLatestHistory()
    async throws
  {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let history = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_000)])
    let rawResult = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 2_000)
    let enrichedResult = stepsDaily(Fixtures.day(2026, 5, 20), steps: 2_000, goal: 9_000)
    let fallbackAfter = stepsFallbackToday(goal: 9_000)
    let gate = GatedRawSummaries()
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        try await gate.call(start: start, end: end)
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)

    await store.send(.goalHistoryChanged(history)) {
      $0.goalHistory = history
      $0.today = fallbackAfter
    }
    XCTAssertEqual(gate.calls.count, 1)
    XCTAssertEqual(authCount.value, 1)
    XCTAssertTrue(store.state.isLoading)
    XCTAssertNil(store.state.lastWidgetReload)
    XCTAssertTrue(saveCalls.value.isEmpty)

    gate.resumeNext(with: .success([rawResult]))
    await store.receive(
      .summariesLoaded([rawResult], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawResult]
      $0.days = [enrichedResult]
      $0.today = enrichedResult
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    await store.finish()

    XCTAssertEqual(gate.calls.count, 1)
    XCTAssertEqual(store.state.days, [enrichedResult])
    // Exactly one save: the refresh's forced save. The pre-fetch
    // `goalHistoryChanged` save is suppressed by the F8 guard above.
    XCTAssertEqual(
      saveCalls.value,
      [
        StepsSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: enrichedResult),
          reloadWidgets: true)
      ])
  }

  // S22
  /// MUTATION: `goalHistoryLoaded` behaves like `goalHistoryChanged`
  /// mid-load (second fetch / snapshot save), or does not recompute `today`
  /// synchronously. Landed enrichment of the in-flight result uses the
  /// loaded history (goal 9000, not the pre-install fallback).
  func testGoalHistoryLoadedDuringInFlightRefreshDoesNotStartSecondLoad() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let history = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_000)])
    let rawResult = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 1_500)
    let enrichedResult = stepsDaily(Fixtures.day(2026, 5, 20), steps: 1_500, goal: 9_000)
    let gate = GatedRawSummaries()
    let authCount = LockIsolated(0)

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        try await gate.call(start: start, end: end)
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)

    await store.send(.goalHistoryLoaded(history)) {
      $0.goalHistory = history
      $0.today = stepsFallbackToday(goal: 9_000)
    }
    XCTAssertEqual(gate.calls.count, 1)
    XCTAssertEqual(authCount.value, 1)
    XCTAssertTrue(store.state.isLoading)

    gate.resumeNext(with: .success([rawResult]))
    await store.receive(
      .summariesLoaded([rawResult], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawResult]
      $0.days = [enrichedResult]
      $0.today = enrichedResult
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
  }

  // B02
  /// MUTATION (B02): refresh after loadMore recomputes the initial year-ago
  /// start instead of honouring the advanced `historyStartDate`; load-more
  /// merge keeps the first (not last) overlapping day.
  func testRefreshAfterLoadMoreUsesAdvancedHistoryStartDate() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let advancedStart = Fixtures.day(2024, 5, 1)
    let olderEnd = Fixtures.day(2025, 4, 30)
    let rawExisting1 = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let rawExisting2 = stepsRawDay(Fixtures.day(2026, 5, 2), steps: 2_000)
    let existing = [rawExisting1, rawExisting2]
    let daysExisting = [
      stepsDaily(Fixtures.day(2026, 5, 1), steps: 1_000, goal: 5_000),
      stepsDaily(Fixtures.day(2026, 5, 2), steps: 2_000, goal: 5_000),
    ]
    let rawOlder = stepsRawDay(Fixtures.day(2024, 5, 1), steps: 9_000)
    let rawReplacement = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 5_000)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let pages: [[RawDailyActivity]] = [existing, [rawOlder, rawReplacement], [rawToday]]
    let callIndex = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        let index = callIndex.withValue { value -> Int in
          defer { value += 1 }
          return value
        }
        return pages[index]
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(existing, start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = existing
      $0.days = daysExisting
      $0.today = stepsFallbackToday(goal: 5_000)
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
    }
    await store.receive(
      .olderSummariesLoaded([rawOlder, rawReplacement], start: advancedStart)
    ) {
      $0.rawDays = [rawOlder, rawReplacement, rawExisting2]
      $0.days = [
        stepsDaily(Fixtures.day(2024, 5, 1), steps: 9_000, goal: 5_000),
        stepsDaily(Fixtures.day(2026, 5, 1), steps: 5_000, goal: 5_000),
        stepsDaily(Fixtures.day(2026, 5, 2), steps: 2_000, goal: 5_000),
      ]
      $0.historyStartDate = advancedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    XCTAssertEqual(rawCalls.value.last?.start, advancedStart.date)
    await store.receive(
      .summariesLoaded([rawToday], start: advancedStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
    }
    XCTAssertEqual(
      rawCalls.value,
      [
        StepsRawCall(start: initialStart.date, end: now0),
        StepsRawCall(start: advancedStart.date, end: olderEnd.date),
        StepsRawCall(start: advancedStart.date, end: now0),
      ])
    XCTAssertEqual(store.state.historyStartDate, advancedStart)
  }

  // B03
  /// MUTATION (B03): loadMore derives the page from raw earliest day
  /// (2026-03-15) instead of `startOfMonth` (2026-03-01), shifting both
  /// request bounds; or loadMore saves a widget snapshot.
  func testLoadMoreWithoutHistoryStartUsesStartOfMonthOfEarliestDay() async throws {
    let now0 = Fixtures.now
    let derivedStart = Fixtures.day(2026, 3, 1)
    let expectedStart = Fixtures.day(2025, 3, 1)
    let expectedEnd = Fixtures.day(2026, 2, 28)
    let rawSeed = stepsRawDay(Fixtures.day(2026, 3, 15), steps: 500)
    let daySeed = stepsDaily(Fixtures.day(2026, 3, 15), steps: 500, goal: 5_000)
    let rawOlder = stepsRawDay(Fixtures.day(2025, 3, 1), steps: 700)
    let dayOlder = stepsDaily(Fixtures.day(2025, 3, 1), steps: 700, goal: 5_000)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawSeed],
        today: stepsFallbackToday(goal: 5_000)),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        return [rawOlder]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
      $0.historyStartDate = derivedStart
    }
    XCTAssertEqual(
      rawCalls.value,
      [StepsRawCall(start: expectedStart.date, end: expectedEnd.date)])

    await store.receive(.olderSummariesLoaded([rawOlder], start: expectedStart)) {
      $0.rawDays = [rawOlder, rawSeed]
      $0.days = [dayOlder, daySeed]
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // B04+B05
  /// MUTATION (B04+B05): throttle uses `>` instead of `>=` at exactly 60s,
  /// or advances `lastWidgetReload` on the throttled (59s) step so the 60s
  /// step stays throttled. (Policy boundaries are also pinned directly in
  /// `WidgetReloadPolicyTests`.)
  func testWidgetReloadThrottleChainAt59Then60Seconds() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let at59 = now0.addingTimeInterval(59)
    let at60 = now0.addingTimeInterval(60)
    let raw1000 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 1_000)
    let raw2000 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 2_000)
    let raw3000 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 3_000)
    let day1000 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 1_000, goal: 5_000)
    let day2000 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 2_000, goal: 5_000)
    let day3000 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 3_000, goal: 5_000)
    let clock = LockIsolated(now0)
    let currentRaws = LockIsolated<[RawDailyActivity]>([raw1000])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let box = ThrowingVoidStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.date = DateGenerator { clock.value }
      dependencies.activity.rawSummaries = { _, _ in currentRaws.value }
      dependencies.activity.observeChanges = { box.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([raw1000], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [raw1000]
      $0.days = [day1000]
      $0.today = day1000
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    clock.withValue { $0 = at59 }
    currentRaws.withValue { $0 = [raw2000] }
    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded([raw2000], start: initialStart, forceWidgetReload: false)
    ) {
      $0.rawDays = [raw2000]
      $0.days = [day2000]
      $0.today = day2000
      $0.isLoading = false
      $0.lastUpdated = at59
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, false])
    XCTAssertEqual(store.state.lastWidgetReload, now0)

    clock.withValue { $0 = at60 }
    currentRaws.withValue { $0 = [raw3000] }
    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded([raw3000], start: initialStart, forceWidgetReload: false)
    ) {
      $0.rawDays = [raw3000]
      $0.days = [day3000]
      $0.today = day3000
      $0.isLoading = false
      $0.lastUpdated = at60
      $0.lastWidgetReload = at60
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, false, true])

    box.finishAll()
    await store.finish()
  }

  // B23
  /// MUTATION (B23): a failed initial refresh sets `historyStartDate`, so a
  /// later loadMore fires a page request instead of being a no-op.
  func testFailedInitialRefreshDoesNotSetHistoryStartDate() async throws {
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
        throw StepTrackingError.healthDataUnavailable
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed(.healthDataUnavailable)) {
      $0.error = .healthDataUnavailable
      $0.isLoading = false
    }
    XCTAssertNil(store.state.historyStartDate)
    XCTAssertEqual(store.state.days, [])
    XCTAssertEqual(store.state.rawDays, [])
    XCTAssertTrue(saveCalls.value.isEmpty)

    await store.send(.loadMoreHistory)
    XCTAssertEqual(authCount.value, 1)
    XCTAssertEqual(rawCalls.value.count, 1)
    XCTAssertFalse(store.state.isLoadingMoreHistory)
  }

  // B32/B33
  /// MUTATION (B32/B33): month math or today-matching uses
  /// `Calendar.current` instead of the injected calendar. With GMT+14,
  /// start-of-month for (now − 12mo) is 2025-04-30T10:00Z, not
  /// 2025-05-01T00:00Z, and the raw day at 2026-05-21T02:00Z is the same
  /// local day as `now0` there but a different day in UTC.
  func testMonthMathAndTodayMatchingUseInjectedCalendar() async throws {
    let now0 = Fixtures.now
    var gmtPlus14 = Calendar(identifier: .gregorian)
    gmtPlus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!
    // 2025-04-30T10:00Z == 2025-05-01T00:00 in GMT+14.
    let expectedStartDay = CalendarDay(
      try XCTUnwrap(
        Fixtures.utcCalendar.date(
          from: DateComponents(
            year: 2025, month: 4, day: 30, hour: 10))),
      calendar: gmtPlus14)
    // 2026-05-21T02:00Z == 2026-05-21T16:00 in GMT+14 (same local day as now0).
    let localTodayInstant = try XCTUnwrap(
      Fixtures.utcCalendar.date(
        from: DateComponents(
          year: 2026, month: 5, day: 21, hour: 2)))
    let rawToday = RawDailyActivity(
      day: CalendarDay(localTodayInstant, calendar: gmtPlus14),
      steps: 700,
      distanceKilometers: Double(700) * 0.00075)
    let enrichedToday = DailyActivity(
      day: rawToday.day,
      steps: 700,
      distanceKilometers: Double(700) * 0.00075,
      goal: Fixtures.goal(5_000))

    let store = makeStore(now: now0) { dependencies in
      dependencies.calendar = gmtPlus14
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([rawToday], start: expectedStartDay, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = expectedStartDay
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.historyStartDate, expectedStartDay)
    XCTAssertEqual(store.state.today, enrichedToday)
  }

  // F2
  /// MUTATION (F2): a refresh response landing after loadMore must reset
  /// `historyStartDate` to its own fetch start (S0), not keep the start
  /// recomputed from the older page; `rawDays` is replaced by the refresh
  /// payload only. Per-start gating: refresh calls (start == S0) park on
  /// `refreshGate`, older-page calls park on `olderGate`.
  func testRefreshResponseAfterLoadMoreResetsHistoryStartToItsOwnFetchStart() async throws {
    let now0 = Fixtures.now
    let s0 = Fixtures.day(2026, 5, 1)
    let s0Minus12Months = Fixtures.day(2025, 5, 1)
    let s0Minus1Day = Fixtures.day(2026, 4, 30)
    let rawSeed = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let daySeed = stepsDaily(Fixtures.day(2026, 5, 1), steps: 1_000, goal: 5_000)
    let rawOlder = stepsRawDay(Fixtures.day(2025, 4, 30), steps: 500)
    let dayOlder = stepsDaily(Fixtures.day(2025, 4, 30), steps: 500, goal: 5_000)
    let rawRefresh = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let dayRefresh = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let refreshGate = GatedRawSummaries()
    let olderGate = GatedRawSummaries()
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawSeed],
        today: stepsFallbackToday(goal: 5_000),
        historyStartDate: s0),
      now: now0
    ) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        if start == s0.date {
          return try await refreshGate.call(start: start, end: end)
        }
        return try await olderGate.call(start: start, end: end)
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await refreshGate.waitForCalls(1)
    XCTAssertEqual(refreshGate.calls.count, 1)
    XCTAssertEqual(refreshGate.calls[0].start, s0.date)
    XCTAssertEqual(refreshGate.calls[0].end, now0)

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
    }
    await olderGate.waitForCalls(1)
    XCTAssertEqual(olderGate.calls.count, 1)
    XCTAssertEqual(olderGate.calls[0].start, s0Minus12Months.date)
    XCTAssertEqual(olderGate.calls[0].end, s0Minus1Day.date)

    olderGate.resumeNext(with: .success([rawOlder]))
    await store.receive(.olderSummariesLoaded([rawOlder], start: s0Minus12Months)) {
      $0.rawDays = [rawOlder, rawSeed]
      $0.days = [dayOlder, daySeed]
      $0.historyStartDate = s0Minus12Months
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }

    refreshGate.resumeNext(with: .success([rawRefresh]))
    await store.receive(
      .summariesLoaded([rawRefresh], start: s0, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawRefresh]
      $0.days = [dayRefresh]
      $0.today = dayRefresh
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = s0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.rawDays, [rawRefresh])
    XCTAssertEqual(store.state.historyStartDate, s0)

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.error = nil
    }
    await olderGate.waitForCalls(2)
    XCTAssertEqual(olderGate.calls.last?.start, s0Minus12Months.date)
    XCTAssertEqual(olderGate.calls.last?.end, s0Minus1Day.date)

    olderGate.resumeNext(with: .success([]))
    await store.receive(.olderSummariesLoaded([], start: s0Minus12Months)) {
      $0.historyStartDate = s0Minus12Months
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertEqual(authCount.value, 3)
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  // F3
  /// MUTATION (F3): `.task` starts health observation concurrently with
  /// (or before) the initial refresh, so `observeChanges` is called while
  /// summaries is in flight. Landed `.task` concatenates
  /// refresh-then-observe.
  func testTaskStartsObservationOnlyAfterInitialRefreshCompletes() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let events = LockIsolated<[String]>([])
    let gate = GatedRawSummaries()
    let box = ThrowingVoidStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.requestAuthorization = {
        events.withValue { $0.append("auth") }
      }
      dependencies.activity.rawSummaries = { start, end in
        events.withValue { $0.append("summaries") }
        return try await gate.call(start: start, end: end)
      }
      dependencies.activity.observeChanges = {
        events.withValue { $0.append("observe") }
        return box.make()
      }
    }

    await store.send(.task) {
      $0.isLoading = true
      $0.error = nil
    }
    await gate.waitForCalls(1)
    XCTAssertEqual(events.value, ["auth", "summaries"])
    XCTAssertEqual(box.invocationCount, 0)

    gate.resumeNext(with: .success([rawToday]))
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(events.value, ["auth", "summaries", "observe"])
    XCTAssertEqual(box.invocationCount, 1)
    XCTAssertEqual(box.activeCount, 1)

    box.finishAll()
    await store.finish()
  }

  // ADD
  /// MUTATION: `summariesLoaded` saves synchronously in the reducer (before
  /// the action is processed), saves the unenriched/fallback today, or does
  /// not force the reload on a forced refresh. Gated fetch makes the
  /// "empty right after send" assertion deterministic.
  func testSummariesLoadedSavesEnrichedTodaySnapshotViaEffect() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let gate = GatedRawSummaries()
    let saveCalls = LockIsolated<[StepsSaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        try await gate.call(start: start, end: end)
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)
    XCTAssertTrue(saveCalls.value.isEmpty)

    gate.resumeNext(with: .success([rawToday]))
    await store.receive(
      .summariesLoaded([rawToday], start: initialStart, forceWidgetReload: true)
    ) {
      $0.rawDays = [rawToday]
      $0.days = [enrichedToday]
      $0.today = enrichedToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      saveCalls.value,
      [
        StepsSaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: enrichedToday),
          reloadWidgets: true)
      ])
  }

  // Behavioural pin for the landed (private) initial-start helper: the
  // old direct-helper test is replaced by observing the first fetch range
  // for several `now` values. `historyPageMonthCount` is public and pinned
  // directly. (Core `CalendarDay.startOfMonth` coverage lives in C1's
  // Core tests.)
  /// MUTATION: initial start is not 12 months ago, is not
  /// start-of-month-normalized, or page size is not 12 months.
  func testInitialFetchStartIsStartOfMonthTwelveMonthsAgo() async throws {
    XCTAssertEqual(StepsFeature.historyPageMonthCount, 12)

    let cases: [(now: DateComponents, expectedStart: CalendarDay)] = [
      (
        DateComponents(year: 2026, month: 5, day: 20, hour: 12),
        Fixtures.day(2025, 5, 1)
      ),
      (
        DateComponents(year: 2026, month: 1, day: 15, hour: 12),
        Fixtures.day(2025, 1, 1)
      ),
      (
        DateComponents(year: 2026, month: 12, day: 31, hour: 12),
        Fixtures.day(2025, 12, 1)
      ),
    ]

    for (components, expectedStart) in cases {
      let now = try XCTUnwrap(Fixtures.utcCalendar.date(from: components))
      let rawCalls = LockIsolated<[StepsRawCall]>([])

      let store = makeStore(now: now) { dependencies in
        dependencies.activity.rawSummaries = { start, end in
          rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
          return []
        }
      }

      await store.send(.refreshTapped) { $0.isLoading = true }
      XCTAssertEqual(
        rawCalls.value,
        [StepsRawCall(start: expectedStart.date, end: now)])

      let expectedToday = DailyActivity(
        day: CalendarDay(now, calendar: Fixtures.utcCalendar),
        steps: 0,
        distanceKilometers: 0,
        goal: Fixtures.goal(5_000))
      await store.receive(
        .summariesLoaded([], start: expectedStart, forceWidgetReload: true)
      ) {
        $0.today = expectedToday
        $0.isLoading = false
        $0.lastUpdated = now
        $0.historyStartDate = expectedStart
        $0.lastWidgetReload = now
      }
    }
  }
}
