import ComposableArchitecture
import Foundation
import IssueReporting

@testable import StepCo

/// Controllable throwing-void stream box consolidated from the old
/// `ThrowingStreamBox` (StepsFeatureTests) / `AppThrowingStreamBox`
/// (AppFeatureTests). Each access to `stream` (or call to `make()`) creates a
/// fresh stream, records its continuation, and counts terminations:
/// `onTermination` increments `terminatedCount` and decrements `activeCount`.
final class ThrowingVoidStreamBox: @unchecked Sendable {
  typealias Continuation = AsyncThrowingStream<Void, any Error>.Continuation

  private let continuations = LockIsolated<[Continuation]>([])
  private let active = LockIsolated(0)
  private let terminated = LockIsolated(0)

  var invocationCount: Int { continuations.value.count }
  var activeCount: Int { active.value }
  var terminatedCount: Int { terminated.value }

  var stream: AsyncThrowingStream<Void, any Error> { make() }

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
    continuation(at: index)?.yield(())
  }

  /// Finishes the most recently created stream throwing `error`
  /// (mirrors the old boxes' default `index == -1` behaviour).
  func finish(throwing error: any Error) {
    finish(to: -1, throwing: error)
  }

  func finish(to index: Int, throwing error: any Error) {
    continuation(at: index)?.finish(throwing: error)
  }

  func finishAll() {
    for continuation in continuations.value { continuation.finish() }
  }

  private func continuation(at index: Int) -> Continuation? {
    let list = continuations.value
    let resolved = index < 0 ? list.count - 1 : index
    guard list.indices.contains(resolved) else {
      reportIssue("No stream continuation at index \(index); invocationCount is \(list.count)")
      return nil
    }
    return list[resolved]
  }
}

/// Controllable stream box consolidated from the old
/// `AsyncStreamBox<Event>` (SettingsFeatureTests) / `AppSyncStreamBox`
/// (AppFeatureTests). Mechanics mirror `ThrowingVoidStreamBox`.
final class AsyncStreamBox<Event>: @unchecked Sendable {
  typealias Continuation = AsyncStream<Event>.Continuation

  private let continuations = LockIsolated<[Continuation]>([])
  private let active = LockIsolated(0)
  private let terminated = LockIsolated(0)

  var invocationCount: Int { continuations.value.count }
  var activeCount: Int { active.value }
  var terminatedCount: Int { terminated.value }

  var stream: AsyncStream<Event> { make() }

  func make() -> AsyncStream<Event> {
    active.withValue { $0 += 1 }
    return AsyncStream { continuation in
      continuations.withValue { $0.append(continuation) }
      continuation.onTermination = { _ in
        self.active.withValue { $0 -= 1 }
        self.terminated.withValue { $0 += 1 }
      }
    }
  }

  func yield(_ event: Event, to index: Int = -1) {
    continuation(at: index)?.yield(event)
  }

  func finish(to index: Int = 0) {
    continuation(at: index)?.finish()
  }

  func finishAll() {
    for continuation in continuations.value { continuation.finish() }
  }

  private func continuation(at index: Int) -> Continuation? {
    let list = continuations.value
    let resolved = index < 0 ? list.count - 1 : index
    guard list.indices.contains(resolved) else {
      reportIssue("No stream continuation at index \(index); invocationCount is \(list.count)")
      return nil
    }
    return list[resolved]
  }
}

/// One-shot latch signal with buffered delivery, ported verbatim from the old
/// `SignalBox` in StepDataClientTests: subscribing before or after `signal()`
/// both observe it, so tests synchronize without sleeps or polling.
final class SignalBox: @unchecked Sendable {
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
