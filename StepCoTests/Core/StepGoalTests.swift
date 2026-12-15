import Foundation
import Testing

@testable import StepCo

struct StepGoalTests {
  @Test
  func validRangeAcceptsBounds() {
    #expect(StepGoal(targetSteps: 1_000)?.targetSteps == 1_000)
    #expect(StepGoal(targetSteps: 50_000)?.targetSteps == 50_000)
    #expect(StepGoal.validRange.lowerBound == 1_000)
    #expect(StepGoal.validRange.upperBound == 50_000)
  }

  @Test("Valid range rejects values outside bounds", arguments: [999, 50_001, 0, -1])
  func validRangeRejectsOutside(steps: Int) {
    #expect(StepGoal(targetSteps: steps) == nil)
  }

  @Test
  func constants() {
    #expect(StepGoal.defaultGoal.targetSteps == 7_500)
    #expect(StepGoal.preInstallGoal.targetSteps == 5_000)
  }

  @Test
  func codableEncodesBareIntAndRoundTrips() throws {
    let data = try JSONEncoder().encode(StepGoal.defaultGoal)
    #expect(String(data: data, encoding: .utf8) == "7500")

    let decoded = try JSONDecoder().decode(StepGoal.self, from: data)
    #expect(decoded == StepGoal.defaultGoal)
  }

  @Test(
    "Codable decodes bare int values",
    arguments: [("1000", 1_000), ("50000", 50_000)])
  func codableDecodesBareIntValues(json: String, steps: Int) throws {
    #expect(try JSONDecoder().decode(StepGoal.self, from: Data(json.utf8)).targetSteps == steps)
  }

  @Test(
    "Decoding rejects out-of-range and non-int values",
    arguments: ["999", "50001", "0", "-1", "\"7500\""])
  func decodingRejectsOutOfRangeAndNonIntValues(json: String) {
    #expect(throws: (any Error).self, "expected decoding \(json) to throw") {
      try JSONDecoder().decode(StepGoal.self, from: Data(json.utf8))
    }
  }
}
