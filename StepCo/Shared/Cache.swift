import Foundation

#if canImport(WidgetKit)
  import WidgetKit
#endif

protocol StepSnapshotCaching {
  func save(_ snapshot: CachedStepSnapshot, reloadWidgets: Bool)
  func load() -> CachedStepSnapshot?
}

protocol WidgetTimelineReloading {
  func reloadStepWidgets()
}

struct WidgetTimelineReloader: WidgetTimelineReloading {
  func reloadStepWidgets() {
    #if canImport(WidgetKit)
      WidgetCenter.shared.reloadTimelines(ofKind: "StepCoWidget")
      WidgetCenter.shared.reloadTimelines(ofKind: "StepCoWatchWidget")
    #endif
  }
}

/// Finds the app group this build was signed with.
///
/// GatePass renames the bundle ID and the app group to end in the signing team's ID, for
/// example `com.nixypanda.StepCo.TEAM.widget` and `group.com.nixypanda.StepCo.TEAM`. The app
/// and the widget only share data if both use the renamed group.
enum AppGroup {
  static let baseBundleIdentifier = "com.nixypanda.StepCo"
  static let baseIdentifier = "group.\(baseBundleIdentifier)"

  static let current = resolve(
    bundleIdentifier: Bundle.main.bundleIdentifier,
    isAccessible: {
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
    }
  )

  static func resolve(bundleIdentifier: String?, isAccessible: (String) -> Bool) -> String {
    if isAccessible(baseIdentifier) { return baseIdentifier }

    let prefix = "\(baseBundleIdentifier)."
    guard let bundleIdentifier, bundleIdentifier.hasPrefix(prefix),
      let team = bundleIdentifier.dropFirst(prefix.count).split(separator: ".").first
    else { return baseIdentifier }

    let renamed = "\(baseIdentifier).\(team)"
    return isAccessible(renamed) ? renamed : baseIdentifier
  }
}

final class StepSnapshotCache: StepSnapshotCaching {
  static let suiteName = AppGroup.current
  static let key = "cachedStepSnapshot"
  static let live = StepSnapshotCache()

  private let defaults: UserDefaults
  private let widgetReloader: WidgetTimelineReloading

  init(
    defaults: UserDefaults = UserDefaults(suiteName: StepSnapshotCache.suiteName) ?? .standard,
    widgetReloader: WidgetTimelineReloading = WidgetTimelineReloader()
  ) {
    self.defaults = defaults
    self.widgetReloader = widgetReloader
  }

  func save(_ snapshot: CachedStepSnapshot, reloadWidgets: Bool = true) {
    guard let data = try? JSONEncoder().encode(snapshot) else { return }
    defaults.set(data, forKey: Self.key)

    if reloadWidgets {
      widgetReloader.reloadStepWidgets()
    }
  }

  func load() -> CachedStepSnapshot? {
    guard let data = defaults.data(forKey: Self.key) else { return nil }
    return try? JSONDecoder().decode(CachedStepSnapshot.self, from: data)
  }

  static func save(_ snapshot: CachedStepSnapshot, reloadWidgets: Bool = true) {
    live.save(snapshot, reloadWidgets: reloadWidgets)
  }

  static func load() -> CachedStepSnapshot? {
    live.load()
  }
}
