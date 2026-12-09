import ComposableArchitecture
import SwiftUI

@main
struct StepCoApp: App {
  static let store = Store(
    initialState: AppFeature.State(settings: SettingsFeature.initialState())
  ) {
    AppFeature()
  }

  var body: some Scene {
    WindowGroup {
      if isTesting {
        EmptyView()
      } else {
        ContentView(store: Self.store)
      }
    }
  }
}
