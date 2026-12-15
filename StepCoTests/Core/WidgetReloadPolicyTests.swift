import XCTest

@testable import StepCo

final class WidgetReloadPolicyTests: XCTestCase {
  func testShouldReloadNilBoundaryAndAfterInterval() {
    let t0 = Fixtures.now

    XCTAssertEqual(WidgetReloadPolicy.interval, 60)
    XCTAssertTrue(WidgetReloadPolicy.shouldReload(lastReload: nil, now: t0))
    XCTAssertFalse(WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0))
    XCTAssertFalse(
      WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(59)))
    XCTAssertTrue(
      WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(60)))
    XCTAssertTrue(
      WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(61)))
    XCTAssertFalse(
      WidgetReloadPolicy.shouldReload(lastReload: t0, now: t0.addingTimeInterval(-1)))
  }
}
