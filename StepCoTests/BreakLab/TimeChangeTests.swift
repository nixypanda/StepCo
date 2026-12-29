import Combine
import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

@MainActor
struct TimeChangeTests {
  private static let kolkata = Fixtures.calendar(in: "Asia/Kolkata")
  private static let london = Fixtures.calendar(in: "Europe/London")

  /// Whole days in the zone of the moment, like HealthKit's.
  private func source(_ zone: LockIsolated<Calendar>) -> ActivityClient {
    ActivityClient.live(
      service: { await MainActor.run { DemoActivitySource(currentCalendar: { zone.value }) } })
  }

  @Test(
    "STEPCO-001", arguments: [[kolkata, london], [london, kolkata]],
    [StepsFeature.Action.becameActive, .timeChanged])
  func todaySurvivesATimeZoneChangeWhileRunning(
    zones: [Calendar], action: StepsFeature.Action
  ) async {
    let zone = LockIsolated(zones[0])
    let client = source(zone)
    let saved = LockIsolated<[Int]>([])
    let store = Harness.steps(calendar: zones[0], now: Date()) {
      $0.activity.rawSummaries = client.rawSummaries
      $0.snapshotCache.save = { snapshot, _ in saved.withValue { $0.append(snapshot.today.steps) } }
    }
    await store.send(.refreshTapped)
    await store.receive(\.summariesLoaded)
    let steps = store.state.today.steps
    #expect(steps > 0)

    zone.setValue(zones[1])
    store.dependencies.calendar = zones[1]
    await store.send(action)
    await store.receive(\.summariesLoaded)
    #expect(store.state.today.steps == store.state.rawDays.last?.steps)
    #expect(store.state.today.steps > 0)
    #expect(
      store.state.rawDays.allSatisfy { CalendarDay($0.day.date, calendar: zones[1]) == $0.day })
    #expect(!saved.value.contains(0))
    await store.finish()
  }

  @Test("STEPCO-001: pages asked for in the old zone are dropped")
  func pagingAcrossATimeZoneChangeKeepsNoOldDays() async {
    let zone = LockIsolated(Self.kolkata)
    let client = source(zone)
    let gates = IndexedGates()
    let holdsPages = LockIsolated(false)
    let store = Harness.steps(calendar: Self.kolkata, now: Date()) {
      $0.activity.rawSummaries = { start, end in
        if holdsPages.value { return try await gates.call() }
        return try await client.rawSummaries(start, end)
      }
    }
    await store.send(.refreshTapped)
    await store.receive(\.summariesLoaded)
    holdsPages.setValue(true)
    await store.send(.loadMoreHistory)
    await gates.wait(1)
    holdsPages.setValue(false)

    zone.setValue(Self.london)
    store.dependencies.calendar = Self.london
    await store.send(.timeChanged)
    gates.finish(0, .success([Fixtures.raw(Fixtures.day(2020, 1, 1), 1)]))
    await store.receive(\.summariesLoaded)
    await store.finish()
    #expect(!store.state.isLoadingMoreHistory)
    #expect(!store.state.rawDays.contains { $0.steps == 1 })
    #expect(store.state.today.steps > 0)
  }

  @Test("A refresh that crosses midnight is followed by one for the new day")
  func refreshCrossingMidnightFetchesTheNewDay() async {
    let now = LockIsolated(Fixtures.day(2026, 5, 20).date.addingTimeInterval(86_399))
    let gates = IndexedGates()
    let store = Harness.app(now: now) {
      $0.activity.rawSummaries = { _, _ in try await gates.call() }
    }
    store.send(.steps(.refreshTapped))
    await gates.wait(1)
    now.withValue { $0 += 2 }
    gates.finish(0, .success([Fixtures.raw(Fixtures.today, 9_000)]))
    await gates.wait(2)
    gates.finish(1, .success([Fixtures.raw(Fixtures.day(2026, 5, 21), 40)]))
    await Harness.settle()
    #expect(store.steps.today.day == Fixtures.day(2026, 5, 21))
    #expect(store.steps.today.steps == 40)
  }

  @Test("STEPCO-008")
  func anOpenAppMovesToTheNewDay() async {
    let store = Harness.steps(calendar: Fixtures.utcCalendar, now: Fixtures.now) {
      $0.activity.rawSummaries = { _, _ in [Fixtures.raw(Fixtures.today, 9_000)] }
    }
    await store.send(.refreshTapped)
    await store.receive(\.summariesLoaded)
    #expect(store.state.today.steps == 9_000)
    store.dependencies.date.now = Fixtures.now.addingTimeInterval(86_400)
    await store.send(.timeChanged)
    #expect(store.state.today.day == Fixtures.day(2026, 5, 21))
    #expect(store.state.isLoading)
    await store.finish()
  }

  @Test(
    "STEPCO-008: the system's notifications arrive on the main thread",
    arguments: [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange])
  func timeChangesArriveOnTheMainThread(name: Notification.Name) async {
    let center = NotificationCenter()
    let isMain = await withCheckedContinuation { continuation in
      let subscription = LockIsolated<AnyCancellable?>(nil)
      let cancellable = TimeChange.publisher(center: center).first().sink {
        continuation.resume(returning: Thread.isMainThread)
        subscription.setValue(nil)
      }
      subscription.setValue(cancellable)
      DispatchQueue.global().async { center.post(name: name, object: nil) }
    }
    #expect(isMain)
  }

  @Test(
    "STEPCO-009",
    arguments: [Calendar.Identifier.japanese, .buddhist, .chinese, .hebrew, .islamicUmmAlQura])
  func monthsStayInOrderInOtherCalendars(id: Calendar.Identifier) {
    var calendar = Calendar(identifier: id)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    for (year, month, day) in [(2026, 5, 20), (2019, 4, 10), (2019, 5, 10), (2025, 8, 10)] {
      let date = Fixtures.day(year, month, day).date
      let start = CalendarDay(date, calendar: calendar).startOfMonth(calendar: calendar)
      let gap = date.timeIntervalSince(start.date) / 86_400
      #expect(gap >= 0 && gap < 32)
    }
  }

  @Test("STEPCO-009: paging")
  func japaneseCalendarPagesBackPast2019() async {
    var japanese = Calendar(identifier: .japanese)
    japanese.timeZone = TimeZone(secondsFromGMT: 0)!
    let calendar = japanese
    let store = Harness.app {
      $0.calendar = calendar
      $0.activity.rawSummaries = { start, end in
        CalendarDay.days(from: start, through: end, calendar: calendar).map {
          Fixtures.raw($0, 1_000)
        }
      }
    }
    store.send(.steps(.refreshTapped))
    await Harness.settle()
    for _ in 0..<10 {
      store.send(.steps(.loadMoreHistory))
      await Harness.wait { await !store.steps.isLoadingMoreHistory }
    }
    let months = MonthlyActivity.summaries(from: store.steps.days, calendar: calendar)
    #expect(months.first?.month.date == Fixtures.day(2026, 5, 1).date)
    #expect(store.steps.days.first!.day.date < Fixtures.day(2018, 1, 1).date)
  }
}
