import Foundation

protocol WidgetSnapshotStoring: Sendable {
  func save(_ snapshot: CachedStepSnapshot, reloadWidgets: Bool)
  func load() -> CachedStepSnapshot?
}
