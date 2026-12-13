import Foundation
import SwiftUI
import UIKit
import XCTest

@testable import StepCo

final class PresentationFormattersTests: XCTestCase {
  private var day: CalendarDay { Fixtures.day(2026, 5, 20) }

  // MUTATION: rounds instead of truncating (1_999 -> "2k") or always
  // appends "k" (0 -> "0k").
  func testShortStepsTextTruncatesToWholeThousands() {
    XCTAssertEqual(Fixtures.daily(day, 0, 10_000).shortStepsText, "0")
    XCTAssertEqual(Fixtures.daily(day, 999, 10_000).shortStepsText, "999")
    XCTAssertEqual(Fixtures.daily(day, 1_000, 10_000).shortStepsText, "1k")
    XCTAssertEqual(Fixtures.daily(day, 1_999, 10_000).shortStepsText, "1k")
    XCTAssertEqual(Fixtures.daily(day, 4_200, 10_000).shortStepsText, "4k")
    XCTAssertEqual(Fixtures.daily(day, 10_000, 10_000).shortStepsText, "10k")
  }

  // MUTATION: format string changes precision or drops the unit.
  func testKilometerTextFormatsTwoDecimalsWithUnit() {
    XCTAssertEqual((0.0).kilometerText, "0.00 km")
    XCTAssertEqual((3.15).kilometerText, "3.15 km")
    XCTAssertEqual((3.156).kilometerText, "3.16 km")
    XCTAssertEqual((3.154).kilometerText, "3.15 km")
  }

  // `stepText` goes through a shared `NumberFormatter` in the process
  // locale. On an English-locale simulator (en_US/en_IN) 7_500 groups as
  // "7,500" and values below 1_000 have no separator; that deterministic
  // en grouping is asserted here.
  func testStepTextGroupsThousands() {
    XCTAssertEqual((0).stepText, "0")
    XCTAssertEqual((999).stepText, "999")
    XCTAssertEqual((7_500).stepText, "7,500")
  }

  // MUTATION: status text shows a negative "to go" (or "0 to go"), drops the
  // surplus or its grouping, uses the wrong separator, or drops grouping.
  func testGoalStatusText() {
    XCTAssertEqual(Fixtures.daily(day, 5_500, 10_000).goalStatusText, "4,500 to go")
    XCTAssertEqual(Fixtures.daily(day, 9_999, 10_000).goalStatusText, "1 to go")
    XCTAssertEqual(Fixtures.daily(day, 0, 10_000).goalStatusText, "10,000 to go")
    XCTAssertEqual(Fixtures.daily(day, 10_000, 10_000).goalStatusText, "Goal reached")
    XCTAssertEqual(
      Fixtures.daily(day, 11_240, 10_000).goalStatusText, "Goal reached · +1,240")
    XCTAssertEqual(
      Fixtures.daily(day, 10_001, 10_000).goalStatusText, "Goal reached · +1")
  }

  // MUTATION: goalText derives its number from steps/remainingSteps instead
  // of the goal, or drops the "Goal " prefix or grouping separator.
  func testGoalText() {
    XCTAssertEqual(Fixtures.daily(day, 0, 10_000).goalText, "Goal 10,000")
    XCTAssertEqual(Fixtures.daily(day, 5_500, 10_000).goalText, "Goal 10,000")
    XCTAssertEqual(Fixtures.daily(day, 11_240, 7_500).goalText, "Goal 7,500")
  }

  // SwiftUI `Color` is not `Equatable`, so colors are compared by the
  // RGBA components of their `UIColor`/`CGColor` resolution, resolved
  // through the identical conversion on both sides.
  func testGoalLevelColors() {
    assertColor(GoalLevel.belowHalf.color, equals: Color.red)
    assertColor(GoalLevel.approachingGoal.color, equals: Color.orange)
    assertColor(GoalLevel.met.color, equals: Color.green)

    // `DailyActivity.tintColor` forwards to `level.color`.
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
      colorComponents(of: color),
      colorComponents(of: expected),
      file: file,
      line: line
    )
  }

  private func colorComponents(of color: Color) -> [CGFloat] {
    guard let components = UIColor(color).cgColor.components else {
      XCTFail("Color \(color) has no cgColor components")
      return []
    }
    return components
  }

  // MUTATION: messages swapped between cases, or `unknown` wrapped instead
  // of passed through verbatim.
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
