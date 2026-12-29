import ComposableArchitecture
import Foundation
import Testing

@testable import StepCo

@MainActor
struct GoalDateTests {
  private static let kolkata = Fixtures.calendar(in: "Asia/Kolkata")
  private static let london = Fixtures.calendar(in: "Europe/London")

  private func instant(_ day: Int, hour: Int = 12, _ calendar: Calendar) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour))!
  }

  private func history(_ goals: [(day: String, steps: Int)]) -> GoalHistory {
    GoalHistory(
      snapshots: goals.map {
        GoalSnapshot(effectiveDay: GoalDay($0.day)!, goal: Fixtures.goal($0.steps))
      })
  }

  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "GoalDateTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  @Test("STEPCO-002")
  func goalDatesStayPutWhenTravellingWest() throws {
    var goals = history([("2026-05-01", 5_000), ("2026-05-20", 10_000)])
    for calendar in [Self.kolkata, Self.london, Self.kolkata] {
      let data = try #require(GoalHistoryCodec.encode(goals))
      let decoded = try #require(GoalHistoryCodec.read(data, calendar: calendar))
      #expect(!decoded.convertedDates)
      goals = decoded.history
      for (day, steps) in [(19, 5_000), (20, 10_000)] {
        let date = Fixtures.day(2026, 5, day, calendar: calendar)
        #expect(goals.goal(on: date, calendar: calendar).targetSteps == steps)
      }
      if calendar == Self.london {
        goals = goals.updating(
          goal: Fixtures.goal(8_000), now: instant(25, calendar), calendar: calendar)
      }
    }
    #expect(
      goals.snapshots.map(\.effectiveDay.text) == ["2026-05-01", "2026-05-20", "2026-05-25"])
  }

  @Test("STEPCO-003")
  func todayUsesTheNewGoalAfterTravellingEast() async {
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.calendar = Self.london
      $0.date.now = instant(20, hour: 8, Self.london)
      let goals = history([("2026-05-01", 5_000)])
      $0.settingsStorage.load = { goals }
      $0.settingsStorage.save = { _ in }
      $0.settingsSync.publish = { _ in }
      $0.settingsSync.events = { .finished }
      $0.activity.requestAuthorization = {}
      $0.activity.rawSummaries = { _, _ in
        [Self.london, Self.kolkata].map {
          Fixtures.raw(Fixtures.day(2026, 5, 20, calendar: $0), 6_000)
        }
      }
      $0.activity.observeChanges = { .finished() }
      $0.celebration.lastCelebratedDay = { nil }
      $0.celebration.record = { _ in }
      $0.snapshotCache.save = { _, _ in }
    }
    store.exhaustivity = .off
    await store.send(.task)
    await store.receive(\.steps.summariesLoaded)
    await store.send(.settings(.targetStepsChanged(10_000)))
    await store.receive(\.steps.goalHistoryChanged)

    store.dependencies.calendar = Self.kolkata
    store.dependencies.date.now = instant(20, hour: 22, Self.kolkata)
    await store.send(.steps(.becameActive))
    await store.receive(\.steps.summariesLoaded)
    #expect(store.state.settings.currentTargetSteps == 10_000)
    #expect(store.state.steps.today.steps == 6_000)
    #expect(store.state.steps.today.goal.targetSteps == 10_000)
    await store.finish()
  }

  @Test("Settings and Today agree on the goal when the date goes back")
  func settingsFollowTheDate() async {
    let now = LockIsolated(Fixtures.now)
    let goals = Fixtures.history([(Fixtures.day(2026, 5, 1), 5_000), (Fixtures.today, 10_000)])
    let store = Harness.app(now: now, history: goals) { _ in }
    store.send(.task)
    await Harness.settle()
    #expect(store.settings.currentTargetSteps == 10_000)
    now.withValue { $0 -= 86_400 }
    store.send(.steps(.timeChanged))
    await Harness.settle()
    #expect(store.settings.currentTargetSteps == 5_000)
    #expect(store.steps.today.goal.targetSteps == 5_000)
    let periods = store.settings.displayPeriods()
    #expect(periods.map(\.goal.targetSteps) == [5_000, 5_000, 10_000])
    #expect(periods.map(\.isCurrent) == [false, true, false])
    #expect(periods.last?.title.hasPrefix("From ") == true)
  }

  @Test(
    "Dates saved by older versions are converted to the date they were set on",
    arguments: [
      "Asia/Kolkata", "Europe/London", "Pacific/Pago_Pago", "Pacific/Auckland",
      "America/Los_Angeles",
    ], ["Asia/Kolkata", "Europe/London", "America/New_York", "Pacific/Kiritimati"])
  func oldDatesAreConverted(savedIn: String, readIn: String) throws {
    // In May, so Auckland is at UTC+12.
    let midnight = Fixtures.day(2026, 5, 20, calendar: Fixtures.calendar(in: savedIn)).date
    let seconds = midnight.timeIntervalSinceReferenceDate
    let formats = [
      #"{"snapshots":[{"effectiveDate":{"date":\#(seconds)},"goal":8000}]}"#,
      #"[{"effectiveDate":\#(seconds),"targetSteps":8000}]"#,
    ]
    for json in formats {
      let decoded = try #require(
        GoalHistoryCodec.read(Data(json.utf8), calendar: Fixtures.calendar(in: readIn)))
      #expect(decoded.convertedDates)
      #expect(decoded.history == history([("2026-05-20", 8_000)]))
    }
  }

  @Test("Older versions still find the local midnight they expect")
  func encodedDatesKeepTheOldField() throws {
    let goals = history([("2026-05-20", 8_000)])
    let midnight = CalendarDay(year: 2026, month: 5, day: 20)!.date.timeIntervalSinceReferenceDate
    let stored = try #require(GoalHistoryCodec.encode(goals))
    let wire = try #require(GoalHistoryCodec.encodeLegacy(goals))
    let expected =
      #"{"effectiveDate":{"date":\#(Int(midnight))},"effectiveDay":"2026-05-20","goal":8000}"#
    #expect(String(decoding: stored, as: UTF8.self) == #"{"snapshots":[\#(expected)]}"#)
    #expect(
      String(decoding: wire, as: UTF8.self)
        == #"[{"effectiveDate":\#(Int(midnight)),"effectiveDay":"2026-05-20","targetSteps":8000}]"#)
  }

  @Test("STEPCO-022")
  func goalPeriodsInDifferentYearsReadDifferently() {
    let goals = history([("2024-05-20", 8_000), ("2025-05-20", 9_000), ("2026-05-20", 10_000)])
    let titles = goals.periods().map(\.title)
    #expect(Set(titles).count == 4)
    for (title, years) in zip(titles, [["2024"], ["2024", "2025"], ["2025", "2026"], []]) {
      #expect(years.allSatisfy(title.contains))
    }
  }

  @Test("STEPCO-013")
  func aGoalSetWhileTheClockWasAheadIsReplaced() {
    let ahead = Fixtures.now.addingTimeInterval(5 * 86_400)
    let goals = Fixtures.history([(Fixtures.day(2026, 5, 1), 5_000)])
      .updating(goal: Fixtures.goal(20_000), now: ahead, calendar: Fixtures.utcCalendar)
      .updating(goal: Fixtures.goal(6_000), now: Fixtures.now, calendar: Fixtures.utcCalendar)
    #expect(goals.periods().first { $0.isCurrent }?.goal.targetSteps == 6_000)
    #expect(
      goals.goal(on: Fixtures.day(2026, 5, 26), calendar: Fixtures.utcCalendar).targetSteps
        == 6_000)
  }

  @Test("STEPCO-014")
  func theLastOfSeveralQuickChangesIsSaved() async {
    let saved = LockIsolated<[Int]>([])
    let published = LockIsolated<[Int]>([])
    let store = Harness.app {
      $0.settingsStorage.save = { goals in
        saved.withValue { $0.append(goals.snapshots.last!.goal.targetSteps) }
      }
      $0.settingsSync.publish = { goals in
        published.withValue { $0.append(goals.snapshots.last!.goal.targetSteps) }
      }
    }
    let targets = Array(stride(from: 5_500, through: 50_000, by: 500))
    for target in targets { store.send(.settings(.targetStepsChanged(target))) }
    #expect(saved.value == targets)
    #expect(published.value == targets)
  }

  @Test("STEPCO-016")
  func oneInvalidGoalKeepsTheOthers() throws {
    try withDefaults { defaults in
      let goals = history([("2025-01-01", 12_000), ("2025-06-01", 13_000), ("2026-01-01", 14_000)])
      let json = String(decoding: try #require(GoalHistoryCodec.encode(goals)), as: UTF8.self)
      let damaged = Data(json.replacingOccurrences(of: "13000", with: "60000").utf8)
      defaults.set(damaged, forKey: UserDefaultsGoalRepository.key)

      let repository = UserDefaultsGoalRepository(defaults: defaults)
      let expected = history([("2025-01-01", 12_000), ("2026-01-01", 14_000)])
      #expect(repository.loadOrSeed() == expected)
      #expect(repository.loadOrSeed() == expected)
      #expect(defaults.data(forKey: UserDefaultsGoalRepository.backupKey) == damaged)
    }
  }

  @Test("STEPCO-023")
  func changingTheGoalAndBackLeavesNoTrace() {
    let goals = Fixtures.history([(Fixtures.day(2026, 1, 1), 10_000)])
    let changed = [10_500, 10_000].reduce(goals) {
      $0.updating(goal: Fixtures.goal($1), now: Fixtures.now, calendar: Fixtures.utcCalendar)
    }
    #expect(changed == goals)
  }

  @Test("STEPCO-023: the first goal is kept even if it equals the one before installing")
  func theFirstGoalIsAlwaysRecorded() {
    let goals = GoalHistory().updating(
      goal: .preInstallGoal, now: Fixtures.now, calendar: Fixtures.utcCalendar)
    #expect(goals == history([("2026-05-20", 5_000)]))
  }
}
