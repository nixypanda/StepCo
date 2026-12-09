import ComposableArchitecture
import SwiftUI

struct ContentView: View {
  let store: StoreOf<AppFeature>

  var body: some View {
    TabView {
      DashboardView(store: store.scope(state: \.steps, action: \.steps))
        .tabItem {
          Label("Today", systemImage: "figure.walk")
        }

      CalendarView(days: store.steps.days) {
        store.send(.steps(.loadMoreHistory))
      }
      .tabItem {
        Label("Calendar", systemImage: "calendar")
      }

      SettingsView(store: store.scope(state: \.settings, action: \.settings))
        .tabItem {
          Label("Settings", systemImage: "gearshape")
        }
    }
    .task {
      store.send(.task)
    }
  }
}

#Preview {
  ContentView(
    store: Store(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.stepData = .previewValue
      $0.settingsStorage = .previewValue
      $0.snapshotCache = .previewValue
      $0.settingsSync = .previewValue
    }
  )
}
