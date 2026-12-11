import ComposableArchitecture
import XCTest

@testable import StepCo

/// Tests for `ActivityClient.live(service:)` (Application client) + the
/// simulator `ActivitySourceFactory` smoke, driven through a fake
/// `ActivitySource`. The old goal-mapping summaries tests are deleted here:
/// `rawSummaries` returns raw activity with no per-date goals to map —
/// per-date enrichment is pinned by Core's `GoalApplicator` tests (C1) and
/// by `StepsFeatureTests.testRefreshEnrichesEachDayWithGoalOnThatDate`.
///
/// The latch signal comes from `StepCoTests/Support` (`SignalBox`); the
/// `FakeActivitySource` below is local to this file.
///
/// No HealthKit seam test: landed `HealthKitActivitySource` exposes no pure
/// mapping function to unit-test without instantiating `HKHealthStore`, so
/// that gap is reported rather than covered here.
private struct ActivityRawCall: Equatable {
  let start: Date
  let end: Date
}

@MainActor
final class ActivityClientTests: XCTestCase {
  private func makeClient(_ fake: FakeActivitySource) -> ActivityClient {
    ActivityClient.live(service: { fake })
  }

  // MUTATION: client never forwards to the source, or forwards the wrong
  // range, or returns transformed (goal-mapped) summaries.
  func testRawSummariesForwardsRangeAndReturnsSourceRawDays() async throws {
    let fake = FakeActivitySource()
    let start = Fixtures.day(2026, 1, 1).date
    let end = Fixtures.day(2026, 1, 3).date
    let expected = [
      RawDailyActivity(day: Fixtures.day(2026, 1, 1), steps: 1_000, distanceKilometers: 0.75),
      RawDailyActivity(day: Fixtures.day(2026, 1, 2), steps: 1_000, distanceKilometers: 0.75),
      RawDailyActivity(day: Fixtures.day(2026, 1, 3), steps: 1_000, distanceKilometers: 0.75),
    ]
    fake.rawResult = expected
    let client = makeClient(fake)

    let raws = try await client.rawSummaries(start, end)

    XCTAssertEqual(raws, expected)
    XCTAssertEqual(fake.rawCalls, [ActivityRawCall(start: start, end: end)])
  }

  // MUTATION: bridge swallows/remaps the source error, or calls the
  // source more than once per `rawSummaries` invocation.
  func testRawSummariesPropagatesTypedErrorAndRecordsOneCall() async throws {
    let fake = FakeActivitySource()
    fake.rawError = StepTrackingError.healthDataUnavailable
    let client = makeClient(fake)
    let start = Fixtures.day(2026, 1, 1).date
    let end = Fixtures.day(2026, 1, 3).date

    do {
      _ = try await client.rawSummaries(start, end)
      XCTFail("expected raw summaries error to propagate")
    } catch {
      XCTAssertEqual(error as? StepTrackingError, .healthDataUnavailable)
    }
    XCTAssertEqual(fake.rawCalls, [ActivityRawCall(start: start, end: end)])
  }

  // MUTATION: authorization not forwarded to the source, forwarded more
  // than once per call, or its (typed) error swallowed/remapped.
  func testRequestAuthorizationForwardsCountAndTypedError() async throws {
    let fake = FakeActivitySource()
    let client = makeClient(fake)

    try await client.requestAuthorization()
    XCTAssertEqual(fake.authorizationCallCount, 1)

    try await client.requestAuthorization()
    XCTAssertEqual(fake.authorizationCallCount, 2)

    fake.authorizationError = StepTrackingError.authorizationDenied
    do {
      try await client.requestAuthorization()
      XCTFail("expected authorization error to propagate")
    } catch {
      XCTAssertEqual(error as? StepTrackingError, .authorizationDenied)
    }
    XCTAssertEqual(fake.authorizationCallCount, 3)
  }

  // MUTATION: bridge does not forward `onChange` yields (first signal never
  // arrives), or stream termination does not cancel the source task
  // (cancelled signal never arrives), or yields continue after cancellation
  // (forwarded count exceeds 1).
  func testObserveChangesForwardsSourceCallbacksAndCancelsSourceTask() async throws {
    let fake = FakeActivitySource()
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

    // Deterministically wait until the bridge subscribed to the source.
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

    // A late source callback after cancellation must not be forwarded.
    if let handler = fake.onChangeHandler {
      await handler()
    }
    XCTAssertEqual(forwardedCount.value, 1)
  }

  // MUTATION: bridge swallows the source error (stream finishes cleanly or
  // parks forever instead of finishing throwing with that error).
  func testObserveChangesFinishesThrowingSourceError() async {
    let fake = FakeActivitySource()
    fake.backgroundBehavior = .throwImmediately
    fake.backgroundError = StepTrackingError.healthDataUnavailable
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
    XCTAssertEqual(caughtError.value as? StepTrackingError, .healthDataUnavailable)
    task.cancel()
  }

  // Smoke: on simulator the factory vends the demo source and the live
  // client resolves raw days with positive steps/distance (no throw).
  func testSimulatorFactoryAndLiveClientReturnRawDays() async throws {
    #if targetEnvironment(simulator)
      let source = ActivitySourceFactory.live()
      XCTAssertTrue(source is DemoActivitySource)

      try await source.requestAuthorization()

      let client = ActivityClient.live(
        service: { await MainActor.run { ActivitySourceFactory.live() } })
      let start = Fixtures.day(2026, 1, 1).date
      let end = Fixtures.day(2026, 1, 3).date

      let raws = try await client.rawSummaries(start, end)

      XCTAssertEqual(raws.count, 3)
      XCTAssertTrue(raws.allSatisfy { $0.steps > 0 && $0.distanceKilometers > 0 })
    #endif
  }
}

@MainActor
private final class FakeActivitySource: ActivitySource {
  enum BackgroundBehavior {
    case returnImmediately
    case suspendUntilCancelled
    case throwImmediately
  }

  var authorizationCallCount = 0
  var authorizationError: Error?
  var backgroundBehavior: BackgroundBehavior = .returnImmediately
  var backgroundError: Error?
  var rawResult: [RawDailyActivity] = []
  var rawError: Error?
  private(set) var rawCalls: [ActivityRawCall] = []
  private(set) var onChangeHandler: (@MainActor () async -> Void)?

  let startedSignal = SignalBox()
  let cancelledSignal = SignalBox()

  func requestAuthorization() async throws {
    authorizationCallCount += 1
    if let authorizationError {
      throw authorizationError
    }
  }

  func observeChanges(onChange: @escaping @MainActor () async -> Void) async throws {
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

  func rawDailyActivity(from startDate: Date, through endDate: Date) async throws
    -> [RawDailyActivity]
  {
    rawCalls.append(ActivityRawCall(start: startDate, end: endDate))
    if let rawError {
      throw rawError
    }
    return rawResult
  }
}
