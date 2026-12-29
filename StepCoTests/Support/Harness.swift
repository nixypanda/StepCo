import ComposableArchitecture
import Foundation
import SwiftUI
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
    while list.value.count < count { try? await Task.sleep(for: .milliseconds(5)) }
  }

  func finish(_ index: Int, _ result: Result<[RawDailyActivity], any Error>) {
    list.value[index].resume(with: result)
  }
}

@MainActor
enum Harness {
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

  static func withZones(_ ids: [String], _ body: (Int) async throws -> Void) async rethrows {
    let original = NSTimeZone.default
    defer { NSTimeZone.default = original }
    for (index, id) in ids.enumerated() {
      NSTimeZone.default = TimeZone(identifier: id)!
      try await body(index)
    }
  }

  static func host(_ view: some View) throws -> UIWindow {
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: view)
    window.makeKeyAndVisible()
    return window
  }
}

/// These suites change process-wide state (the default time zone, windows), so they run one by one.
@MainActor
@Suite(.serialized)
struct BreakLabTests {}
