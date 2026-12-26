import SwiftUI
import WidgetKit

struct StepCoWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: CachedStepSnapshot?
}

struct StepCoWidgetProvider: TimelineProvider {
  func placeholder(in context: Context) -> StepCoWidgetEntry {
    StepCoWidgetEntry(date: Date(), snapshot: sampleSnapshot)
  }

  func getSnapshot(in context: Context, completion: @escaping (StepCoWidgetEntry) -> Void) {
    completion(
      StepCoWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.live.load() ?? sampleSnapshot))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<StepCoWidgetEntry>) -> Void)
  {
    let entry = StepCoWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.live.load())
    let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
    completion(Timeline(entries: [entry], policy: .after(next)))
  }

  private var sampleSnapshot: CachedStepSnapshot {
    DemoSample.snapshot()
  }
}

struct StepCoWidgetView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.showsWidgetContainerBackground) private var showsPlate
  @Environment(\.colorScheme) private var scheme

  let entry: StepCoWidgetEntry

  var body: some View {
    Group {
      if family == .systemMedium {
        MediumStepsView(snapshot: entry.snapshot, ringoStyle: ringoStyle)
      } else {
        SmallStepsView(today: entry.snapshot?.today, ringoStyle: ringoStyle)
      }
    }
    // StandBy removes the plate and leaves black behind, even in light mode.
    .environment(\.colorScheme, showsPlate ? scheme : .dark)
    .containerBackground(FamilyPalette.resolve(scheme).plate, for: .widget)
  }

  private var ringoStyle: RingoStyle {
    renderingMode == .fullColor ? .fullColor : .monochrome
  }
}

private struct StepsHeadline: View {
  private static let stepsSize: CGFloat = 34

  @Environment(\.colorScheme) private var scheme

  let today: DailyActivity?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let today {
        Text(today.steps.stepText)
          .font(.system(size: Self.stepsSize, weight: .bold, design: .rounded))
          .monospacedDigit()
        Text(today.compactGoalStatusText)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(today.level.textColor(scheme: scheme))
      } else {
        Text("No steps yet")
          .font(.title3.weight(.bold))
        Text("Open StepCo to load today")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .layoutPriority(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      today?.accessibilitySummary ?? "No steps yet. Open StepCo to load today")
  }
}

/// Without a snapshot there is no progress to show, so he isn't napping, only not set up yet.
private struct StepsRingo: View {
  let today: DailyActivity?
  let size: CGFloat
  let style: RingoStyle

  var body: some View {
    if let today {
      RingoView(fraction: today.goalFraction, size: size, animated: false, style: style)
    } else {
      RingoView(pose: .signedOut, size: size, animated: false, style: style)
    }
  }
}

/// Takes the height left under the headline, so medium widgets shrink Ringo and not the number.
private struct FittedRingo: View {
  let today: DailyActivity?
  let style: RingoStyle
  let alignment: Alignment

  var body: some View {
    GeometryReader { proxy in
      StepsRingo(today: today, size: min(proxy.size.height, 78), style: style)
        .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
    }
  }
}

/// Ringo's canvas is empty at the top corners, so it may slide under the headline.
private struct SmallStepsView: View {
  private static let ringoShare: CGFloat = 100 / 170
  private static let emptyRingoShare: CGFloat = 92 / 170

  let today: DailyActivity?
  let ringoStyle: RingoStyle

  var body: some View {
    GeometryReader { proxy in
      let side = min(proxy.size.width, proxy.size.height)
      let share = today == nil ? Self.emptyRingoShare : Self.ringoShare
      ZStack(alignment: .topLeading) {
        StepsRingo(today: today, size: side * share, style: ringoStyle)
          .padding(Spacing.s)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        StepsHeadline(today: today)
          .padding(Spacing.m)
      }
    }
  }
}

private struct MediumStepsView: View {
  let snapshot: CachedStepSnapshot?
  let ringoStyle: RingoStyle

  var body: some View {
    HStack(alignment: .bottom, spacing: Spacing.m) {
      VStack(alignment: .leading, spacing: 0) {
        StepsHeadline(today: snapshot?.today)
        FittedRingo(today: snapshot?.today, style: ringoStyle, alignment: .bottomLeading)
          .padding(.leading, Spacing.s)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if let snapshot {
        WeekBars(days: snapshot.recentDays, today: snapshot.today.day)
          .frame(width: 150)
      }
    }
    .padding(Spacing.m)
  }
}

private struct WeekBars: View {
  /// The spec's 8 would turn these narrow bars into capsules.
  private static let barRadius: CGFloat = 4

  @Environment(\.colorScheme) private var scheme

  let days: [DailyActivity]
  let today: CalendarDay

  var body: some View {
    let maximum = max(days.map(\.steps).max() ?? 0, 1)

    HStack(alignment: .bottom, spacing: Spacing.xxs) {
      ForEach(days) { day in
        VStack(spacing: Spacing.xs) {
          GeometryReader { proxy in
            RoundedRectangle(cornerRadius: Self.barRadius, style: .continuous)
              .fill(day.level.color(scheme: scheme))
              .frame(
                width: 14,
                height: max(5, proxy.size.height * CGFloat(day.steps) / CGFloat(maximum))
              )
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
          }
          Text(StepFormatters.weekdaySymbol.string(from: day.day.date))
            .font(.caption2.weight(day.day == today ? .bold : .regular))
            .foregroundStyle(day.day == today ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(.top, Spacing.m)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "Last \(days.count) days, \(days.reduce(0) { $0 + $1.steps }.stepText) steps, "
        + "goal reached on \(days.count { $0.level == .met })")
  }
}

struct StepCoWidget: Widget {
  let kind = "StepCoWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: StepCoWidgetProvider()) { entry in
      StepCoWidgetView(entry: entry)
    }
    .configurationDisplayName("Steps")
    .description("Shows today's steps, and the last 7 days in medium.")
    .supportedFamilies([.systemSmall, .systemMedium])
    .contentMarginsDisabled()
  }
}

@main
struct StepCoWidgetBundle: WidgetBundle {
  var body: some Widget {
    StepCoWidget()
  }
}

#Preview("Small", as: .systemSmall) {
  StepCoWidget()
} timeline: {
  StepCoWidgetEntry(date: .now, snapshot: nil)
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 1_100))
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 3_150))
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot())
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 8_430))
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 12_900))
}

#Preview("Medium", as: .systemMedium) {
  StepCoWidget()
} timeline: {
  StepCoWidgetEntry(date: .now, snapshot: nil)
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot())
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 12_900))
}
