import XCTest

@testable import StepCo

final class DemoGoalHistoryTests: XCTestCase {
  #if targetEnvironment(simulator)
    /// The duplicate +54d entries dedupe last-wins to 6 snapshots ending 10000.
    func testSeedNormalizesToSixSnapshotsEndingWithLastDuplicate() {
      let history = DemoGoalHistory.seed(now: Fixtures.now, calendar: Fixtures.utcCalendar)

      XCTAssertEqual(history.snapshots.count, 6)
      XCTAssertEqual(
        history.snapshots.map(\.goal.targetSteps),
        [7_500, 6_000, 8_000, 5_000, 9_000, 10_000])
      XCTAssertEqual(
        history.snapshots.map(\.effectiveDate),
        [
          Fixtures.day(2026, 3, 20),
          Fixtures.day(2026, 3, 28),
          Fixtures.day(2026, 4, 7),
          Fixtures.day(2026, 4, 20),
          Fixtures.day(2026, 5, 3),
          Fixtures.day(2026, 5, 13),
        ])
      XCTAssertEqual(history.snapshots.last?.goal, Fixtures.goal(10_000))
    }
  #endif
}
