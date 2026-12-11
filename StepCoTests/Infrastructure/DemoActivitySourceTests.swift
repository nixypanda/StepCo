import XCTest

@testable import StepCo

/// Tests for `DemoActivitySource` + `DemoSample` (Infrastructure simulator
/// demo data). `DemoActivitySource` returns raw activity only — there is no
/// goal on `RawDailyActivity`; goal enrichment is Core's `GoalApplicator`.
@MainActor
final class DemoActivitySourceTests: XCTestCase {
  // MUTATION: range endpoints dropped/duplicated, a day within the range
  // missing, or steps/distance zeroed.
  func testDemoSourceReturnsRawActivityForRequestedRange() async throws {
    let source = DemoActivitySource(calendar: Fixtures.utcCalendar)
    let start = Fixtures.day(2026, 1, 1).date
    let end = Fixtures.day(2026, 1, 3).date

    let raws = try await source.rawDailyActivity(from: start, through: end)

    XCTAssertEqual(
      raws.map(\.day),
      [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 2), Fixtures.day(2026, 1, 3)])
    XCTAssertTrue(raws.allSatisfy { $0.steps > 0 })
    XCTAssertTrue(raws.allSatisfy { $0.distanceKilometers > 0 })
  }

  // MUTATION: authorization throws/fires callbacks, or background delivery
  // registration calls `onChange` (HealthKit-backed sources must not on
  // registration).
  func testDemoSourceAuthorizationAndObservationAreNoOps() async throws {
    let source = DemoActivitySource(calendar: Fixtures.utcCalendar)
    var callbackWasCalled = false

    try await source.requestAuthorization()
    try await source.observeChanges {
      callbackWasCalled = true
    }

    XCTAssertFalse(callbackWasCalled)
  }

  // MUTATION: demo values become random per call (nondeterministic seeds
  // would make every downstream test flaky).
  func testDemoSourceIsDeterministicAcrossCalls() async throws {
    let source = DemoActivitySource(calendar: Fixtures.utcCalendar)
    let start = Fixtures.day(2026, 1, 1).date
    let end = Fixtures.day(2026, 1, 3).date

    let first = try await source.rawDailyActivity(from: start, through: end)
    let second = try await source.rawDailyActivity(from: start, through: end)

    XCTAssertEqual(first, second)
  }

  // MUTATION: demo snapshot goal/steps/distance constants change (5500
  // steps today, 0.00075 km/step, default goal), or the snapshot day is not
  // "today" (widget demo placeholder would show a stale day).
  func testDemoSampleSnapshotMatchesDemoConstantsAndToday() {
    let before = Date()
    let snapshot = DemoSample.snapshot()
    let after = Date()

    XCTAssertEqual(snapshot.today.goal, .defaultGoal)
    XCTAssertEqual(snapshot.today.steps, 5_500)
    XCTAssertEqual(snapshot.today.distanceKilometers, 4.125, accuracy: 1e-9)
    XCTAssertTrue(before <= snapshot.updatedAt && snapshot.updatedAt <= after)
    XCTAssertTrue(
      snapshot.today.day.date >= CalendarDay(before).date
        && snapshot.today.day.date <= CalendarDay(after).date)
  }
}
