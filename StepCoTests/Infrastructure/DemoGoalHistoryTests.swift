import XCTest

@testable import StepCo

/// Tests for `DemoGoalHistory.seed(now:calendar:)` (Infrastructure simulator
/// seed).
///
/// Landed API exposes only the normalized `GoalHistory` (no raw snapshot
/// list). The seed is constructed from 7 raw entries — offsets
/// -2mo, +8d, +18d, +31d, +44d, +54d, +54d (all from the -2mo day) with goals
/// [7500, 6000, 8000, 5000, 9000, 6500, 10000] — where the sixth and seventh
/// entries share the +54d day, so `GoalHistory` normalization dedupes by day
/// keeping the last value (10000). With `now` = 2026-05-20 the normalized
/// expectation is 6 snapshots ending 2026-05-13 @ 10000.
final class DemoGoalHistoryTests: XCTestCase {
  #if targetEnvironment(simulator)
    // MUTATION: seed offsets/goals change, the duplicate +54d ignores the
    // last entry (6500 survives), or normalization stops deduping by day
    // (7 snapshots instead of 6).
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
