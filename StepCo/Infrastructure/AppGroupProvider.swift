import Foundation

/// Finds the app group this build was signed with.
///
/// GatePass renames the bundle ID and the app group to end in the signing team's ID, for
/// example `com.nixypanda.StepCo.TEAM.widget` and `group.com.nixypanda.StepCo.TEAM`. The app
/// and the widget only share data if both use the renamed group.
///
/// Resolved at access time (not cached) so it always reflects the current signing.
enum AppGroupProvider {
  static var current: String {
    AppGroup.resolve(bundleIdentifier: Bundle.main.bundleIdentifier) {
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
    }
  }
}
