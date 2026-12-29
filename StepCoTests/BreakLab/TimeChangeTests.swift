import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

extension BreakLabTests {
  @MainActor
  @Suite(.serialized)
  struct TimeChangeTests {
    @Test(
      "STEPCO-001",
      arguments: [["Asia/Kolkata", "Europe/London"], ["Europe/London", "Asia/Kolkata"]],
      [AppFeature.Action.steps(.becameActive), .steps(.timeChanged)])
    func todaySurvivesATimeZoneChangeWhileRunning(zones: [String], action: AppFeature.Action) async
    {
      let client = ActivityClient.live(service: { await MainActor.run { DemoActivitySource() } })
      let saved = LockIsolated<[Int]>([])
      let store = Harness.app {
        $0.calendar = .autoupdatingCurrent
        $0.date = .init { Date() }
        $0.activity.rawSummaries = client.rawSummaries
        $0.snapshotCache.save = { snapshot, _ in
          saved.withValue { $0.append(snapshot.today.steps) }
        }
      }
      await Harness.withZones(zones) { index in
        store.send(index == 0 ? .steps(.refreshTapped) : action)
        await Harness.settle()
        #expect(store.steps.today.steps == 5_500)
        #expect(store.steps.rawDays.allSatisfy { CalendarDay($0.day.date) == $0.day })
      }
      #expect(Set(saved.value) == [5_500])
    }

    @Test("STEPCO-001: pages asked for in the old zone are dropped")
    func pagingAcrossATimeZoneChangeKeepsNoOldDays() async {
      let gates = IndexedGates()
      let client = ActivityClient.live(service: { await MainActor.run { DemoActivitySource() } })
      let holdsPages = LockIsolated(false)
      let store = Harness.app {
        $0.calendar = .autoupdatingCurrent
        $0.date = .init { Date() }
        $0.activity.rawSummaries = { start, end in
          if holdsPages.value { return try await gates.call() }
          return try await client.rawSummaries(start, end)
        }
      }
      await Harness.withZones(["Asia/Kolkata", "Europe/London"]) { index in
        if index == 0 {
          store.send(.steps(.refreshTapped))
          await Harness.settle()
          holdsPages.setValue(true)
          store.send(.steps(.loadMoreHistory))
          await gates.wait(1)
          holdsPages.setValue(false)
        } else {
          let kolkata = Calendar.current.date(byAdding: .day, value: -500, to: Date())!
          store.send(.steps(.timeChanged))
          gates.finish(0, .success([Fixtures.raw(CalendarDay(kolkata), 1)]))
          await Harness.settle()
          #expect(!store.steps.isLoadingMoreHistory)
          #expect(!store.steps.rawDays.contains { $0.steps == 1 })
          #expect(store.steps.today.steps == 5_500)
        }
      }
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

    @Test("Day numbers follow the time zone")
    func dayNumbersFollowTheTimeZone() async {
      await Harness.withZones(["Europe/London", "Asia/Kolkata"]) { _ in
        let day = CalendarDay(year: 2026, month: 5, day: 20)!
        #expect(StepFormatters.dayNumber.string(from: day.date) == "20")
      }
    }

    @Test(
      "STEPCO-008", arguments: [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange])
    func anOpenAppMovesToTheNewDay(notification: Notification.Name) async throws {
      let now = LockIsolated(Fixtures.now.addingTimeInterval(11.9 * 3_600))
      let store = Harness.app(now: now) {
        $0.activity.rawSummaries = { _, _ in [Fixtures.raw(Fixtures.today, 9_000)] }
      }
      let window = try Harness.host(ContentView(store: store))
      defer { window.isHidden = true }
      try await Task.sleep(for: .seconds(1))
      #expect(store.steps.today.steps == 9_000)
      now.setValue(Fixtures.now.addingTimeInterval(12.1 * 3_600))
      await Task.detached { NotificationCenter.default.post(name: notification, object: nil) }.value
      try await Task.sleep(for: .seconds(1))
      #expect(store.steps.today.day == Fixtures.day(2026, 5, 21))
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
        try? await Task.sleep(for: .milliseconds(80))
      }
      let months = MonthlyActivity.summaries(from: store.steps.days, calendar: calendar)
      #expect(months.first?.month.date == Fixtures.day(2026, 5, 1).date)
      #expect(store.steps.days.first!.day.date < Fixtures.day(2018, 1, 1).date)
    }
  }
}
