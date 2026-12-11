import ComposableArchitecture
import Foundation

@DependencyClient
struct SnapshotCacheClient: Sendable {
  var save: @Sendable (_ snapshot: CachedStepSnapshot, _ reloadWidgets: Bool) -> Void
}

// `WidgetSnapshotStore` is also compiled into the widget targets, which do not
// include Application/Ports, so the port conformance lives here (app/watch only).
extension WidgetSnapshotStore: WidgetSnapshotStoring {}

extension SnapshotCacheClient {
  static func live(store: any WidgetSnapshotStoring) -> SnapshotCacheClient {
    SnapshotCacheClient(
      save: { snapshot, reloadWidgets in
        store.save(snapshot, reloadWidgets: reloadWidgets)
      }
    )
  }
}

extension SnapshotCacheClient: DependencyKey {
  static let liveValue = SnapshotCacheClient.live(store: WidgetSnapshotStore.live)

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
