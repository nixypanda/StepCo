import ComposableArchitecture
import XCTest

@testable import StepCo

/// Tests for `StepDataClient.live(service:calendar:)` (TEST_PLAN_1 §6 D1–D4
/// re-done with gregorian-UTC literals + TEST_PLAN_2 §4.5 C1–C5 intents),
/// driven through a fake `StepDataService`. One smoke test asserts
/// `liveValue` still resolves on simulator. No sleeps: synchronization is via
/// signal streams on the fake (started/cancelled) and, in the error test, a
/// 2-second expectation used purely as a failure guard (Plan 2 §0).
@MainActor
final class StepDataClientTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private func makeDate(year: Int, month: Int, day: Int) throws -> Date {
    try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
  }

  private func snap(year: Int, month: Int, day: Int, targetSteps: Int) throws
    -> StepSettingsSnapshot
  {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day),
      targetSteps: targetSteps)
  }

  private func expectedDay(_ date: Date, goal: Int) -> DayStepSummary {
    DayStepSummary(date: date, steps: 1_000, distanceKilometers: 0.75, goal: goal)
  }

  private func makeClient(_ fake: FakeStepDataService) -> StepDataClient {
    StepDataClient.live(service: { fake }, calendar: calendar)
  }

  // MUTATION: client ignores history / maps through `current` only (goals
  // would be [6_000, 6_000, 6_000]), or passes wrong start/end to the service.
  func testSummariesMapsSettingsHistoryToPerDateGoals() async throws {
    let fake = FakeStepDataService(calendar: calendar)
    let client = makeClient(fake)
    let start = try makeDate(year: 2026, month: 1, day: 1)
    let middle = try makeDate(year: 2026, month: 1, day: 2)
    let end = try makeDate(year: 2026, month: 1, day: 3)
    let history = [try snap(year: 2026, month: 1, day: 2, targetSteps: 6_000)]

    let summaries = try await client.summaries(start, end, history)

    XCTAssertEqual(
      summaries,
      [
        expectedDay(start, goal: 5_000),
        expectedDay(middle, goal: 6_000),
        expectedDay(end, goal: 6_000),
      ])
    XCTAssertEqual(fake.summariesCalls.count, 1)
    XCTAssertEqual(fake.summariesCalls.first?.start, start)
    XCTAssertEqual(fake.summariesCalls.first?.end, end)
  }

  // MUTATION: empty history crashes or defaults to 7_500 instead of the
  // pre-install 5_000 fallback.
  func testSummariesWithEmptyHistoryUsesPreInstallGoal() async throws {
    let fake = FakeStepDataService(calendar: calendar)
    let client = makeClient(fake)
    let start = try makeDate(year: 2026, month: 1, day: 1)
    let middle = try makeDate(year: 2026, month: 1, day: 2)
    let end = try makeDate(year: 2026, month: 1, day: 3)

    let summaries = try await client.summaries(start, end, [])

    XCTAssertEqual(
      summaries,
      [
        expectedDay(start, goal: 5_000),
        expectedDay(middle, goal: 5_000),
        expectedDay(end, goal: 5_000),
      ])
  }

  // Plan 2 C1: MUTATION: only the latest snapshot is ever applied (all goals
  // 9_000), or the May-10 boundary lands a day late (May 10 goal stays 6_000).
  func testSummariesMapsMultipleHistoryBoundariesToPerDateGoals() async throws {
    let fake = FakeStepDataService(calendar: calendar)
    let client = makeClient(fake)
    let start = try makeDate(year: 2026, month: 4, day: 30)
    let end = try makeDate(year: 2026, month: 5, day: 12)
    let history = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 10, targetSteps: 9_000),
    ]
    var expectedDates: [Date] = []
    for offset in 0...12 {
      expectedDates.append(
        try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: start)))
    }
    let expectedGoals =
      [5_000] + Array(repeating: 6_000, count: 9)
      + Array(repeating: 9_000, count: 3)

    let summaries = try await client.summaries(start, end, history)

    XCTAssertEqual(
      summaries,
      zip(expectedDates, expectedGoals).map { expectedDay($0, goal: $1) })
    XCTAssertEqual(fake.summariesCalls.count, 1)
    XCTAssertEqual(fake.summariesCalls.first?.start, start)
    XCTAssertEqual(fake.summariesCalls.first?.end, end)
  }

  // Plan 2 C2: MUTATION: authorization not forwarded to the service, forwarded
  // more than once per call, or its error swallowed.
  func testRequestAuthorizationForwardsToService() async throws {
    let fake = FakeStepDataService(calendar: calendar)
    let client = makeClient(fake)

    try await client.requestAuthorization()
    XCTAssertEqual(fake.authorizationCallCount, 1)

    try await client.requestAuthorization()
    XCTAssertEqual(fake.authorizationCallCount, 2)

    fake.authorizationError = StepDataTestError.sample
    do {
      try await client.requestAuthorization()
      XCTFail("expected authorization error to propagate")
    } catch {
      XCTAssertEqual(error.localizedDescription, "Sample error")
    }
    XCTAssertEqual(fake.authorizationCallCount, 3)
  }

  // Plan 2 C3 (B29): MUTATION: bridge does not forward `onChange` yields
  // (first signal never arrives), or `onTermination` does not cancel the
  // service task (cancelled signal never arrives), or yields continue after
  // cancellation (forwarded count exceeds 1).
  func testObserveChangesForwardsServiceCallbacksAndCancelsServiceTask() async throws {
    let fake = FakeStepDataService(calendar: calendar)
    fake.backgroundBehavior = .suspendUntilCancelled
    let client = makeClient(fake)
    let stream = client.observeChanges()
    let forwardedCount = LockIsolated(0)
    let forwardedSignal = SignalBox()
    let consumer = Task {
      do {
        for try await _ in stream {
          forwardedCount.withValue { $0 += 1 }
          forwardedSignal.signal()
        }
      } catch {
        XCTFail("unexpected stream error: \(error)")
      }
    }

    // Deterministically wait until the bridge subscribed to the service.
    var startedIterator = fake.startedSignal.stream().makeAsyncIterator()
    let started: Void? = await startedIterator.next()
    XCTAssertNotNil(started)

    if let handler = fake.onChangeHandler {
      await handler()
    }
    var forwardedIterator = forwardedSignal.stream().makeAsyncIterator()
    let forwarded: Void? = await forwardedIterator.next()
    XCTAssertNotNil(forwarded)
    XCTAssertEqual(forwardedCount.value, 1)

    consumer.cancel()
    await consumer.value

    var cancelledIterator = fake.cancelledSignal.stream().makeAsyncIterator()
    let cancelled: Void? = await cancelledIterator.next()
    XCTAssertNotNil(cancelled)

    // A late service callback after cancellation must not be forwarded.
    if let handler = fake.onChangeHandler {
      await handler()
    }
    XCTAssertEqual(forwardedCount.value, 1)
  }

  // Plan 2 C4: MUTATION: bridge swallows the service error (stream finishes
  // cleanly or parks forever instead of finishing throwing with that error).
  func testObserveChangesFinishesWithErrorWhenServiceThrows() async {
    let fake = FakeStepDataService(calendar: calendar)
    fake.backgroundBehavior = .throwImmediately
    fake.backgroundError = StepDataTestError.sample
    let client = makeClient(fake)
    let stream = client.observeChanges()
    let finished = expectation(description: "stream finishes throwing")
    let caughtError = LockIsolated<Error?>(nil)
    let task = Task {
      do {
        for try await _ in stream {
          XCTFail("no elements expected")
        }
        XCTFail("stream should have finished throwing")
      } catch {
        caughtError.withValue { $0 = error }
        finished.fulfill()
      }
    }

    await fulfillment(of: [finished], timeout: 2.0)
    XCTAssertEqual(caughtError.value?.localizedDescription, "Sample error")
    task.cancel()
  }

  // Smoke: `liveValue` still resolves on simulator (demo service, no throw,
  // one summary per requested day, positive demo steps/distance).
  func testLiveValueResolvesOnSimulator() async throws {
    #if targetEnvironment(simulator)
      try await StepDataClient.liveValue.requestAuthorization()

      let start = try makeDate(year: 2026, month: 1, day: 1)
      let end = try makeDate(year: 2026, month: 1, day: 3)
      let history = [try snap(year: 2025, month: 1, day: 1, targetSteps: 7_500)]

      let summaries = try await StepDataClient.liveValue.summaries(start, end, history)

      XCTAssertEqual(summaries.count, 3)
      XCTAssertTrue(summaries.allSatisfy { $0.steps > 0 && $0.distanceKilometers > 0 })
    #endif
  }
}

private enum StepDataTestError: LocalizedError {
  case sample
  var errorDescription: String? { "Sample error" }
}

/// One-shot latch signal with buffered delivery: subscribing before or after
/// `signal()` both observe it, so tests synchronize without sleeps or polling.
private final class SignalBox: @unchecked Sendable {
  private let continuations = LockIsolated<[AsyncStream<Void>.Continuation]>([])
  private let signalled = LockIsolated(false)

  func stream() -> AsyncStream<Void> {
    AsyncStream { continuation in
      continuations.withValue { $0.append(continuation) }
      if signalled.value {
        continuation.yield(())
      }
    }
  }

  func signal() {
    signalled.withValue { $0 = true }
    for continuation in continuations.value { continuation.yield(()) }
  }
}

@MainActor
private final class FakeStepDataService: StepDataService {
  enum BackgroundBehavior {
    case returnImmediately
    case suspendUntilCancelled
    case throwImmediately
  }

  private let calendar: Calendar
  var authorizationCallCount = 0
  var authorizationError: Error?
  var backgroundBehavior: BackgroundBehavior = .returnImmediately
  var backgroundError: Error?
  private(set) var summariesCalls: [(start: Date, end: Date)] = []
  private(set) var onChangeHandler: (@MainActor () async -> Void)?

  let startedSignal = SignalBox()
  let cancelledSignal = SignalBox()

  init(calendar: Calendar) {
    self.calendar = calendar
  }

  func requestAuthorization() async throws {
    authorizationCallCount += 1
    if let authorizationError {
      throw authorizationError
    }
  }

  func startBackgroundDelivery(onChange: @escaping @MainActor () async -> Void) async throws {
    onChangeHandler = onChange
    startedSignal.signal()
    switch backgroundBehavior {
    case .returnImmediately:
      return
    case .throwImmediately:
      if let backgroundError {
        throw backgroundError
      }
    case .suspendUntilCancelled:
      do {
        try await Task.sleep(nanoseconds: UInt64.max)
      } catch {
        cancelledSignal.signal()
      }
    }
  }

  func summaries(
    from startDate: Date,
    through endDate: Date,
    settingsForDate: (Date) -> StepSettingsSnapshot
  ) async throws -> [DayStepSummary] {
    summariesCalls.append((start: startDate, end: endDate))
    return calendar.days(from: startDate, through: endDate).map { date in
      DayStepSummary(
        date: date,
        steps: 1_000,
        distanceKilometers: 0.75,
        goal: settingsForDate(date).targetSteps)
    }
  }
}
