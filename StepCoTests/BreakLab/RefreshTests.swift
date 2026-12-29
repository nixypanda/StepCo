import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

@MainActor
struct RefreshTests {
  private let today = Fixtures.today

  private func makeStore(
    _ gates: IndexedGates, now: LockIsolated<Date> = LockIsolated(Fixtures.now),
    saved: LockIsolated<[Int]> = LockIsolated([])
  ) async -> StoreOf<AppFeature> {
    let store = Harness.app(now: now) {
      $0.activity.rawSummaries = { _, _ in try await gates.call() }
      $0.snapshotCache.save = { snapshot, _ in
        saved.withValue { $0.append(snapshot.today.steps) }
      }
    }
    store.send(.steps(.refreshTapped))
    await gates.wait(1)
    return store
  }

  private func raw(_ year: Int, _ steps: Int) -> [RawDailyActivity] {
    [Fixtures.raw(Fixtures.day(year, 6, 1), steps)]
  }

  @Test("STEPCO-005: a change during a refresh is fetched after it")
  func changesDuringARefreshEndWithTheNewestSteps() async {
    let gates = IndexedGates()
    let saved = LockIsolated<[Int]>([])
    let store = await makeStore(gates, saved: saved)
    for _ in 0..<3 { store.send(.steps(.healthChanged)) }
    await Harness.settle()
    #expect(gates.count == 1)
    gates.finish(0, .success([Fixtures.raw(today, 1_000)]))
    await gates.wait(2)
    gates.finish(1, .success([Fixtures.raw(today, 6_000)]))
    await Harness.settle()
    #expect(store.steps.today.steps == 6_000)
    #expect(saved.value.last == 6_000)
    #expect(gates.count == 2)
    #expect(!store.steps.isLoading)
  }

  @Test("STEPCO-005: a replaced refresh can't overwrite the newer one")
  func aReplacedRefreshIsIgnoredWhenItFinishesLast() async {
    let gates = IndexedGates()
    let saved = LockIsolated<[Int]>([])
    let store = await makeStore(gates, saved: saved)
    store.send(.steps(.refreshTapped))
    await gates.wait(2)
    gates.finish(1, .success([Fixtures.raw(today, 6_000)]))
    await Harness.settle()
    gates.finish(0, .success([Fixtures.raw(today, 1_000)]))
    await Harness.settle()
    #expect(store.steps.today.steps == 6_000)
    #expect(saved.value == [6_000])
  }

  @Test("Reopening replaces a refresh that never finishes")
  func reopeningReplacesAHungRefresh() async {
    let gates = IndexedGates()
    let store = await makeStore(gates)
    gates.finish(0, .success([Fixtures.raw(today, 1_000)]))
    await Harness.settle()
    store.send(.steps(.healthChanged))
    await gates.wait(2)
    store.send(.steps(.becameActive))
    await gates.wait(3)
    gates.finish(2, .success([Fixtures.raw(today, 6_000)]))
    await Harness.settle()
    #expect(store.steps.today.steps == 6_000)
    #expect(!store.steps.isLoading)
    gates.finish(1, .success([]))
  }

  @Test("STEPCO-006")
  func aRefreshDuringPagingLeavesNoGap() async {
    let gates = IndexedGates()
    let store = await makeStore(gates)
    gates.finish(0, .success([Fixtures.raw(today, 1_000)]))
    await Harness.settle()
    store.send(.steps(.healthChanged))
    await gates.wait(2)
    store.send(.steps(.loadMoreHistory))
    await gates.wait(3)
    gates.finish(2, .success(raw(2024, 9_000)))
    await Harness.settle()
    store.send(.steps(.loadMoreHistory))
    await gates.wait(4)
    gates.finish(1, .success([Fixtures.raw(today, 1_100)]))
    await Harness.settle()
    gates.finish(3, .success(raw(2023, 8_000)))
    await Harness.settle()
    #expect(store.steps.days.map(\.steps) == [8_000, 9_000, 1_100])
    #expect(store.steps.historyStartDate == Fixtures.day(2023, 5, 1))
  }

  @Test(
    "STEPCO-011", arguments: [AppFeature.Action.steps(.healthChanged), .steps(.refreshTapped)])
  func aSuccessfulRefreshLeavesNoErrorFromAnOverlappingOne(second: AppFeature.Action) async {
    let gates = IndexedGates()
    let store = await makeStore(gates)
    store.send(second)
    gates.finish(0, .failure(StepTrackingError.unknown("Boom")))
    await gates.wait(2)
    gates.finish(1, .success([Fixtures.raw(today, 6_000)]))
    await Harness.settle()
    #expect(store.steps.error == nil)
    #expect(store.steps.today.steps == 6_000)
  }

  @Test("STEPCO-012")
  func loadingOlderMonthsKeepsTheUpdatedTime() async {
    let now = LockIsolated(Fixtures.now)
    let gates = IndexedGates()
    let store = await makeStore(gates, now: now)
    gates.finish(0, .success([Fixtures.raw(today, 1_000)]))
    await Harness.settle()
    now.withValue { $0 += 4 * 3_600 }
    store.send(.steps(.loadMoreHistory))
    await gates.wait(2)
    gates.finish(1, .success(raw(2024, 9_000)))
    await Harness.settle()
    #expect(store.steps.days.count == 2)
    #expect(store.steps.lastUpdated == Fixtures.now)
  }
}
