import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

@MainActor
struct UnknownTodayTests {
  private let calendar = Fixtures.utcCalendar

  @Test("STEPCO-019")
  func aFailedRefreshOnANewDayClaimsNoSteps() async {
    let now = LockIsolated(Fixtures.now)
    let fails = LockIsolated(false)
    let saved = LockIsolated<[CachedStepSnapshot]>([])
    let store = Harness.app(now: now) {
      $0.activity.rawSummaries = { _, _ in
        if fails.value { throw StepTrackingError.unknown("Protected health data is inaccessible") }
        return [Fixtures.raw(Fixtures.today, 9_000)]
      }
      $0.snapshotCache.save = { snapshot, _ in saved.withValue { $0.append(snapshot) } }
    }
    store.send(.task)
    await Harness.settle()
    #expect(store.steps.isTodayKnown)
    #expect(store.steps.today.steps == 9_000)

    now.withValue { $0 += 86_400 }
    fails.setValue(true)
    store.send(.steps(.becameActive))
    await Harness.settle()
    store.send(.settings(.targetStepsChanged(8_000)))
    await Harness.settle()
    #expect(!store.steps.isTodayKnown)
    #expect(store.steps.error != nil)
    #expect(saved.value.map(\.today.day) == [Fixtures.today])

    fails.setValue(false)
    store.send(.steps(.refreshTapped))
    await Harness.settle()
    #expect(store.steps.isTodayKnown)
  }

  @Test("STEPCO-004")
  func aSnapshotIsOnlyTodaysUntilMidnight() {
    let today = Fixtures.daily(Fixtures.today, 12_345, 10_000)
    let snapshot = CachedStepSnapshot(updatedAt: Fixtures.now, today: today)
    let dates = WidgetSchedule.entryDates(now: Fixtures.now, calendar: calendar)
    #expect(dates == [Fixtures.now, Fixtures.day(2026, 5, 21).date])
    #expect(dates.map { snapshot.today(at: $0, calendar: calendar) } == [today, nil])
    #expect(snapshot.today(at: Fixtures.now + 86_400, calendar: calendar) == nil)
    #expect(snapshot.today(at: Fixtures.now - 86_400, calendar: calendar) == nil)
  }
}
