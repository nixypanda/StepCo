import SwiftUI

extension GoalLevel {
  func color(scheme: ColorScheme) -> Color {
    switch (self, scheme) {
    case (.belowHalf, .dark): Color(hex: 0xD9786A)
    case (.belowHalf, _): Color(hex: 0xE8907F)
    case (.approachingGoal, .dark): Color(hex: 0xE0A94F)
    case (.approachingGoal, _): Color(hex: 0xF0B95E)
    case (.met, .dark): Color(hex: 0x4CC862)
    case (.met, _): Color(hex: 0x4DBF62)
    }
  }

  /// Shade for status text; at least 4.5:1 on `FamilyPalette.card`.
  func textColor(scheme: ColorScheme) -> Color {
    switch (self, scheme) {
    case (.belowHalf, .dark): Color(hex: 0xF2A296)
    case (.belowHalf, _): Color(hex: 0xA8473A)
    case (.approachingGoal, .dark): Color(hex: 0xF2C77A)
    case (.approachingGoal, _): Color(hex: 0x855700)
    case (.met, .dark): Color(hex: 0x8BE09A)
    case (.met, _): Color(hex: 0x187A2C)
    }
  }
}
