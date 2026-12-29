import Foundation
import Testing

@testable import StepCo

struct WidgetReloadPolicyTests {
  @Test
  func shouldReloadNilBoundaryAndAfterInterval() {
    let t0 = Fixtures.now

    #expect(WidgetReloadPolicy.interval == 60)
    #expect(WidgetReloadPolicy.shouldReload(lastReload: nil, now: t0))
    #expect(!WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0))
    #expect(!WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(59)))
    #expect(WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(60)))
    #expect(WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(61)))
    #expect(WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(-1)))
    #expect(WidgetReloadPolicy.delay(lastReload: t0, now: t0.addingTimeInterval(20)) == 40)
  }
}
