import ComposableArchitecture
import SwiftUI

struct DashboardView: View {
  let store: StoreOf<StepsFeature>

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 28) {
        TodaySummaryCard(summary: store.today, lastUpdated: store.lastUpdated)

        if !recentDays.days.isEmpty {
          RecentDaysSection(summary: recentDays)
        }

        if let error = store.error {
          ContentUnavailableView(
            "Health data unavailable", systemImage: "heart.text.square",
            description: Text(error.displayMessage))
        }
      }
      .padding()
      .frame(maxHeight: .infinity, alignment: .top)
      .navigationTitle("StepCo")
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            store.send(.refreshTapped)
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .disabled(store.isLoading)
        }
      }
    }
  }

  private var recentDays: RecentDaysProjection {
    RecentDaysProjection(days: store.days)
  }
}

private struct TodaySummaryCard: View {
  let summary: DailyActivity
  let lastUpdated: Date?

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Image(systemName: "figure.walk")
        .font(.title)
        .foregroundStyle(summary.level.color)

      Text("\(summary.steps.stepText) steps")
        .font(.system(.largeTitle, design: .rounded, weight: .bold))

      ProgressView(value: summary.progress) {
        Text(summary.goalStatusText)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(summary.level.color)
      } currentValueLabel: {
        Text(summary.goalText)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .progressViewStyle(.capsule)
      .stepTint(summary.level)

      HStack {
        Label(
          summary.distanceKilometers.kilometerText,
          systemImage: "point.topleft.down.curvedto.point.bottomright.up")
        Spacer()
        if let lastUpdated {
          Text(lastUpdated, style: .relative)
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
    }
    .padding()
    .cardBackground(summary.level.color)
  }
}

private struct RecentDaysSection: View {
  let summary: RecentDaysProjection

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Recent days")
        .font(.headline)

      HStack(alignment: .bottom, spacing: 16) {
        HStack(alignment: .bottom, spacing: 8) {
          ForEach(summary.days) { day in
            RecentDayItem(day: day, maximumSteps: summary.maximumSteps)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

        WeeklyTargetSummary(
          target: summary.totalGoal,
          percent: summary.percent,
          level: summary.level
        )
      }
    }
    .padding()
    .cardBackground(summary.level.color)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct WeeklyTargetSummary: View {
  let target: Int
  let percent: Int
  let level: GoalLevel

  var body: some View {
    VStack(alignment: .trailing, spacing: 4) {
      Text("\(percent)%")
        .font(.title3.weight(.bold))
        .foregroundStyle(level.color)
        .lineLimit(1)
        .minimumScaleFactor(0.7)

      Text("Target \(target.stepText)")
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(2)
        .multilineTextAlignment(.trailing)
        .minimumScaleFactor(0.75)
    }
    .frame(width: 72, alignment: .trailing)
    .padding(.bottom, 22)
  }
}

private struct RecentDayItem: View {
  let day: DailyActivity
  let maximumSteps: Int

  var body: some View {
    VStack(spacing: 8) {
      GeometryReader { proxy in
        VStack {
          Spacer(minLength: 0)

          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(day.level.color)
            .frame(width: 24, height: barHeight(in: proxy.size.height))
            .overlay(alignment: .top) {
              Text(day.shortStepsText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 2)
                .padding(.top, 6)
            }
        }
      }

      Text(StepFormatters.weekdaySymbol.string(from: day.day.date))
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: 14)
    }
    .frame(maxWidth: .infinity)
  }

  private func barHeight(in availableHeight: CGFloat) -> CGFloat {
    guard maximumSteps > 0 else { return 32 }

    let ratio = Double(day.steps) / Double(maximumSteps)
    return max(32, availableHeight * min(max(ratio, 0), 1))
  }
}

#Preview {
  DashboardView(
    store: Store(initialState: previewStepsState()) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
}

#Preview("Goal met") {
  DashboardView(
    store: Store(initialState: previewStepsState(steps: 11_240)) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
}

private func previewStepsState(steps: Int = 5_500) -> StepsFeature.State {
  let now = Date()
  let today = DailyActivity(
    day: CalendarDay(now),
    steps: steps,
    distanceKilometers: 4.12,
    goal: .defaultGoal
  )
  var state = StepsFeature.State(today: today)
  state.rawDays = [
    RawDailyActivity(
      day: today.day, steps: today.steps, distanceKilometers: today.distanceKilometers)
  ]
  state.days = [today]
  state.lastUpdated = now
  return state
}
