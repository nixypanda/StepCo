import Foundation

enum GoalLevel: String, Codable, Equatable, Hashable, Sendable {
  case belowHalf
  case approachingGoal
  case met

  static func level(steps: Int, goal: StepGoal) -> GoalLevel {
    level(steps: steps, goal: goal.targetSteps)
  }

  static func level(steps: Int, goal: Int) -> GoalLevel {
    guard goal > 0 else { return .belowHalf }

    if steps >= goal {
      return .met
    }

    if steps >= goal / 2 {
      return .approachingGoal
    }

    return .belowHalf
  }
}

struct RawDailyActivity: Identifiable, Codable, Equatable, Sendable {
  var id: CalendarDay { day }

  let day: CalendarDay
  let steps: Int
  let distanceKilometers: Double
}

struct DailyActivity: Identifiable, Codable, Equatable, Hashable, Sendable {
  var id: CalendarDay { day }

  let day: CalendarDay
  let steps: Int
  let distanceKilometers: Double
  let goal: StepGoal

  var progress: Double {
    guard goal.targetSteps > 0 else { return 0 }
    return min(max(Double(steps) / Double(goal.targetSteps), 0), 1)
  }

  /// Steps still needed to reach the goal; 0 once the goal is met (never negative).
  var remainingSteps: Int {
    max(goal.targetSteps - steps, 0)
  }

  var level: GoalLevel {
    GoalLevel.level(steps: steps, goal: goal)
  }
}
