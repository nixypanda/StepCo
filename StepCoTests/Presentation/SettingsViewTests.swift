import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import StepCo

@MainActor
@Suite(.serialized)
struct SettingsViewTests {
  private func makeStore(
    history: GoalHistory,
    saveCalls: LockIsolated<[GoalHistory]>,
    publishCalls: LockIsolated<[GoalHistory]>,
    onPublish: (@Sendable () -> Void)? = nil
  ) -> StoreOf<SettingsFeature> {
    let initialState = SettingsFeature.State(
      history: history,
      currentGoal: history.current(now: Fixtures.now, calendar: Fixtures.utcCalendar).goal)
    return Store(initialState: initialState) {
      SettingsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = Fixtures.utcCalendar
      dependencies.date.now = Fixtures.now
      dependencies.activity = .previewValue
      dependencies.snapshotCache = .previewValue
      dependencies.settingsStorage.load = { history }
      dependencies.settingsStorage.save = { history in
        saveCalls.withValue { $0.append(history) }
      }
      dependencies.settingsSync.events = { .finished }
      dependencies.settingsSync.publish = { history in
        publishCalls.withValue { $0.append(history) }
        onPublish?()
      }
    }
  }

  private func withHostedSettings(
    _ store: StoreOf<SettingsFeature>,
    _ body: (UIWindow) async throws -> Void
  ) async throws {
    let appeared = SignalBox()
    let windowScene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: windowScene)
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    window.rootViewController = UIHostingController(
      rootView: SettingsView(store: store).onAppear { appeared.signal() })
    window.makeKeyAndVisible()
    for await _ in appeared.stream() { break }
    try await Task.sleep(nanoseconds: 500_000_000)
    try await body(window)
  }

  private func findStepper(in view: UIView) -> UIStepper? {
    if let stepper = view as? UIStepper {
      return stepper
    }
    for subview in view.subviews {
      if let stepper = findStepper(in: subview) {
        return stepper
      }
    }
    return nil
  }

  @Test
  func openingSettingsDoesNotRecordGoalChange() async throws {
    let history = Fixtures.history([(Fixtures.day(2020, 1, 1), 8_000)])
    let saveCalls = LockIsolated<[GoalHistory]>([])
    let publishCalls = LockIsolated<[GoalHistory]>([])
    let store = makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls)

    try await withHostedSettings(store) { window in
      _ = try #require(findStepper(in: window))
      #expect(store.state.currentGoal == Fixtures.goal(8_000))
      #expect(store.state.currentTargetSteps == 8_000)
      #expect(store.state.history == history)
      #expect(saveCalls.value.isEmpty)
      #expect(publishCalls.value.isEmpty)
    }
  }

  @Test
  func steppingGoalRecordsOneChangeForToday() async throws {
    let history = Fixtures.history([(Fixtures.day(2020, 1, 1), 8_000)])
    let saveCalls = LockIsolated<[GoalHistory]>([])
    let publishCalls = LockIsolated<[GoalHistory]>([])
    let published = SignalBox()
    let store = makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls,
      onPublish: { published.signal() })

    try await withHostedSettings(store) { window in
      #expect(store.state.currentGoal == Fixtures.goal(8_000))

      let stepper = try #require(findStepper(in: window))
      stepper.value += stepper.stepValue
      stepper.sendActions(for: .valueChanged)
      for await _ in published.stream() { break }
      try await Task.sleep(nanoseconds: 100_000_000)

      let expected = Fixtures.history([
        (Fixtures.day(2020, 1, 1), 8_000),
        (Fixtures.day(2026, 5, 20), 8_500),
      ])
      #expect(saveCalls.value == [expected])
      #expect(publishCalls.value == [expected])
      #expect(store.state.history == expected)
      #expect(store.state.currentGoal == Fixtures.goal(8_500))
      #expect(store.state.currentTargetSteps == 8_500)
    }
  }
}
