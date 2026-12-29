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
    var isObserving = false
    /// Health changed during a refresh, whose answer may already be out of date.
    var needsAnotherRefresh = false
    var isLoadingMoreHistory = false
    var error: StepTrackingError?
    /// Kept apart from `error`: older months failing to load says nothing about today's steps.
    var historyError: StepTrackingError?
    var lastUpdated: Date?
    /// The day the last successful refresh asked about.
    var loadedDay: CalendarDay?
    var historyStartDate: CalendarDay?
    var lastWidgetReload: Date?
    /// The widget was sent newer steps than it has been told to show.
    var needsWidgetReload = false
    var isInBackground = false
    /// Day whose reached goal is waiting to be, or being, celebrated on screen.
    var celebration: CalendarDay?
    var celebratedDay: CalendarDay?

    /// True once at least one summaries fetch has succeeded this session.
    var hasLoadedActivity: Bool { lastUpdated != nil }

    /// False when `today` holds a placeholder 0, as on a new day whose refresh failed.
    var isTodayKnown: Bool { loadedDay == today.day }

    /// HealthKit answers a denied app with no data instead of an error, so an
    /// all-zero history is the only sign of it.
    var mayLackHealthAccess: Bool {
      isTodayKnown && error == nil && !days.isEmpty && days.allSatisfy { $0.steps == 0 }
    }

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
    case becameActive
    case timeChanged
    case enteredBackground
    case widgetReloadDue
    case healthObservationFailed(StepTrackingError)
    case goalHistoryLoaded(GoalHistory)
    case goalHistoryChanged(GoalHistory)
    case loadMoreHistory
    /// `asOf` is the day the request was made, which may be over by the time it is answered.
    case summariesLoaded(
      [RawDailyActivity], start: CalendarDay, asOf: CalendarDay, forceWidgetReload: Bool)
    case summariesFailed(StepTrackingError)
    case olderSummariesLoaded([RawDailyActivity], start: CalendarDay)
    case olderSummariesFailed(StepTrackingError)
    case celebrationStarted(CalendarDay)
    case celebrationFinished
  }

  private enum CancelID {
    case healthChanges
    case refresh
    case olderHistory
    case widgetReload
  }

  @Dependency(\.calendar) var calendar
  @Dependency(\.date.now) var now: Date
  @Dependency(\.continuousClock) var clock
  @Dependency(\.activity) var activity
  @Dependency(\.snapshotCache) var snapshotCache
  @Dependency(\.celebration) var celebration

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        // The refresh subscribes when it ends, once Health access has been asked for.
        state.isObserving = false
        return beginRefresh(state: &state, forceWidgetReload: true)

      case .refreshTapped:
        return beginRefresh(state: &state, forceWidgetReload: true)

      case .healthChanged:
        guard !state.isLoading else {
          state.needsAnotherRefresh = true
          return .none
        }
        return beginRefresh(state: &state, forceWidgetReload: false)

      case .becameActive:
        state.isInBackground = false
        let isNewDay = state.today.day != CalendarDay(now, calendar: calendar)
        // A refresh still running is replaced, in case HealthKit never answers it.
        guard state.hasLoadedActivity || state.error != nil,
          isNewDay || state.error != nil || state.isLoading || !state.isObserving
            || state.mayLackHealthAccess
        else { return .none }
        if isNewDay { recomputeToday(state: &state) }
        return beginRefresh(state: &state, forceWidgetReload: true)

      case .timeChanged:
        recomputeToday(state: &state)
        guard state.hasLoadedActivity || state.error != nil else { return .none }
        return beginRefresh(state: &state, forceWidgetReload: true)

      case .enteredBackground:
        state.isInBackground = true
        return .send(.widgetReloadDue)

      case .widgetReloadDue:
        guard state.needsWidgetReload else { return .none }
        return snapshotSaveEffect(state: &state, forceWidgetReload: true)

      case .healthObservationFailed(let error):
        state.isObserving = false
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
        return .merge(
          snapshotSaveEffect(state: &state, forceWidgetReload: true),
          celebrationEffect(state: &state))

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
        state.historyError = nil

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
        .cancellable(id: CancelID.olderHistory)

      case .summariesLoaded(let summaries, let start, let asOf, let forceWidgetReload):
        // Days fetched in another time zone start at the wrong instants, so none can be kept.
        guard isDayStart(asOf), isDayStart(start) else {
          return beginRefresh(state: &state, forceWidgetReload: true)
        }

        // Older months may have been loaded while this refresh was running.
        state.rawDays = state.rawDays.filter { $0.day < start } + summaries
        state.historyStartDate = min(state.historyStartDate ?? start, start)
        state.lastUpdated = now
        state.loadedDay = asOf
        state.isLoading = false
        enrich(state: &state)
        recomputeToday(state: &state)
        let effects = Effect.merge(
          snapshotSaveEffect(state: &state, forceWidgetReload: forceWidgetReload),
          celebrationEffect(state: &state),
          observeEffect(state: &state))
        let isNewDay = asOf != state.today.day
        guard isNewDay || state.needsAnotherRefresh else { return effects }
        return .merge(effects, beginRefresh(state: &state, forceWidgetReload: isNewDay))

      case .summariesFailed(let error):
        guard !state.needsAnotherRefresh else {
          return beginRefresh(state: &state, forceWidgetReload: true)
        }
        state.error = error
        state.isLoading = false
        return observeEffect(state: &state)

      case .olderSummariesLoaded(let olderSummaries, let start):
        state.rawDays = Self.mergedRaw(state.rawDays + olderSummaries)
        state.historyStartDate = start.startOfMonth(calendar: calendar)
        state.isLoadingMoreHistory = false
        enrich(state: &state)
        recomputeToday(state: &state)
        return .none

      case .olderSummariesFailed(let error):
        state.historyError = error
        state.isLoadingMoreHistory = false
        return .none

      case .celebrationStarted(let day):
        guard day == state.today.day, state.today.level == .met, state.celebratedDay != day
        else { return .none }
        state.celebration = day
        return .none

      case .celebrationFinished:
        guard let day = state.celebration else { return .none }
        state.celebration = nil
        state.celebratedDay = day
        let record = celebration.record
        return .run { _ in record(day) }
      }
    }
  }

  private func enrich(state: inout State) {
    state.rawDays.sort { $0.day < $1.day }
    state.days = GoalApplicator.enrich(
      state.rawDays, using: state.goalHistory, calendar: calendar)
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
    // A goal reached yesterday but never seen must not play over today's steps.
    if state.celebration != todayDay { state.celebration = nil }
  }

  private func snapshotSaveEffect(
    state: inout State,
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    // Never persist a placeholder today (e.g. a goal change arriving before
    // the first load, or after a new day's refresh failed).
    guard state.isTodayKnown, let lastUpdated = state.lastUpdated else { return .none }

    // In the background the app may be suspended before a postponed reload runs.
    let shouldReload =
      forceWidgetReload || state.isInBackground
      || WidgetReloadPolicy.shouldReload(lastReload: state.lastWidgetReload, now: now)
    let hadPendingReload = state.needsWidgetReload
    state.needsWidgetReload = !shouldReload
    if shouldReload {
      state.lastWidgetReload = now
    }

    let snapshot = CachedStepSnapshot(
      updatedAt: lastUpdated,
      today: state.today,
      recentDays: RecentDaysProjection(
        days: state.days.filter { $0.day < state.today.day } + [state.today]
      ).days
    )
    // Saved here and not in an effect: effects run in any order, and the last save has to win.
    snapshotCache.save(snapshot, shouldReload)

    guard state.needsWidgetReload else {
      return hadPendingReload ? .cancel(id: CancelID.widgetReload) : .none
    }
    let delay = WidgetReloadPolicy.delay(lastReload: state.lastWidgetReload, now: now)
    return .run { [clock] send in
      try await clock.sleep(for: .seconds(delay))
      await send(.widgetReloadDue)
    }
    .cancellable(id: CancelID.widgetReload, cancelInFlight: true)
  }

  /// Recorded only once it has played, so a goal reached in the background still celebrates.
  private func celebrationEffect(state: inout State) -> Effect<Action> {
    let day = state.today.day
    guard state.isTodayKnown, state.today.level == .met else {
      state.celebration = nil
      return .none
    }
    guard state.celebration != day, state.celebratedDay != day else { return .none }
    state.celebration = nil

    let lastCelebratedDay = celebration.lastCelebratedDay
    return .run { send in
      guard lastCelebratedDay() != day else { return }
      await send(.celebrationStarted(day))
    }
  }

  private func observeEffect(state: inout State) -> Effect<Action> {
    guard !state.isObserving else { return .none }
    state.isObserving = true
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
    let replacesRefresh = state.isLoading
    state.isLoading = true
    state.needsAnotherRefresh = false
    state.error = nil

    let dropsPaging = discardHistoryFromAnotherTimeZone(state: &state)
    let start = state.historyStartDate?.date ?? initialStart(now)
    let refresh = refreshEffect(start: start, forceWidgetReload: forceWidgetReload)
    guard replacesRefresh || dropsPaging else { return refresh }
    // `cancelInFlight` waits for the new effect to start, and the old one could still answer first.
    return .concatenate(
      replacesRefresh ? .cancel(id: CancelID.refresh) : .none,
      dropsPaging ? .cancel(id: CancelID.olderHistory) : .none,
      refresh)
  }

  private func isDayStart(_ day: CalendarDay) -> Bool {
    CalendarDay(day.date, calendar: calendar) == day
  }

  /// Older pages are fetched in the zone they were asked for, so they have to be paged again.
  private func discardHistoryFromAnotherTimeZone(state: inout State) -> Bool {
    let isCurrent =
      state.rawDays.allSatisfy { isDayStart($0.day) }
      && state.historyStartDate.map(isDayStart) ?? true
    guard !isCurrent else { return false }
    state.rawDays = []
    state.days = []
    state.historyStartDate = nil
    state.isLoadingMoreHistory = false
    return true
  }

  private func refreshEffect(
    start: Date,
    forceWidgetReload: Bool
  ) -> Effect<Action> {
    let activity = self.activity
    let end = now
    let startDay = CalendarDay(start, calendar: calendar)
    let asOf = CalendarDay(end, calendar: calendar)

    return .run { send in
      do {
        try await activity.requestAuthorization()
        let summaries = try await activity.rawSummaries(start, end)
        await send(
          .summariesLoaded(
            summaries, start: startDay, asOf: asOf, forceWidgetReload: forceWidgetReload)
        )
      } catch let error as StepTrackingError {
        await send(.summariesFailed(error))
      } catch {
        await send(.summariesFailed(.unknown(error.localizedDescription)))
      }
    }
    .cancellable(id: CancelID.refresh, cancelInFlight: true)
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
