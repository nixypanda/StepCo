import ComposableArchitecture
import XCTest

@testable import StepCo

private struct ActivityRawCall: Equatable {
  let start: Date
  let end: Date
}

@MainActor
final class ActivityClientTests: XCTestCase {
  private func makeClient(_ fake: FakeActivitySource) -> ActivityClient {
    ActivityClient.live(service: { fake })
  }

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

  func testTypedErrorsPropagateForSummariesAndAuthorization() async throws {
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

    try await client.requestAuthorization()
    XCTAssertEqual(fake.authorizationCallCount, 1)

    fake.authorizationError = StepTrackingError.authorizationDenied
    do {
      try await client.requestAuthorization()
      XCTFail("expected authorization error to propagate")
    } catch {
      XCTAssertEqual(error as? StepTrackingError, .authorizationDenied)
    }
    XCTAssertEqual(fake.authorizationCallCount, 2)
  }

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

    if let handler = fake.onChangeHandler {
      await handler()
    }
    XCTAssertEqual(forwardedCount.value, 1)
  }

}

@MainActor
private final class FakeActivitySource: ActivitySource {
  enum BackgroundBehavior {
    case returnImmediately
    case suspendUntilCancelled
  }

  var authorizationCallCount = 0
  var authorizationError: Error?
  var backgroundBehavior: BackgroundBehavior = .returnImmediately
  var rawResult: [RawDailyActivity] = []
  var rawError: Error?
  private(set) var rawCalls: [ActivityRawCall] = []
  private(set) var onChangeHandler: (@MainActor () async -> Void)?

  let startedSignal = SignalBox()
  let cancelledSignal = SignalBox()

  func requestAuthorization() async throws {
    authorizationCallCount += 1
    if let authorizationError { throw authorizationError }
  }

  func observeChanges(onChange: @escaping @MainActor () async -> Void) async throws {
    onChangeHandler = onChange
    startedSignal.signal()
    switch backgroundBehavior {
    case .returnImmediately:
      return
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
    if let rawError { throw rawError }
    return rawResult
  }
}
