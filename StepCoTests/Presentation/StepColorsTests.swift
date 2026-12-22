import SwiftUI
import Testing

@testable import StepCo

struct StepColorsTests {
  @Test(arguments: [
    (GoalLevel.belowHalf, ColorScheme.light, 0xE8907F as UInt32, 0xA8473A as UInt32),
    (.belowHalf, .dark, 0xD9786A, 0xF2A296),
    (.approachingGoal, .light, 0xF0B95E, 0x855700),
    (.approachingGoal, .dark, 0xE0A94F, 0xF2C77A),
    (.met, .light, 0x4DBF62, 0x187A2C),
    (.met, .dark, 0x4CC862, 0x8BE09A),
  ])
  func fillAndTextMatchDesignSpec(
    level: GoalLevel, scheme: ColorScheme, fill: UInt32, text: UInt32
  ) {
    #expect(level.color(scheme: scheme).rgbHex == fill)
    #expect(level.textColor(scheme: scheme).rgbHex == text)
  }

  @Test(arguments: [
    (0.4999, GoalLevel.belowHalf), (0.5, .approachingGoal), (0.8999, .approachingGoal),
    (0.9, .approachingGoal), (0.9999, .approachingGoal), (1.0, .met),
  ])
  func levelFromFraction(fraction: Double, level: GoalLevel) {
    #expect(GoalLevel(fraction: fraction) == level)
  }
}
