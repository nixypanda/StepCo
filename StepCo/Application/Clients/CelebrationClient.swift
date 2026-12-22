import ComposableArchitecture
import Foundation

@DependencyClient
struct CelebrationClient: Sendable {
  var lastCelebratedDay: @Sendable () -> CalendarDay?
  var record: @Sendable (_ day: CalendarDay) -> Void
}

extension CelebrationClient {
  static func live(store: any CelebrationStoring) -> CelebrationClient {
    CelebrationClient(
      lastCelebratedDay: { store.lastCelebratedDay() },
      record: { store.record($0) }
    )
  }
}

extension CelebrationClient: DependencyKey {
  static let liveValue = CelebrationClient.live(store: UserDefaultsCelebrationStore.live)

  static var previewValue: CelebrationClient {
    let day = LockIsolated<CalendarDay?>(nil)
    return CelebrationClient(
      lastCelebratedDay: { day.value },
      record: { day.setValue($0) }
    )
  }
}

extension DependencyValues {
  var celebration: CelebrationClient {
    get { self[CelebrationClient.self] }
    set { self[CelebrationClient.self] = newValue }
  }
}
