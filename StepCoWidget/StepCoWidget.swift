import SwiftUI
import WidgetKit

struct StepCoWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: CachedStepSnapshot?

  var today: DailyActivity? { snapshot?.today(at: date) }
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
    let now = Date()
    let snapshot = WidgetSnapshotStore.live.load()
    let entries = WidgetSchedule.entryDates(now: now).map {
      StepCoWidgetEntry(date: $0, snapshot: snapshot)
    }
    completion(Timeline(entries: entries, policy: .after(WidgetSchedule.nextReload(after: now))))
  }

  private var sampleSnapshot: CachedStepSnapshot {
    DemoSample.snapshot()
  }
}

/// Both sizes are designed for a 170 pt height and scaled to the real one.
private enum Scene {
  static let small = CGSize(width: 170, height: 170)
  static let medium = CGSize(width: 364, height: 170)
  static let headline = CGPoint(x: 14, y: 10)
  static let moon = CGPoint(x: 132, y: 15)

  static func unit(_ size: CGSize, design: CGSize) -> CGFloat {
    min(size.width / design.width, size.height / design.height)
  }
}

private enum SceneType {
  static let steps: CGFloat = 29
  static let status: CGFloat = 12.5
  static let emptyTitle: CGFloat = 20
  static let emptyMessage: CGFloat = 13
  static let weekday: CGFloat = 11
  static let moon: CGFloat = 21
}

struct StepCoWidgetView: View {
  @Environment(\.widgetFamily) private var family

  let entry: StepCoWidgetEntry

  var body: some View {
    StepCoWidgetFamilyView(family: family, entry: entry)
  }
}

/// Split out because `widgetFamily` is read-only, so nothing else could render a chosen family.
struct StepCoWidgetFamilyView: View {
  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.showsWidgetContainerBackground) private var showsSky
  @Environment(\.colorScheme) private var scheme

  let family: WidgetFamily
  let entry: StepCoWidgetEntry

  var body: some View {
    Group {
      if family == .systemMedium {
        if let snapshot = entry.snapshot {
          MediumStepsView(
            entry: entry, week: snapshot.week(endingOn: entry.date), ringoStyle: style)
        } else {
          MediumEmptyView(entry: entry, ringoStyle: style)
        }
      } else {
        SmallStepsView(entry: entry, ringoStyle: style)
      }
    }
    // StandBy removes the sky and leaves black behind, even in light mode.
    .environment(\.colorScheme, showsSky ? scheme : .dark)
    .containerBackground(for: .widget) {
      SkyBackground(sky: entry.sky, family: family, showsMoon: entry.today != nil)
    }
  }

  private var style: RingoStyle {
    renderingMode == .fullColor ? .fullColor : .monochrome
  }
}

extension StepCoWidgetEntry {
  fileprivate var goalFraction: Double { today?.goalFraction ?? 0 }

  /// Nil without a snapshot: there is no mood to show.
  var sky: WidgetSky? {
    snapshot == nil ? nil : WidgetSky(mood: RingoMood(fraction: goalFraction))
  }
}

struct SkyBackground: View {
  @Environment(\.colorScheme) private var scheme

  let sky: WidgetSky?
  let family: WidgetFamily
  /// The longer text of a day without steps would run into the moon.
  let showsMoon: Bool

  var body: some View {
    if let sky {
      GeometryReader { proxy in
        let isMedium = family == .systemMedium
        let unit = Scene.unit(proxy.size, design: isMedium ? Scene.medium : Scene.small)
        ZStack(alignment: .topLeading) {
          sky.color(scheme: scheme)
          if scheme == .dark {
            NightStars(unit: unit)
            if isMedium {
              NightStars(unit: unit)
                .scaleEffect(y: 0.7, anchor: .top)
                .offset(x: proxy.size.width / 2)
            }
          }
          if sky == .dusk, showsMoon {
            Image(systemName: "moon.fill")
              .font(.system(size: SceneType.moon * unit))
              .foregroundStyle(WidgetSky.moon(scheme: scheme).opacity(0.75))
              .offset(x: Scene.moon.x * unit, y: Scene.moon.y * unit)
          }
        }
      }
    } else {
      FamilyPalette.resolve(scheme).plate
    }
  }
}

private struct NightStars: View {
  private struct Star {
    let origin: CGPoint
    let size: CGFloat
    let opacity: Double
  }

  private static let stars = [
    Star(origin: CGPoint(x: 112, y: 13), size: 2, opacity: 0.45),
    Star(origin: CGPoint(x: 163, y: 64), size: 2, opacity: 0.4),
    Star(origin: CGPoint(x: 8, y: 84), size: 1.5, opacity: 0.4),
    Star(origin: CGPoint(x: 20, y: 98), size: 2, opacity: 0.3),
    Star(origin: CGPoint(x: 160, y: 84), size: 1.5, opacity: 0.3),
    Star(origin: CGPoint(x: 10, y: 124), size: 1.5, opacity: 0.35),
  ]

  let unit: CGFloat

  var body: some View {
    ZStack(alignment: .topLeading) {
      ForEach(Self.stars.indices, id: \.self) { index in
        let star = Self.stars[index]
        Circle()
          .fill(.white.opacity(star.opacity))
          .frame(width: star.size * unit, height: star.size * unit)
          .offset(x: star.origin.x * unit, y: star.origin.y * unit)
      }
    }
  }
}

private struct StepsHeadline: View {
  let entry: StepCoWidgetEntry
  let unit: CGFloat

  private var emptyTitle: String {
    entry.snapshot == nil ? "No steps yet" : CachedStepSnapshot.staleTitle
  }

  private var emptyMessage: String {
    entry.snapshot == nil ? "Open StepCo to load today" : "Open StepCo to update"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let today = entry.today {
        Text(today.steps.stepText)
          .font(.system(size: SceneType.steps * unit, weight: .heavy, design: .rounded))
          .monospacedDigit()
          .widgetAccentable()
        Text(today.compactGoalStatusText)
          .font(.system(size: SceneType.status * unit, weight: .bold, design: .rounded))
          .foregroundStyle(.primary.opacity(0.75))
      } else {
        Text(emptyTitle)
          .font(.system(size: SceneType.emptyTitle * unit, weight: .bold, design: .rounded))
        Text(emptyMessage)
          .font(.system(size: SceneType.emptyMessage * unit))
          .foregroundStyle(.primary.opacity(0.75))
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      entry.today?.accessibilitySummary ?? "\(emptyTitle). \(emptyMessage)")
  }
}

/// Without a snapshot there is no progress to show, so he isn't napping, only not set up yet.
private struct StepsRingo: View {
  @Environment(\.colorScheme) private var scheme

  let entry: StepCoWidgetEntry
  let size: CGFloat
  let style: RingoStyle

  var body: some View {
    if let sky = entry.sky {
      RingoView(
        fraction: entry.goalFraction, size: size, animated: false, style: style,
        track: sky.track(scheme: scheme)
      )
      .widgetAccentable()
    } else {
      RingoView(pose: .signedOut, size: size, animated: false, style: style)
        .widgetAccentable()
    }
  }
}

/// Ringo's canvas is empty at the top corners, so it may slide under the headline.
private struct SmallStepsView: View {
  private static let ringoSize: CGFloat = 104
  private static let emptyRingoSize: CGFloat = 92

  let entry: StepCoWidgetEntry
  let ringoStyle: RingoStyle

  var body: some View {
    GeometryReader { proxy in
      let unit = Scene.unit(proxy.size, design: Scene.small)
      let size = entry.snapshot == nil ? Self.emptyRingoSize : Self.ringoSize
      ZStack(alignment: .topLeading) {
        StepsRingo(entry: entry, size: size * unit, style: ringoStyle)
          .padding(Spacing.s * unit)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        StepsHeadline(entry: entry, unit: unit)
          .frame(maxWidth: proxy.size.width - 2 * Scene.headline.x * unit, alignment: .leading)
          .offset(x: Scene.headline.x * unit, y: Scene.headline.y * unit)
      }
    }
  }
}

private struct MediumEmptyView: View {
  private static let ringoSize: CGFloat = 100

  let entry: StepCoWidgetEntry
  let ringoStyle: RingoStyle

  var body: some View {
    GeometryReader { proxy in
      let unit = Scene.unit(proxy.size, design: Scene.medium)
      HStack(spacing: Spacing.l * unit) {
        StepsRingo(entry: entry, size: Self.ringoSize * unit, style: ringoStyle)
        StepsHeadline(entry: entry, unit: unit)
      }
      .padding(Spacing.m * unit)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// The last 7 days as a skyline. Ringo stands on today, always the last bar, so it is
/// wide enough for his widest pose.
private struct MediumStepsView: View {
  private static let margin: CGFloat = 13
  private static let columnGap: CGFloat = 5
  private static let todayWidth: CGFloat = 80
  private static let ringoSize: CGFloat = 88
  /// How far below his centre his feet are, as a share of his size.
  private static let feetShare: CGFloat = 0.43
  /// Room for the weekday letter, so a day without steps still has a step to stand on.
  private static let stepHeight: CGFloat = 22
  private static let barHeight: CGFloat = 46

  let entry: StepCoWidgetEntry
  let week: [CachedStepSnapshot.WeekDay]
  let ringoStyle: RingoStyle

  var body: some View {
    GeometryReader { proxy in
      let unit = Scene.unit(proxy.size, design: Scene.medium)
      ZStack(alignment: .topLeading) {
        bars(unit: unit)
        StepsRingo(entry: entry, size: Self.ringoSize * unit, style: ringoStyle)
          .position(
            x: proxy.size.width - (Self.margin + Self.todayWidth / 2) * unit,
            y: proxy.size.height
              - (height(entry.today?.steps ?? 0) + Self.ringoSize * Self.feetShare) * unit)
        StepsHeadline(entry: entry, unit: unit)
          .frame(
            maxWidth: proxy.size.width
              - (Scene.headline.x + Self.margin + Self.todayWidth) * unit,
            alignment: .leading
          )
          .offset(x: Scene.headline.x * unit, y: Scene.headline.y * unit)
      }
    }
  }

  private func bars(unit: CGFloat) -> some View {
    HStack(alignment: .bottom, spacing: Self.columnGap * unit) {
      ForEach(week) { day in
        let isToday = day.id == week.last?.id
        DayBar(
          day: day, isToday: isToday, height: height(day.activity?.steps ?? 0) * unit, unit: unit,
          isTinted: ringoStyle == .monochrome
        )
        .frame(width: isToday ? Self.todayWidth * unit : nil)
      }
    }
    .padding(.horizontal, Self.margin * unit)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(weekSummary)
  }

  private var weekSummary: String {
    let days = week.compactMap(\.activity)
    guard !days.isEmpty else { return "No steps saved for the last 7 days" }
    let period = days.count == week.count ? "Last 7 days" : "\(days.count) of the last 7 days"
    return "\(period), \(days.reduce(0) { $0 + $1.steps }.stepText) steps, "
      + "goal reached on \(days.count { $0.level == .met })"
  }

  private func height(_ steps: Int) -> CGFloat {
    let most = max(week.compactMap(\.activity?.steps).max() ?? 0, 1)
    return Self.stepHeight + Self.barHeight * CGFloat(steps) / CGFloat(most)
  }
}

private struct DayBar: View {
  private static let barRadius: CGFloat = 10

  @Environment(\.colorScheme) private var scheme

  let day: CachedStepSnapshot.WeekDay
  let isToday: Bool
  let height: CGFloat
  let unit: CGFloat
  let isTinted: Bool

  /// Nil for a day without steps.
  private var level: GoalLevel? {
    guard let activity = day.activity, activity.steps > 0 else { return nil }
    return activity.level
  }

  private var fill: Color {
    guard let level else { return .primary.opacity(0.12) }
    return isTinted ? .primary.opacity(tintedOpacity(level)) : level.color(scheme: scheme)
  }

  /// Tinted and clear widgets keep only opacity. It stays low enough for the letter to show.
  private func tintedOpacity(_ level: GoalLevel) -> Double {
    switch level {
    case .belowHalf: 0.22
    case .approachingGoal: 0.35
    case .met: 0.5
    }
  }

  private var label: Color {
    level == nil || isTinted ? .primary.opacity(0.7) : .black.opacity(0.85)
  }

  var body: some View {
    let barRadius = Self.barRadius * unit
    UnevenRoundedRectangle(
      topLeadingRadius: barRadius, topTrailingRadius: barRadius, style: .continuous
    )
    .fill(fill)
    .widgetAccentable(level != nil)
    .frame(maxWidth: .infinity)
    .frame(height: height)
    .overlay(alignment: .bottom) {
      Text(StepFormatters.weekdaySymbol.string(from: day.day.date))
        .font(.system(size: SceneType.weekday * unit, weight: isToday ? .heavy : .semibold))
        .foregroundStyle(label)
        .padding(.bottom, Spacing.xs * unit)
    }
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
  StepCoWidgetEntry(date: .now + 86_400, snapshot: DemoSample.snapshot())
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
  StepCoWidgetEntry(date: .now + 86_400, snapshot: DemoSample.snapshot())
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot())
  StepCoWidgetEntry(date: .now, snapshot: DemoSample.snapshot(todaySteps: 12_900))
}
