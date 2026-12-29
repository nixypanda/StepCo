import Foundation

enum WidgetReloadPolicy {
  static let interval: TimeInterval = 60

  static func shouldReload(lastReload: Date?, now: Date) -> Bool {
    delay(lastReload: lastReload, now: now) == 0
  }

  static func delay(lastReload: Date?, now: Date) -> TimeInterval {
    guard let lastReload else { return 0 }
    let elapsed = now.timeIntervalSince(lastReload)
    // Negative after the clock was set back, when waiting it out could take hours.
    return elapsed < 0 ? 0 : max(interval - elapsed, 0)
  }
}
