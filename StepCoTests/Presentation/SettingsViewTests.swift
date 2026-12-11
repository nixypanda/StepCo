import ComposableArchitecture
import SwiftUI
import UIKit
import XCTest

@testable import StepCo

/// Ported from the old root `SettingsViewTests`. The pre-restructure suite
/// had exactly one failure, in `testSteppingGoalRecordsOneChangeForToday`.
/// Root cause: the old view binding computed the displayed goal from the
/// *wall clock* (`store.state.targetSteps(now: Date(), calendar: .current)`)
/// while the reducer used the injected `\.date.now`/`\.calendar`
/// (2026-05-20, UTC) — so the stepper's base value came from a different
/// clock/calendar than the 2026-05-20 expectation, making the recorded
/// change depend on when/where the test ran. `SettingsFeature.State.init`
/// now takes an explicit `currentGoal`, so this port removes the
/// nondeterminism by passing the goal computed from the injected
/// `Fixtures.now`/`utcCalendar` in the init. The reducer-facing
/// expectation likewise comes from that same injected clock. The
/// UIHostingController/findStepper harness and settle sleeps are kept
/// verbatim from the old test.
@MainActor
final class SettingsViewTests: XCTestCase {
  private func makeStore(
    history: GoalHistory,
    saveCalls: LockIsolated<[GoalHistory]>,
    publishCalls: LockIsolated<[GoalHistory]>,
    onPublish: (@Sendable () -> Void)? = nil
  ) -> StoreOf<SettingsFeature> {
    // Pin `currentGoal` to the injected clock the reducer will use (see above).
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
    var isHosted = false
    defer {
      if !isHosted {
        window.isHidden = true
        window.rootViewController = nil
      }
    }
    window.rootViewController = UIHostingController(
      rootView: SettingsView(store: store).onAppear { appeared.fulfill() })
    window.makeKeyAndVisible()
    await fulfillment(of: [appeared], timeout: 5)
    try await Task.sleep(nanoseconds: 500_000_000)
    isHosted = true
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

  // MUTATION: view copies the store goal into local state on appear and
  // `onChange` records it, producing a spurious save/publish for today.
  func testOpeningSettingsDoesNotRecordGoalChange() async throws {
    let history = Fixtures.history([(Fixtures.day(2020, 1, 1), 8_000)])
    let saveCalls = LockIsolated<[GoalHistory]>([])
    let publishCalls = LockIsolated<[GoalHistory]>([])
    let store = makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls)

    let window = try await host(store)
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    // No displayed-value readback: SwiftUI's UIStepper is a +/- trigger, not
    // value-bound (probed: single stepper, value 0, range -2...2, step 1), so
    // `stepper.value == 8_000` cannot hold. The stepping test proves the
    // displayed base by recording exactly 8,500 from the 8,000 display.
    _ = try XCTUnwrap(findStepper(in: window))
    XCTAssertEqual(store.state.currentGoal, Fixtures.goal(8_000))
    XCTAssertEqual(store.state.currentTargetSteps, 8_000)
    XCTAssertEqual(store.state.history, history)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
  }

  // MUTATION: Stepper binding setter does not dispatch `.targetStepsChanged`
  // with the stepped value (or the view records an extra change on appear).
  func testSteppingGoalRecordsOneChangeForToday() async throws {
    let history = Fixtures.history([(Fixtures.day(2020, 1, 1), 8_000)])
    let saveCalls = LockIsolated<[GoalHistory]>([])
    let publishCalls = LockIsolated<[GoalHistory]>([])
    let published = XCTestExpectation(description: "settings published")
    let store = makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls,
      onPublish: { published.fulfill() })

    let window = try await host(store)
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    // Displayed base is the injected-clock current goal (see makeStore).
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
