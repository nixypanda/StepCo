import XCTest

@testable import StepCo

@MainActor
final class DemoActivitySourceTests: XCTestCase {
  private func rawDays(_ source: DemoActivitySource) async throws -> [RawDailyActivity] {
    try await source.rawDailyActivity(
      from: Fixtures.day(2026, 1, 1).date,
      through: Fixtures.day(2026, 1, 3).date)
  }

  func testDemoSourceReturnsDeterministicRawActivityForRequestedRange() async throws {
    let source = DemoActivitySource(calendar: Fixtures.utcCalendar)

    let raws = try await rawDays(source)

    XCTAssertEqual(
      raws.map(\.day),
      [Fixtures.day(2026, 1, 1), Fixtures.day(2026, 1, 2), Fixtures.day(2026, 1, 3)])
    XCTAssertTrue(raws.allSatisfy { $0.steps > 0 })
    XCTAssertTrue(raws.allSatisfy { $0.distanceKilometers > 0 })
    let second = try await rawDays(source)
    XCTAssertEqual(raws, second)
  }

  func testDemoSourceAuthorizationAndObservationAreNoOps() async throws {
    let source = DemoActivitySource(calendar: Fixtures.utcCalendar)
    var callbackWasCalled = false

    try await source.requestAuthorization()
    try await source.observeChanges {
      callbackWasCalled = true
    }

    XCTAssertFalse(callbackWasCalled)
  }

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
