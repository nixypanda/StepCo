import ComposableArchitecture
import Foundation

@DependencyClient
struct SnapshotCacheClient: Sendable {
  var save: @Sendable (_ snapshot: CachedStepSnapshot, _ reloadWidgets: Bool) -> Void
}

extension SnapshotCacheClient: DependencyKey {
  static let liveValue = SnapshotCacheClient(
    save: { snapshot, reloadWidgets in
      StepSnapshotCache.live.save(snapshot, reloadWidgets: reloadWidgets)
    }
  )

  static let previewValue = SnapshotCacheClient(
    save: { _, _ in }
  )
}

extension DependencyValues {
  var snapshotCache: SnapshotCacheClient {
    get { self[SnapshotCacheClient.self] }
    set { self[SnapshotCacheClient.self] = newValue }
  }
}
