import Foundation

struct StepGoal: Equatable, Hashable, Sendable {
  let targetSteps: Int

  static let validRange = 1_000...50_000
  static let defaultGoal = StepGoal(targetSteps: 7_500)!
  static let preInstallGoal = StepGoal(targetSteps: 5_000)!

  init?(targetSteps: Int) {
    guard Self.validRange.contains(targetSteps) else { return nil }
    self.targetSteps = targetSteps
  }
}

extension StepGoal: Codable {
  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let targetSteps = try container.decode(Int.self)

    guard let goal = StepGoal(targetSteps: targetSteps) else {
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: """
          Step goal \(targetSteps) is outside the valid range \
          \(Self.validRange.lowerBound)...\(Self.validRange.upperBound).
          """
      )
    }

    self = goal
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(targetSteps)
  }
}
