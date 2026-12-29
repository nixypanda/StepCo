import ComposableArchitecture
import SwiftUI

struct ContentView: View {
  @Environment(\.scenePhase) private var scenePhase

  let store: StoreOf<AppFeature>

  var body: some View {
    TabView {
      DashboardView(store: store.scope(state: \.steps, action: \.steps))
        .tabItem {
          Label("Today", systemImage: "figure.walk")
        }

      CalendarView(store: store.scope(state: \.steps, action: \.steps))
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
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { store.send(.steps(.becameActive)) }
      if phase == .background { store.send(.steps(.enteredBackground)) }
    }
    .onTimeChange { store.send(.steps(.timeChanged)) }
  }
}

#Preview {
  ContentView(
    store: Store(initialState: previewAppState()) {
      AppFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.settingsStorage = .previewValue
      $0.snapshotCache = .previewValue
      $0.settingsSync = .previewValue
    }
  )
}

private func previewAppState() -> AppFeature.State {
  let now = Date()
  let history = GoalHistory.defaultInitial(now: now, calendar: .current)
  let currentGoal = history.current(now: now, calendar: .current).goal
  return AppFeature.State(
    settings: SettingsFeature.State(history: history, currentGoal: currentGoal),
    steps: StepsFeature.State(
      goalHistory: history,
      today: DailyActivity(
        day: CalendarDay(now, calendar: .current), steps: 0, distanceKilometers: 0,
        goal: currentGoal)))
}
