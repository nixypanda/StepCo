import ComposableArchitecture
import Foundation
import IssueReporting

@testable import StepCo

/// Gated raw-summaries stub ported from the old `GatedSummaries` in
/// StepsFeatureTests. Each `call` records its range and parks on a checked
/// continuation until the test resumes it, so reducer tests can interleave
/// actions deterministically without sleeps.
final class GatedRawSummaries: @unchecked Sendable {
  private let recorded = LockIsolated<[(start: Date, end: Date)]>([])
  private let pending =
    LockIsolated<[CheckedContinuation<[RawDailyActivity], any Error>]>([])
  private let waiters = LockIsolated<[(Int, CheckedContinuation<Void, Never>)]>([])

  var calls: [(start: Date, end: Date)] { recorded.value }

  func call(start: Date, end: Date) async throws -> [RawDailyActivity] {
    recorded.withValue { $0.append((start: start, end: end)) }
    let ready = waiters.value.filter { recorded.value.count >= $0.0 }
    waiters.withValue { $0.removeAll { recorded.value.count >= $0.0 } }
    for waiter in ready { waiter.1.resume() }
    return try await withCheckedThrowingContinuation { continuation in
      pending.withValue { $0.append(continuation) }
    }
  }

  func waitForCalls(_ count: Int) async {
    if recorded.value.count >= count { return }
    await withCheckedContinuation { continuation in
      if recorded.value.count >= count {
        continuation.resume()
      } else {
        waiters.withValue { $0.append((count, continuation)) }
      }
    }
  }

  func resumeNext(with result: [RawDailyActivity]) {
    resumeNext(with: .success(result))
  }

  func resumeNext(with result: Result<[RawDailyActivity], any Error>) {
    guard !pending.value.isEmpty else {
      reportIssue("resumeNext with no pending raw summaries call")
      return
    }
    pending.withValue { $0.removeFirst().resume(with: result) }
  }
}
