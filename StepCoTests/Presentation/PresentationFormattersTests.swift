import Foundation
import SwiftUI
import UIKit
import XCTest

@testable import StepCo

final class PresentationFormattersTests: XCTestCase {
  private var day: CalendarDay { Fixtures.day(2026, 5, 20) }

  func testShortStepsTextTruncatesToWholeThousands() {
    for (steps, text) in [
      (0, "0"), (999, "999"), (1_000, "1k"),
      (1_999, "1k"), (4_200, "4k"), (10_000, "10k"),
    ] {
      XCTAssertEqual(Fixtures.daily(day, steps, 10_000).shortStepsText, text)
    }
  }

  func testKilometerTextFormatsTwoDecimalsWithUnit() {
    XCTAssertEqual((0.0).kilometerText, "0.00 km")
    XCTAssertEqual((3.15).kilometerText, "3.15 km")
    XCTAssertEqual((3.156).kilometerText, "3.16 km")
    XCTAssertEqual((3.154).kilometerText, "3.15 km")
  }

  func testStepTextGroupsThousands() {
    XCTAssertEqual((0).stepText, "0")
    XCTAssertEqual((999).stepText, "999")
    XCTAssertEqual((7_500).stepText, "7,500")
  }

  func testGoalStatusText() {
    for (steps, text) in [
      (5_500, "4,500 to go"), (9_999, "1 to go"), (0, "10,000 to go"),
      (10_000, "Goal reached"), (11_240, "Goal reached · +1,240"),
      (10_001, "Goal reached · +1"),
    ] {
      XCTAssertEqual(Fixtures.daily(day, steps, 10_000).goalStatusText, text)
    }
  }

  func testGoalText() {
    for (steps, goal, text) in [
      (0, 10_000, "Goal 10,000"), (5_500, 10_000, "Goal 10,000"),
      (11_240, 7_500, "Goal 7,500"),
    ] {
      XCTAssertEqual(Fixtures.daily(day, steps, goal).goalText, text)
    }
  }

  func testGoalLevelColors() {
    assertColor(GoalLevel.belowHalf.color, equals: Color.red)
    assertColor(GoalLevel.approachingGoal.color, equals: Color.orange)
    assertColor(GoalLevel.met.color, equals: Color.green)

    assertColor(Fixtures.daily(day, 10_000, 10_000).tintColor, equals: Color.green)
    assertColor(Fixtures.daily(day, 0, 10_000).tintColor, equals: Color.red)
  }

  private func assertColor(
    _ color: Color,
    equals expected: Color,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    XCTAssertEqual(
      colorComponents(of: color), colorComponents(of: expected), file: file, line: line)
  }

  private func colorComponents(of color: Color) -> [CGFloat] {
    guard let components = UIColor(color).cgColor.components else {
      XCTFail("Color \(color) has no cgColor components")
      return []
    }
    return components
  }

  func testStepTrackingErrorDisplayMessages() {
    XCTAssertEqual(
      StepTrackingError.healthDataUnavailable.displayMessage,
      "Health data is unavailable on this device.")
    XCTAssertEqual(
      StepTrackingError.authorizationDenied.displayMessage,
      "StepCo needs Health access for steps and walking distance.")
    XCTAssertEqual(
      StepTrackingError.unknown("something exploded").displayMessage,
      "something exploded")
  }
}
