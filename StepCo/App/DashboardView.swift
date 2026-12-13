import ComposableArchitecture
import SwiftUI

struct DashboardView: View {
  let store: StoreOf<StepsFeature>

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 28) {
        if store.showsActivityPlaceholder {
          TodaySummarySkeleton()
          RecentDaysSkeleton()
        } else {
          TodaySummaryCard(summary: store.today, lastUpdated: store.lastUpdated)

          if !recentDays.days.isEmpty {
            RecentDaysSection(summary: recentDays)
          }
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

private struct TodaySummarySkeleton: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      SkeletonBlock(width: 28, height: 28)

      Text("00,000 steps")
        .font(.system(.largeTitle, design: .rounded, weight: .bold))

      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline) {
          Text("0,000 to go")
            .font(.subheadline.weight(.semibold))
          Spacer(minLength: 8)
          Text("Goal 00,000")
            .font(.subheadline)
        }
        SkeletonBlock(height: 12, cornerRadius: 6)
      }
      .frame(maxWidth: .infinity)

      HStack {
        Label(
          "0.00 km",
          systemImage: "point.topleft.down.curvedto.point.bottomright.up")
        Spacer()
        Text("0 min ago")
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
    }
    .padding()
    .cardBackground(.gray)
    .skeleton()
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

private struct RecentDaysSkeleton: View {
  private let ratios: [CGFloat] = [0.55, 0.8, 0.4, 0.95, 0.65, 0.5, 0.75]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      // Inner .unredacted() wins over the outer .redacted() from .skeleton().
      Text("Recent days")
        .font(.headline)
        .unredacted()

      HStack(alignment: .bottom, spacing: 16) {
        HStack(alignment: .bottom, spacing: 8) {
          ForEach(ratios.indices, id: \.self) { index in
            VStack(spacing: 8) {
              GeometryReader { proxy in
                VStack {
                  Spacer(minLength: 0)
                  SkeletonBlock(
                    width: 24,
                    height: max(32, proxy.size.height * ratios[index]),
                    cornerRadius: 8)
                }
              }

              Text("M")
                .font(.caption)
                .frame(height: 14)
            }
            .frame(maxWidth: .infinity)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

        VStack(alignment: .trailing, spacing: 4) {
          Text("00%")
            .font(.title3.weight(.bold))
          Text("Target 00,000")
            .font(.caption)
        }
        .frame(width: 72, alignment: .trailing)
        .padding(.bottom, 22)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
    .padding()
    .cardBackground(.gray)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .skeleton()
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

#Preview("Loading") {
  DashboardView(
    store: Store(initialState: StepsFeature.State()) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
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
