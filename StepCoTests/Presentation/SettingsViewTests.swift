import ComposableArchitecture
import SwiftUI
import UIKit
import XCTest

@testable import StepCo

@MainActor
final class SettingsViewTests: XCTestCase {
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

  private func host(_ store: StoreOf<SettingsFeature>) async throws -> UIWindow {
    let appeared = XCTestExpectation(description: "SettingsView appeared")
    let windowScene = try XCTUnwrap(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: windowScene)
    addTeardownBlock { @MainActor in
      window.isHidden = true
      window.rootViewController = nil
    }
    window.rootViewController = UIHostingController(
      rootView: SettingsView(store: store).onAppear { appeared.fulfill() })
    window.makeKeyAndVisible()
    await fulfillment(of: [appeared], timeout: 5)
    try await Task.sleep(nanoseconds: 500_000_000)
    return window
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

  func testOpeningSettingsDoesNotRecordGoalChange() async throws {
    let history = Fixtures.history([(Fixtures.day(2020, 1, 1), 8_000)])
    let saveCalls = LockIsolated<[GoalHistory]>([])
    let publishCalls = LockIsolated<[GoalHistory]>([])
    let store = makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls)

    let window = try await host(store)
    _ = try XCTUnwrap(findStepper(in: window))
    XCTAssertEqual(store.state.currentGoal, Fixtures.goal(8_000))
    XCTAssertEqual(store.state.currentTargetSteps, 8_000)
    XCTAssertEqual(store.state.history, history)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
  }

  func testSteppingGoalRecordsOneChangeForToday() async throws {
    let history = Fixtures.history([(Fixtures.day(2020, 1, 1), 8_000)])
    let saveCalls = LockIsolated<[GoalHistory]>([])
    let publishCalls = LockIsolated<[GoalHistory]>([])
    let published = XCTestExpectation(description: "settings published")
    let store = makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls,
      onPublish: { published.fulfill() })

    let window = try await host(store)
    XCTAssertEqual(store.state.currentGoal, Fixtures.goal(8_000))

    let stepper = try XCTUnwrap(findStepper(in: window))
    stepper.value += stepper.stepValue
    stepper.sendActions(for: .valueChanged)
    await fulfillment(of: [published], timeout: 5)
    try await Task.sleep(nanoseconds: 100_000_000)

    let expected = Fixtures.history([
      (Fixtures.day(2020, 1, 1), 8_000),
      (Fixtures.day(2026, 5, 20), 8_500),
    ])
    XCTAssertEqual(saveCalls.value, [expected])
    XCTAssertEqual(publishCalls.value, [expected])
    XCTAssertEqual(store.state.history, expected)
    XCTAssertEqual(store.state.currentGoal, Fixtures.goal(8_500))
    XCTAssertEqual(store.state.currentTargetSteps, 8_500)
  }
}
