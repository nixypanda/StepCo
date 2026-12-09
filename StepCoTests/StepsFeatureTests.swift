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

private enum TestError: LocalizedError {
  case sample

  var errorDescription: String? { "Sample error" }
}

final class ThrowingStreamBox: @unchecked Sendable {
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

  func yield(to index: Int = -1) {
    let list = continuations.value
    list[index < 0 ? list.count - 1 : index].yield()
  }

  func finish(to index: Int = -1, throwing error: (any Error)? = nil) {
    let list = continuations.value
    let cont = list[index < 0 ? list.count - 1 : index]
    if let error {
      cont.finish(throwing: error)
    } else {
      cont.finish()
    }
  }

  func finishAll() {
    for continuation in continuations.value { continuation.finish() }
  }
}

private final class GatedSummaries: @unchecked Sendable {
  private let recorded = LockIsolated<[SummaryCall]>([])
  private let pending =
    LockIsolated<[CheckedContinuation<[DayStepSummary], any Error>]>([])
  private let waiters = LockIsolated<[(Int, CheckedContinuation<Void, Never>)]>([])

  var calls: [SummaryCall] { recorded.value }

  func summaries(
    _ start: Date,
    _ end: Date,
    _ history: [StepSettingsSnapshot]
  ) async throws -> [DayStepSummary] {
    recorded.withValue {
      $0.append(SummaryCall(start: start, end: end, history: history))
    }
    let ready = waiters.value.filter { recorded.value.count >= $0.0 }
    waiters.withValue { $0.removeAll { recorded.value.count >= $0.0 } }
    for waiter in ready { waiter.1.resume() }
    return try await withCheckedThrowingContinuation { continuation in
      pending.withValue { $0.append(continuation) }
    }
  }

  func waitForCalls(_ n: Int) async {
    if recorded.value.count >= n { return }
    await withCheckedContinuation { c in
      if recorded.value.count >= n {
        c.resume()
      } else {
        waiters.withValue { $0.append((n, c)) }
      }
    }
  }

  func resumeNext(with result: Result<[DayStepSummary], any Error>) {
    guard !pending.value.isEmpty else {
      XCTFail("resumeNext with no pending summaries call")
      return
    }
    pending.withValue { $0.removeFirst().resume(with: result) }
  }
}

/// MUTATION (file-wide): a reducer that appends instead of replacing `days`, requests the
/// wrong range, drops the force flag, or saves a stale `today` fails the exact
/// send/receive mutations and recorder payloads below.
@MainActor
final class StepsFeatureTests: XCTestCase {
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

  private func makeStore(
    initialState: StepsFeature.State = StepsFeature.State(),
    now: Date,
    configure: @escaping (inout DependencyValues) -> Void = { _ in }
  ) -> TestStoreOf<StepsFeature> {
    TestStore(initialState: initialState) {
      StepsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = calendar
      dependencies.date.now = now
      dependencies.settingsStorage.load = { nil }
      dependencies.settingsStorage.save = { _ in }
      dependencies.settingsSync.events = { .finished }
      dependencies.settingsSync.publish = { _ in }
      dependencies.stepData.requestAuthorization = {}
      dependencies.stepData.summaries = { _, _, _ in [] }
      dependencies.stepData.observeChanges = { .finished() }
      dependencies.snapshotCache.save = { _, _ in }
      configure(&dependencies)
    }
  }

  // S1
  /// MUTATION: refresh appends instead of replacing `days`, or does not set
  /// `historyStartDate` to the initial start, or requests the wrong range.
  func testRefreshTappedLoadsSummariesAndClearsLoading() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [todaySummary]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    XCTAssertEqual(authCount.value, 1)
    XCTAssertEqual(
      summaryCalls.value,
      [SummaryCall(start: initialStart, end: now0, history: [])]
    )

    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      saveCalls.value,
      [
        SaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: todaySummary), reloadWidgets: true)
      ]
    )
  }

  // S2
  /// MUTATION: reducer passes `[]`/stale history to `summaries` (goals would be 5_000).
  func testRefreshPassesSettingsHistoryToSummaries() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let history = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]
    let firstDate = try makeDate(year: 2026, month: 5, day: 1)
    let secondDate = try makeDate(year: 2026, month: 5, day: 10)
    let cal = calendar
    let summaryCalls = LockIsolated<[SummaryCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(settingsHistory: history),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [
          DayStepSummary(
            date: firstDate,
            steps: 1_000,
            distanceKilometers: Double(1_000) * 0.00075,
            goal: StepSettingsHistory.settings(for: firstDate, in: history, calendar: cal)
              .targetSteps
          ),
          DayStepSummary(
            date: secondDate,
            steps: 2_000,
            distanceKilometers: Double(2_000) * 0.00075,
            goal: StepSettingsHistory.settings(for: secondDate, in: history, calendar: cal)
              .targetSteps
          ),
        ]
      }
    }

    let d1 = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 6_000)
    let d2 = try makeSummary(year: 2026, month: 5, day: 10, steps: 2_000, goal: 9_000)

    await store.send(.refreshTapped) { $0.isLoading = true }
    XCTAssertEqual(summaryCalls.value.first?.history, history)

    await store.receive(.summariesLoaded([d1, d2], start: initialStart, forceWidgetReload: true)) {
      $0.days = [d1, d2]
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
  }

  // S3
  /// MUTATION: saves snapshot before `today` is recomputed, or reload flag false on forced refresh.
  func testRefreshTappedSavesSnapshotAndForcesReload() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todayAtNoon = DayStepSummary(
      date: now0,
      steps: 5_000,
      distanceKilometers: 3.75,
      goal: 7_500
    )
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todayAtNoon] }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([todayAtNoon], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todayAtNoon]
      $0.today = todayAtNoon
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      saveCalls.value,
      [
        SaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: todayAtNoon), reloadWidgets: true)
      ]
    )
  }

  // S4
  /// MUTATION: `.task` starts observation before/without the refresh, twice, or force flag false.
  func testTaskRefreshesAndStartsObservingChanges() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [todaySummary]
      }
      dependencies.stepData.observeChanges = { box.make() }
    }

    await store.send(.task) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(box.invocationCount, 1)
    XCTAssertEqual(box.activeCount, 1)
    XCTAssertEqual(authCount.value, 1)
    XCTAssertEqual(summaryCalls.value.count, 1)

    box.finishAll()
    await store.finish()
  }

  // S5
  /// MUTATION: missing throttle (always reload) or updating `lastWidgetReload` on a non-reload.
  func testHealthChangedWithinThrottleDoesNotReloadWidgets() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let at59 = try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 0, second: 59)
    let s1000 = DayStepSummary(date: now0, steps: 1_000, distanceKilometers: 0.75, goal: 7_500)
    let s2000 = DayStepSummary(date: now0, steps: 2_000, distanceKilometers: 1.5, goal: 7_500)
    let clock = LockIsolated(now0)
    let currentSummaries = LockIsolated<[DayStepSummary]>([s1000])
    let saveCalls = LockIsolated<[SaveCall]>([])
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.date = DateGenerator { clock.value }
      dependencies.stepData.summaries = { _, _, _ in currentSummaries.value }
      dependencies.stepData.observeChanges = { box.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(.summariesLoaded([s1000], start: initialStart, forceWidgetReload: true)) {
      $0.days = [s1000]
      $0.today = s1000
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])

    clock.withValue { $0 = at59 }
    currentSummaries.withValue { $0 = [s2000] }

    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(.summariesLoaded([s2000], start: initialStart, forceWidgetReload: false)) {
      $0.days = [s2000]
      $0.today = s2000
      $0.isLoading = false
      $0.lastUpdated = at59
    }
    XCTAssertEqual(
      saveCalls.value,
      [
        SaveCall(snapshot: CachedStepSnapshot(updatedAt: now0, today: s1000), reloadWidgets: true),
        SaveCall(snapshot: CachedStepSnapshot(updatedAt: at59, today: s2000), reloadWidgets: false),
      ]
    )
    XCTAssertEqual(saveCalls.value.last?.snapshot.updatedAt, at59)
    XCTAssertEqual(saveCalls.value.last?.snapshot.today.steps, 2_000)

    box.finishAll()
    await store.finish()
  }

  // S6
  /// MUTATION: `>` instead of `>=` in `now - lastWidgetReload >= 60` at exactly 60s.
  func testHealthChangedAtExactlySixtySecondsReloadsWidgets() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let at60 = try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 1, second: 0)
    let s1000 = DayStepSummary(date: now0, steps: 1_000, distanceKilometers: 0.75, goal: 7_500)
    let s2000 = DayStepSummary(date: now0, steps: 2_000, distanceKilometers: 1.5, goal: 7_500)
    let clock = LockIsolated(now0)
    let currentSummaries = LockIsolated<[DayStepSummary]>([s1000])
    let saveCalls = LockIsolated<[SaveCall]>([])
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.date = DateGenerator { clock.value }
      dependencies.stepData.summaries = { _, _, _ in currentSummaries.value }
      dependencies.stepData.observeChanges = { box.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(.summariesLoaded([s1000], start: initialStart, forceWidgetReload: true)) {
      $0.days = [s1000]
      $0.today = s1000
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])

    clock.withValue { $0 = at60 }
    currentSummaries.withValue { $0 = [s2000] }

    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(.summariesLoaded([s2000], start: initialStart, forceWidgetReload: false)) {
      $0.days = [s2000]
      $0.today = s2000
      $0.isLoading = false
      $0.lastUpdated = at60
      $0.lastWidgetReload = at60
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, true])
    XCTAssertEqual(
      saveCalls.value.last,
      SaveCall(snapshot: CachedStepSnapshot(updatedAt: at60, today: s2000), reloadWidgets: true)
    )

    box.finishAll()
    await store.finish()
  }

  // S5b
  /// MUTATION: `shouldReload` treats nil `lastWidgetReload` as "just reloaded".
  func testFirstUnforcedLoadReloadsWidgets() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todaySummary] }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.healthChanged) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: false)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  // S7
  /// MUTATION: failure clears/replaces `days`, leaves `isLoading`, or writes a snapshot.
  func testRefreshFailureSetsErrorAndKeepsExistingDays() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let existing = try makeSummary(year: 2026, month: 5, day: 20, steps: 3_000, goal: 7_500)
    let authCount = LockIsolated(0)
    let shouldThrow = LockIsolated(false)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { _, _, _ in
        if shouldThrow.value { throw TestError.sample }
        return [existing]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded([existing], start: initialStart, forceWidgetReload: true))
    {
      $0.days = [existing]
      $0.today = existing
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    shouldThrow.withValue { $0 = true }
    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(.summariesFailed("Sample error")) {
      $0.errorMessage = "Sample error"
      $0.isLoading = false
    }
    XCTAssertEqual(store.state.days, [existing])
    XCTAssertEqual(saveCalls.value.count, 1)
    XCTAssertEqual(authCount.value, 2)
  }

  // S7b
  /// MUTATION: summaries fetched before/without authorization, or auth error swallowed.
  func testRefreshAuthorizationFailureSkipsSummaries() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { throw TestError.sample }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed("Sample error")) {
      $0.errorMessage = "Sample error"
      $0.isLoading = false
    }
    XCTAssertEqual(summaryCalls.value.count, 0)
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // S8
  /// MUTATION: merged keeps the older-page entry losing to existing same-day entry,
  /// wrong end date, or snapshot saved on loadMore.
  func testLoadMoreHistoryRequestsPreviousTwelveMonthsAndMergesDays() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let olderStart = try makeDate(year: 2024, month: 5, day: 1)
    let olderEnd = try makeDate(year: 2025, month: 4, day: 30)
    let existing = [
      try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500),
      try makeSummary(year: 2026, month: 5, day: 2, steps: 2_000, goal: 7_500),
    ]
    let older = try makeSummary(year: 2024, month: 5, day: 1, steps: 9_000, goal: 7_500)
    let replacement = try makeSummary(year: 2026, month: 5, day: 1, steps: 5_000, goal: 7_500)
    let callIndex = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        let index = callIndex.withValue { value -> Int in
          defer { value += 1 }
          return value
        }
        return index == 0 ? existing : [older, replacement]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded(existing, start: initialStart, forceWidgetReload: true)) {
      $0.days = existing
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    XCTAssertEqual(
      summaryCalls.value.last,
      SummaryCall(start: olderStart, end: olderEnd, history: [])
    )
    XCTAssertGreaterThanOrEqual(authCount.value, 2)

    await store.receive(.olderSummariesLoaded([older, replacement], start: olderStart)) {
      $0.days = [older, replacement, existing[1]]
      $0.historyStartDate = olderStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertEqual(saveCalls.value.count, 1)
  }

  // S9
  /// MUTATION: fallback goal hardcoded 7_500 instead of `current`, or `Loaded` triggers a refresh.
  func testSettingsHistoryLoadedTodayFallsBackToCurrentGoal() async throws {
    let midnight = try makeDate(year: 2026, month: 5, day: 20)
    let history = [try snap(2026, 5, 1, 8_500)]
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: midnight) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.settingsHistoryLoaded(history)) {
      $0.settingsHistory = history
      $0.today = DayStepSummary(date: midnight, steps: 0, distanceKilometers: 0, goal: 8_500)
    }
    XCTAssertEqual(authCount.value, 0)
    XCTAssertEqual(summaryCalls.value.count, 0)
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // S10
  /// MUTATION: recompute prefers fallback/current goal over the same-day entry in `days`.
  func testSettingsHistoryLoadedKeepsTodayFromDays() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let d = try makeSummary(year: 2026, month: 5, day: 20, hour: 12, steps: 4_000, goal: 6_000)
    let history = [try snap(2026, 5, 1, 9_000)]
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(days: [d], today: d),
      now: now0
    ) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.settingsHistoryLoaded(history)) {
      $0.settingsHistory = history
    }
    XCTAssertEqual(authCount.value, 0)
    XCTAssertEqual(summaryCalls.value.count, 0)
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // S11
  /// MUTATION: `Changed` treated like `Loaded` (no refresh), or refresh with `force: false`.
  func testSettingsHistoryChangedRecomputesTodayAndRefreshesForced() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let tenSecondsAgo = now0.addingTimeInterval(-10)
    let history = [try snap(2026, 5, 1, 9_000)]
    let d = try makeSummary(year: 2026, month: 5, day: 20, steps: 1_000, goal: 9_000)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000),
        lastWidgetReload: tenSecondsAgo
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [d]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.settingsHistoryChanged(history)) {
      $0.settingsHistory = history
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
      $0.isLoading = true
      $0.errorMessage = nil
    }
    XCTAssertEqual(summaryCalls.value.first?.history, history)

    await store.receive(.summariesLoaded([d], start: initialStart, forceWidgetReload: true)) {
      $0.days = [d]
      $0.today = d
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  // S12
  /// MUTATION: `Loaded` starts the refresh effect like `Changed` does.
  func testSettingsHistoryLoadedDoesNotTriggerRefresh() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let d = try makeSummary(year: 2026, month: 5, day: 20, hour: 12, steps: 4_000, goal: 6_000)
    let history = [try snap(2026, 5, 1, 9_000)]
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(days: [d], today: d),
      now: now0
    ) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.settingsHistoryLoaded(history)) {
      $0.settingsHistory = history
    }
    XCTAssertEqual(authCount.value, 0)
    XCTAssertEqual(summaryCalls.value.count, 0)
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  // S13
  /// MUTATION: guard `!isLoadingMoreHistory` removed → second send queues a 2nd summaries call.
  func testLoadMoreHistoryReentrancyGuardIgnoresSecondCallWhileLoading() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let historyStart = try makeDate(year: 2026, month: 5, day: 1)
    let expectedStart = try makeDate(year: 2025, month: 5, day: 1)
    let expectedEnd = try makeDate(year: 2026, month: 4, day: 30)
    let seedDay = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)
    let olderDay = try makeSummary(year: 2025, month: 4, day: 30, steps: 500, goal: 7_500)
    let gate = GatedSummaries()
    let authCount = LockIsolated(0)

    let store = makeStore(
      initialState: StepsFeature.State(
        days: [seedDay],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000),
        historyStartDate: historyStart
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        try await gate.summaries(start, end, history)
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    await gate.waitForCalls(1)
    XCTAssertEqual(
      gate.calls,
      [SummaryCall(start: expectedStart, end: expectedEnd, history: [])]
    )

    await store.send(.loadMoreHistory)
    XCTAssertEqual(gate.calls.count, 1)
    XCTAssertEqual(authCount.value, 1)

    gate.resumeNext(with: .success([olderDay]))
    await store.receive(.olderSummariesLoaded([olderDay], start: expectedStart)) {
      $0.days = [olderDay, seedDay]
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
  }

  // S14
  /// MUTATION: computes a range from `date.now` when days empty, or sets flag before the guard.
  func testLoadMoreHistoryWithNoDaysAndNoHistoryStartIsNoOp() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return []
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.loadMoreHistory)
    XCTAssertEqual(authCount.value, 0)
    XCTAssertEqual(summaryCalls.value.count, 0)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertFalse(store.state.isLoadingMoreHistory)
  }

  // S15
  /// MUTATION: early-returns whenever `days` is empty regardless of `historyStartDate`.
  /// Adaptation per addendum: `olderSummariesLoaded` also recomputes `today`
  /// (fallback goal 5_000 for empty history), which the plan's S15 mutation omitted.
  func testLoadMoreHistoryWithNoDaysButSeededHistoryStartProceeds() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let seededStart = try makeDate(year: 2025, month: 5, day: 1)
    let expectedStart = try makeDate(year: 2024, month: 5, day: 1)
    let expectedEnd = try makeDate(year: 2025, month: 4, day: 30)
    let o = try makeSummary(year: 2024, month: 5, day: 1, steps: 700, goal: 7_500)
    let summaryCalls = LockIsolated<[SummaryCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(historyStartDate: seededStart),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [o]
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    XCTAssertEqual(
      summaryCalls.value,
      [SummaryCall(start: expectedStart, end: expectedEnd, history: [])]
    )

    await store.receive(.olderSummariesLoaded([o], start: expectedStart)) {
      $0.days = [o]
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
  }

  // S16
  /// MUTATION: rolls back `historyStartDate` to nil on failure, or sets it to startOfMonth(start).
  func testLoadMoreHistoryFailureKeepsDaysAndDerivedHistoryStart() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let derivedStart = try makeDate(year: 2026, month: 5, day: 1)
    let expectedStart = try makeDate(year: 2025, month: 5, day: 1)
    let expectedEnd = try makeDate(year: 2026, month: 4, day: 30)
    let seedDay = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(
        days: [seedDay],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        throw TestError.sample
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
      $0.historyStartDate = derivedStart
    }
    await store.receive(.olderSummariesFailed("Sample error")) {
      $0.errorMessage = "Sample error"
      $0.isLoadingMoreHistory = false
    }
    XCTAssertEqual(
      summaryCalls.value,
      [SummaryCall(start: expectedStart, end: expectedEnd, history: [])]
    )
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertEqual(store.state.days, [seedDay])
    XCTAssertEqual(store.state.historyStartDate, derivedStart)
  }

  // S17
  /// MUTATION: missing `cancelInFlight: true` → activeCount 2 and a duplicate healthChanged cycle.
  func testTaskRepeatedDoesNotDuplicateHealthObservation() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todaySummary] }
      dependencies.stepData.observeChanges = { box.make() }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(box.invocationCount, 1)
    XCTAssertEqual(box.activeCount, 1)

    await store.send(.task) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(box.invocationCount, 2)
    XCTAssertEqual(box.activeCount, 1)
    XCTAssertEqual(box.terminatedCount, 1)

    box.yield(to: 0)
    box.yield(to: 1)
    await store.receive(\.healthChanged) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: false)
    ) {
      $0.isLoading = false
      $0.lastUpdated = now0
    }

    box.finishAll()
    await store.finish()
    XCTAssertEqual(box.activeCount, 0)
  }

  // S18
  /// MUTATION: stream error maps to `summariesFailed`, is swallowed, or error string is not localizedDescription.
  func testObserveChangesErrorSetsErrorMessage() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let box = ThrowingStreamBox()
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todaySummary] }
      dependencies.stepData.observeChanges = { box.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.task) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    box.finish(throwing: TestError.sample)
    await store.receive(.healthObservationFailed("Sample error")) {
      $0.errorMessage = "Sample error"
    }
    XCTAssertEqual(saveCalls.value.count, 1)

    box.finishAll()
    await store.finish()
  }

  // S18b
  /// MUTATION: treats normal stream termination as an error.
  func testObserveChangesFinishingCleanlyIsSilent() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todaySummary] }
      dependencies.stepData.observeChanges = { box.make() }
    }

    await store.send(.task) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    box.finish()
    box.finishAll()
    await store.finish()
    XCTAssertNil(store.state.errorMessage)
    XCTAssertEqual(store.state.days, [todaySummary])
  }

  // S19
  /// MUTATION: refresh merges/appends, or ignores seeded `historyStartDate`.
  func testRefreshReplacesDaysNotAppends() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    // Seeded start deliberately differs from the recomputed initial start for now0
    // (2025-05-01), so honouring vs. recomputing it is distinguishable.
    let seededStart = try makeDate(year: 2025, month: 1, day: 1)
    let a = try makeSummary(year: 2026, month: 5, day: 18, steps: 1_000, goal: 7_500)
    let b = try makeSummary(year: 2026, month: 5, day: 19, steps: 2_000, goal: 7_500)
    let c = try makeSummary(year: 2026, month: 5, day: 20, steps: 3_000, goal: 7_500)
    let summaryCalls = LockIsolated<[SummaryCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(days: [a, b], today: c, historyStartDate: seededStart),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [c]
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded([c], start: seededStart, forceWidgetReload: true)) {
      $0.days = [c]
      $0.today = c
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(summaryCalls.value.first?.start, seededStart)
    XCTAssertEqual(
      summaryCalls.value,
      [SummaryCall(start: seededStart, end: now0, history: [])]
    )
  }

  // S20
  /// MUTATION: dedupe key is raw `date`, result unsorted, or winner is the existing entry.
  func testLoadMoreHistoryMergesDedupesAndSorts() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let historyStart = try makeDate(year: 2026, month: 5, day: 1)
    let expectedStart = try makeDate(year: 2025, month: 5, day: 1)
    let may2 = try makeSummary(year: 2026, month: 5, day: 2, steps: 2_000, goal: 7_500)
    let may1Old = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)
    let apr30 = try makeSummary(year: 2026, month: 4, day: 30, steps: 500, goal: 7_500)
    let may1New = DayStepSummary(
      date: try makeDate(year: 2026, month: 5, day: 1, hour: 12),
      steps: 5_000,
      distanceKilometers: 3.75,
      goal: 7_500
    )

    let store = makeStore(
      initialState: StepsFeature.State(
        days: [may2, may1Old],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000),
        historyStartDate: historyStart
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [apr30, may1New] }
    }

    await store.send(.loadMoreHistory) { $0.isLoadingMoreHistory = true }
    await store.receive(.olderSummariesLoaded([apr30, may1New], start: expectedStart)) {
      $0.days = [apr30, may1New, may2]
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertEqual(store.state.days.count, 3)
    XCTAssertEqual(
      store.state.days[1].date,
      try makeDate(year: 2026, month: 5, day: 1, hour: 12)
    )
  }

  // S21
  /// MUTATION: second request captures in-flight old history, or `Changed` during load is dropped.
  func testSettingsHistoryChangedDuringInFlightRefreshUsesNewHistory() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let history = [try snap(2026, 5, 1, 9_000)]
    let dOld = try makeSummary(year: 2026, month: 5, day: 20, steps: 1_000, goal: 5_000)
    let dNew = try makeSummary(year: 2026, month: 5, day: 20, steps: 2_000, goal: 9_000)
    let gate = GatedSummaries()
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        try await gate.summaries(start, end, history)
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)
    XCTAssertEqual(gate.calls[0].history, [])

    await store.send(.settingsHistoryChanged(history)) {
      $0.settingsHistory = history
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await gate.waitForCalls(2)
    XCTAssertEqual(gate.calls[1].history, history)
    XCTAssertEqual(gate.calls[1].start, initialStart)

    gate.resumeNext(with: .success([dOld]))
    await store.receive(.summariesLoaded([dOld], start: initialStart, forceWidgetReload: true)) {
      $0.days = [dOld]
      $0.today = dOld
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    gate.resumeNext(with: .success([dNew]))
    await store.receive(.summariesLoaded([dNew], start: initialStart, forceWidgetReload: true)) {
      $0.days = [dNew]
      $0.today = dNew
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.days, [dNew])
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, true])
    XCTAssertEqual(authCount.value, 2)
  }

  // S22
  /// MUTATION: `Loaded` behaves like `Changed` mid-load, or does not recompute `today` synchronously.
  func testSettingsHistoryLoadedDuringInFlightRefreshDoesNotStartSecondLoad() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let history = [try snap(2026, 5, 1, 9_000)]
    let d = try makeSummary(year: 2026, month: 5, day: 20, steps: 1_500, goal: 7_500)
    let gate = GatedSummaries()
    let authCount = LockIsolated(0)

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        try await gate.summaries(start, end, history)
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await gate.waitForCalls(1)

    await store.send(.settingsHistoryLoaded(history)) {
      $0.settingsHistory = history
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
    }
    XCTAssertEqual(gate.calls.count, 1)
    XCTAssertEqual(authCount.value, 1)

    gate.resumeNext(with: .success([d]))
    await store.receive(.summariesLoaded([d], start: initialStart, forceWidgetReload: true)) {
      $0.days = [d]
      $0.today = d
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
  }

  // S23
  /// MUTATION: `refreshTapped` wired to `force: false`.
  func testRefreshTappedForcesReloadFlagInLoadedPayload() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(lastWidgetReload: now0),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todaySummary] }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  // Plan-2 adversarial additions (bugs B02, B03, B04+B05, B16, B17, B19, B20, B23, B32, B33)

  /// MUTATION (B02): refresh after loadMore recomputes the initial year-ago start
  /// instead of honouring the advanced `historyStartDate`.
  func testRefreshAfterLoadMoreUsesAdvancedHistoryStartDate() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let advancedStart = try makeDate(year: 2024, month: 5, day: 1)
    let olderEnd = try makeDate(year: 2025, month: 4, day: 30)
    let existing = [
      try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500),
      try makeSummary(year: 2026, month: 5, day: 2, steps: 2_000, goal: 7_500),
    ]
    let older = try makeSummary(year: 2024, month: 5, day: 1, steps: 9_000, goal: 7_500)
    let replacement = try makeSummary(year: 2026, month: 5, day: 1, steps: 5_000, goal: 7_500)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let pages: [[DayStepSummary]] = [existing, [older, replacement], [todaySummary]]
    let callIndex = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        let index = callIndex.withValue { value -> Int in
          defer { value += 1 }
          return value
        }
        return pages[index]
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded(existing, start: initialStart, forceWidgetReload: true)) {
      $0.days = existing
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    await store.receive(.olderSummariesLoaded([older, replacement], start: advancedStart)) {
      $0.days = [older, replacement, existing[1]]
      $0.historyStartDate = advancedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    XCTAssertEqual(summaryCalls.value.last?.start, advancedStart)
    await store.receive(
      .summariesLoaded([todaySummary], start: advancedStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      summaryCalls.value,
      [
        SummaryCall(start: initialStart, end: now0, history: []),
        SummaryCall(start: advancedStart, end: olderEnd, history: []),
        SummaryCall(start: advancedStart, end: now0, history: []),
      ]
    )
    XCTAssertEqual(store.state.historyStartDate, advancedStart)
  }

  /// MUTATION (B03): loadMore derives the page from raw `days.min()` (2026-03-15)
  /// instead of `startOfMonth` (2026-03-01), shifting both request bounds.
  func testLoadMoreWithoutHistoryStartUsesStartOfMonthOfEarliestDay() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let derivedStart = try makeDate(year: 2026, month: 3, day: 1)
    let expectedStart = try makeDate(year: 2025, month: 3, day: 1)
    let expectedEnd = try makeDate(year: 2026, month: 2, day: 28)
    let seedDay = try makeSummary(year: 2026, month: 3, day: 15, steps: 500, goal: 7_500)
    let olderDay = try makeSummary(year: 2025, month: 3, day: 1, steps: 700, goal: 7_500)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(
        days: [seedDay],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        return [olderDay]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
      $0.historyStartDate = derivedStart
    }
    XCTAssertEqual(
      summaryCalls.value,
      [SummaryCall(start: expectedStart, end: expectedEnd, history: [])]
    )

    await store.receive(.olderSummariesLoaded([olderDay], start: expectedStart)) {
      $0.days = [olderDay, seedDay]
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertTrue(saveCalls.value.isEmpty)
  }

  /// MUTATION (B04+B05): throttle uses `>` instead of `>=` at exactly 60s, or advances
  /// `lastWidgetReload` on the throttled (59s) step so the 60s step stays throttled.
  func testWidgetReloadThrottleChainAt59Then60Seconds() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let at59 = try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 0, second: 59)
    let at60 = try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 1, second: 0)
    let s1000 = DayStepSummary(date: now0, steps: 1_000, distanceKilometers: 0.75, goal: 7_500)
    let s2000 = DayStepSummary(date: now0, steps: 2_000, distanceKilometers: 1.5, goal: 7_500)
    let s3000 = DayStepSummary(date: now0, steps: 3_000, distanceKilometers: 2.25, goal: 7_500)
    let clock = LockIsolated(now0)
    let currentSummaries = LockIsolated<[DayStepSummary]>([s1000])
    let saveCalls = LockIsolated<[SaveCall]>([])
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.date = DateGenerator { clock.value }
      dependencies.stepData.summaries = { _, _, _ in currentSummaries.value }
      dependencies.stepData.observeChanges = { box.make() }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.task) { $0.isLoading = true }
    await store.receive(.summariesLoaded([s1000], start: initialStart, forceWidgetReload: true)) {
      $0.days = [s1000]
      $0.today = s1000
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }

    clock.withValue { $0 = at59 }
    currentSummaries.withValue { $0 = [s2000] }
    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(.summariesLoaded([s2000], start: initialStart, forceWidgetReload: false)) {
      $0.days = [s2000]
      $0.today = s2000
      $0.isLoading = false
      $0.lastUpdated = at59
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, false])
    XCTAssertEqual(store.state.lastWidgetReload, now0)

    clock.withValue { $0 = at60 }
    currentSummaries.withValue { $0 = [s3000] }
    await store.send(.healthChanged) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(.summariesLoaded([s3000], start: initialStart, forceWidgetReload: false)) {
      $0.days = [s3000]
      $0.today = s3000
      $0.isLoading = false
      $0.lastUpdated = at60
      $0.lastWidgetReload = at60
    }
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true, false, true])

    box.finishAll()
    await store.finish()
  }

  /// MUTATION (B16): snapshot is saved before `days`/`today` are updated, so the saved
  /// snapshot carries the stale seeded `today` instead of the recomputed one.
  func testSnapshotSavedWithRecomputedTodayNotStaleSeededToday() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let staleToday = DayStepSummary(
      date: try makeDate(year: 2020, month: 1, day: 1),
      steps: 0,
      distanceKilometers: 0,
      goal: 1
    )
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(today: staleToday),
      now: now0
    ) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [todaySummary] }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      saveCalls.value,
      [
        SaveCall(
          snapshot: CachedStepSnapshot(updatedAt: now0, today: todaySummary), reloadWidgets: true)
      ]
    )
  }

  /// MUTATION (B17): loadMoreHistory saves a snapshot and/or reloads widgets.
  func testLoadMoreHistoryDoesNotSaveSnapshotOrReloadWidgets() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let historyStart = try makeDate(year: 2026, month: 5, day: 1)
    let expectedStart = try makeDate(year: 2025, month: 5, day: 1)
    let seedDay = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)
    let olderDay = try makeSummary(year: 2025, month: 4, day: 30, steps: 500, goal: 7_500)
    let saveCalls = LockIsolated<[SaveCall]>([])
    let authCount = LockIsolated(0)

    let store = makeStore(
      initialState: StepsFeature.State(
        days: [seedDay],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000),
        historyStartDate: historyStart
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { _, _, _ in [olderDay] }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    await store.receive(.olderSummariesLoaded([olderDay], start: expectedStart)) {
      $0.days = [olderDay, seedDay]
      $0.historyStartDate = expectedStart
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertEqual(authCount.value, 1)
  }

  /// MUTATION (B19): `errorMessage` from a previous failure survives the next refresh.
  func testRefreshClearsPreviousErrorOnNextRefresh() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let shouldThrow = LockIsolated(true)
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { _, _, _ in
        if shouldThrow.value { throw TestError.sample }
        return [todaySummary]
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed("Sample error")) {
      $0.errorMessage = "Sample error"
      $0.isLoading = false
    }
    XCTAssertEqual(store.state.errorMessage, "Sample error")

    shouldThrow.withValue { $0 = false }
    await store.send(.refreshTapped) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertNil(store.state.errorMessage)
    XCTAssertEqual(authCount.value, 2)
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  /// MUTATION (B20): `today` picks the first same-day summary instead of the last.
  func testTodayUsesLastSameDaySummaryFromRefresh() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let morning = try makeSummary(year: 2026, month: 5, day: 20, steps: 100, goal: 7_500)
    let noon = try makeSummary(year: 2026, month: 5, day: 20, hour: 12, steps: 900, goal: 7_500)

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in [morning, noon] }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([morning, noon], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [morning, noon]
      $0.today = noon
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.today, noon)
  }

  /// MUTATION (B23): a failed initial refresh sets `historyStartDate`, so a later
  /// loadMore fires a page request instead of being a no-op.
  func testFailedInitialRefreshDoesNotSetHistoryStartDate() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let authCount = LockIsolated(0)
    let summaryCalls = LockIsolated<[SummaryCall]>([])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        summaryCalls.withValue {
          $0.append(SummaryCall(start: start, end: end, history: history))
        }
        throw TestError.sample
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesFailed("Sample error")) {
      $0.errorMessage = "Sample error"
      $0.isLoading = false
    }
    XCTAssertNil(store.state.historyStartDate)
    XCTAssertEqual(store.state.days, [])
    XCTAssertTrue(saveCalls.value.isEmpty)

    await store.send(.loadMoreHistory)
    XCTAssertEqual(authCount.value, 1)
    XCTAssertEqual(summaryCalls.value.count, 1)
    XCTAssertFalse(store.state.isLoadingMoreHistory)
  }

  /// MUTATION (B32): month math uses `Calendar.current` instead of the injected calendar.
  /// With GMT+14, start-of-month for (now − 12mo) is 2025-04-30T10:00Z, not 2025-05-01T00:00Z.
  func testMonthMathUsesInjectedCalendar() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let expectedStart = try makeDate(year: 2025, month: 4, day: 30, hour: 10)
    var gmtPlus14 = Calendar(identifier: .gregorian)
    gmtPlus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!

    let store = makeStore(now: now0) { dependencies in
      dependencies.calendar = gmtPlus14
      dependencies.stepData.summaries = { _, _, _ in [] }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded([], start: expectedStart, forceWidgetReload: true)) {
      $0.today = DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = expectedStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.historyStartDate, expectedStart)
  }

  /// MUTATION (B33): today-matching uses `Calendar.current` instead of the injected calendar.
  /// now0 is 2026-05-21 02:00 at GMT+14; the summary at 2026-05-21T02:00Z is the same local
  /// day there, but a different day in UTC (and in the simulator's local timezone).
  func testTodayMatchingUsesInjectedCalendar() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let expectedStart = try makeDate(year: 2025, month: 4, day: 30, hour: 10)
    var gmtPlus14 = Calendar(identifier: .gregorian)
    gmtPlus14.timeZone = TimeZone(secondsFromGMT: 14 * 3_600)!
    let localToday = DayStepSummary(
      date: try makeDate(year: 2026, month: 5, day: 21, hour: 2),
      steps: 700,
      distanceKilometers: Double(700) * 0.00075,
      goal: 7_500
    )

    let store = makeStore(now: now0) { dependencies in
      dependencies.calendar = gmtPlus14
      dependencies.stepData.summaries = { _, _, _ in [localToday] }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(
      .summariesLoaded([localToday], start: expectedStart, forceWidgetReload: true)
    ) {
      $0.days = [localToday]
      $0.today = localToday
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = expectedStart
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.today, localToday)
  }

  // Adversarial-review additions (F2 fetch-start payloads, F3 concatenate task, F4 sync save)

  /// MUTATION (F2): a refresh response landing after loadMore must reset
  /// `historyStartDate` to its own fetch start (S0), not keep the start recomputed
  /// from the older page; `days` is replaced by the refresh payload only.
  func testRefreshResponseAfterLoadMoreResetsHistoryStartToItsOwnFetchStart() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let s0 = try makeDate(year: 2026, month: 5, day: 1)
    let s0Minus12Months = try makeDate(year: 2025, month: 5, day: 1)
    let s0Minus1Day = try makeDate(year: 2026, month: 4, day: 30)
    let seedDay = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)
    let olderDay = try makeSummary(year: 2025, month: 4, day: 30, steps: 500, goal: 7_500)
    let refreshDay = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let refreshGate = GatedSummaries()
    let olderGate = GatedSummaries()
    let authCount = LockIsolated(0)
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(
      initialState: StepsFeature.State(
        days: [seedDay],
        today: DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000),
        historyStartDate: s0
      ),
      now: now0
    ) { dependencies in
      dependencies.stepData.requestAuthorization = { authCount.withValue { $0 += 1 } }
      dependencies.stepData.summaries = { start, end, history in
        if start == s0 {
          return try await refreshGate.summaries(start, end, history)
        }
        return try await olderGate.summaries(start, end, history)
      }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await refreshGate.waitForCalls(1)
    XCTAssertEqual(
      refreshGate.calls,
      [SummaryCall(start: s0, end: now0, history: [])]
    )

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    await olderGate.waitForCalls(1)
    XCTAssertEqual(
      olderGate.calls,
      [SummaryCall(start: s0Minus12Months, end: s0Minus1Day, history: [])]
    )

    olderGate.resumeNext(with: .success([olderDay]))
    await store.receive(.olderSummariesLoaded([olderDay], start: s0Minus12Months)) {
      $0.days = [olderDay, seedDay]
      $0.historyStartDate = s0Minus12Months
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }

    refreshGate.resumeNext(with: .success([refreshDay]))
    await store.receive(.summariesLoaded([refreshDay], start: s0, forceWidgetReload: true)) {
      $0.days = [refreshDay]
      $0.today = refreshDay
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = s0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(store.state.days, [refreshDay])
    XCTAssertEqual(store.state.historyStartDate, s0)

    await store.send(.loadMoreHistory) {
      $0.isLoadingMoreHistory = true
      $0.errorMessage = nil
    }
    await olderGate.waitForCalls(2)
    XCTAssertEqual(
      olderGate.calls.last,
      SummaryCall(start: s0Minus12Months, end: s0Minus1Day, history: [])
    )

    olderGate.resumeNext(with: .success([]))
    await store.receive(.olderSummariesLoaded([], start: s0Minus12Months)) {
      $0.historyStartDate = s0Minus12Months
      $0.lastUpdated = now0
      $0.isLoadingMoreHistory = false
    }
    XCTAssertEqual(authCount.value, 3)
    XCTAssertEqual(saveCalls.value.map(\.reloadWidgets), [true])
  }

  /// MUTATION (F3): `.task` starts health observation concurrently with (or before)
  /// the initial refresh, so `observeChanges` is called while summaries is in flight.
  func testTaskStartsObservationOnlyAfterInitialRefreshCompletes() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let todaySummary = try makeSummary(year: 2026, month: 5, day: 20, steps: 4_200, goal: 7_500)
    let events = LockIsolated<[String]>([])
    let gate = GatedSummaries()
    let box = ThrowingStreamBox()

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.requestAuthorization = {
        events.withValue { $0.append("auth") }
      }
      dependencies.stepData.summaries = { start, end, history in
        events.withValue { $0.append("summaries") }
        return try await gate.summaries(start, end, history)
      }
      dependencies.stepData.observeChanges = {
        events.withValue { $0.append("observe") }
        return box.make()
      }
    }

    await store.send(.task) {
      $0.isLoading = true
      $0.errorMessage = nil
    }
    await gate.waitForCalls(1)
    XCTAssertEqual(events.value, ["auth", "summaries"])
    XCTAssertEqual(box.invocationCount, 0)

    gate.resumeNext(with: .success([todaySummary]))
    await store.receive(
      .summariesLoaded([todaySummary], start: initialStart, forceWidgetReload: true)
    ) {
      $0.days = [todaySummary]
      $0.today = todaySummary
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

  /// MUTATION (F4): the snapshot save is deferred to a separate effect, so it is not
  /// yet recorded when `receive(.summariesLoaded)` returns (or saves land out of order).
  func testSnapshotSaveHappensInSameStepAsSummariesLoaded() async throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let initialStart = try makeDate(year: 2025, month: 5, day: 1)
    let today1 = try makeSummary(year: 2026, month: 5, day: 20, steps: 1_000, goal: 7_500)
    let today2 = try makeSummary(year: 2026, month: 5, day: 20, steps: 2_000, goal: 7_500)
    let currentSummaries = LockIsolated<[DayStepSummary]>([today1])
    let saveCalls = LockIsolated<[SaveCall]>([])

    let store = makeStore(now: now0) { dependencies in
      dependencies.stepData.summaries = { _, _, _ in currentSummaries.value }
      dependencies.snapshotCache.save = { snapshot, reloadWidgets in
        saveCalls.withValue {
          $0.append(SaveCall(snapshot: snapshot, reloadWidgets: reloadWidgets))
        }
      }
    }

    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded([today1], start: initialStart, forceWidgetReload: true)) {
      $0.days = [today1]
      $0.today = today1
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.historyStartDate = initialStart
      $0.lastWidgetReload = now0
    }
    // No store.finish() (and no yield) before this assertion: the save must already
    // have happened synchronously inside the summariesLoaded step.
    XCTAssertEqual(
      saveCalls.value,
      [SaveCall(snapshot: CachedStepSnapshot(updatedAt: now0, today: today1), reloadWidgets: true)]
    )

    currentSummaries.withValue { $0 = [today2] }
    await store.send(.refreshTapped) { $0.isLoading = true }
    await store.receive(.summariesLoaded([today2], start: initialStart, forceWidgetReload: true)) {
      $0.days = [today2]
      $0.today = today2
      $0.isLoading = false
      $0.lastUpdated = now0
      $0.lastWidgetReload = now0
    }
    XCTAssertEqual(
      saveCalls.value,
      [
        SaveCall(snapshot: CachedStepSnapshot(updatedAt: now0, today: today1), reloadWidgets: true),
        SaveCall(snapshot: CachedStepSnapshot(updatedAt: now0, today: today2), reloadWidgets: true),
      ]
    )
  }

  // Pure helpers (§3.0 + addendum: merged/startOfMonth/initialHistoryStartDate/shouldReloadWidgets/todaySummary)

  /// MUTATION: dedupe key is raw `date` instead of `startOfDay(date)` (count 4 / wrong winner),
  /// or the winner is start-of-day-normalized instead of kept verbatim.
  func testMergedDedupesByDayLastWinsAndSorts() throws {
    let may2 = try makeSummary(year: 2026, month: 5, day: 2, steps: 2_000, goal: 7_500)
    let may1T00 = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)
    let may1T12 = DayStepSummary(
      date: try makeDate(year: 2026, month: 5, day: 1, hour: 12),
      steps: 5_000,
      distanceKilometers: 3.75,
      goal: 7_500
    )
    let apr30 = try makeSummary(year: 2026, month: 4, day: 30, steps: 500, goal: 7_500)

    let result = StepsFeature.merged([may2, may1T00, may1T12, apr30], calendar: calendar)

    XCTAssertEqual(result, [apr30, may1T12, may2])
    XCTAssertEqual(result.count, 3)
    XCTAssertEqual(result[1].date, may1T12.date)
  }

  /// MUTATION: dedupe keeps first occurrence per day instead of last-in-array.
  func testMergedSameDayLaterInArrayWins() throws {
    let may1T12 = DayStepSummary(
      date: try makeDate(year: 2026, month: 5, day: 1, hour: 12),
      steps: 5_000,
      distanceKilometers: 3.75,
      goal: 7_500
    )
    let may1T00 = try makeSummary(year: 2026, month: 5, day: 1, steps: 1_000, goal: 7_500)

    XCTAssertEqual(
      StepsFeature.merged([may1T12, may1T00], calendar: calendar),
      [may1T00]
    )
    XCTAssertEqual(StepsFeature.merged([], calendar: calendar), [])
  }

  /// MUTATION: `startOfMonth` returns the date itself / startOfDay instead of the month's first day at midnight.
  func testStartOfMonthReturnsFirstOfMonthMidnight() throws {
    XCTAssertEqual(
      StepsFeature.startOfMonth(
        for: try makeDate(year: 2026, month: 5, day: 20, hour: 12),
        calendar: calendar
      ),
      try makeDate(year: 2026, month: 5, day: 1)
    )
    XCTAssertEqual(
      StepsFeature.startOfMonth(
        for: try makeDate(year: 2026, month: 5, day: 1, hour: 12),
        calendar: calendar
      ),
      try makeDate(year: 2026, month: 5, day: 1)
    )
    XCTAssertEqual(
      StepsFeature.startOfMonth(
        for: try makeDate(year: 2024, month: 2, day: 29, hour: 23),
        calendar: calendar
      ),
      try makeDate(year: 2024, month: 2, day: 1)
    )
  }

  /// MUTATION: initial start is 12 months ago without start-of-month normalization,
  /// or page size is not 12 months.
  func testInitialHistoryStartDateIsStartOfMonthTwelveMonthsAgo() throws {
    XCTAssertEqual(StepsFeature.historyPageMonthCount, 12)
    XCTAssertEqual(
      StepsFeature.initialHistoryStartDate(
        endingAt: try makeDate(year: 2026, month: 5, day: 20, hour: 12),
        calendar: calendar
      ),
      try makeDate(year: 2025, month: 5, day: 1)
    )
    XCTAssertEqual(
      StepsFeature.initialHistoryStartDate(
        endingAt: try makeDate(year: 2026, month: 1, day: 15, hour: 12),
        calendar: calendar
      ),
      try makeDate(year: 2025, month: 1, day: 1)
    )
    XCTAssertEqual(
      StepsFeature.initialHistoryStartDate(
        endingAt: try makeDate(year: 2026, month: 12, day: 31),
        calendar: calendar
      ),
      try makeDate(year: 2025, month: 12, day: 1)
    )
  }

  /// MUTATION: nil clause missing, `>` instead of `>=` at exactly 60s, or interval is not 60.
  func testShouldReloadWidgetsNilBoundaryAndAfterInterval() throws {
    let t0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    XCTAssertEqual(StepsFeature.widgetReloadInterval, 60)
    XCTAssertTrue(StepsFeature.shouldReloadWidgets(lastWidgetReload: nil, now: t0))
    XCTAssertFalse(StepsFeature.shouldReloadWidgets(lastWidgetReload: t0, now: t0))
    XCTAssertFalse(
      StepsFeature.shouldReloadWidgets(
        lastWidgetReload: t0,
        now: try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 0, second: 59)
      )
    )
    XCTAssertTrue(
      StepsFeature.shouldReloadWidgets(
        lastWidgetReload: t0,
        now: try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 1, second: 0)
      )
    )
    XCTAssertTrue(
      StepsFeature.shouldReloadWidgets(
        lastWidgetReload: t0,
        now: try makeDate(year: 2026, month: 5, day: 20, hour: 12, minute: 1, second: 1)
      )
    )
    XCTAssertFalse(
      StepsFeature.shouldReloadWidgets(
        lastWidgetReload: t0,
        now: t0.addingTimeInterval(-1)
      )
    )
  }

  /// MUTATION: `todaySummary` returns the first same-day entry, or the fallback when a same-day entry exists.
  func testTodaySummaryReturnsLastSameDayEntry() throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let morning = try makeSummary(year: 2026, month: 5, day: 20, steps: 1_000, goal: 6_000)
    let yesterday = try makeSummary(year: 2026, month: 5, day: 19, steps: 9_999, goal: 6_000)
    let noon = try makeSummary(year: 2026, month: 5, day: 20, hour: 12, steps: 2_000, goal: 7_000)
    let history = [try snap(2026, 5, 1, 9_000)]

    XCTAssertEqual(
      StepsFeature.todaySummary(
        days: [morning, yesterday, noon],
        settingsHistory: history,
        now: now0,
        calendar: calendar
      ),
      noon
    )
  }

  /// MUTATION: fallback goal hardcoded/default 7_500, or fallback date is startOfDay instead of `now`.
  func testTodaySummaryFallsBackToCurrentGoalWhenNoTodayEntry() throws {
    let now0 = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let yesterday = try makeSummary(year: 2026, month: 5, day: 19, steps: 5_000, goal: 6_000)
    let history = [
      try snap(2026, 5, 1, 6_000),
      try snap(2026, 5, 10, 9_000),
    ]

    XCTAssertEqual(
      StepsFeature.todaySummary(
        days: [yesterday],
        settingsHistory: history,
        now: now0,
        calendar: calendar
      ),
      DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 9_000)
    )
    XCTAssertEqual(
      StepsFeature.todaySummary(
        days: [],
        settingsHistory: [],
        now: now0,
        calendar: calendar
      ),
      DayStepSummary(date: now0, steps: 0, distanceKilometers: 0, goal: 5_000)
    )
  }
}
