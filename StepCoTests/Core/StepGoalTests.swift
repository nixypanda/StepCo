import Foundation
import XCTest

@testable import StepCo

final class StepGoalTests: XCTestCase {
  func testValidRangeAcceptsBoundsAndRejectsOutside() {
    XCTAssertEqual(StepGoal(targetSteps: 1_000)?.targetSteps, 1_000)
    XCTAssertEqual(StepGoal(targetSteps: 50_000)?.targetSteps, 50_000)
    XCTAssertEqual(StepGoal.validRange.lowerBound, 1_000)
    XCTAssertEqual(StepGoal.validRange.upperBound, 50_000)

    for steps in [999, 50_001, 0, -1] {
      XCTAssertNil(StepGoal(targetSteps: steps))
    }
  }

  func testConstants() {
    XCTAssertEqual(StepGoal.defaultGoal.targetSteps, 7_500)
    XCTAssertEqual(StepGoal.preInstallGoal.targetSteps, 5_000)
  }

  func testCodableEncodesBareIntAndRoundTrips() throws {
    let data = try JSONEncoder().encode(StepGoal.defaultGoal)
    XCTAssertEqual(String(data: data, encoding: .utf8), "7500")

    let decoded = try JSONDecoder().decode(StepGoal.self, from: data)
    XCTAssertEqual(decoded, StepGoal.defaultGoal)
    for (json, steps) in [("1000", 1_000), ("50000", 50_000)] {
      XCTAssertEqual(
        try JSONDecoder().decode(StepGoal.self, from: Data(json.utf8)).targetSteps, steps)
    }
  }

  func testDecodingRejectsOutOfRangeAndNonIntValues() {
    for json in ["999", "50001", "0", "-1", "\"7500\""] {
      XCTAssertThrowsError(
        try JSONDecoder().decode(StepGoal.self, from: Data(json.utf8)),
        "expected decoding \(json) to throw"
      )
    }
  }
}
