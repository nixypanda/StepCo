import Combine
import SwiftUI

extension View {
  /// Runs when the date or the time zone changes while the app is open, on the main actor.
  func onTimeChange(perform action: @escaping () -> Void) -> some View {
    let center = NotificationCenter.default
    return onReceive(
      center.publisher(for: .NSCalendarDayChanged)
        .merge(with: center.publisher(for: .NSSystemTimeZoneDidChange))
        .receive(on: DispatchQueue.main)
    ) { _ in action() }
  }
}
