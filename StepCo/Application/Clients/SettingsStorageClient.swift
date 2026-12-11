import ComposableArchitecture
import Foundation

@DependencyClient
struct SettingsStorageClient: Sendable {
  var load: @Sendable () -> GoalHistory = { GoalHistory() }
  var save: @Sendable (GoalHistory) -> Void
}

extension SettingsStorageClient {
  static func live(repository: any GoalHistoryRepository) -> SettingsStorageClient {
    SettingsStorageClient(
      load: { repository.loadOrSeed() },
      save: { history in repository.save(history) }
    )
  }
}

extension SettingsStorageClient: DependencyKey {
  static let liveValue = SettingsStorageClient.live(repository: UserDefaultsGoalRepository.live)

  static let previewValue = SettingsStorageClient(
    load: { GoalHistory.defaultInitial(now: Date(), calendar: .current) },
    save: { _ in }
  )
}

extension DependencyValues {
  var settingsStorage: SettingsStorageClient {
    get { self[SettingsStorageClient.self] }
    set { self[SettingsStorageClient.self] = newValue }
  }
}
