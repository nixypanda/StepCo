import ComposableArchitecture
import Foundation

@Reducer
struct SettingsFeature {
  @ObservableState
  struct State: Equatable {
    var history: [StepSettingsSnapshot]

    init(history: [StepSettingsSnapshot] = []) {
      self.history = history
    }

    func current(now: Date, calendar: Calendar) -> StepSettingsSnapshot {
      StepSettingsHistory.current(in: history, now: now, calendar: calendar)
    }

    func targetSteps(now: Date, calendar: Calendar) -> Int {
      current(now: now, calendar: calendar).targetSteps
    }

    func displayHistory() -> [StepSettingsPeriod] {
      StepSettingsHistory.displayHistory(history)
    }
  }

  enum Action: Equatable {
    case task
    case targetStepsChanged(Int)
    case syncEvent(SettingsSyncEvent)
    case delegate(Delegate)

    enum Delegate: Equatable {
      case loaded([StepSettingsSnapshot])
      case historyChanged([StepSettingsSnapshot])
    }
  }

  private enum CancelID {
    case syncEvents
  }

  @Dependency(\.calendar) var calendar
  @Dependency(\.date.now) var now: Date
  @Dependency(\.settingsStorage) var settingsStorage
  @Dependency(\.settingsSync) var settingsSync

  static func initialState() -> State {
    @Dependency(\.settingsStorage) var settingsStorage
    @Dependency(\.calendar) var calendar
    @Dependency(\.date.now) var now: Date

    return State(
      history: StepSettingsHistory.normalized(
        settingsStorage.load()
          ?? StepSettingsHistory.defaultHistory(now: now, calendar: calendar),
        calendar: calendar
      )
    )
  }

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        let storedHistory = settingsStorage.load()
        let loadedHistory = StepSettingsHistory.normalized(
          storedHistory ?? StepSettingsHistory.defaultHistory(now: now, calendar: calendar),
          calendar: calendar
        )
        state.history = loadedHistory

        // Persist the default so the install date stays fixed across launches.
        if storedHistory == nil {
          settingsStorage.save(loadedHistory)
        }

        let events = settingsSync.events
        return .concatenate(
          .send(.delegate(.loaded(loadedHistory))),
          .run { send in
            for await event in events() {
              await send(.syncEvent(event))
            }
          }
          .cancellable(id: CancelID.syncEvents, cancelInFlight: true)
        )

      case .targetStepsChanged(let targetSteps):
        state.history = StepSettingsHistory.updating(
          state.history,
          targetSteps: targetSteps,
          now: now,
          calendar: calendar
        )
        settingsStorage.save(state.history)
        settingsSync.publish(state.history)
        return .send(.delegate(.historyChanged(state.history)))

      case .syncEvent(.received(let receivedHistory)):
        let normalizedHistory = StepSettingsHistory.normalized(
          receivedHistory,
          calendar: calendar
        )
        guard !normalizedHistory.isEmpty, normalizedHistory != state.history else {
          return .none
        }

        state.history = normalizedHistory
        settingsStorage.save(state.history)
        settingsSync.publish(state.history)
        return .send(.delegate(.historyChanged(normalizedHistory)))

      case .syncEvent(.activated):
        settingsSync.publish(state.history)
        return .none

      case .delegate:
        return .none
      }
    }
  }
}
