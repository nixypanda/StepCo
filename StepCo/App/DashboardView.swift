import ComposableArchitecture
import SwiftUI

struct DashboardView: View {
  @Environment(\.openURL) private var openURL
  @State private var isCelebrating = false

  let store: StoreOf<StepsFeature>

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if store.showsActivityPlaceholder {
            TodaySummarySkeleton()
            RecentDaysSkeleton()
          } else if let error = store.error, !store.hasLoadedActivity {
            RingoStateView(
              pose: error.ringoPose, title: error.title, message: error.displayMessage,
              action: action(for: error)
            )
            .padding(.top, 40)
          } else {
            if let error = store.error {
              RefreshNotice(
                title: error.title, message: error.displayMessage, action: action(for: error))
            }

            TodaySummaryCard(
              summary: store.today, lastUpdated: store.lastUpdated, isCelebrating: isCelebrating)

            if !recentDays.days.isEmpty {
              RecentDaysSection(summary: recentDays, today: store.today)
            }
          }
        }
        .padding()
      }
      .familyBackground()
      .navigationTitle("Today")
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            store.send(.refreshTapped)
          } label: {
            Image(systemName: "arrow.clockwise")
              .foregroundStyle(Color.accentColor)
          }
          .accessibilityLabel("Refresh")
          .disabled(store.isLoading)
        }
      }
    }
    .celebrationPlayback(day: store.celebration, isPlaying: $isCelebrating) {
      store.send(.celebrationFinished)
    }
  }

  private var recentDays: RecentDaysProjection {
    RecentDaysProjection(days: store.days)
  }

  private func action(for error: StepTrackingError) -> RingoStateAction? {
    error.action(openURL: openURL) { store.send(.refreshTapped) }
  }
}

private struct RingoPlate<Content: View>: View {
  @Environment(\.colorScheme) private var scheme

  let size: CGFloat
  @ViewBuilder let content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size >= 120 ? 28 : 20, style: .continuous)

    content
      .frame(width: size, height: size)
      .background(FamilyPalette.resolve(scheme).plate, in: shape)
      .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
  }
}

private struct TodaySummaryCard: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dynamicTypeSize) private var typeSize

  let summary: DailyActivity
  let lastUpdated: Date?
  let isCelebrating: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 12) {
          metrics
          plate(ringoSize: 88)
        }
      } else {
        HStack(spacing: 12) {
          metrics
            .frame(maxWidth: .infinity, alignment: .leading)
          plate(ringoSize: 120)
        }
      }

      HStack {
        Text(summary.distanceKilometers.kilometerText)
        Spacer()
        if let lastUpdated {
          Text(lastUpdated, style: .relative)
        }
      }
      .numeral(.subheadline, weight: .regular)
      .foregroundStyle(.secondary)
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardBackground()
    // Confetti and raised hands overflow the plate; keep them above the next card.
    .zIndex(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(summary.accessibilitySummary)
    .accessibilityValue(accessibilityDetails)
  }

  private var accessibilityDetails: String {
    let distance = summary.distanceKilometers.kilometerText
    guard let lastUpdated else { return distance }
    return "\(distance), updated \(lastUpdated.formatted(date: .omitted, time: .shortened))"
  }

  private var metrics: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("Steps")
        .eyebrow()
        .foregroundStyle(.secondary)
      HeroNumeral(summary.steps.stepText)
      Text(summary.goalStatusText)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(summary.level.textColor(scheme: scheme))
      Text("of \(summary.goal.targetSteps.stepText)")
        .numeral(.subheadline, weight: .regular)
        .foregroundStyle(.secondary)
    }
  }

  private func plate(ringoSize: CGFloat) -> some View {
    RingoPlate(size: ringoSize + 16) {
      RingoView(fraction: summary.goalFraction, size: ringoSize, celebrating: isCelebrating)
    }
  }
}

private struct TodaySummarySkeleton: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Steps")
            .eyebrow()
          HeroNumeral("0,000")
          Text("0,000 to go")
            .font(.subheadline.weight(.semibold))
          Text("of 00,000")
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        RingoPlate(size: 136) {
          Circle()
            .stroke(FamilyPalette.resolve(scheme).track, lineWidth: 8)
            .frame(width: 76, height: 76)
        }
      }

      HStack {
        Text("0.00 km")
        Spacer()
        Text("0 min ago")
      }
      .font(.subheadline)
    }
    .foregroundStyle(.secondary)
    .padding()
    .cardBackground()
    .skeleton()
  }
}

private enum RecentDaysChart {
  static let height: CGFloat = 160
  static let labelHeight: CGFloat = 18
  static let goalLabelWidth: CGFloat = 26
  static let spacing: CGFloat = 8
}

private struct RecentDaysSection: View {
  @Environment(\.colorScheme) private var scheme

  let summary: RecentDaysProjection
  let today: DailyActivity

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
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
      .accessibilityElement(children: .combine)

      HStack(alignment: .top, spacing: RecentDaysChart.spacing) {
        ForEach(summary.days) { day in
          RecentDayBar(day: day, scale: scale, isToday: day.day == today.day)
        }
      }
      .padding(.trailing, RecentDaysChart.goalLabelWidth)
      .background(alignment: .topTrailing) { goalLine }
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    .padding()
    .cardBackground()
  }

  private var title: some View {
    Text("Last 7 days").font(.headline)
  }

  private var total: some View {
    Text("\(summary.totalSteps.stepText) / \(summary.totalGoal.stepText)")
      .numeral(.subheadline, weight: .regular)
      .foregroundStyle(.secondary)
  }

  /// Steps at the top of the chart; includes the goal so its line is always visible.
  private var scale: Int {
    max(summary.maximumSteps, today.goal.targetSteps, 1)
  }

  private var goalLine: some View {
    let plot = RecentDaysChart.height - RecentDaysChart.labelHeight
    let fromTop = 1 - CGFloat(today.goal.targetSteps) / CGFloat(scale)

    return HStack(spacing: 4) {
      Line()
        .stroke(.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        .frame(height: 1.5)
      Text(today.goal.targetSteps.compactStepsText)
        .numeral(.caption2, weight: .regular)
        .foregroundStyle(.secondary)
        .fixedSize()
        .frame(width: RecentDaysChart.goalLabelWidth - 4, alignment: .leading)
    }
    .frame(height: 14)
    .offset(y: RecentDaysChart.labelHeight + plot * fromTop - 7)
    .accessibilityHidden(true)
  }
}

private struct Line: Shape {
  func path(in rect: CGRect) -> Path {
    Path {
      $0.move(to: CGPoint(x: rect.minX, y: rect.midY))
      $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
    }
  }
}

private struct RecentDayBar: View {
  @Environment(\.colorScheme) private var scheme

  let day: DailyActivity
  let scale: Int
  let isToday: Bool

  var body: some View {
    VStack(spacing: 6) {
      VStack(spacing: 2) {
        Spacer(minLength: 0)
        Text(day.steps.compactStepsText)
          .numeral(.caption2, weight: .regular)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.65)
          // Masks the goal line, which would otherwise strike through the number.
          .background(FamilyPalette.resolve(scheme).card)
          .frame(height: RecentDaysChart.labelHeight - 2)
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(day.level.color(scheme: scheme))
          .frame(maxWidth: 30)
          .frame(height: barHeight)
      }
      .frame(height: RecentDaysChart.height)

      Text(StepFormatters.weekdaySymbol.string(from: day.day.date))
        .font(.caption.weight(isToday ? .bold : .regular))
        .foregroundStyle(isToday ? .primary : .secondary)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\(StepFormatters.fullDay.string(from: day.day.date)), \(day.steps.stepText) steps, "
        + "goal \(day.goal.targetSteps.stepText)")
  }

  private var barHeight: CGFloat {
    let plot = RecentDaysChart.height - RecentDaysChart.labelHeight
    return max(6, plot * CGFloat(day.steps) / CGFloat(scale))
  }
}

private struct RecentDaysSkeleton: View {
  private let ratios: [CGFloat] = [0.55, 0.8, 0.4, 0.95, 0.65, 0.5, 0.75]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      // Inner .unredacted() wins over the outer .redacted() from .skeleton().
      Text("Last 7 days")
        .font(.headline)
        .unredacted()

      HStack(alignment: .bottom, spacing: RecentDaysChart.spacing) {
        ForEach(ratios.indices, id: \.self) { index in
          VStack(spacing: 6) {
            SkeletonBlock(
              height: (RecentDaysChart.height - RecentDaysChart.labelHeight) * ratios[index],
              cornerRadius: 8
            )
            .frame(maxWidth: 30)
            .frame(height: RecentDaysChart.height, alignment: .bottom)

            Text("M")
              .font(.caption)
          }
          .frame(maxWidth: .infinity)
        }
      }
      .padding(.trailing, RecentDaysChart.goalLabelWidth)
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardBackground()
    .skeleton()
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

#Preview("Refresh failed") {
  DashboardView(
    store: Store(initialState: previewStepsState(error: .unknown("The request timed out."))) {
      StepsFeature()
    } withDependencies: {
      $0.activity = .previewValue
      $0.snapshotCache = .previewValue
    }
  )
}

private func previewStepsState(
  steps: Int = 5_500, error: StepTrackingError? = nil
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
  state.error = error
  return state
}
