import ComposableArchitecture
import SwiftUI

struct CalendarView: View {
  @Environment(\.openURL) private var openURL

  let store: StoreOf<StepsFeature>

  @State private var selectedDay: CalendarDay?

  init(store: StoreOf<StepsFeature>, selectedDay: CalendarDay? = nil) {
    self.store = store
    _selectedDay = State(initialValue: selectedDay)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 16) {
          if store.showsActivityPlaceholder {
            MonthSkeleton()
            MonthSkeleton()
          } else if let error = store.error, !store.hasLoadedActivity {
            RingoStateView(
              pose: error.ringoPose, title: error.title, message: error.displayMessage,
              action: error.action(openURL: openURL) { store.send(.refreshTapped) }
            )
            .padding(.top, 40)
          } else {
            ForEach(months, id: \.month) { month in
              MonthSection(
                summary: month, today: store.today.day, selectedDay: $selectedDay
              )
              .task(id: month.month) {
                guard month.month == months.last?.month else { return }
                store.send(.loadMoreHistory)
              }
            }

            if store.isLoadingMoreHistory {
              MonthSkeleton()
            } else if let error = store.historyError {
              RefreshNotice(
                title: "Couldn't load older months", message: error.displayMessage,
                action: error.action(openURL: openURL) { store.send(.loadMoreHistory) })
            }
          }
        }
        .padding()
      }
      .familyBackground()
      .navigationTitle("Calendar")
    }
  }

  private var months: [MonthlyActivity] {
    MonthlyActivity.summaries(from: store.days)
  }
}

private enum MonthGrid {
  static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
  static let rowSpacing: CGFloat = 4
  static let dayHeight: CGFloat = 44
}

private struct MonthSection: View {
  @Environment(\.colorScheme) private var scheme

  let summary: MonthlyActivity
  let today: CalendarDay
  @Binding var selectedDay: CalendarDay?

  var body: some View {
    let weekdaySymbols = summary.weekdaySymbols()

    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline) {
            title
            Spacer()
            total
          }
          VStack(alignment: .leading, spacing: 2) {
            title
            total
          }
        }
        detail
      }

      LazyVGrid(columns: MonthGrid.columns, spacing: MonthGrid.rowSpacing) {
        ForEach(weekdaySymbols.indices, id: \.self) { index in
          Text(weekdaySymbols[index])
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }

        ForEach(0..<summary.leadingBlankCount(), id: \.self) { _ in
          Color.clear
            .frame(height: MonthGrid.dayHeight)
        }

        ForEach(summary.days) { day in
          DayButton(day: day, isToday: day.day == today, isSelected: day.day == selectedDay) {
            selectedDay = selectedDay == day.day ? nil : day.day
          }
        }
      }
      .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    .padding()
    .cardBackground(tint: summary.level)
  }

  private var title: some View {
    Text(StepFormatters.monthTitle.string(from: summary.month.date))
      .font(.headline)
  }

  private var total: some View {
    Text("\(summary.totalSteps.stepText) steps")
      .numeral(.subheadline, weight: .regular)
      .foregroundStyle(.secondary)
  }

  /// One line that swaps in place, so picking a day never moves the grid under the finger.
  @ViewBuilder private var detail: some View {
    if let day = summary.days.first(where: { $0.day == selectedDay }) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(StepFormatters.selectedDay.string(from: day.day.date))
          .foregroundStyle(.secondary)
        Text("\(day.steps.stepText) steps")
          .fontWeight(.semibold)
        Spacer(minLength: 4)
        Text(day.compactGoalStatusText)
          .foregroundStyle(day.level.textColor(scheme: scheme))
      }
      .numeral(.footnote, weight: .regular)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
    } else {
      Text(summary.goalReachedText ?? "Tap a day to see its steps")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
  }
}

private struct DayButton: View {
  @Environment(\.colorScheme) private var scheme

  let day: DailyActivity
  let isToday: Bool
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    let palette = FamilyPalette.resolve(scheme)

    Button(action: action) {
      VStack(spacing: 3) {
        Text(StepFormatters.dayNumber.string(from: day.day.date))
          .numeral(.callout, weight: isToday || isSelected ? .bold : .regular)
          .foregroundStyle(isToday ? palette.onAccent : Color.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .frame(width: 30, height: 30)
          .background {
            if isToday {
              Circle().fill(Color.accentColor)
            }
            if isSelected {
              Circle().stroke(Color.accentColor, lineWidth: 1.5).padding(isToday ? -3 : 0)
            }
          }
        Circle()
          .fill(day.level.color(scheme: scheme))
          .frame(width: 6, height: 6)
      }
      .frame(maxWidth: .infinity, minHeight: MonthGrid.dayHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(
      "\(StepFormatters.fullDay.string(from: day.day.date)), \(day.steps.stepText) steps, "
        + day.goalStatusText
    )
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

private struct MonthSkeleton: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("September 0000")
            .font(.headline)
          Spacer()
          Text("000,000 steps")
            .font(.subheadline)
        }
        Text("Goal reached on 0 days")
          .font(.footnote)
      }

      LazyVGrid(columns: MonthGrid.columns, spacing: MonthGrid.rowSpacing) {
        ForEach(0..<7, id: \.self) { _ in
          Text("M")
            .font(.caption)
        }

        ForEach(0..<35, id: \.self) { _ in
          VStack(spacing: 3) {
            Text("00")
              .font(.callout)
              .frame(height: 30)
            Circle()
              .fill(.quaternary)
              .frame(width: 6, height: 6)
          }
          .frame(maxWidth: .infinity, minHeight: MonthGrid.dayHeight)
        }
      }
    }
    .foregroundStyle(.secondary)
    .padding()
    .cardBackground()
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

#Preview("Selected day") {
  CalendarView(
    store: Store(initialState: previewCalendarStepsState()) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    },
    selectedDay: CalendarDay(Date())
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
