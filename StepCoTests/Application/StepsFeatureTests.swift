import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

private struct StepsRawCall: Equatable {
  let start: Date
  let end: Date
}
private struct StepsSaveCall: Equatable {
  let snapshot: CachedStepSnapshot
  let reloadWidgets: Bool
}

private func stepsRawDay(_ day: CalendarDay, steps: Int) -> RawDailyActivity {
  RawDailyActivity(day: day, steps: steps, distanceKilometers: Double(steps) * 0.00075)
}

private func stepsDaily(_ day: CalendarDay, steps: Int, goal: Int) -> DailyActivity {
  DailyActivity(
    day: day, steps: steps, distanceKilometers: Double(steps) * 0.00075,
    goal: Fixtures.goal(goal))
}

private func stepsFallbackToday(
  goal: Int, day: CalendarDay = Fixtures.day(2026, 5, 20)
) -> DailyActivity {
  DailyActivity(day: day, steps: 0, distanceKilometers: 0, goal: Fixtures.goal(goal))
}

private func saveCall(
  _ updatedAt: Date, today: DailyActivity, reloadWidgets: Bool = true
) -> StepsSaveCall {
  StepsSaveCall(
    snapshot: CachedStepSnapshot(updatedAt: updatedAt, today: today),
    reloadWidgets: reloadWidgets)
}

private func stepsBoomError() -> NSError {
  NSError(domain: "Boom", code: 1, userInfo: [NSLocalizedDescriptionKey: "Boom"])
}

private func stepsToday(
  _ days: [DailyActivity], history: GoalHistory, now: Date,
  calendar: Calendar = Fixtures.utcCalendar
) -> DailyActivity {
  let day = CalendarDay(now, calendar: calendar)
  return days.last { $0.day == day }
    ?? DailyActivity(
      day: day, steps: 0, distanceKilometers: 0,
      goal: history.current(now: now, calendar: calendar).goal)
}

private func recordSaves(
  _ dependencies: inout DependencyValues, _ saveCalls: LockIsolated<[StepsSaveCall]>
) {
  dependencies.snapshotCache.save = { snapshot, reloadWidgets in
    saveCalls.withValue {
      $0.append(StepsSaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
    }
  }
}

private func recordRawCall(
  _ rawCalls: LockIsolated<[StepsRawCall]>, start: Date, end: Date
) {
  rawCalls.withValue { $0.append(StepsRawCall(start: start, end: end)) }
}

private func applyLoaded(
  _ state: inout StepsFeature.State,
  raw: [RawDailyActivity],
  now: Date,
  start: CalendarDay? = nil,
  reload: Date? = nil,
  calendar: Calendar = Fixtures.utcCalendar
) {
  state.rawDays = raw
  state.days = GoalApplicator.enrich(raw, using: state.goalHistory, calendar: calendar)
  state.today = stepsToday(
    state.days, history: state.goalHistory, now: now, calendar: calendar)
  state.isLoading = false
  state.isObserving = true
  state.lastUpdated = now
  state.loadedDay = CalendarDay(now, calendar: calendar)
  if let start { state.historyStartDate = start }
  if let reload { state.lastWidgetReload = reload }
}

private func applyOlder(
  _ state: inout StepsFeature.State,
  raw: [RawDailyActivity],
  start: CalendarDay,
  now: Date
) {
  state.rawDays = raw
  state.days = GoalApplicator.enrich(raw, using: state.goalHistory, calendar: Fixtures.utcCalendar)
  state.today = stepsToday(state.days, history: state.goalHistory, now: now)
  state.historyStartDate = start
  state.isLoadingMoreHistory = false
}

@MainActor
struct StepsFeatureTests {
  /// Coherent seeded state: `days` derived from `rawDays` via `GoalApplicator`.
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
    state.days = GoalApplicator.enrich(rawDays, using: goalHistory, calendar: Fixtures.utcCalendar)
    state.historyStartDate = historyStartDate
    state.lastWidgetReload = lastWidgetReload
    state.lastUpdated = lastUpdated
    state.isObserving = lastUpdated != nil
    state.loadedDay = lastUpdated.map { CalendarDay($0, calendar: Fixtures.utcCalendar) }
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
      dependencies.continuousClock = ContinuousClock()
      dependencies.settingsStorage.load = { GoalHistory() }
      dependencies.settingsStorage.save = { _ in }
      dependencies.settingsSync.events = { AsyncStream { $0.finish() } }
      dependencies.settingsSync.publish = { _ in }
      dependencies.activity.requestAuthorization = {}
      dependencies.activity.rawSummaries = { _, _ in [] }
      dependencies.activity.observeChanges = { AsyncThrowingStream { $0.finish() } }
      let today = CalendarDay(dependencies.date.now, calendar: Fixtures.utcCalendar)
      dependencies.celebration.lastCelebratedDay = { today }
      dependencies.snapshotCache.save = { _, _ in }
      configure(&dependencies)
    }
  }

  /// Refresh loads, enriches, clears loading/placeholder, and saves once via effect.
  @Test func refreshTappedLoadsSavesAndClearsLoading() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let staleToday = stepsDaily(Fixtures.day(2020, 1, 1), steps: 0, goal: 1_000)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let enrichedToday = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_200, goal: 5_000)
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let gate = GatedRawSummaries()
    let store = makeStore(initialState: makeStepsState(today: staleToday), now: now0) {
      dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        return try await gate.call(start: start, end: end)
      }
      recordSaves(&dependencies, saveCalls)
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)
    #expect(authCount.value == 1)
    #expect(rawCalls.value == [StepsRawCall(start: initialStart.date, end: now0)])
    #expect(store.state.showsActivityPlaceholder)
    #expect(saveCalls.value.isEmpty)
    gate.resumeNext(with: [rawToday])
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) { applyLoaded(&$0, raw: [rawToday], now: now0, start: initialStart, reload: now0) }
    #expect(!store.state.showsActivityPlaceholder)
    #expect(saveCalls.value == [saveCall(now0, today: enrichedToday)])
  }

  /// Placeholder is gated on `lastUpdated == nil && error == nil`, not `isLoading`.
  @Test func showsActivityPlaceholder() {
    var state = makeStepsState()
    #expect(!state.hasLoadedActivity)
    #expect(state.showsActivityPlaceholder)
    state.isLoading = true
    #expect(state.showsActivityPlaceholder)
    state.error = .authorizationDenied
    #expect(!state.hasLoadedActivity)
    #expect(!state.showsActivityPlaceholder)
    state.isLoading = false
    #expect(!state.hasLoadedActivity)
    #expect(!state.showsActivityPlaceholder)
    state.error = nil
    #expect(state.showsActivityPlaceholder)
    state.lastUpdated = Fixtures.now
    state.isLoading = true
    #expect(state.hasLoadedActivity)
    #expect(!state.showsActivityPlaceholder)
    state.error = .healthDataUnavailable
    #expect(state.hasLoadedActivity)
    #expect(!state.showsActivityPlaceholder)
    state.isLoading = false
    #expect(state.hasLoadedActivity)
    #expect(!state.showsActivityPlaceholder)
  }

  /// Per-day enrichment, fallback goal, seeded start, replace-not-append, last same-day entry.
  @Test func refreshEnrichesPerDayReplacesDaysAndUsesLastSameDayRaw() async throws {
    let now0 = Fixtures.now
    let seededStart = Fixtures.day(2025, 1, 1)
    let history = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000), (Fixtures.day(2026, 5, 10), 9_000),
    ])
    let rawA = stepsRawDay(Fixtures.day(2026, 5, 18), steps: 1_000)
    let rawB = stepsRawDay(Fixtures.day(2026, 5, 19), steps: 2_000)
    let dayC = stepsDaily(Fixtures.day(2026, 5, 20), steps: 3_000, goal: 5_000)
    let raw1 = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let raw2 = stepsRawDay(Fixtures.day(2026, 5, 10), steps: 2_000)
    let rawEarlier = stepsRawDay(Fixtures.day(2026, 5, 19), steps: 500)
    let rawTodayFirst = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 1_000)
    let rawTodayLast = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 2_000)
    let pages: [[RawDailyActivity]] = [
      [raw1, raw2], [rawEarlier, rawTodayFirst, rawTodayLast],
    ]
    let callIndex = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawA, rawB], goalHistory: history, today: dayC,
        historyStartDate: seededStart),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        let index = callIndex.withValue { value -> Int in
          defer { value += 1 }
          return value
        }
        return pages[index]
      }
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [raw1, raw2], start: seededStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      applyLoaded(&$0, raw: [raw1, raw2], now: now0, start: seededStart, reload: now0)
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [rawEarlier, rawTodayFirst, rawTodayLast], start: seededStart, asOf: Fixtures.today,
        forceWidgetReload: true)
    ) {
      applyLoaded(
        &$0, raw: [rawEarlier, rawTodayFirst, rawTodayLast], now: now0,
        start: seededStart, reload: now0)
    }
    #expect(store.state.today.steps == 2_000)
    #expect(store.state.days.map(\.goal.targetSteps) == [9_000, 9_000, 9_000])
    #expect(
      rawCalls.value == [
        StepsRawCall(start: seededStart.date, end: now0),
        StepsRawCall(start: seededStart.date, end: now0),
      ])
  }

  /// Failure keeps existing days, maps untyped error to `.unknown`, and a later refresh clears it.
  @Test func refreshFailureSetsErrorAndKeepsExistingDays() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawExisting = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 3_000)
    let enrichedExisting = stepsDaily(Fixtures.day(2026, 5, 20), steps: 3_000, goal: 5_000)
    let authCount = LockIsolated(0)
    let shouldThrow = LockIsolated(false)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawExisting], today: enrichedExisting,
        historyStartDate: initialStart, lastUpdated: now0),
      now: now0
    ) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { _, _ in
        if shouldThrow.value { throw stepsBoomError() }
        return [rawExisting]
      }
      recordSaves(&dependencies, saveCalls)
    }
    shouldThrow.withValue { $0 = true }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed(.unknown("Boom"))) {
      $0.error = .unknown("Boom")
      $0.isLoading = false
    }
    #expect(store.state.days == [enrichedExisting])
    #expect(store.state.rawDays == [rawExisting])
    #expect(saveCalls.value.isEmpty)
    #expect(authCount.value == 1)
    shouldThrow.withValue { $0 = false }
    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded(
        [rawExisting], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      $0.isLoading = false
      $0.lastWidgetReload = now0
    }
    #expect(store.state.error == nil)
    #expect(authCount.value == 2)
    #expect(saveCalls.value.map(\.reloadWidgets) == [true])
  }

  /// Auth failure skips summaries and maps the typed error.
  @Test func refreshAuthorizationFailureSkipsSummaries() async throws {
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let store = makeStore { dependencies in
      dependencies.activity.requestAuthorization = {
        throw StepTrackingError.authorizationDenied
      }
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        return []
      }
      recordSaves(&dependencies, saveCalls)
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed(.authorizationDenied)) {
      $0.error = .authorizationDenied
      $0.isLoading = false
      $0.isObserving = true
    }
    #expect(rawCalls.value.isEmpty)
    #expect(saveCalls.value.isEmpty)
  }

  /// Loaded history updates fallback/re-enrichment without fetch; changed forces save bypassing throttle.
  @Test func goalHistoryLoadedAndChangedUpdateWithoutRefetch() async throws {
    let midnight = Fixtures.day(2026, 5, 20).date
    let tenSecondsAfter = midnight.addingTimeInterval(10)
    let clock = LockIsolated(midnight)
    let initialStart = Fixtures.day(2025, 5, 1)
    let history8500 = Fixtures.history([(Fixtures.day(2026, 5, 1), 8_500)])
    let history9000 = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_000)])
    let history9500 = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_500)])
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_000)
    let enriched9000 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_000, goal: 9_000)
    let enriched9500 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 4_000, goal: 9_500)
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let store = makeStore(now: midnight) { dependencies in
      dependencies.date = DateGenerator { clock.value }
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        return [rawToday]
      }
      recordSaves(&dependencies, saveCalls)
    }
    await store.send(.goalHistoryLoaded(history8500)) {
      $0.goalHistory = history8500
      $0.today = stepsFallbackToday(goal: 8_500)
    }
    #expect(authCount.value == 0)
    #expect(rawCalls.value.isEmpty)
    #expect(saveCalls.value.isEmpty)
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      applyLoaded(
        &$0, raw: [rawToday], now: midnight, start: initialStart, reload: midnight)
    }
    #expect(saveCalls.value.count == 1)
    await store.send(.goalHistoryLoaded(history9000)) {
      $0.goalHistory = history9000
      $0.days = [enriched9000]
      $0.today = enriched9000
    }
    #expect(store.state.days == [enriched9000])
    #expect(store.state.today == enriched9000)
    #expect(authCount.value == 1)
    #expect(rawCalls.value.count == 1)
    #expect(saveCalls.value.count == 1)
    clock.withValue { $0 = tenSecondsAfter }
    await store.send(.goalHistoryChanged(history9500)) {
      $0.goalHistory = history9500
      $0.days = [enriched9500]
      $0.today = enriched9500
      $0.lastWidgetReload = tenSecondsAfter
    }
    await store.finish()
    #expect(!store.state.isLoading)
    #expect(authCount.value == 1)
    #expect(rawCalls.value.count == 1)
    #expect(saveCalls.value.last == saveCall(midnight, today: enriched9500))
    #expect(store.state.lastWidgetReload == tenSecondsAfter)
  }

  /// Nil `lastWidgetReload` reloads on first unforced load, then throttles 59s and reloads at 60s.
  @Test func widgetReloadThrottleChainAt59Then60Seconds() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let at59 = now0.addingTimeInterval(59)
    let at60 = now0.addingTimeInterval(60)
    let raw1000 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 1_000)
    let raw2000 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 2_000)
    let raw3000 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 3_000)
    let clock = LockIsolated(now0)
    let currentRaws = LockIsolated<[RawDailyActivity]>([raw1000])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let store = makeStore(now: now0) { dependencies in
      dependencies.date = DateGenerator { clock.value }
      dependencies.activity.rawSummaries = { _, _ in currentRaws.value }
      recordSaves(&dependencies, saveCalls)
    }
    await store.send(.healthChanged) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [raw1000], start: initialStart, asOf: Fixtures.today, forceWidgetReload: false)
    ) { applyLoaded(&$0, raw: [raw1000], now: now0, start: initialStart, reload: now0) }
    #expect(saveCalls.value.map(\.reloadWidgets) == [true])
    #expect(store.state.lastWidgetReload == now0)
    clock.withValue { $0 = at59 }
    currentRaws.withValue { $0 = [raw2000] }
    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded(
        [raw2000], start: initialStart, asOf: Fixtures.today, forceWidgetReload: false)
    ) {
      applyLoaded(&$0, raw: [raw2000], now: at59, start: initialStart)
      $0.needsWidgetReload = true
    }
    #expect(saveCalls.value.map(\.reloadWidgets) == [true, false])
    #expect(store.state.lastWidgetReload == now0)
    clock.withValue { $0 = at60 }
    currentRaws.withValue { $0 = [raw3000] }
    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded(
        [raw3000], start: initialStart, asOf: Fixtures.today, forceWidgetReload: false)
    ) {
      applyLoaded(&$0, raw: [raw3000], now: at60, start: initialStart, reload: at60)
      $0.needsWidgetReload = false
    }
    #expect(saveCalls.value.map(\.reloadWidgets) == [true, false, true])
  }

  /// Reentrancy guard ignores a second loadMore; seeded start without raw days still pages.
  @Test func loadMoreHistoryReentrancyAndSeededStartWithoutDays() async throws {
    let now0 = Fixtures.now
    let historyStart = Fixtures.day(2026, 5, 1)
    let expectedStart = Fixtures.day(2025, 5, 1)
    let expectedEnd = Fixtures.day(2026, 4, 30)
    let rawSeed = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let rawOlder = stepsRawDay(Fixtures.day(2025, 4, 30), steps: 500)
    let gate = GatedRawSummaries()
    let authCount = LockIsolated(0)
    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawSeed], today: stepsFallbackToday(goal: 5_000),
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
      $0.historyError = nil
    }
    await gate.waitForCalls(1)
    #expect(gate.calls.map(\.start) == [expectedStart.date])
    #expect(gate.calls.map(\.end) == [expectedEnd.date])
    await store.send(.loadMoreHistory)
    #expect(gate.calls.count == 1)
    #expect(authCount.value == 1)
    gate.resumeNext(with: [rawOlder])
    await store.receive(.olderSummariesLoaded([rawOlder], start: expectedStart)) {
      applyOlder(&$0, raw: [rawOlder, rawSeed], start: expectedStart, now: now0)
    }
    let seededStart = Fixtures.day(2025, 5, 1)
    let nextStart = Fixtures.day(2024, 5, 1)
    let nextEnd = Fixtures.day(2025, 4, 30)
    let rawNext = stepsRawDay(Fixtures.day(2024, 5, 1), steps: 700)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let seededStore = makeStore(
      initialState: makeStepsState(historyStartDate: seededStart), now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        return [rawNext]
      }
    }
    await seededStore.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.historyError = nil
    }
    #expect(rawCalls.value == [StepsRawCall(start: nextStart.date, end: nextEnd.date)])
    await seededStore.receive(.olderSummariesLoaded([rawNext], start: nextStart)) {
      applyOlder(&$0, raw: [rawNext], start: nextStart, now: now0)
    }
  }

  /// LoadMore uses startOfMonth of earliest day; failure keeps days/historyStart and saves nothing.
  @Test func loadMoreHistoryStartOfMonthAndFailureKeepsState() async throws {
    let now0 = Fixtures.now
    let derivedStart = Fixtures.day(2026, 3, 1)
    let expectedStart = Fixtures.day(2025, 3, 1)
    let expectedEnd = Fixtures.day(2026, 2, 28)
    let rawSeed = stepsRawDay(Fixtures.day(2026, 3, 15), steps: 500)
    let rawOlder = stepsRawDay(Fixtures.day(2025, 3, 1), steps: 700)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let shouldThrow = LockIsolated(false)
    let store = makeStore(
      initialState: makeStepsState(
        rawDays: [rawSeed], today: stepsFallbackToday(goal: 5_000)),
      now: now0
    ) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        if shouldThrow.value { throw stepsBoomError() }
        return [rawOlder]
      }
      recordSaves(&dependencies, saveCalls)
    }
    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.historyError = nil
      $0.historyStartDate = derivedStart
    }
    #expect(
      rawCalls.value == [StepsRawCall(start: expectedStart.date, end: expectedEnd.date)])
    await store.receive(.olderSummariesLoaded([rawOlder], start: expectedStart)) {
      applyOlder(&$0, raw: [rawOlder, rawSeed], start: expectedStart, now: now0)
    }
    #expect(saveCalls.value.isEmpty)
    shouldThrow.withValue { $0 = true }
    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.historyError = nil
    }
    await store.receive(.olderSummariesFailed(.unknown("Boom"))) {
      $0.historyError = .unknown("Boom")
      $0.isLoadingMoreHistory = false
    }
    #expect(
      rawCalls.value.last
        == StepsRawCall(
          start: Fixtures.day(2024, 3, 1).date, end: Fixtures.day(2025, 2, 28).date))
    #expect(store.state.historyStartDate == expectedStart)
    #expect(saveCalls.value.isEmpty)
  }

  /// Repeated `.task` cancels prior health observation instead of duplicating it.
  @Test func taskRepeatedDoesNotDuplicateHealthObservation() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let box = ThrowingVoidStreamBox()
    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
      dependencies.activity.observeChanges = { box.make() }
    }
    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) { applyLoaded(&$0, raw: [rawToday], now: now0, start: initialStart, reload: now0) }
    #expect(box.invocationCount == 1)
    #expect(box.activeCount == 1)
    await store.send(.task) {
      $0.isLoading = true
      $0.isObserving = false
    }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      $0.isLoading = false
      $0.isObserving = true
    }
    #expect(box.invocationCount == 2)
    #expect(box.activeCount == 1)
    #expect(box.terminatedCount == 1)
    box.yield(to: 0)
    box.yield(to: 1)
    await store.receive(\.healthChanged) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: false)
    ) {
      $0.isLoading = false
      $0.needsWidgetReload = true
    }
    box.finishAll()
    // The postponed widget reload is still waiting.
    await store.skipInFlightEffects()
    #expect(box.activeCount == 0)
  }

  /// Typed and untyped stream errors land in `healthObservationFailed` with correct mapping.
  @Test func observeChangesErrorsMapTypedAndUntyped() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let box = ThrowingVoidStreamBox()
    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
      dependencies.activity.observeChanges = { box.make() }
    }
    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) { applyLoaded(&$0, raw: [rawToday], now: now0, start: initialStart, reload: now0) }
    box.finish(throwing: StepTrackingError.healthDataUnavailable)
    await store.receive(.healthObservationFailed(.healthDataUnavailable)) {
      $0.error = .healthDataUnavailable
      $0.isObserving = false
    }
    await store.send(.task) {
      $0.isLoading = true
      $0.error = nil
    }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      $0.isLoading = false
      $0.isObserving = true
    }
    box.finish(throwing: stepsBoomError())
    await store.receive(.healthObservationFailed(.unknown("Boom"))) {
      $0.error = .unknown("Boom")
      $0.isObserving = false
    }
    box.finishAll()
    await store.finish()
  }

  /// Mid-refresh history actions update state synchronously without extra fetch; result uses latest history.
  @Test func goalHistoryChangesDuringInFlightRefresh() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let history9000 = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_000)])
    let history9500 = Fixtures.history([(Fixtures.day(2026, 5, 1), 9_500)])
    let rawResult1 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 2_000)
    let enriched1 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 2_000, goal: 9_000)
    let rawResult2 = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 1_500)
    let enriched2 = stepsDaily(Fixtures.day(2026, 5, 20), steps: 1_500, goal: 9_500)
    let fallbackAfter = stepsFallbackToday(goal: 9_000)
    let gate = GatedRawSummaries()
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        try await gate.call(start: start, end: end)
      }
      recordSaves(&dependencies, saveCalls)
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)
    await store.send(.goalHistoryChanged(history9000)) {
      $0.goalHistory = history9000
      $0.today = fallbackAfter
    }
    #expect(gate.calls.count == 1)
    #expect(authCount.value == 1)
    #expect(store.state.isLoading)
    #expect(store.state.lastWidgetReload == nil)
    #expect(saveCalls.value.isEmpty)
    gate.resumeNext(with: [rawResult1])
    await store.receive(
      .summariesLoaded(
        [rawResult1], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      applyLoaded(&$0, raw: [rawResult1], now: now0, start: initialStart, reload: now0)
    }
    #expect(store.state.days == [enriched1])
    #expect(saveCalls.value == [saveCall(now0, today: enriched1)])
    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.error = nil
    }
    await gate.waitForCalls(2)
    await store.send(.goalHistoryLoaded(history9500)) {
      $0.goalHistory = history9500
      $0.days = [stepsDaily(Fixtures.day(2026, 5, 20), steps: 2_000, goal: 9_500)]
      $0.today = stepsDaily(Fixtures.day(2026, 5, 20), steps: 2_000, goal: 9_500)
    }
    #expect(gate.calls.count == 2)
    #expect(authCount.value == 2)
    #expect(store.state.isLoading)
    #expect(saveCalls.value.count == 1)
    gate.resumeNext(with: [rawResult2])
    await store.receive(
      .summariesLoaded(
        [rawResult2], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      applyLoaded(&$0, raw: [rawResult2], now: now0, start: initialStart, reload: now0)
    }
    #expect(store.state.days == [enriched2])
    #expect(saveCalls.value.count == 2)
    await store.finish()
  }

  /// Load-more advances start and replaces overlaps; refresh honors advanced start and keeps a later page's.
  @Test func historyStartDateAdvancedAcrossLoadMoreAndRefresh() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let advancedStart = Fixtures.day(2024, 5, 1)
    let olderEnd = Fixtures.day(2025, 4, 30)
    let secondOlderStart = Fixtures.day(2023, 5, 1)
    let secondOlderEnd = Fixtures.day(2024, 4, 30)
    let rawExisting1 = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 1_000)
    let rawExisting2 = stepsRawDay(Fixtures.day(2026, 5, 2), steps: 2_000)
    let existing = [rawExisting1, rawExisting2]
    let rawOlder = stepsRawDay(Fixtures.day(2024, 5, 1), steps: 9_000)
    let rawReplacement = stepsRawDay(Fixtures.day(2026, 5, 1), steps: 5_000)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
    let mergedRaw = [rawOlder, rawReplacement, rawExisting2]
    let refreshGate = GatedRawSummaries()
    let olderGate = GatedRawSummaries()
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let callIndex = LockIsolated(0)
    let pages: [[RawDailyActivity]] = [existing, [rawOlder, rawReplacement]]
    let store = makeStore(now: now0) { dependencies in
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        let index = callIndex.withValue { value -> Int in
          defer { value += 1 }
          return value
        }
        if index < pages.count { return pages[index] }
        if end == now0 { return try await refreshGate.call(start: start, end: end) }
        return try await olderGate.call(start: start, end: end)
      }
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(existing, start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) { applyLoaded(&$0, raw: existing, now: now0, start: initialStart, reload: now0) }
    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.historyError = nil
    }
    await store.receive(
      .olderSummariesLoaded([rawOlder, rawReplacement], start: advancedStart)
    ) { applyOlder(&$0, raw: mergedRaw, start: advancedStart, now: now0) }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await refreshGate.waitForCalls(1)
    #expect(refreshGate.calls.count == 1)
    #expect(refreshGate.calls[0].start == advancedStart.date)
    #expect(refreshGate.calls[0].end == now0)
    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.historyError = nil
    }
    await olderGate.waitForCalls(1)
    #expect(olderGate.calls[0].start == secondOlderStart.date)
    #expect(olderGate.calls[0].end == secondOlderEnd.date)
    olderGate.resumeNext(with: [])
    await store.receive(.olderSummariesLoaded([], start: secondOlderStart)) {
      applyOlder(&$0, raw: mergedRaw, start: secondOlderStart, now: now0)
    }
    refreshGate.resumeNext(with: [rawToday])
    await store.receive(
      .summariesLoaded(
        [rawToday], start: advancedStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) {
      applyLoaded(&$0, raw: [rawToday], now: now0, start: secondOlderStart, reload: now0)
    }
    #expect(store.state.rawDays == [rawToday])
    #expect(store.state.historyStartDate == secondOlderStart)
    #expect(
      rawCalls.value == [
        StepsRawCall(start: initialStart.date, end: now0),
        StepsRawCall(start: advancedStart.date, end: olderEnd.date),
        StepsRawCall(start: advancedStart.date, end: now0),
        StepsRawCall(start: secondOlderStart.date, end: secondOlderEnd.date),
      ])
  }

  /// Month math and today-matching use the injected calendar (GMT+14).
  @Test func monthMathAndTodayMatchingUseInjectedCalendar() async throws {
    let now0 = Fixtures.now
    var gmtPlus14 = Calendar(identifier: .gregorian)
    gmtPlus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!
    let expectedStartDay = CalendarDay(
      try #require(
        Fixtures.utcCalendar.date(
          from: DateComponents(year: 2025, month: 4, day: 30, hour: 10))),
      calendar: gmtPlus14)
    let localTodayInstant = try #require(
      Fixtures.utcCalendar.date(
        from: DateComponents(year: 2026, month: 5, day: 21, hour: 2)))
    let rawToday = stepsRawDay(
      CalendarDay(localTodayInstant, calendar: gmtPlus14), steps: 700)
    let enrichedToday = stepsDaily(rawToday.day, steps: 700, goal: 5_000)
    let store = makeStore(now: now0) { dependencies in
      dependencies.calendar = gmtPlus14
      dependencies.activity.rawSummaries = { _, _ in [rawToday] }
    }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded(
        [rawToday], start: expectedStartDay, asOf: rawToday.day, forceWidgetReload: true)
    ) {
      applyLoaded(
        &$0, raw: [rawToday], now: now0, start: expectedStartDay, reload: now0,
        calendar: gmtPlus14)
    }
    #expect(store.state.historyStartDate == expectedStartDay)
    #expect(store.state.today == enrichedToday)
  }

  /// `.task` concatenates refresh then health observation.
  @Test func taskStartsObservationOnlyAfterInitialRefreshCompletes() async throws {
    let now0 = Fixtures.now
    let initialStart = Fixtures.day(2025, 5, 1)
    let rawToday = stepsRawDay(Fixtures.day(2026, 5, 20), steps: 4_200)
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
    #expect(events.value == ["auth", "summaries"])
    #expect(box.invocationCount == 0)
    gate.resumeNext(with: [rawToday])
    await store.receive(
      .summariesLoaded(
        [rawToday], start: initialStart, asOf: Fixtures.today, forceWidgetReload: true)
    ) { applyLoaded(&$0, raw: [rawToday], now: now0, start: initialStart, reload: now0) }
    #expect(events.value == ["auth", "summaries", "observe"])
    #expect(box.invocationCount == 1)
    #expect(box.activeCount == 1)
    box.finishAll()
    await store.finish()
  }

  /// Initial fetch start is start-of-month 12 months ago; failed initial refresh leaves start nil.
  @Test func initialFetchStartAndFailedInitialRefreshDoesNotLockHistoryStart() async throws {
    #expect(StepsFeature.historyPageMonthCount == 12)
    let cases: [(now: DateComponents, expectedStart: CalendarDay)] = [
      (DateComponents(year: 2026, month: 5, day: 20, hour: 12), Fixtures.day(2025, 5, 1)),
      (DateComponents(year: 2026, month: 1, day: 15, hour: 12), Fixtures.day(2025, 1, 1)),
      (DateComponents(year: 2026, month: 12, day: 31, hour: 12), Fixtures.day(2025, 12, 1)),
    ]
    for (components, expectedStart) in cases {
      let now = try #require(Fixtures.utcCalendar.date(from: components))
      let rawCalls = LockIsolated<[StepsRawCall]>([])
      let store = makeStore(now: now) { dependencies in
        dependencies.activity.rawSummaries = { start, end in
          recordRawCall(rawCalls, start: start, end: end)
          return []
        }
      }
      await store.send(.refreshTapped) { $0.isLoading = true }
      #expect(rawCalls.value == [StepsRawCall(start: expectedStart.date, end: now)])
      await store.receive(
        .summariesLoaded(
          [], start: expectedStart, asOf: CalendarDay(now, calendar: Fixtures.utcCalendar),
          forceWidgetReload: true)
      ) {
        applyLoaded(&$0, raw: [], now: now, start: expectedStart, reload: now)
      }
    }
    let authCount = LockIsolated(0)
    let rawCalls = LockIsolated<[StepsRawCall]>([])
    let saveCalls = LockIsolated<[StepsSaveCall]>([])
    let failedStore = makeStore { dependencies in
      dependencies.activity.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.activity.rawSummaries = { start, end in
        recordRawCall(rawCalls, start: start, end: end)
        throw StepTrackingError.healthDataUnavailable
      }
      recordSaves(&dependencies, saveCalls)
    }
    await failedStore.send(.refreshTapped) { $0.isLoading = true }
    await failedStore.receive(.summariesFailed(.healthDataUnavailable)) {
      $0.error = .healthDataUnavailable
      $0.isLoading = false
      $0.isObserving = true
    }
    #expect(failedStore.state.historyStartDate == nil)
    #expect(failedStore.state.days == [])
    #expect(failedStore.state.rawDays == [])
    #expect(saveCalls.value.isEmpty)
    await failedStore.send(.loadMoreHistory)
    #expect(authCount.value == 1)
    #expect(rawCalls.value.count == 1)
    #expect(!failedStore.state.isLoadingMoreHistory)
  }
}

@MainActor
struct CelebrationTests {
  private static let today = Fixtures.day(2026, 5, 20)
  private static let start = Fixtures.day(2025, 5, 1)

  private func makeStore(
    steps: Int, goal: Int = 5_000, loaded: Bool = true, lastCelebrated: CalendarDay? = nil,
    recorded: LockIsolated<[CalendarDay]> = LockIsolated([])
  ) -> TestStoreOf<StepsFeature> {
    let history = Fixtures.history([(Fixtures.day(2026, 1, 1), goal)])
    var state = StepsFeature.State(
      goalHistory: history, today: stepsDaily(Self.today, steps: steps, goal: goal))
    state.rawDays = [stepsRawDay(Self.today, steps: steps)]
    state.days = GoalApplicator.enrich(
      state.rawDays, using: history, calendar: Fixtures.utcCalendar)
    state.lastUpdated = loaded ? Fixtures.now : nil
    state.loadedDay = loaded ? Self.today : nil
    state.isObserving = loaded
    let store = TestStore(initialState: state) {
      StepsFeature()
    } withDependencies: {
      $0.calendar = Fixtures.utcCalendar
      $0.date.now = Fixtures.now
      $0.snapshotCache.save = { _, _ in }
      $0.activity.requestAuthorization = {}
      $0.activity.rawSummaries = { _, _ in [] }
      $0.celebration.lastCelebratedDay = { recorded.value.last ?? lastCelebrated }
      $0.celebration.record = { day in recorded.withValue { $0.append(day) } }
    }
    store.exhaustivity = .off
    return store
  }

  private func load(_ store: TestStoreOf<StepsFeature>, steps: Int) async {
    await store.send(
      .summariesLoaded(
        [stepsRawDay(Self.today, steps: steps)], start: Self.start, asOf: Fixtures.today,
        forceWidgetReload: true))
  }

  @Test func reachingTheGoalCelebratesOnceAndRecordsWhenFinished() async {
    let recorded = LockIsolated<[CalendarDay]>([])
    let store = makeStore(steps: 0, recorded: recorded)
    await load(store, steps: 4_999)
    #expect(store.state.celebration == nil)

    await load(store, steps: 5_000)
    await store.receive(.celebrationStarted(Self.today)) { $0.celebration = Self.today }
    #expect(recorded.value.isEmpty)

    await store.send(.celebrationFinished) {
      $0.celebration = nil
      $0.celebratedDay = Self.today
    }
    await store.finish()
    #expect(recorded.value == [Self.today])

    await load(store, steps: 6_000)
    await store.finish()
    #expect(store.state.celebration == nil)
  }

  @Test func alreadyCelebratedTodayStaysQuiet() async {
    let store = makeStore(steps: 0, lastCelebrated: Self.today)
    await load(store, steps: 9_000)
    await store.finish()
    #expect(store.state.celebration == nil)
  }

  @Test func celebratesAgainOnANewDay() async {
    let store = makeStore(steps: 0, lastCelebrated: Fixtures.day(2026, 5, 19))
    await load(store, steps: 9_000)
    await store.receive(.celebrationStarted(Self.today)) { $0.celebration = Self.today }
  }

  @Test func loweringTheGoalCelebratesAndRaisingItCancels() async {
    let store = makeStore(steps: 5_500, goal: 10_000)
    await store.send(
      .goalHistoryChanged(Fixtures.history([(Fixtures.day(2026, 1, 1), 5_000)])))
    await store.receive(.celebrationStarted(Self.today)) { $0.celebration = Self.today }

    await store.send(
      .goalHistoryChanged(Fixtures.history([(Fixtures.day(2026, 1, 1), 6_000)]))
    ) { $0.celebration = nil }
  }

  @Test func nothingIsCelebratedBeforeTheFirstLoad() async {
    let store = makeStore(steps: 5_500, loaded: false)
    await store.send(
      .goalHistoryChanged(Fixtures.history([(Fixtures.day(2026, 1, 1), 5_000)])))
    await store.finish()
    #expect(store.state.celebration == nil)
  }

  @Test func snapshotCarriesTheLastSevenDaysEndingToday() async {
    let saved = LockIsolated<CachedStepSnapshot?>(nil)
    let store = makeStore(steps: 0)
    store.dependencies.snapshotCache.save = { snapshot, _ in saved.setValue(snapshot) }
    let raws = (8...19).map { stepsRawDay(Fixtures.day(2026, 5, $0), steps: $0 * 100) }
    await store.send(
      .summariesLoaded(raws, start: Self.start, asOf: Fixtures.today, forceWidgetReload: true))
    await store.finish()
    #expect(saved.value?.recentDays.map(\.steps) == [1_400, 1_500, 1_600, 1_700, 1_800, 1_900, 0])
    #expect(saved.value?.recentDays.last == saved.value?.today)
  }

  @Test func aCelebrationMissedYesterdayIsDroppedOnReopening() async {
    let store = makeStore(steps: 9_000)
    await load(store, steps: 9_000)
    await store.receive(.celebrationStarted(Self.today)) { $0.celebration = Self.today }

    store.dependencies.date.now = Fixtures.now.addingTimeInterval(86_400)
    await store.send(.becameActive) {
      $0.celebration = nil
      $0.isLoading = true
    }
    #expect(store.state.today.day == Fixtures.day(2026, 5, 21))
    await store.finish()
  }

  @Test func becomingActiveOnTheSameDayDoesNothing() async {
    let store = makeStore(steps: 1_000)
    store.exhaustivity = .on
    await store.send(.becameActive)
  }

  @Test func becomingActiveRetriesAfterAnError() async {
    let store = makeStore(steps: 1_000)
    await store.send(.summariesFailed(.authorizationDenied))
    await store.send(.becameActive) {
      $0.error = nil
      $0.isLoading = true
    }
    await store.finish()
  }
}
