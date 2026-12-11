import Foundation

protocol GoalHistoryRepository: Sendable {
  /// Reads storage; if absent, seeds (simulator demo vs default — impl decides) and persists the seed.
  func loadOrSeed() -> GoalHistory
  func save(_ history: GoalHistory)
}
