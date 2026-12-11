import Foundation

@MainActor
protocol ActivitySource: AnyObject {
  func requestAuthorization() async throws

  func observeChanges(onChange: @escaping @MainActor () async -> Void) async throws

  func rawDailyActivity(from startDate: Date, through endDate: Date) async throws
    -> [RawDailyActivity]
}
