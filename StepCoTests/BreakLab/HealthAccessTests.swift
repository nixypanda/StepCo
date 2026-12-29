import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

@MainActor
struct HealthAccessTests {
  @Test("STEPCO-007", arguments: [AppFeature.Action.steps(.refreshTapped), .steps(.becameActive)])
  func aFailedSubscriptionIsRetried(retry: AppFeature.Action) async {
    let fails = LockIsolated(true)
    let box = ThrowingVoidStreamBox()
    let store = Harness.app {
      $0.activity.rawSummaries = { _, _ in [Fixtures.raw(Fixtures.today, 1_000)] }
      $0.activity.observeChanges = {
        guard !fails.value else {
          return AsyncThrowingStream { $0.finish(throwing: StepTrackingError.unknown("Boom")) }
        }
        return box.make()
      }
    }
    store.send(.task)
    await Harness.settle()
    #expect(store.steps.error == .unknown("Boom"))

    // A refresh clears the notice, but not the need to subscribe again.
    store.send(.steps(.healthChanged))
    await Harness.settle()
    fails.setValue(false)
    store.send(retry)
    await Harness.settle()
    #expect(store.steps.error == nil)
    #expect(box.activeCount == 1)
  }

  @Test("STEPCO-015")
  func anAllZeroHistoryHintsAtHealthAccess() async {
    let steps = LockIsolated(0)
    let store = Harness.app {
      $0.activity.rawSummaries = { _, _ in
        [Fixtures.raw(Fixtures.day(2026, 5, 19), 0), Fixtures.raw(Fixtures.today, steps.value)]
      }
    }
    #expect(!store.steps.mayLackHealthAccess)
    store.send(.task)
    await Harness.settle()
    #expect(store.steps.mayLackHealthAccess)

    steps.setValue(40)
    store.send(.steps(.becameActive))
    await Harness.settle()
    #expect(store.steps.today.steps == 40)
    #expect(!store.steps.mayLackHealthAccess)
  }

  @Test(
    "STEPCO-020",
    arguments: [
      (nil, 0), (-5, 0), (.nan, 0), (4_200.9, 4_200), (1e19, 10_000_000), (.infinity, 10_000_000),
    ] as [(Double?, Int)])
  func stepCountsNeverTrap(value: Double?, steps: Int) {
    #expect(HealthKitActivitySource.stepCount(value) == steps)
  }
}
