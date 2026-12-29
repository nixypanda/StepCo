import Combine
import SwiftUI

enum TimeChange {
  /// The date or the time zone changed. Always delivered on the main queue.
  static func publisher(center: NotificationCenter = .default) -> AnyPublisher<Void, Never> {
    center.publisher(for: .NSCalendarDayChanged)
      .merge(with: center.publisher(for: .NSSystemTimeZoneDidChange))
      .map { _ in }
      .receive(on: DispatchQueue.main)
      .eraseToAnyPublisher()
  }
}

extension View {
  func onTimeChange(perform action: @escaping () -> Void) -> some View {
    onReceive(TimeChange.publisher(), perform: action)
  }
}
