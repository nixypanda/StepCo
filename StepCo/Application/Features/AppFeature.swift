import ComposableArchitecture
import Foundation

@Reducer
struct AppFeature {
  @ObservableState
  struct State: Equatable {
    var settings = SettingsFeature.State()
    var steps = StepsFeature.State()
  }

  enum Action: Equatable {
    case task
    case settings(SettingsFeature.Action)
    case steps(StepsFeature.Action)
  }

  var body: some ReducerOf<Self> {
    Scope(state: \.settings, action: \.settings) { SettingsFeature() }
    Scope(state: \.steps, action: \.steps) { StepsFeature() }
    Reduce { state, action in
      switch action {
      case .task:
        return .send(.settings(.task))

      case .settings(.delegate(.loaded(let history))):
        return .concatenate(
          .send(.steps(.goalHistoryLoaded(history))),
          .send(.steps(.task))
        )

      case .settings(.delegate(.historyChanged(let history))):
        return .send(.steps(.goalHistoryChanged(history)))

      case .steps(.timeChanged), .steps(.becameActive):
        return .send(.settings(.timeChanged))

      default:
        return .none
      }
    }
  }
}
