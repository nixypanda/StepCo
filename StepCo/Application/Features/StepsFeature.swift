import ComposableArchitecture
import Foundation

@Reducer
struct StepsFeature {
  static let historyPageMonthCount = 12

  @ObservableState
  struct State: Equatable {
    var rawDays: [RawDailyActivity] = []
    var days: [DailyActivity] = []
    var today: DailyActivity
    var goalHistory: GoalHistory
    var isLoading = false
    var isLoadingMoreHistory = false
    var error: StepTrackingError?
    var lastUpdated: Date?
    var historyStartDate: CalendarDay?
    var lastWidgetReload: Date?

    /// True once at least one summaries fetch has succeeded this session.
    var hasLoadedActivity: Bool { lastUpdated != nil }

    /// Initial-load skeletons: no data yet and no error to show instead.
    var showsActivityPlaceholder: Bool { !hasLoadedActivity && error == nil }

    init(
      goalHistory: GoalHistory = GoalHistory(),
      today: DailyActivity = DailyActivity(
        day: CalendarDay(.distantPast),
        steps: 0,
        distanceKilometers: 0,
        goal: .defaultGoal)
    ) {
      self.goalHistory = goalHistory
      self.today = today
    }
  }

  enum Action: Equatable {
    case task
    case refreshTapped
    case healthChanged
    case healthObservationFailed(StepTrackingError)
    case goalHistoryLoaded(GoalHistory)
    case goalHistoryChanged(GoalHistory)
    case loadMoreHistory
    case summariesLoaded([RawDailyActivity], start: CalendarDay, forceWidgetReload: Bool)
    case summariesFailed(StepTrackingError)
    case olderSummariesLoaded([RawDailyActivity], start: CalendarDay)
    case olderSummariesFailed(StepTrackingError)
  }

  private enum CancelID {
    case healthChanges
  }

  @Dependency(\.calendar) var calendar
  @Dependency(\.date.now) var now: Date
  @Dependency(\.activity) var activity
  @Dependency(\.snapshotCache) var snapshotCache

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        let refresh = beginRefresh(state: &state, forceWidgetReload: true)
        return .concatenate(refresh, observeEffect())

      case .refreshTapped:
        return beginRefresh(state: &state, forceWidgetReload: true)

      case .healthChanged:
        return beginRefresh(state: &state, forceWidgetReload: false)

      case .healthObservationFailed(let error):
        state.error = error
        return .none

      case .goalHistoryLoaded(let history):
        state.goalHistory = history
        enrich(state: &state)
        recomputeToday(state: &state)
        return .none

      case .goalHistoryChanged(let history):
        state.goalHistory = history
        enrich(state: &state)
        recomputeToday(state: &state)
        return snapshotSaveEffect(state: &state, forceWidgetReload: true)

      case .loadMoreHistory:
        guard !state.isLoadingMoreHistory else { return .none }

        if state.historyStartDate == nil {
          state.historyStartDate =
            (state.rawDays.map(\.day).min() ?? state.days.map(\.day).min())?
            .startOfMonth(calendar: calendar)
        }

        guard let historyStartDate = state.historyStartDate,
          let startDate = calendar.date(
            byAdding: .month, value: -Self.historyPageMonthCount, to: historyStartDate.date),
          let end = historyStartDate.adding(days: -1, calendar: calendar)?.date
        else {
          return .none
        }

        let start = CalendarDay(startDate, calendar: calendar).startOfMonth(calendar: calendar)

        state.isLoadingMoreHistory = true
        state.error = nil

        let activity = self.activity
        return .run { send in
          do {
            try await activity.requestAuthorization()
            let olderSummaries = try await activity.rawSummaries(start.date, end)
            await send(.olderSummariesLoaded(olderSummaries, start: start))
          } catch let error as StepTrackingError {
            await send(.olderSummariesFailed(error))
          } catch {
            await send(.olderSummariesFailed(.unknown(error.localizedDescription)))
          }
        }

      case .summariesLoaded(let summaries, let start, let forceWidgetReload):
        state.rawDays = summaries.sorted { $0.day < $1.day }
        state.historyStartDate = start
        state.lastUpdated = now
        state.isLoading = false
        enrich(state: &state)
        recomputeToday(state: &state)
        return snapshotSaveEffect(state: &state, forceWidgetReload: forceWidgetReload)

      case .summariesFailed(let error):
        state.error = error
        state.isLoading = false
        return .none

      case .olderSummariesLoaded(let olderSummaries, let start):
        state.rawDays = Self.mergedRaw(state.rawDays + olderSummaries)
        state.historyStartDate = start.startOfMonth(calendar: calendar)
        state.lastUpdated = now
        state.isLoadingMoreHistory = false
        enrich(state: &state)
        recomputeToday(state: &state)
        return .none

      case .olderSummariesFailed(let error):
        state.error = error
        state.isLoadingMoreHistory = false
        return .none
      }
    }
  }

  private func enrich(state: inout State) {
    state.rawDays.sort { $0.day < $1.day }
    state.days = GoalApplicator.enrich(state.rawDays, using: state.goalHistory)
  }

  private func recomputeToday(state: inout State) {
    let todayDay = CalendarDay(now, calendar: calendar)
    state.today =
      state.days.last { $0.day == todayDay }
      ?? DailyActivity(
        day: todayDay,
        steps: 0,
        distanceKilometers: 0,
        goal: state.goalHistory.current(now: now, calendar: calendar).goal
      )
  }

  private func snapshotSaveEffect(
    state: inout State,
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    // No successful fetch yet: never persist a placeholder today (e.g. a
    // goal change arriving before the first summaries load).
    guard let lastUpdated = state.lastUpdated else { return .none }

    let shouldReload =
      forceWidgetReload
      || WidgetReloadPolicy.shouldReload(lastReload: state.lastWidgetReload, now: now)
    if shouldReload {
      state.lastWidgetReload = now
    }

    let snapshot = CachedStepSnapshot(
      updatedAt: lastUpdated,
      today: state.today
    )
    let save = snapshotCache.save
    return .run { _ in
      save(snapshot, shouldReload)
    }
  }

  private func observeEffect() -> Effect<Action> {
    let observeChanges = activity.observeChanges
    return Effect<Action>
      .run { send in
        do {
          for try await _ in observeChanges() {
            await send(.healthChanged)
          }
        } catch let error as StepTrackingError {
          await send(.healthObservationFailed(error))
        } catch {
          await send(.healthObservationFailed(.unknown(error.localizedDescription)))
        }
      }
      .cancellable(id: CancelID.healthChanges, cancelInFlight: true)
  }

  private func beginRefresh(
    state: inout State,
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    state.isLoading = true
    state.error = nil

    let start = state.historyStartDate?.date ?? initialStart(now)
    return refreshEffect(
      start: start,
      forceWidgetReload: forceWidgetReload
    )
  }

  private func refreshEffect(
    start: Date,
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    let activity = self.activity
    let end = now
    let startDay = CalendarDay(start, calendar: calendar)

    return .run { send in
      do {
        try await activity.requestAuthorization()
        let summaries = try await activity.rawSummaries(start, end)
        await send(
          .summariesLoaded(summaries, start: startDay, forceWidgetReload: forceWidgetReload)
        )
      } catch let error as StepTrackingError {
        await send(.summariesFailed(error))
      } catch {
        await send(.summariesFailed(.unknown(error.localizedDescription)))
      }
    }
  }

  private func initialStart(_ now: Date) -> Date {
    CalendarDay(
      calendar.date(byAdding: .month, value: -Self.historyPageMonthCount, to: now) ?? now,
      calendar: calendar
    )
    .startOfMonth(calendar: calendar).date
  }

  private static func mergedRaw(_ raws: [RawDailyActivity]) -> [RawDailyActivity] {
    let byDay = raws.reduce(into: [CalendarDay: RawDailyActivity]()) { result, raw in
      result[raw.day] = raw
    }

    return byDay.values.sorted { $0.day < $1.day }
  }
}
