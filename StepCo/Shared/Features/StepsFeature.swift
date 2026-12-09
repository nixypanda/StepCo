import ComposableArchitecture
import Foundation

@Reducer
struct StepsFeature {
  static let historyPageMonthCount = 12
  static let widgetReloadInterval: TimeInterval = 60

  @ObservableState
  struct State: Equatable {
    var days: [DayStepSummary] = []
    var today: DayStepSummary = .init(
      date: .distantPast,
      steps: 0,
      distanceKilometers: 0,
      goal: StepSettingsHistory.defaultTargetSteps
    )
    var isLoading = false
    var isLoadingMoreHistory = false
    var errorMessage: String?
    var lastUpdated: Date?
    var settingsHistory: [StepSettingsSnapshot] = []
    var historyStartDate: Date?
    var lastWidgetReload: Date?
  }

  enum Action: Equatable {
    case task
    case refreshTapped
    case healthChanged
    case healthObservationFailed(String)
    case settingsHistoryLoaded([StepSettingsSnapshot])
    case settingsHistoryChanged([StepSettingsSnapshot])
    case loadMoreHistory
    case summariesLoaded([DayStepSummary], start: Date, forceWidgetReload: Bool)
    case summariesFailed(String)
    case olderSummariesLoaded([DayStepSummary], start: Date)
    case olderSummariesFailed(String)
  }

  private enum CancelID {
    case healthChanges
  }

  @Dependency(\.calendar) var calendar
  @Dependency(\.date.now) var now: Date
  @Dependency(\.stepData) var stepData
  @Dependency(\.snapshotCache) var snapshotCache

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        let refresh = beginRefresh(state: &state, forceWidgetReload: true)

        let observeChanges = stepData.observeChanges
        let observe = Effect<Action>
          .run { send in
            do {
              for try await _ in observeChanges() {
                await send(.healthChanged)
              }
            } catch {
              await send(.healthObservationFailed(error.localizedDescription))
            }
          }
          .cancellable(id: CancelID.healthChanges, cancelInFlight: true)

        return .concatenate(refresh, observe)

      case .refreshTapped:
        return beginRefresh(state: &state, forceWidgetReload: true)

      case .healthChanged:
        return beginRefresh(state: &state, forceWidgetReload: false)

      case .healthObservationFailed(let message):
        state.errorMessage = message
        return .none

      case .settingsHistoryLoaded(let history):
        state.settingsHistory = history
        recomputeToday(state: &state)
        return .none

      case .settingsHistoryChanged(let history):
        state.settingsHistory = history
        recomputeToday(state: &state)

        return beginRefresh(state: &state, forceWidgetReload: true)

      case .loadMoreHistory:
        guard !state.isLoadingMoreHistory else { return .none }

        if state.historyStartDate == nil {
          state.historyStartDate = state.days.map(\.date).min().map {
            Self.startOfMonth(for: $0, calendar: calendar)
          }
        }

        guard let historyStartDate = state.historyStartDate,
          let start = calendar.date(
            byAdding: .month, value: -Self.historyPageMonthCount, to: historyStartDate),
          let end = calendar.date(byAdding: .day, value: -1, to: historyStartDate)
        else {
          return .none
        }

        state.isLoadingMoreHistory = true
        state.errorMessage = nil

        let stepData = self.stepData
        let settingsHistory = state.settingsHistory
        return .run { send in
          do {
            try await stepData.requestAuthorization()
            let olderSummaries = try await stepData.summaries(start, end, settingsHistory)
            await send(.olderSummariesLoaded(olderSummaries, start: start))
          } catch {
            await send(.olderSummariesFailed(error.localizedDescription))
          }
        }

      case .summariesLoaded(let summaries, let start, let forceWidgetReload):
        state.days = summaries
        state.historyStartDate = start
        state.lastUpdated = now
        state.isLoading = false
        recomputeToday(state: &state)

        let shouldReloadWidgets =
          forceWidgetReload
          || Self.shouldReloadWidgets(
            lastWidgetReload: state.lastWidgetReload,
            now: now
          )
        if shouldReloadWidgets {
          state.lastWidgetReload = now
        }

        let snapshot = CachedStepSnapshot(
          updatedAt: state.lastUpdated ?? now,
          today: state.today
        )
        snapshotCache.save(snapshot, shouldReloadWidgets)
        return .none

      case .summariesFailed(let message):
        state.errorMessage = message
        state.isLoading = false
        return .none

      case .olderSummariesLoaded(let olderSummaries, let start):
        state.days = Self.merged(state.days + olderSummaries, calendar: calendar)
        state.historyStartDate = Self.startOfMonth(for: start, calendar: calendar)
        state.lastUpdated = now
        state.isLoadingMoreHistory = false
        recomputeToday(state: &state)
        return .none

      case .olderSummariesFailed(let message):
        state.errorMessage = message
        state.isLoadingMoreHistory = false
        return .none
      }
    }
  }

  private func beginRefresh(
    state: inout State,
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    state.isLoading = true
    state.errorMessage = nil

    let start =
      state.historyStartDate
      ?? Self.initialHistoryStartDate(endingAt: now, calendar: calendar)
    return refreshEffect(
      start: start,
      end: now,
      settingsHistory: state.settingsHistory,
      forceWidgetReload: forceWidgetReload
    )
  }

  private func refreshEffect(
    start: Date,
    end: Date,
    settingsHistory: [StepSettingsSnapshot],
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    let stepData = self.stepData

    return .run { send in
      do {
        try await stepData.requestAuthorization()
        let summaries = try await stepData.summaries(start, end, settingsHistory)
        await send(
          .summariesLoaded(summaries, start: start, forceWidgetReload: forceWidgetReload)
        )
      } catch {
        await send(.summariesFailed(error.localizedDescription))
      }
    }
  }

  private func recomputeToday(state: inout State) {
    state.today = Self.todaySummary(
      days: state.days,
      settingsHistory: state.settingsHistory,
      now: now,
      calendar: calendar
    )
  }

  static func todaySummary(
    days: [DayStepSummary],
    settingsHistory: [StepSettingsSnapshot],
    now: Date,
    calendar: Calendar
  ) -> DayStepSummary {
    if let today = days.last(where: { calendar.isDate($0.date, inSameDayAs: now) }) {
      return today
    }

    let goal = StepSettingsHistory.current(
      in: settingsHistory,
      now: now,
      calendar: calendar
    ).targetSteps
    return DayStepSummary(
      date: now,
      steps: 0,
      distanceKilometers: 0,
      goal: goal
    )
  }

  static func startOfMonth(for date: Date, calendar: Calendar) -> Date {
    let components = calendar.dateComponents([.year, .month], from: date)
    return calendar.date(from: components) ?? calendar.startOfDay(for: date)
  }

  static func initialHistoryStartDate(endingAt endDate: Date, calendar: Calendar) -> Date {
    let yearAgo =
      calendar.date(byAdding: .month, value: -historyPageMonthCount, to: endDate) ?? endDate
    return startOfMonth(for: yearAgo, calendar: calendar)
  }

  static func merged(
    _ summaries: [DayStepSummary],
    calendar: Calendar
  ) -> [DayStepSummary] {
    let byDay = summaries.reduce(into: [Date: DayStepSummary]()) { result, summary in
      result[calendar.startOfDay(for: summary.date)] = summary
    }

    return byDay.values.sorted { $0.date < $1.date }
  }

  static func shouldReloadWidgets(lastWidgetReload: Date?, now: Date) -> Bool {
    guard let lastWidgetReload else { return true }
    return now.timeIntervalSince(lastWidgetReload) >= widgetReloadInterval
  }
}
