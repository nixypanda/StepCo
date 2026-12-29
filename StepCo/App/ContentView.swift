import ComposableArchitecture
import SwiftUI

private enum AppTab: String {
  case today, calendar, settings

  /// `just screenshots` can't tap, so in the simulator it picks the tab at launch.
  static var initial: AppTab {
    #if targetEnvironment(simulator)
      ProcessInfo.processInfo.environment["STEPCO_TAB"].flatMap(AppTab.init) ?? .today
    #else
      .today
    #endif
  }
}

struct ContentView: View {
  @Environment(\.scenePhase) private var scenePhase

  let store: StoreOf<AppFeature>
  @State private var selectedTab = AppTab.initial

  var body: some View {
    TabView(selection: $selectedTab) {
      DashboardView(store: store.scope(state: \.steps, action: \.steps))
        .tabItem {
          Label("Today", systemImage: "figure.walk")
        }
        .tag(AppTab.today)

      CalendarView(store: store.scope(state: \.steps, action: \.steps))
        .tabItem {
          Label("Calendar", systemImage: "calendar")
        }
        .tag(AppTab.calendar)

      SettingsView(store: store.scope(state: \.settings, action: \.settings))
        .tabItem {
          Label("Settings", systemImage: "gearshape")
        }
        .tag(AppTab.settings)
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
