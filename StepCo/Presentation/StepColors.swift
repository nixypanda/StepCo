import SwiftUI

extension GoalLevel {
  var color: Color {
    switch self {
    case .belowHalf:
      .red
    case .approachingGoal:
      .orange
    case .met:
      .green
    }
  }
}

extension DailyActivity {
  var tintColor: Color {
    level.color
  }

  var softBackgroundColor: Color {
    tintColor.opacity(0.14)
  }
}

extension View {
  func stepTint(_ level: GoalLevel) -> some View {
    tint(level.color)
  }
}
