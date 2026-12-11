import Foundation

enum WidgetReloadPolicy {
  static let interval: TimeInterval = 60

  static func shouldReload(lastReload: Date?, now: Date) -> Bool {
    guard let lastReload else { return true }
    return now.timeIntervalSince(lastReload) >= interval
  }
}
