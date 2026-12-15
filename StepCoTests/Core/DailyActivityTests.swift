import Foundation
import Testing

@testable import StepCo

struct DailyActivityTests {
  @Test func goalLevelBoundariesAtGoalTenThousand() {
    let goal = Fixtures.goal(10_000)

    #expect(GoalLevel.level(steps: 4_999, goal: goal) == .belowHalf)
    #expect(GoalLevel.level(steps: 5_000, goal: goal) == .approachingGoal)
    #expect(GoalLevel.level(steps: 9_999, goal: goal) == .approachingGoal)
    #expect(GoalLevel.level(steps: 10_000, goal: goal) == .met)
    #expect(GoalLevel.level(steps: 10_001, goal: goal) == .met)
    #expect(GoalLevel.level(steps: 0, goal: goal) == .belowHalf)
  }

  @Test func goalLevelOddGoalUsesIntDivisionThreshold() {
    let goal = Fixtures.goal(7_501)

    #expect(GoalLevel.level(steps: 3_749, goal: goal) == .belowHalf)
    #expect(GoalLevel.level(steps: 3_750, goal: goal) == .approachingGoal)
    #expect(GoalLevel.level(steps: 7_500, goal: goal) == .approachingGoal)
    #expect(GoalLevel.level(steps: 7_501, goal: goal) == .met)
  }

  @Test func goalLevelWithNonPositiveIntGoalIsBelowHalf() {
    #expect(GoalLevel.level(steps: 0, goal: 0) == .belowHalf)
    #expect(GoalLevel.level(steps: 10_000, goal: 0) == .belowHalf)
  }

  @Test func progress() {
    let day = Fixtures.day(2026, 5, 20)

    #expect(abs(Fixtures.daily(day, 3_750, 7_500).progress - 0.5) <= 1e-12)
    #expect(abs(Fixtures.daily(day, 15_000, 7_500).progress - 1.0) <= 1e-12)
    #expect(abs(Fixtures.daily(day, 0, 7_500).progress - 0) <= 1e-12)
    #expect(abs(Fixtures.daily(day, 7_500, 7_500).progress - 1.0) <= 1e-12)
  }

  @Test func remainingSteps() {
    let day = Fixtures.day(2026, 5, 20)

    #expect(Fixtures.daily(day, 5_500, 10_000).remainingSteps == 4_500)
    #expect(Fixtures.daily(day, 9_999, 10_000).remainingSteps == 1)
    #expect(Fixtures.daily(day, 0, 10_000).remainingSteps == 10_000)
    #expect(Fixtures.daily(day, 10_000, 10_000).remainingSteps == 0)
    #expect(Fixtures.daily(day, 11_240, 10_000).remainingSteps == 0)
  }

  @Test func dailyActivityLevelMirrorsGoalLevelRules() {
    let day = Fixtures.day(2026, 5, 20)

    #expect(Fixtures.daily(day, 4_999, 10_000).level == .belowHalf)
    #expect(Fixtures.daily(day, 5_000, 10_000).level == .approachingGoal)
    #expect(Fixtures.daily(day, 9_999, 10_000).level == .approachingGoal)
    #expect(Fixtures.daily(day, 10_000, 10_000).level == .met)
    #expect(Fixtures.daily(day, 3_750, 7_501).level == .approachingGoal)
    #expect(Fixtures.daily(day, 3_749, 7_501).level == .belowHalf)
  }
}
