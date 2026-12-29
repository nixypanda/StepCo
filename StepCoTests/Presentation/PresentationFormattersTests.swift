import Foundation
import Testing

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

  @Test(
    "Compact steps text keeps one decimal",
    arguments: [
      (steps: 0, text: "0"),
      (steps: 860, text: "860"),
      (steps: 999, text: "999"),
      (steps: 1_000, text: "1k"),
      (steps: 7_240, text: "7.2k"),
      (steps: 10_050, text: "10k"),
      (steps: 9_950, text: "9.9k"),
      (steps: 11_480, text: "11.4k"),
    ])
  func compactStepsText(steps: Int, text: String) {
    #expect(steps.compactStepsText == text)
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

  @Test(arguments: [
    (StepTrackingError.authorizationDenied, "Steps need permission", RingoPose.forbidden),
    (.healthDataUnavailable, "Health data unavailable", .unreachable),
    (.unknown("boom"), "Couldn't load steps", .serverError),
  ])
  func stepTrackingErrorTitleAndPose(error: StepTrackingError, title: String, pose: RingoPose) {
    #expect(error.title == title)
    #expect(error.ringoPose == pose)
  }

  @Test(arguments: [
    (3_100, "6,900 to go", 0.31), (10_000, "Goal reached", 1.0),
    (17_200, "+7,200 over goal", 1.72),
  ])
  func compactStatusAndUncappedFraction(steps: Int, status: String, fraction: Double) {
    let day = Fixtures.daily(Self.day, steps, 10_000)
    #expect(day.compactGoalStatusText == status)
    #expect(abs(day.goalFraction - fraction) < 1e-9)
  }

  @Test func accessibilitySummaryStatesEveryNumber() {
    #expect(
      Fixtures.daily(Self.day, 6_240, 10_000).accessibilitySummary
        == "6,240 steps, 3,760 to go, goal 10,000")
  }
}
