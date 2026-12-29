import ComposableArchitecture
import SwiftUI

struct DashboardView: View {
  @Environment(\.openURL) private var openURL
  @State private var isCelebrating = false

  let store: StoreOf<StepsFeature>

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Spacing.l) {
          if store.showsActivityPlaceholder {
            TodaySummarySkeleton()
            RecentDaysSkeleton()
          } else if let error = store.error, !store.hasLoadedActivity {
            RingoStateView(
              pose: error.ringoPose, title: error.title, message: error.displayMessage,
              action: action(for: error)
            )
            .padding(.top, Spacing.xxl)
          } else {
            if let error = store.error {
              RefreshNotice(
                title: error.title, message: error.displayMessage, action: action(for: error))
            } else if store.mayLackHealthAccess {
              RefreshNotice(
                title: HealthAccessHint.title, message: HealthAccessHint.message, action: nil)
            }

            TodaySummaryCard(
              summary: store.today, isKnown: store.isTodayKnown, lastUpdated: store.lastUpdated,
              isCelebrating: isCelebrating)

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
          // Left on during the first load, where a hung fetch would leave no other way out.
          .disabled(store.isLoading && store.hasLoadedActivity)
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
    let radius = size >= 120 ? CornerRadius.plateLarge : CornerRadius.plateSmall
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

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
  let isKnown: Bool
  let lastUpdated: Date?
  let isCelebrating: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: Spacing.m) {
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: Spacing.m) {
          metrics
          plate(ringoSize: 88)
        }
      } else {
        HStack(spacing: Spacing.m) {
          metrics
            .frame(maxWidth: .infinity, alignment: .leading)
          plate(ringoSize: 120)
        }
      }

      if isKnown {
        HStack(spacing: 0) {
          Text(summary.distanceKilometers.kilometerText)
          Spacer()
          if let lastUpdated {
            Text(lastUpdated, style: .relative)
          }
        }
        .numeral(.subheadline, weight: .regular)
        .foregroundStyle(.secondary)
      }
    }
    .padding()
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardBackground()
    // Confetti and raised hands overflow the plate; keep them above the next card.
    .zIndex(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      isKnown ? summary.accessibilitySummary : summary.unknownAccessibilitySummary
    )
    .accessibilityValue(isKnown ? accessibilityDetails : "")
  }

  private var accessibilityDetails: String {
    let distance = summary.distanceKilometers.kilometerText
    guard let lastUpdated else { return distance }
    return "\(distance), updated \(lastUpdated.formatted(date: .omitted, time: .shortened))"
  }

  private var metrics: some View {
    VStack(alignment: .leading, spacing: Spacing.xxs) {
      Text("Steps")
        .eyebrow()
        .foregroundStyle(.secondary)
      HeroNumeral(isKnown ? summary.steps.stepText : "–")
      if isKnown {
        Text(summary.goalStatusText)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(summary.level.textColor(scheme: scheme))
      }
      Text("of \(summary.goal.targetSteps.stepText)")
        .numeral(.subheadline, weight: .regular)
        .foregroundStyle(.secondary)
    }
  }

  private func plate(ringoSize: CGFloat) -> some View {
    RingoPlate(size: ringoSize + 16) {
      if isKnown {
        RingoView(fraction: summary.goalFraction, size: ringoSize, celebrating: isCelebrating)
      } else {
        // Not `.idle`: its ring is partly filled and would read as progress.
        RingoView(pose: .signedOut, size: ringoSize)
      }
    }
  }
}

private struct TodaySummarySkeleton: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(alignment: .leading, spacing: Spacing.m) {
      HStack(spacing: Spacing.m) {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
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

      HStack(spacing: 0) {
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
  static let goalLineHeight: CGFloat = 14
  static let goalLineCenter = goalLineHeight / 2
  static let barWidth: CGFloat = 30
  static let spacing: CGFloat = Spacing.s
}

private struct RecentDaysSection: View {
  @Environment(\.colorScheme) private var scheme

  let summary: RecentDaysProjection
  let today: DailyActivity

  var body: some View {
    VStack(alignment: .leading, spacing: Spacing.m) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
          title
          Spacer()
          total
        }
        VStack(alignment: .leading, spacing: Spacing.xxs) {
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

    return HStack(spacing: Spacing.xs) {
      Line()
        .stroke(.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        .frame(height: 1.5)
      Text(today.goal.targetSteps.compactStepsText)
        .numeral(.caption2, weight: .regular)
        .foregroundStyle(.secondary)
        .fixedSize()
        .frame(width: RecentDaysChart.goalLabelWidth - Spacing.xs, alignment: .leading)
    }
    .frame(height: RecentDaysChart.goalLineHeight)
    .offset(
      y: RecentDaysChart.labelHeight + plot * fromTop - RecentDaysChart.goalLineCenter
    )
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
    VStack(spacing: Spacing.xs) {
      VStack(spacing: Spacing.xxs) {
        Spacer(minLength: 0)
        Text(day.steps.compactStepsText)
          .numeral(.caption2, weight: .regular)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.65)
          // Masks the goal line, which would otherwise strike through the number.
          .background(FamilyPalette.resolve(scheme).card)
          .frame(height: RecentDaysChart.labelHeight - Spacing.xxs)
        RoundedRectangle(cornerRadius: CornerRadius.small, style: .continuous)
          .fill(day.level.color(scheme: scheme))
          .frame(maxWidth: RecentDaysChart.barWidth)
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
    VStack(alignment: .leading, spacing: Spacing.m) {
      // Inner .unredacted() wins over the outer .redacted() from .skeleton().
      Text("Last 7 days")
        .font(.headline)
        .unredacted()

      HStack(alignment: .bottom, spacing: RecentDaysChart.spacing) {
        ForEach(ratios.indices, id: \.self) { index in
          VStack(spacing: Spacing.xs) {
            SkeletonBlock(
              height: (RecentDaysChart.height - RecentDaysChart.labelHeight) * ratios[index],
              cornerRadius: CornerRadius.small
            )
            .frame(maxWidth: RecentDaysChart.barWidth)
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
  state.loadedDay = error == nil ? today.day : nil
  state.error = error
  return state
}
