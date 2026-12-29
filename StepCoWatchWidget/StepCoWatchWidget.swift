import SwiftUI
import WidgetKit

struct StepCoWatchWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: CachedStepSnapshot?

  var today: DailyActivity? { snapshot?.today(at: date) }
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
    let now = Date()
    let snapshot = WidgetSnapshotStore.live.load()
    let entries = WidgetSchedule.entryDates(now: now).map {
      StepCoWatchWidgetEntry(date: $0, snapshot: snapshot)
    }
    completion(Timeline(entries: entries, policy: .after(WidgetSchedule.nextReload(after: now))))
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
    Group {
      if family == .accessoryInline {
        Text(
          entry.today.map { "\($0.steps.stepText) steps · \($0.compactGoalStatusText)" }
            ?? CachedStepSnapshot.staleTitle)
      } else {
        RingoGauge(
          fraction: entry.today?.goalFraction ?? 0,
          style: renderingMode == .fullColor ? .fullColor : .monochrome
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.today?.accessibilitySummary ?? CachedStepSnapshot.staleTitle)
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
