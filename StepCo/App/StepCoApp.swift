import ComposableArchitecture
import SwiftUI

@main
struct StepCoApp: App {
  static func makeStore() -> StoreOf<AppFeature> {
    let seeded = UserDefaultsGoalRepository.live.loadOrSeed()
    let now = Date()
    let currentGoal = seeded.current(now: now, calendar: .current).goal
    return Store(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(history: seeded, currentGoal: currentGoal),
        steps: StepsFeature.State(
          goalHistory: seeded,
          today: DailyActivity(
            day: CalendarDay(now, calendar: .current),
            steps: 0,
            distanceKilometers: 0,
            goal: currentGoal))
      )
    ) {
      AppFeature()
    }
  }

  static let store = makeStore()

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
