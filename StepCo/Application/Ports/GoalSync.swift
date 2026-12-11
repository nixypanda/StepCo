import Foundation

enum GoalSyncEvent: Equatable, Sendable {
  case received(GoalHistory)
  case activated
}

protocol GoalSyncSource: Sendable {
  func events() -> AsyncStream<GoalSyncEvent>
  func publish(_ history: GoalHistory)
}
