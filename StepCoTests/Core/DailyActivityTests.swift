import Foundation
import XCTest

@testable import StepCo

final class DailyActivityTests: XCTestCase {
  // MUTATION: half-goal threshold uses `< goal / 2` (5_000 becomes
  // belowHalf) or met uses `>` (10_000 stops being met).
  func testGoalLevelBoundariesAtGoalTenThousand() {
    let goal = Fixtures.goal(10_000)

    XCTAssertEqual(GoalLevel.level(steps: 4_999, goal: goal), .belowHalf)
    XCTAssertEqual(GoalLevel.level(steps: 5_000, goal: goal), .approachingGoal)
    XCTAssertEqual(GoalLevel.level(steps: 9_999, goal: goal), .approachingGoal)
    XCTAssertEqual(GoalLevel.level(steps: 10_000, goal: goal), .met)
    XCTAssertEqual(GoalLevel.level(steps: 10_001, goal: goal), .met)
    XCTAssertEqual(GoalLevel.level(steps: 0, goal: goal), .belowHalf)
  }

  // Pins landed integer division: 7_501 / 2 == 3_750 (not 3_750.5 rounded
  // up), so 3_750 already counts as approaching.
  func testGoalLevelOddGoalUsesIntDivisionThreshold() {
    let goal = Fixtures.goal(7_501)

    XCTAssertEqual(GoalLevel.level(steps: 3_749, goal: goal), .belowHalf)
    XCTAssertEqual(GoalLevel.level(steps: 3_750, goal: goal), .approachingGoal)
    XCTAssertEqual(GoalLevel.level(steps: 7_500, goal: goal), .approachingGoal)
    XCTAssertEqual(GoalLevel.level(steps: 7_501, goal: goal), .met)
  }

  func testGoalLevelWithNonPositiveIntGoalIsBelowHalf() {
    XCTAssertEqual(GoalLevel.level(steps: 0, goal: 0), .belowHalf)
    XCTAssertEqual(GoalLevel.level(steps: 10_000, goal: 0), .belowHalf)
  }

  // MUTATION: progress is not clamped to 1.0 (15_000/7_500 would read 2.0),
  // or not derived from steps/goal at all.
  func testProgress() {
    let day = Fixtures.day(2026, 5, 20)

    XCTAssertEqual(
      Fixtures.daily(day, 3_750, 7_500).progress, 0.5, accuracy: 1e-12)
    XCTAssertEqual(
      Fixtures.daily(day, 15_000, 7_500).progress, 1.0, accuracy: 1e-12)
    XCTAssertEqual(Fixtures.daily(day, 0, 7_500).progress, 0, accuracy: 1e-12)
    XCTAssertEqual(
      Fixtures.daily(day, 7_500, 7_500).progress, 1.0, accuracy: 1e-12)
  }

  // MUTATION: remainingSteps is off by one at the goal (9_999 -> 0/2), goes
  // negative past the goal, or ignores the goal.
  func testRemainingSteps() {
    let day = Fixtures.day(2026, 5, 20)

    XCTAssertEqual(Fixtures.daily(day, 5_500, 10_000).remainingSteps, 4_500)
    XCTAssertEqual(Fixtures.daily(day, 9_999, 10_000).remainingSteps, 1)
    XCTAssertEqual(Fixtures.daily(day, 0, 10_000).remainingSteps, 10_000)
    XCTAssertEqual(Fixtures.daily(day, 10_000, 10_000).remainingSteps, 0)
    XCTAssertEqual(Fixtures.daily(day, 11_240, 10_000).remainingSteps, 0)
  }

  // MUTATION: `DailyActivity.level` diverges from `GoalLevel.level` rules.
  func testDailyActivityLevelMirrorsGoalLevelRules() {
    let day = Fixtures.day(2026, 5, 20)

    XCTAssertEqual(Fixtures.daily(day, 4_999, 10_000).level, .belowHalf)
    XCTAssertEqual(Fixtures.daily(day, 5_000, 10_000).level, .approachingGoal)
    XCTAssertEqual(Fixtures.daily(day, 9_999, 10_000).level, .approachingGoal)
    XCTAssertEqual(Fixtures.daily(day, 10_000, 10_000).level, .met)
    XCTAssertEqual(Fixtures.daily(day, 3_750, 7_501).level, .approachingGoal)
    XCTAssertEqual(Fixtures.daily(day, 3_749, 7_501).level, .belowHalf)
  }
}
