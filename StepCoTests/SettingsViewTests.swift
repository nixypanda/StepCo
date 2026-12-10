import ComposableArchitecture
import SwiftUI
import UIKit
import XCTest

@testable import StepCo

@MainActor
final class SettingsViewTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private func makeDate(year: Int, month: Int, day: Int, hour: Int = 0) throws -> Date {
    try XCTUnwrap(
      calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)))
  }

  private func snap(year: Int, month: Int, day: Int, targetSteps: Int) throws
    -> StepSettingsSnapshot
  {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day),
      targetSteps: targetSteps)
  }

  private func makeStore(
    history: [StepSettingsSnapshot],
    saveCalls: LockIsolated<[[StepSettingsSnapshot]]>,
    publishCalls: LockIsolated<[[StepSettingsSnapshot]]>,
    onPublish: (@Sendable () -> Void)? = nil
  ) throws -> StoreOf<SettingsFeature> {
    let now = try makeDate(year: 2026, month: 5, day: 20, hour: 12)
    let calendar = calendar
    return Store(initialState: SettingsFeature.State(history: history)) {
      SettingsFeature()
    } withDependencies: { dependencies in
      dependencies.calendar = calendar
      dependencies.date.now = now
      dependencies.stepData.requestAuthorization = {}
      dependencies.stepData.summaries = { _, _, _ in [] }
      dependencies.stepData.observeChanges = { AsyncThrowingStream { _ in } }
      dependencies.snapshotCache.save = { _, _ in }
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
    let history = [try snap(year: 2020, month: 1, day: 1, targetSteps: 8_000)]
    let saveCalls = LockIsolated<[[StepSettingsSnapshot]]>([])
    let publishCalls = LockIsolated<[[StepSettingsSnapshot]]>([])
    let store = try makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls)

    let resolved = store.state.targetSteps(now: Date(), calendar: .current)
    XCTAssertEqual(resolved, 8_000)
    XCTAssertNotEqual(resolved, StepSettingsHistory.defaultTargetSteps)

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
    XCTAssertEqual(store.state.history, history)
    XCTAssertTrue(saveCalls.value.isEmpty)
    XCTAssertTrue(publishCalls.value.isEmpty)
  }

  // MUTATION: Stepper binding setter does not dispatch `.targetStepsChanged`
  // with the stepped value (or the view records an extra change on appear).
  func testSteppingGoalRecordsOneChangeForToday() async throws {
    let history = [try snap(year: 2020, month: 1, day: 1, targetSteps: 8_000)]
    let saveCalls = LockIsolated<[[StepSettingsSnapshot]]>([])
    let publishCalls = LockIsolated<[[StepSettingsSnapshot]]>([])
    let published = XCTestExpectation(description: "settings published")
    let store = try makeStore(
      history: history, saveCalls: saveCalls, publishCalls: publishCalls,
      onPublish: { published.fulfill() })

    let window = try await host(store)
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    let stepper = try XCTUnwrap(findStepper(in: window))
    stepper.value += stepper.stepValue
    stepper.sendActions(for: .valueChanged)
    await fulfillment(of: [published], timeout: 5)
    try await Task.sleep(nanoseconds: 100_000_000)

    let expected = [
      try snap(year: 2020, month: 1, day: 1, targetSteps: 8_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_500),
    ]
    XCTAssertEqual(saveCalls.value, [expected])
    XCTAssertEqual(publishCalls.value, [expected])
    XCTAssertEqual(store.state.history, expected)
  }
}
