import ComposableArchitecture
import XCTest

@testable import StepCo

private struct SummaryCall: Equatable {
  let start: Date
  let end: Date
  let history: [StepSettingsSnapshot]
}

private struct SaveCall: Equatable {
  let snapshot: CachedStepSnapshot
  let reloadWidgets: Bool
}

final class AppThrowingStreamBox: @unchecked Sendable {
  typealias Continuation = AsyncThrowingStream<Void, any Error>.Continuation

  private let continuations = LockIsolated<[Continuation]>([])
  private let active = LockIsolated(0)
  private let terminated = LockIsolated(0)

  var invocationCount: Int { continuations.value.count }
  var activeCount: Int { active.value }
  var terminatedCount: Int { terminated.value }

  func make() -> AsyncThrowingStream<Void, any Error> {
    active.withValue { $0 += 1 }
    return AsyncThrowingStream { continuation in
      continuations.withValue { $0.append(continuation) }
      continuation.onTermination = { _ in
        self.active.withValue { $0 -= 1 }
        self.terminated.withValue { $0 += 1 }
      }
    }
  }

  func finishAll() {
    for continuation in continuations.value { continuation.finish() }
  }
}

final class AppSyncStreamBox: @unchecked Sendable {
  typealias Continuation = AsyncStream<SettingsSyncEvent>.Continuation

  private let continuations = LockIsolated<[Continuation]>([])
  private let active = LockIsolated(0)
  private let terminated = LockIsolated(0)

  var invocationCount: Int { continuations.value.count }
  var activeCount: Int { active.value }
  var terminatedCount: Int { terminated.value }

  func make() -> AsyncStream<SettingsSyncEvent> {
    active.withValue { $0 += 1 }
    return AsyncStream { continuation in
      continuations.withValue { $0.append(continuation) }
      continuation.onTermination = { _ in
        self.active.withValue { $0 -= 1 }
        self.terminated.withValue { $0 += 1 }
      }
    }
  }

  func yield(_ event: SettingsSyncEvent, to index: Int = -1) {
    let list = continuations.value
    list[index < 0 ? list.count - 1 : index].yield(event)
  }

  func finishAll() {
    for continuation in continuations.value { continuation.finish() }
  }
}

private final class AppRecorders: @unchecked Sendable {
  let authCount = LockIsolated(0)
  let summaryCalls = LockIsolated<[SummaryCall]>([])
  let saveCalls = LockIsolated<[SaveCall]>([])
  let storageSaveCalls = LockIsolated<[[StepSettingsSnapshot]]>([])
  let publishCalls = LockIsolated<[[StepSettingsSnapshot]]>([])
  let summariesResult = LockIsolated<[DayStepSummary]>([])
  let observeBox = AppThrowingStreamBox()
  let syncBox = AppSyncStreamBox()
}

/// MUTATION (file-wide): glue sends `.steps(.task)` before `.settingsHistoryLoaded`
/// (first summaries call captures `history == []`), refreshes on `loaded` like `Changed`,
/// or drops `historyChanged` — each is caught by exact payloads / recorder arrays below.
@MainActor
final class AppFeatureTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private func makeDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int = 0,
    minute: Int = 0,
    second: Int = 0
  ) throws -> Date {
    try XCTUnwrap(
      calendar.date(
        from: DateComponents(
          year: year,
          month: month,
          day: day,
          hour: hour,
          minute: minute,
          second: second
        )
      )
    )
  }

  private func makeSummary(
    year: Int,
    month: Int,
    day: Int,
    hour: Int = 0,
    steps: Int,
    goal: Int
  ) throws -> DayStepSummary {
    DayStepSummary(
      date: try makeDate(year: year, month: month, day: day, hour: hour),
      steps: steps,
      distanceKilometers: Double(steps) * 0.00075,
      goal: goal
    )
  }

  private func snap(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    hour: Int = 0,
    minute: Int = 0,
    _ targetSteps: Int
  ) throws -> StepSettingsSnapshot {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day, hour: hour, minute: minute),
      targetSteps: targetSteps
    )
  }

  private func makeAppStore(
    initialState: AppFeature.State = AppFeature.State(),
    recorders: AppRecorders,
    now: Date,
    stored: [StepSettingsSnapshot]
  ) -> TestStoreOf<AppFeature> {
    TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      dependencies in
      dependencies.calendar = calendar
      dependencies.date.now = now
      dependencies.settingsStorage.load = { stored }
      dependencies.settingsStorage.save = { history in
        recorders.storageSaveCalls.withValue { $0.append(history) }
      }
      dependencies.settingsSync.events = { recorders.syncBox.make() }
      dependencies.settingsSync.publish = { history in
        recorders.publishCalls.withValue { $0.append(history) }
      }
      dependencies.stepData.requestAuthorization = {
        recorders.authCount.withValue { $0 += 1 }
      }
      dependencies.stepData.summaries = { start, end, history in
        recorders.summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return recorders.summariesResult.value
      }
      dependencies.stepData.observeChanges = { recorders.observeBox.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        recorders.saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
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

  /// Startup sequence shared by A2–A5 (exhaustive; no exhaustivity override).
  /// `currentGoal` is the targetSteps current at `now` under `hStored`.
  private func makeLoadedStore(
    recorders: AppRecorders,
    now: Date,
    hStored: [StepSettingsSnapshot],
    todaySummary: DayStepSummary,
    currentGoal: Int
  ) async -> TestStoreOf<AppFeature> {
    let initialStart = StepsFeature.initialHistoryStartDate(endingAt: now, calendar: calendar)
    let store = makeAppStore(recorders: recorders, now: now, stored: hStored)

    await store.send(.task)
    await store.receive(.settings(.task)) {
      $0.settings.history = hStored
    }
    await store.receive(.settings(.delegate(.loaded(hStored))))
    await store.receive(.steps(.settingsHistoryLoaded(hStored))) {
      $0.steps.settingsHistory = hStored
      $0.steps.today = DayStepSummary(
        date: now,
        steps: 0,
        distanceKilometers: 0,
        goal: currentGoal
      )
    }
    await store.receive(.steps(.task)) {
      $0.steps.isLoading = true
      $0.steps.errorMessage = nil
    }
    await store.receive(
      .steps(.summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true))
    ) {
      $0.steps.days = [todaySummary]
      $0.steps.today = todaySummary
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now
      $0.steps.historyStartDate = initialStart
      $0.steps.lastWidgetReload = now
    }
    return store
  }

  // A1
  /// MUTATION: glue sends `.steps(.task)` before/concurrently instead of concatenated after
  /// `.settingsHistoryLoaded` (first summaries call captures `history == []`), or sends
  /// `.settingsHistoryChanged` for the initial load.
  func testTaskLoadsSettingsBeforeFirstStepsRefresh() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let hStored = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [todaySummary] }

    let store = makeAppStore(recorders: recorders, now: now0, stored: hStored)

    await store.send(.task)
    await store.receive(.settings(.task)) {
      $0.settings.history = hStored
    }
    await store.receive(.settings(.delegate(.loaded(hStored))))
    await store.receive(.steps(.settingsHistoryLoaded(hStored))) {
      $0.steps.settingsHistory = hStored
      $0.steps.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
    }
    // Note: no zero-count assertion here — TestStore processes queued effect actions
    // eagerly during receive's yields, so the concatenated steps.task effect has already
    // started. Ordering is pinned below by the exact captured SummaryCall payload
    // (history == hStored proves settingsHistoryLoaded landed before the first fetch)
    // plus the exhaustive receive order above.

    await store.receive(.steps(.task)) {
      $0.steps.isLoading = true
      $0.steps.errorMessage = nil
    }
    await store.receive(
      .steps(.summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true))
    ) {
      $0.steps.days = [todaySummary]
      $0.steps.today = todaySummary
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
      $0.steps.historyStartDate = initialStart
      $0.steps.lastWidgetReload = now0
    }
    XCTAssertEqual(
      recorders.summaryCalls.value,
      [SummaryCall(start: initialStart, end: now0, history: hStored)]
    )
    XCTAssertEqual(recorders.authCount.value, 1)
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        SaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: todaySummary), reloadWidgets: true)
      ]
    )

    await finishAppStore(store, recorders: recorders)
  }

  // A2
  /// MUTATION: glue maps `historyChanged` to `.settingsHistoryLoaded` (no refresh) or to `.task`.
  /// Adaptation: the plan's intermediate `today = fallback(8_000)` contradicts the code and the
  /// old Repository semantics — `today` is derived from `days` first, and `days` still holds the
  /// old May-20 summary mid-refresh, so `today` is unchanged (goal 9_000) until the refresh lands.
  func testSettingsHistoryChangedTriggersStepsRefreshWithNewHistory() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let hStored = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let hNew = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
      try snap(2026, 5, 20, 8_000),
    ]
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 9_000)
    let todaySummary2 = try makeSummary(year: 2026, month: 5, day: 20, steps: 5_000, goal: 8_000)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [todaySummary] }

    let store = await makeLoadedStore(
      recorders: recorders,
      now: now0,
      hStored: hStored,
      todaySummary: todaySummary,
      currentGoal: 9_000
    )

    recorders.summariesResult.withValue { $0 = [todaySummary2] }

    await store.send(.settings(.targetStepsChanged(8_000))) {
      $0.settings.history = hNew
    }
    await store.receive(.settings(.delegate(.historyChanged(hNew))))
    await store.receive(.steps(.settingsHistoryChanged(hNew))) {
      $0.steps.settingsHistory = hNew
      $0.steps.isLoading = true
      $0.steps.errorMessage = nil
    }
    await store.receive(
      .steps(.summariesLoaded([todaySummary2], start: initialStart, forceWidgetReload: true))
    ) {
      $0.steps.days = [todaySummary2]
      $0.steps.today = todaySummary2
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
      $0.steps.lastWidgetReload = now0
    }
    XCTAssertEqual(recorders.summaryCalls.value.count, 2)
    XCTAssertEqual(recorders.summaryCalls.value[1].history, hNew)
    XCTAssertEqual(recorders.summaryCalls.value[1].start, initialStart)
    XCTAssertEqual(
      recorders.summaryCalls.value[1],
      SummaryCall(start: initialStart, end: now0, history: hNew)
    )

    await finishAppStore(store, recorders: recorders)
  }

  // A3
  /// MUTATION: glue refreshes on `Loaded` in addition to the concatenated `.task` (calls == 2),
  /// or fetches before `settingsHistoryLoaded` lands.
  func testLoadedDelegateDoesNotItselfRefreshSteps() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let hStored = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [todaySummary] }

    let store = makeAppStore(recorders: recorders, now: now0, stored: hStored)

    await store.send(.task)
    await store.receive(.settings(.task)) {
      $0.settings.history = hStored
    }
    await store.receive(.settings(.delegate(.loaded(hStored))))
    await store.receive(.steps(.settingsHistoryLoaded(hStored))) {
      $0.steps.settingsHistory = hStored
      $0.steps.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
    }
    // Note: no zero-count assertion here — TestStore processes queued effect actions
    // eagerly during receive's yields, so the concatenated steps.task effect has already
    // started. Ordering is pinned below by the exact captured SummaryCall payload
    // (history == hStored proves settingsHistoryLoaded landed before the first fetch)
    // plus the exhaustive receive order above.

    await store.receive(.steps(.task)) {
      $0.steps.isLoading = true
    }
    await store.receive(
      .steps(.summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true))
    ) {
      $0.steps.days = [todaySummary]
      $0.steps.today = todaySummary
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
      $0.steps.historyStartDate = initialStart
      $0.steps.lastWidgetReload = now0
    }
    XCTAssertEqual(recorders.summaryCalls.value.count, 1)
    XCTAssertEqual(recorders.summaryCalls.value[0].history, hStored)

    await finishAppStore(store, recorders: recorders)
  }

  // A4
  /// MUTATION: remote change updates settings but glue drops it, or steps refresh uses pre-change history.
  /// Adaptation (see A2): mid-refresh `today` stays the old same-day entry from `days`,
  /// not a fallback with the new goal.
  func testRemoteSyncHistoryFlowsThroughSettingsToStepsRefresh() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let hStored = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let hRemote = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 15, 7_000),
    ]
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 9_000)
    let dRemote = try makeSummary(year: 2026, month: 5, day: 20, steps: 3_000, goal: 7_000)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [todaySummary] }

    let store = await makeLoadedStore(
      recorders: recorders,
      now: now0,
      hStored: hStored,
      todaySummary: todaySummary,
      currentGoal: 9_000
    )

    recorders.summariesResult.withValue { $0 = [dRemote] }
    recorders.syncBox.yield(.received(hRemote))

    await store.receive(.settings(.syncEvent(.received(hRemote)))) {
      $0.settings.history = hRemote
    }
    await store.receive(.settings(.delegate(.historyChanged(hRemote))))
    await store.receive(.steps(.settingsHistoryChanged(hRemote))) {
      $0.steps.settingsHistory = hRemote
      $0.steps.isLoading = true
    }
    await store.receive(
      .steps(
        .summariesLoaded(
          [dRemote],
          start: StepsFeature.initialHistoryStartDate(endingAt: now0, calendar: calendar),
          forceWidgetReload: true))
    ) {
      $0.steps.days = [dRemote]
      $0.steps.today = dRemote
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
    }
    XCTAssertEqual(recorders.storageSaveCalls.value.last, hRemote)
    XCTAssertEqual(recorders.publishCalls.value.last, hRemote)
    XCTAssertEqual(recorders.summaryCalls.value.last?.history, hRemote)
    XCTAssertEqual(recorders.saveCalls.value.last?.reloadWidgets, true)
    XCTAssertEqual(
      recorders.saveCalls.value.last,
      SaveCall(snapshot: CachedStepSnapshot(updatedAt: now0, today: dRemote), reloadWidgets: true)
    )

    await finishAppStore(store, recorders: recorders)
  }

  // A5
  /// MUTATION: glue loops steps→settings (e.g. republishes settings on every steps load).
  func testStepsActionsDoNotTouchSettings() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let hStored = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [todaySummary] }

    let store = await makeLoadedStore(
      recorders: recorders,
      now: now0,
      hStored: hStored,
      todaySummary: todaySummary,
      currentGoal: 9_000
    )

    recorders.storageSaveCalls.withValue { $0 = [] }
    recorders.publishCalls.withValue { $0 = [] }

    await store.send(.steps(.refreshTapped)) {
      $0.steps.isLoading = true
    }
    await store.receive(
      .steps(
        .summariesLoaded(
          [todaySummary],
          start: StepsFeature.initialHistoryStartDate(endingAt: now0, calendar: calendar),
          forceWidgetReload: true))
    ) {
      $0.steps.days = [todaySummary]
      $0.steps.today = todaySummary
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
      $0.steps.lastWidgetReload = now0
    }
    XCTAssertTrue(recorders.storageSaveCalls.value.isEmpty)
    XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    XCTAssertEqual(store.state.settings.history, hStored)

    await finishAppStore(store, recorders: recorders)
  }

  // A6 (Plan-2 A2 variant)
  /// MUTATION: glue maps `historyChanged` to `.settingsHistoryLoaded` (no refresh), or the
  /// steps `Changed` handler does not recompute the fallback `today` from the new history
  /// when `days` contains no today entry.
  func testSettingsHistoryChangedRecomputesFallbackTodayWhenNoTodayInDays() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let hOld = [try snap(2026, 5, 1, 6_000)]
    let hNew = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 20, 9_000),
    ]
    let yesterday = try makeSummary(year: 2026, month: 5, day: 19, steps: 3_000, goal: 6_000)
    let d = try makeSummary(year: 2026, month: 5, day: 20, steps: 1_000, goal: 9_000)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [d] }

    let initialState = AppFeature.State(
      settings: SettingsFeature.State(history: hOld),
      steps: StepsFeature.State(
        days: [yesterday],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 6_000),
        settingsHistory: hOld
      )
    )
    let store = makeAppStore(
      initialState: initialState,
      recorders: recorders,
      now: now0,
      stored: hOld
    )

    await store.send(.settings(.targetStepsChanged(9_000))) {
      $0.settings.history = hNew
    }
    await store.receive(.settings(.delegate(.historyChanged(hNew))))
    await store.receive(.steps(.settingsHistoryChanged(hNew))) {
      $0.steps.settingsHistory = hNew
      $0.steps.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
      $0.steps.isLoading = true
      $0.steps.errorMessage = nil
    }
    await store.receive(.steps(.summariesLoaded([d], start: initialStart, forceWidgetReload: true)))
    {
      $0.steps.days = [d]
      $0.steps.today = d
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
      $0.steps.historyStartDate = initialStart
      $0.steps.lastWidgetReload = now0
    }
    XCTAssertEqual(recorders.storageSaveCalls.value, [hNew])
    XCTAssertEqual(recorders.publishCalls.value, [hNew])
    XCTAssertEqual(
      recorders.summaryCalls.value,
      [SummaryCall(start: initialStart, end: now0, history: hNew)]
    )
    XCTAssertEqual(
      recorders.saveCalls.value,
      [SaveCall(snapshot: CachedStepSnapshot(updatedAt: now0, today: d), reloadWidgets: true)]
    )

    await finishAppStore(store, recorders: recorders)
  }

  // A7 (F1 preseeded settings)
  /// MUTATION: `.task` skips emitting `.loaded(h)` when settings were pre-seeded with
  /// the same history the storage client returns, so steps never receives its history
  /// (or refreshes with `[]`) at startup.
  func testTaskWithPreseededSettingsHistoryStillEmitsLoadedAndRefreshesStepsWithHistory()
    async throws
  {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let h = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 9_000)
    let recorders = AppRecorders()
    recorders.summariesResult.withValue { $0 = [todaySummary] }

    let initialState = AppFeature.State(
      settings: SettingsFeature.State(history: h)
    )
    let store = makeAppStore(
      initialState: initialState,
      recorders: recorders,
      now: now0,
      stored: h
    )

    await store.send(.task)
    await store.receive(.settings(.task))
    await store.receive(.settings(.delegate(.loaded(h))))
    await store.receive(.steps(.settingsHistoryLoaded(h))) {
      $0.steps.settingsHistory = h
      $0.steps.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
    }
    await store.receive(.steps(.task)) {
      $0.steps.isLoading = true
      $0.steps.errorMessage = nil
    }
    await store.receive(
      .steps(.summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true))
    ) {
      $0.steps.days = [todaySummary]
      $0.steps.today = todaySummary
      $0.steps.isLoading = false
      $0.steps.lastUpdated = now0
      $0.steps.historyStartDate = initialStart
      $0.steps.lastWidgetReload = now0
    }
    XCTAssertEqual(
      recorders.summaryCalls.value,
      [SummaryCall(start: initialStart, end: now0, history: h)]
    )
    XCTAssertTrue(recorders.storageSaveCalls.value.isEmpty)
    XCTAssertTrue(recorders.publishCalls.value.isEmpty)
    XCTAssertEqual(
      recorders.saveCalls.value,
      [
        SaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: todaySummary), reloadWidgets: true)
      ]
    )

    await finishAppStore(store, recorders: recorders)
  }
}
