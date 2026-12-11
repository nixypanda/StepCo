import Foundation
import XCTest

@testable import StepCo

final class StepGoalTests: XCTestCase {
  // MUTATION: valid range shrinks/grows (bounds become exclusive or move).
  func testValidRangeAcceptsBoundsAndRejectsOutside() {
    XCTAssertEqual(StepGoal(targetSteps: 1_000)?.targetSteps, 1_000)
    XCTAssertEqual(StepGoal(targetSteps: 50_000)?.targetSteps, 50_000)
    XCTAssertEqual(StepGoal.validRange.lowerBound, 1_000)
    XCTAssertEqual(StepGoal.validRange.upperBound, 50_000)

    XCTAssertNil(StepGoal(targetSteps: 999))
    XCTAssertNil(StepGoal(targetSteps: 50_001))
    XCTAssertNil(StepGoal(targetSteps: 0))
    XCTAssertNil(StepGoal(targetSteps: -1))
  }

  func testConstants() {
    XCTAssertEqual(StepGoal.defaultGoal.targetSteps, 7_500)
    XCTAssertEqual(StepGoal.preInstallGoal.targetSteps, 5_000)
  }

  // MUTATION: encodes as an object (`{"targetSteps":7500}`) instead of a bare
  // Int, or decoding accepts out-of-range values.
  func testCodableEncodesBareIntAndRoundTrips() throws {
    let encoder = JSONEncoder()
    let data = try encoder.encode(StepGoal.defaultGoal)

    XCTAssertEqual(String(data: data, encoding: .utf8), "7500")

    let decoded = try JSONDecoder().decode(StepGoal.self, from: data)
    XCTAssertEqual(decoded, StepGoal.defaultGoal)
    XCTAssertEqual(
      try JSONDecoder().decode(StepGoal.self, from: Data("1000".utf8)).targetSteps, 1_000)
    XCTAssertEqual(
      try JSONDecoder().decode(StepGoal.self, from: Data("50000".utf8)).targetSteps, 50_000)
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
