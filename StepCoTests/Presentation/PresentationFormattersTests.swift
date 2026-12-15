import Foundation
import SwiftUI
import Testing
import UIKit

@testable import StepCo

struct PresentationFormattersTests {
  private static let day = Fixtures.day(2026, 5, 20)

  @Test(
    "Short steps text truncates to whole thousands",
    arguments: [
      (steps: 0, text: "0"),
      (steps: 999, text: "999"),
      (steps: 1_000, text: "1k"),
      (steps: 1_999, text: "1k"),
      (steps: 4_200, text: "4k"),
      (steps: 10_000, text: "10k"),
    ])
  func shortStepsTextTruncatesToWholeThousands(steps: Int, text: String) {
    #expect(Fixtures.daily(Self.day, steps, 10_000).shortStepsText == text)
  }

  @Test(
    "Kilometer text formats two decimals with unit",
    arguments: [
      (kilometers: 0.0, text: "0.00 km"),
      (kilometers: 3.15, text: "3.15 km"),
      (kilometers: 3.156, text: "3.16 km"),
      (kilometers: 3.154, text: "3.15 km"),
    ])
  func kilometerTextFormatsTwoDecimalsWithUnit(kilometers: Double, text: String) {
    #expect(kilometers.kilometerText == text)
  }

  @Test(
    "Step text groups thousands",
    arguments: [
      (steps: 0, text: "0"),
      (steps: 999, text: "999"),
      (steps: 7_500, text: "7,500"),
    ])
  func stepTextGroupsThousands(steps: Int, text: String) {
    #expect(steps.stepText == text)
  }

  @Test(
    "Goal status text",
    arguments: [
      (steps: 5_500, text: "4,500 to go"),
      (steps: 9_999, text: "1 to go"),
      (steps: 0, text: "10,000 to go"),
      (steps: 10_000, text: "Goal reached"),
      (steps: 11_240, text: "Goal reached · +1,240"),
      (steps: 10_001, text: "Goal reached · +1"),
    ])
  func goalStatusText(steps: Int, text: String) {
    #expect(Fixtures.daily(Self.day, steps, 10_000).goalStatusText == text)
  }

  @Test(
    "Goal text",
    arguments: [
      (steps: 0, goal: 10_000, text: "Goal 10,000"),
      (steps: 5_500, goal: 10_000, text: "Goal 10,000"),
      (steps: 11_240, goal: 7_500, text: "Goal 7,500"),
    ])
  func goalText(steps: Int, goal: Int, text: String) {
    #expect(Fixtures.daily(Self.day, steps, goal).goalText == text)
  }

  @Test func goalLevelColors() {
    assertColor(GoalLevel.belowHalf.color, equals: Color.red)
    assertColor(GoalLevel.approachingGoal.color, equals: Color.orange)
    assertColor(GoalLevel.met.color, equals: Color.green)

    assertColor(Fixtures.daily(Self.day, 10_000, 10_000).tintColor, equals: Color.green)
    assertColor(Fixtures.daily(Self.day, 0, 10_000).tintColor, equals: Color.red)
  }

  private func assertColor(
    _ color: Color,
    equals expected: Color,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(
      colorComponents(of: color, sourceLocation: sourceLocation)
        == colorComponents(of: expected, sourceLocation: sourceLocation),
      sourceLocation: sourceLocation)
  }

  private func colorComponents(
    of color: Color,
    sourceLocation: SourceLocation = #_sourceLocation
  ) -> [CGFloat] {
    guard let components = UIColor(color).cgColor.components else {
      Issue.record("Color \(color) has no cgColor components", sourceLocation: sourceLocation)
      return []
    }
    return components
  }

  @Test(
    "Step tracking error display messages",
    arguments: [
      (
        error: StepTrackingError.healthDataUnavailable,
        text: "Health data is unavailable on this device."
      ),
      (
        error: StepTrackingError.authorizationDenied,
        text: "StepCo needs Health access for steps and walking distance."
      ),
      (error: StepTrackingError.unknown("something exploded"), text: "something exploded"),
    ])
  func stepTrackingErrorDisplayMessages(error: StepTrackingError, text: String) {
    #expect(error.displayMessage == text)
  }
}
