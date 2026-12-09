import ComposableArchitecture
import Foundation

@DependencyClient
struct SettingsStorageClient: Sendable {
  var load: @Sendable () -> [StepSettingsSnapshot]? = { nil }
  var save: @Sendable ([StepSettingsSnapshot]) -> Void
}

extension SettingsStorageClient {
  private enum Key {
    static let history = "settingsHistory"
  }

  static func live(defaults: UserDefaults) -> SettingsStorageClient {
    SettingsStorageClient(
      load: {
        guard let data = defaults.data(forKey: Key.history),
          let decoded = try? JSONDecoder().decode([StepSettingsSnapshot].self, from: data),
          !decoded.isEmpty
        else {
          return nil
        }

        return decoded
      },
      save: { history in
        guard let data = try? JSONEncoder().encode(history) else { return }
        defaults.set(data, forKey: Key.history)
      }
    )
  }
}

extension SettingsStorageClient: DependencyKey {
  static let liveValue = SettingsStorageClient.live(defaults: .standard)

  static let previewValue = SettingsStorageClient(
    load: { nil },
    save: { _ in }
  )
}

extension DependencyValues {
  var settingsStorage: SettingsStorageClient {
    get { self[SettingsStorageClient.self] }
    set { self[SettingsStorageClient.self] = newValue }
  }
}
