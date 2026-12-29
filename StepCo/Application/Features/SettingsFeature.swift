import ComposableArchitecture
import Foundation

@Reducer
struct SettingsFeature {
  @ObservableState
  struct State: Equatable {
    var history: GoalHistory
    var currentGoal: StepGoal
    /// The day `currentGoal` was worked out for.
    var today: GoalDay?

    init(history: GoalHistory = GoalHistory(), currentGoal: StepGoal = .defaultGoal) {
      self.history = history
      self.currentGoal = currentGoal
    }

    var currentTargetSteps: Int { currentGoal.targetSteps }

    func displayPeriods() -> [GoalPeriod] { history.periods(today: today) }
  }

  enum Action: Equatable {
    case task
    case targetStepsChanged(Int)
    case timeChanged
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
        updateCurrentGoal(state: &state)
        return .send(.delegate(.loaded(history)))

      case .targetStepsChanged(let targetSteps):
        guard let goal = StepGoal(targetSteps: targetSteps) else { return .none }
        let newHistory = state.history.updating(goal: goal, now: now, calendar: calendar)
        state.history = newHistory
        updateCurrentGoal(state: &state)

        return persist(newHistory)

      case .timeChanged:
        updateCurrentGoal(state: &state)
        return .none

      case .syncEvent(.received(let history)):
        guard !history.isEmpty, history != state.history else { return .none }

        state.history = history
        updateCurrentGoal(state: &state)

        return persist(history)

      case .syncEvent(.activated):
        settingsSync.publish(state.history)
        return .none

      case .delegate:
        return .none
      }
    }
  }

  private func updateCurrentGoal(state: inout State) {
    state.today = GoalDay(now, timeZone: calendar.timeZone)
    state.currentGoal = state.history.current(now: now, calendar: calendar).goal
  }

  /// Saves here and not in an effect: effects run in any order, and the last change has to win.
  private func persist(_ history: GoalHistory) -> Effect<Action> {
    settingsStorage.save(history)
    settingsSync.publish(history)
    return .send(.delegate(.historyChanged(history)))
  }
}
