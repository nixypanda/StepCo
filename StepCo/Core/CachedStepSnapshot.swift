import Foundation

struct CachedStepSnapshot: Codable, Equatable, Sendable {
  let updatedAt: Date
  let today: DailyActivity
}
