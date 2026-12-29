import ComposableArchitecture
import Foundation
import Testing
import WatchConnectivity

@testable import StepCo

@MainActor
struct DeliveryTests {
  private final class Session: GoalSyncSession {
    var activationState: WCSessionActivationState = .activated
    var receivedApplicationContext: [String: Any] = [:]
    weak var delegate: WCSessionDelegate?
    var isWatchAppInstalled = false
    var sent = 0

    func activate() {}

    func updateApplicationContext(_ context: [String: Any]) throws {
      guard isWatchAppInstalled else { throw WCError(.watchAppNotInstalled) }
      sent += 1
    }
  }

  @Test("STEPCO-017")
  func aWatchAppInstalledLaterGetsTheGoal() async {
    let session = Session()
    let sync = WatchConnectivityGoalSync(session: session, publishesSettings: true)
    let store = Harness.app { $0.settingsSync = .live(source: sync) }
    store.send(.task)
    sync.activationDidComplete(.activated, receivedContext: [:])
    await Harness.settle()
    #expect(session.sent == 0)
    session.isWatchAppInstalled = true
    // Called through the protocol, as WatchConnectivity does.
    (sync as WCSessionDelegate).sessionWatchStateDidChange?(WCSession.default)
    await Harness.settle()
    #expect(session.sent == 1)
  }

  private struct Widget {
    let store: StoreOf<AppFeature>
    let now = LockIsolated(Fixtures.now)
    let steps = LockIsolated(1_000)
    let shown = LockIsolated<[Int]>([])

    @MainActor init() {
      let (steps, shown) = (steps, shown)
      store = Harness.app(now: now) {
        $0.activity.rawSummaries = { _, _ in [Fixtures.raw(Fixtures.today, steps.value)] }
        $0.snapshotCache.save = { snapshot, reload in
          if reload { shown.withValue { $0.append(snapshot.today.steps) } }
        }
      }
    }

    @MainActor func walk(to count: Int, after seconds: TimeInterval) async {
      now.withValue { $0 += seconds }
      steps.setValue(count)
      store.send(.steps(.healthChanged))
      await Harness.settle()
    }
  }

  @Test("STEPCO-018: the reload runs when the limit ends")
  func theLastUpdateReachesTheWidgetAfterTheLimit() async {
    let widget = Widget()
    widget.store.send(.steps(.refreshTapped))
    await Harness.settle()
    await widget.walk(to: 9_000, after: 30)
    #expect(widget.shown.value == [1_000])
    #expect(widget.store.steps.needsWidgetReload)
    await widget.walk(to: 10_500, after: 29.9)
    await Harness.wait { widget.shown.value.count > 1 }
    #expect(widget.shown.value == [1_000, 10_500])
    #expect(!widget.store.steps.needsWidgetReload)
  }

  @Test("STEPCO-018: leaving the app doesn't wait for the limit")
  func theLastUpdateReachesTheWidgetOnLeavingTheApp() async {
    let widget = Widget()
    widget.store.send(.steps(.refreshTapped))
    await Harness.settle()
    await widget.walk(to: 10_500, after: 30)
    widget.store.send(.steps(.enteredBackground))
    widget.store.send(.steps(.enteredBackground))
    #expect(widget.shown.value == [1_000, 10_500])
  }

  @Test("STEPCO-018: a refresh that ends after leaving the app isn't throttled")
  func aRefreshEndingInTheBackgroundReloadsTheWidget() async {
    let widget = Widget()
    widget.store.send(.steps(.refreshTapped))
    await Harness.settle()
    widget.store.send(.steps(.enteredBackground))
    await widget.walk(to: 10_500, after: 20)
    #expect(widget.shown.value == [1_000, 10_500])
    widget.store.send(.steps(.becameActive))
    await widget.walk(to: 10_600, after: 10)
    #expect(widget.shown.value == [1_000, 10_500])
  }

  @Test("STEPCO-025")
  func correctingAFastClockKeepsReloadsComing() async {
    let widget = Widget()
    widget.now.withValue { $0 += 3 * 3_600 }
    widget.store.send(.steps(.refreshTapped))
    await Harness.settle()
    await widget.walk(to: 2_000, after: -3 * 3_600)
    await widget.walk(to: 3_000, after: 1_200)
    #expect(widget.shown.value == [1_000, 2_000, 3_000])
  }
}
