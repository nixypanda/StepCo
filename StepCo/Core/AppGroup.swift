import Foundation

/// Finds the app group this build was signed with.
///
/// GatePass renames the bundle ID and the app group to end in the signing team's ID, for
/// example `com.nixypanda.StepCo.TEAM.widget` and `group.com.nixypanda.StepCo.TEAM`. The app
/// and the widget only share data if both use the renamed group.
enum AppGroup {
  static let baseBundleIdentifier = "com.nixypanda.StepCo"
  static let baseIdentifier = "group.\(baseBundleIdentifier)"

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
