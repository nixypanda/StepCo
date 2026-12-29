import ComposableArchitecture
import SwiftUI

struct WatchDashboardView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var isCelebrating = false

  let store: StoreOf<AppFeature>

  var body: some View {
    Group {
      if store.steps.showsActivityPlaceholder {
        WatchLoadingView { store.send(.steps(.refreshTapped)) }
      } else if let error = store.steps.error, !store.steps.hasLoadedActivity {
        WatchErrorView(error: error) { store.send(.steps(.refreshTapped)) }
      } else {
        WatchStepsView(
          summary: store.steps.today, isKnown: store.steps.isTodayKnown,
          isCelebrating: isCelebrating,
          mayLackHealthAccess: store.steps.mayLackHealthAccess,
          retry: store.steps.error == nil ? nil : { store.send(.steps(.refreshTapped)) })
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.black.ignoresSafeArea())
    // watchOS is always dark; pin it so level colours never resolve to the light shades.
    .environment(\.colorScheme, .dark)
    .celebrationPlayback(day: store.steps.celebration, isPlaying: $isCelebrating) {
      store.send(.steps(.celebrationFinished))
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

private struct WatchLoadingView: View {
  @State private var isSlow = false

  let retry: () -> Void

  var body: some View {
    VStack(spacing: Spacing.s) {
      RingoView(pose: .loading, size: isSlow ? 56 : 72)
      Text("Loading steps…")
        .font(.footnote)
        .foregroundStyle(.secondary)
      if isSlow {
        Button("Try again", action: retry)
      }
    }
    .task {
      // There is no other way out if Health never answers the first load.
      try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled { isSlow = true }
    }
  }
}

private struct WatchStepsView: View {
  let summary: DailyActivity
  let isKnown: Bool
  let isCelebrating: Bool
  var mayLackHealthAccess = false
  /// Set when the last refresh failed.
  let retry: (() -> Void)?

  var body: some View {
    ViewThatFits(in: .vertical) {
      content
      ScrollView { content }
    }
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: Spacing.s) {
      VStack(alignment: .leading, spacing: Spacing.s) {
        Text("Steps")
          .eyebrow()
          .foregroundStyle(levelText)

        // Small watches and large text can't fit a five-digit count beside a full-size Ringo.
        ViewThatFits(in: .horizontal) {
          HStack(spacing: Spacing.m) {
            ringo(size: 70)
            numbers(.title)
          }
          HStack(spacing: Spacing.s) {
            ringo(size: 56)
            numbers(.title3)
          }
          VStack(alignment: .leading, spacing: Spacing.xs) {
            numbers(.title2).minimumScaleFactor(0.6)
            ringo(size: 56)
          }
        }

        if isKnown {
          Text(summary.distanceKilometers.kilometerText)
            .numeral(.footnote, weight: .regular)
            .foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        isKnown ? summary.accessibilitySummary : summary.unknownAccessibilitySummary
      )
      .accessibilityValue(isKnown ? summary.distanceKilometers.kilometerText : "")

      if mayLackHealthAccess {
        Text(HealthAccessHint.watchMessage)
          .font(.footnote)
          .foregroundStyle(FamilyPalette.dark.warningFg)
      }
      if let retry {
        Text("Couldn't refresh")
          .font(.footnote)
          .foregroundStyle(FamilyPalette.dark.warningFg)
        Button("Try again", action: retry)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, Spacing.s)
  }

  private var levelText: Color { isKnown ? summary.level.textColor(scheme: .dark) : .secondary }

  @ViewBuilder private func ringo(size: CGFloat) -> some View {
    if isKnown {
      RingoView(fraction: summary.goalFraction, size: size, celebrating: isCelebrating)
    } else {
      // Not `.idle`: its ring is partly filled and would read as progress.
      RingoView(pose: .signedOut, size: size)
    }
  }

  private func numbers(_ style: Font.TextStyle) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(isKnown ? summary.steps.stepText : "–")
        .numeral(style)
        .foregroundStyle(.white)
      Text(isKnown ? summary.compactGoalStatusText : "of \(summary.goal.targetSteps.stepText)")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(levelText)
    }
    .lineLimit(1)
  }
}

private struct WatchErrorView: View {
  let error: StepTrackingError
  let retry: () -> Void

  var body: some View {
    // The button matters more than Ringo, so small watches shrink or drop him to keep it in view.
    ViewThatFits(in: .vertical) {
      content(ringoSize: 72)
      content(ringoSize: 56)
      content(ringoSize: 36)
      content(ringoSize: nil)
      ScrollView { content(ringoSize: nil) }
    }
  }

  private func content(ringoSize: CGFloat?) -> some View {
    VStack(spacing: Spacing.xs) {
      if let ringoSize {
        RingoView(pose: error.ringoPose, size: ringoSize)
      }
      Text(error.title)
        .font(.headline)
      Text(message)
        .font(.footnote)
        .foregroundStyle(.secondary)
      if error != .healthDataUnavailable {
        Button("Try again", action: retry)
          .padding(.top, Spacing.xs)
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
  }

  private var message: String {
    error == .authorizationDenied
      ? "Allow Health access on your iPhone" : error.displayMessage
  }
}

#Preview("Denied") {
  WatchErrorView(error: .authorizationDenied) {}
}

#Preview("Unknown") {
  WatchErrorView(error: .unknown("The request timed out.")) {}
}

#Preview("Steps") {
  WatchStepsView(
    summary: DemoSample.snapshot().today, isKnown: true, isCelebrating: false, retry: nil)
}

#Preview("Refresh failed, long number") {
  WatchStepsView(
    summary: DemoSample.snapshot(todaySteps: 12_345).today, isKnown: true, isCelebrating: false,
    retry: {})
}

#Preview {
  WatchDashboardView(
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
