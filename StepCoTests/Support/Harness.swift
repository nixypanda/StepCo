import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

/// Answers fetches by index, so tests can finish them in any order.
final class IndexedGates: @unchecked Sendable {
  typealias Continuation = CheckedContinuation<[RawDailyActivity], any Error>
  private let list = LockIsolated<[Continuation]>([])

  var count: Int { list.value.count }

  func call() async throws -> [RawDailyActivity] {
    try await withCheckedThrowingContinuation { continuation in
      list.withValue { $0.append(continuation) }
    }
  }

  func wait(_ count: Int) async {
    await Harness.wait { self.count >= count }
  }

  func finish(_ index: Int, _ result: Result<[RawDailyActivity], any Error>) {
    guard list.value.indices.contains(index) else {
      Issue.record("No fetch \(index) to finish")
      return
    }
    list.value[index].resume(with: result)
  }
}

@MainActor
enum Harness {
  /// Fails after ten seconds instead of hanging the run.
  nonisolated static func wait(until condition: () async -> Bool) async {
    for _ in 0..<2_000 {
      if await condition() { return }
      try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Timed out waiting")
  }

  static func settle() async { try? await Task.sleep(for: .milliseconds(200)) }

  /// A live store for the whole app, on a fixed clock unless `now` is changed.
  static func app(
    now: LockIsolated<Date> = LockIsolated(Fixtures.now),
    history: GoalHistory = Fixtures.history([(Fixtures.day(2026, 1, 1), 10_000)]),
    configure: @escaping (inout DependencyValues) -> Void
  ) -> StoreOf<AppFeature> {
    Store(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.calendar = Fixtures.utcCalendar
      $0.date = DateGenerator { now.value }
      $0.continuousClock = ContinuousClock()
      $0.settingsStorage.load = { history }
      $0.settingsStorage.save = { _ in }
      $0.settingsSync.events = { .finished }
      $0.settingsSync.publish = { _ in }
      $0.activity.requestAuthorization = {}
      $0.activity.rawSummaries = { _, _ in [] }
      $0.activity.observeChanges = { AsyncThrowingStream { _ in } }
      $0.celebration.lastCelebratedDay = { nil }
      $0.celebration.record = { _ in }
      $0.snapshotCache.save = { _, _ in }
      configure(&$0)
    }
  }

  /// The same store for tests that have to change its calendar, which a live store can't.
  static func steps(
    calendar: Calendar, now: Date, configure: @escaping (inout DependencyValues) -> Void
  ) -> TestStoreOf<StepsFeature> {
    let store = TestStore(initialState: StepsFeature.State()) {
      StepsFeature()
    } withDependencies: {
      $0.calendar = calendar
      $0.date.now = now
      $0.continuousClock = ContinuousClock()
      $0.activity.requestAuthorization = {}
      $0.activity.observeChanges = { AsyncThrowingStream { $0.finish() } }
      $0.celebration.lastCelebratedDay = { nil }
      $0.celebration.record = { _ in }
      $0.snapshotCache.save = { _, _ in }
      configure(&$0)
    }
    store.exhaustivity = .off
    return store
  }
}
