import SwiftUI
import WidgetKit

struct StepCoWatchWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: CachedStepSnapshot?
}

struct StepCoWatchWidgetProvider: TimelineProvider {
  func placeholder(in context: Context) -> StepCoWatchWidgetEntry {
    StepCoWatchWidgetEntry(date: Date(), snapshot: sampleSnapshot)
  }

  func getSnapshot(in context: Context, completion: @escaping (StepCoWatchWidgetEntry) -> Void) {
    completion(
      StepCoWatchWidgetEntry(
        date: Date(), snapshot: WidgetSnapshotStore.live.load() ?? sampleSnapshot))
  }

  func getTimeline(
    in context: Context, completion: @escaping (Timeline<StepCoWatchWidgetEntry>) -> Void
  ) {
    let entry = StepCoWatchWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.live.load())
    let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
    completion(Timeline(entries: [entry], policy: .after(next)))
  }

  private var sampleSnapshot: CachedStepSnapshot {
    DemoSample.snapshot()
  }
}

struct StepCoWatchWidgetView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode

  let entry: StepCoWatchWidgetEntry

  var body: some View {
    let summary =
      entry.snapshot?.today
      ?? DailyActivity(
        day: CalendarDay(Date()),
        steps: 0,
        distanceKilometers: 0,
        goal: .defaultGoal
      )

    Group {
      if family == .accessoryInline {
        Text("\(summary.steps.stepText) steps · \(summary.compactGoalStatusText)")
      } else {
        RingoGauge(
          fraction: summary.goalFraction,
          style: renderingMode == .fullColor ? .fullColor : .monochrome
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.accessibilitySummary)
      }
    }
    .environment(\.colorScheme, .dark)
    .containerBackground(.black, for: .widget)
  }
}

/// Ringo's face and ring only, scaled so the ring fills the complication.
private struct RingoGauge: View {
  let fraction: Double
  let style: RingoStyle

  var body: some View {
    GeometryReader { proxy in
      let side = min(proxy.size.width, proxy.size.height)
      let size = side * RingoGeometry.canvas / RingoGeometry.ringOuterDiameter
      let offCentre = RingoGeometry.ringCenter.y - RingoGeometry.canvas / 2

      ZStack {
        RingoView(
          fraction: fraction, size: size, animated: false, style: style, layers: .faceAndTrack)
        RingoView(fraction: fraction, size: size, animated: false, style: style, layers: .arc)
          .widgetAccentable()
      }
      .offset(y: -offCentre * size / RingoGeometry.canvas)
      .frame(width: proxy.size.width, height: proxy.size.height)
    }
  }
}

struct StepCoWatchWidget: Widget {
  let kind = "StepCoWatchWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: StepCoWatchWidgetProvider()) { entry in
      StepCoWatchWidgetView(entry: entry)
    }
    .configurationDisplayName("Steps")
    .description("Shows today's step progress.")
    .supportedFamilies([.accessoryCircular, .accessoryInline])
  }
}

@main
struct StepCoWatchWidgetBundle: WidgetBundle {
  var body: some Widget {
    StepCoWatchWidget()
  }
}

#Preview("Circular", as: .accessoryCircular) {
  StepCoWatchWidget()
} timeline: {
  StepCoWatchWidgetEntry(date: .now, snapshot: nil)
  StepCoWatchWidgetEntry(date: .now, snapshot: DemoSample.snapshot())
  StepCoWatchWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 12_900))
}

#Preview("Inline", as: .accessoryInline) {
  StepCoWatchWidget()
} timeline: {
  StepCoWatchWidgetEntry(date: .now, snapshot: DemoSample.snapshot())
}
