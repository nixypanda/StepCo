import ComposableArchitecture
import Foundation

@Reducer
struct SettingsFeature {
  @ObservableState
  struct State: Equatable {
    var history: GoalHistory
    var currentGoal: StepGoal

    init(history: GoalHistory = GoalHistory(), currentGoal: StepGoal = .defaultGoal) {
      self.history = history
      self.currentGoal = currentGoal
    }

    var currentTargetSteps: Int { currentGoal.targetSteps }

    func displayPeriods() -> [GoalPeriod] { history.periods() }
  }

  enum Action: Equatable {
    case task
    case targetStepsChanged(Int)
    case historyLoaded(GoalHistory)
    case syncEvent(GoalSyncEvent)
    case delegate(Delegate)

    enum Delegate: Equatable {
      case loaded(GoalHistory)
      case historyChanged(GoalHistory)
    }
  }

  private enum CancelID {
    case syncEvents
  }

  @Dependency(\.calendar) var calendar
  @Dependency(\.date.now) var now: Date
  @Dependency(\.settingsStorage) var settingsStorage
  @Dependency(\.settingsSync) var settingsSync

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        let load = settingsStorage.load
        let events = settingsSync.events
        return .concatenate(
          .run { send in
            await send(.historyLoaded(load()))
          },
          .run { send in
            for await event in events() {
              await send(.syncEvent(event))
            }
          }
          .cancellable(id: CancelID.syncEvents, cancelInFlight: true)
        )

      case .historyLoaded(let history):
        state.history = history
        state.currentGoal = history.current(now: now, calendar: calendar).goal
        return .send(.delegate(.loaded(history)))

      case .targetStepsChanged(let targetSteps):
        guard let goal = StepGoal(targetSteps: targetSteps) else { return .none }
        let newHistory = state.history.updating(goal: goal, now: now, calendar: calendar)
        state.history = newHistory
        state.currentGoal = goal

        let save = settingsStorage.save
        let publish = settingsSync.publish
        return .concatenate(
          .run { _ in save(newHistory) },
          .run { _ in publish(newHistory) },
          .send(.delegate(.historyChanged(newHistory)))
        )

      case .syncEvent(.received(let history)):
        guard !history.isEmpty, history != state.history else { return .none }

        state.history = history
        state.currentGoal = history.current(now: now, calendar: calendar).goal

        let save = settingsStorage.save
        let publish = settingsSync.publish
        return .concatenate(
          .run { _ in save(history) },
          .run { _ in publish(history) },
          .send(.delegate(.historyChanged(history)))
        )

      case .syncEvent(.activated):
        let history = state.history
        let publish = settingsSync.publish
        return .run { _ in publish(history) }

      case .delegate:
        return .none
      }
    }
  }
}
