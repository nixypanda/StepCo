import Foundation
import Testing

@testable import StepCo

final class UserDefaultsCelebrationStoreTests {
  private let suiteName = "com.nixypanda.StepCo.CelebrationStoreTests.\(UUID().uuidString)"
  private let defaults: UserDefaults

  init() throws { defaults = try #require(UserDefaults(suiteName: suiteName)) }

  deinit { defaults.removePersistentDomain(forName: suiteName) }

  @Test func recordsTheLastDay() {
    let store = UserDefaultsCelebrationStore(defaults: defaults, calendar: Fixtures.utcCalendar)
    #expect(store.lastCelebratedDay() == nil)
    store.record(Fixtures.day(2026, 5, 19))
    store.record(Fixtures.day(2026, 5, 20))
    #expect(store.lastCelebratedDay() == Fixtures.day(2026, 5, 20))
  }

  @Test func keepsTheSameDateAcrossTimeZones() throws {
    var tokyo = Fixtures.utcCalendar
    tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    UserDefaultsCelebrationStore(defaults: defaults, calendar: Fixtures.utcCalendar)
      .record(Fixtures.day(2026, 5, 20))
    let moved = UserDefaultsCelebrationStore(defaults: defaults, calendar: tokyo)
    #expect(moved.lastCelebratedDay() == Fixtures.day(2026, 5, 20, calendar: tokyo))
  }

  @Test func ignoresGarbage() {
    defaults.set("yesterday", forKey: UserDefaultsCelebrationStore.key)
    #expect(UserDefaultsCelebrationStore(defaults: defaults).lastCelebratedDay() == nil)
  }
}
