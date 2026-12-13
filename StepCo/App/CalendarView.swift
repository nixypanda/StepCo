import ComposableArchitecture
import SwiftUI

struct CalendarView: View {
  let store: StoreOf<StepsFeature>

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 28) {
          if store.showsActivityPlaceholder {
            MonthSkeleton()
            MonthSkeleton()
          } else {
            ForEach(months, id: \.month) { month in
              MonthSection(summary: month)
                .task(id: month.month) {
                  guard month.month == months.last?.month else { return }
                  store.send(.loadMoreHistory)
                }
            }

            if store.isLoadingMoreHistory {
              MonthSkeleton()
            }
          }
        }
        .padding()
      }
      .navigationTitle("Calendar")
    }
  }

  private var months: [MonthlyActivity] {
    MonthlyActivity.summaries(from: store.days)
  }
}

private struct MonthSection: View {
  let summary: MonthlyActivity

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 7)

  var body: some View {
    let weekdaySymbols = summary.weekdaySymbols()

    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(StepFormatters.monthTitle.string(from: summary.month.date))
          .font(.headline)
        Spacer()
        Text("\(summary.totalSteps.stepText) steps")
          .foregroundStyle(.secondary)
      }

      LazyVGrid(columns: columns, spacing: 14) {
        ForEach(weekdaySymbols.indices, id: \.self) { index in
          Text(weekdaySymbols[index])
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        }

        ForEach(0..<summary.leadingBlankCount(), id: \.self) { _ in
          Color.clear
            .frame(height: 42)
        }

        ForEach(summary.days) { day in
          VStack(spacing: 2) {
            Text(day.shortStepsText)
              .font(.callout.weight(.semibold))
              .foregroundStyle(day.level.color)
              .minimumScaleFactor(0.7)
              .lineLimit(1)

            Text(StepFormatters.dayNumber.string(from: day.day.date))
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 42)
        }
      }
    }
    .padding()
    .cardBackground(summary.level.color)
  }
}

private struct MonthSkeleton: View {
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 7)

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("September 0000")
          .font(.headline)
        Spacer()
        Text("000,000 steps")
          .foregroundStyle(.secondary)
      }

      LazyVGrid(columns: columns, spacing: 14) {
        ForEach(0..<7, id: \.self) { _ in
          Text("Mon")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        }

        ForEach(0..<35, id: \.self) { _ in
          VStack(spacing: 2) {
            Text("0.0k")
              .font(.callout.weight(.semibold))

            Text("00")
              .font(.caption2)
          }
          .frame(maxWidth: .infinity, minHeight: 42)
        }
      }
    }
    .padding()
    .cardBackground(.gray)
    .skeleton()
  }
}

#Preview("Loading") {
  CalendarView(
    store: Store(initialState: StepsFeature.State()) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
}

#Preview {
  CalendarView(
    store: Store(initialState: previewCalendarStepsState()) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
}

#Preview("Paging") {
  CalendarView(
    store: Store(initialState: previewCalendarStepsState(isLoadingMoreHistory: true)) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
}

private func previewCalendarStepsState(
  steps: Int = 5_500,
  isLoadingMoreHistory: Bool = false
) -> StepsFeature.State {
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
  state.isLoadingMoreHistory = isLoadingMoreHistory
  return state
}
