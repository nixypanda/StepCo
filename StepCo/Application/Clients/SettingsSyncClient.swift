import ComposableArchitecture
import Foundation

@DependencyClient
struct SettingsSyncClient: Sendable {
  var events: @Sendable () -> AsyncStream<GoalSyncEvent> = { AsyncStream { $0.finish() } }
  var publish: @Sendable (GoalHistory) -> Void
}

extension SettingsSyncClient {
  static func live(source: any GoalSyncSource) -> SettingsSyncClient {
    SettingsSyncClient(
      events: { source.events() },
      publish: { history in source.publish(history) }
    )
  }
}

extension SettingsSyncClient: DependencyKey {
  static let liveValue = SettingsSyncClient.live(source: WatchConnectivityGoalSync.liveShared())

  static let previewValue = SettingsSyncClient(
    events: { AsyncStream { $0.finish() } },
    publish: { _ in }
  )
}

extension DependencyValues {
  var settingsSync: SettingsSyncClient {
    get { self[SettingsSyncClient.self] }
    set { self[SettingsSyncClient.self] = newValue }
  }
}
