import XCTest

@testable import StepCo

/// Tests for `WidgetReloadPolicy` (Core): widget reloads during
/// live updates are throttled to at most one per `interval` (60s) unless a
/// refresh forces a reload (the force path is pinned by the StepsFeature
/// tests). Semantics ported verbatim from the old
/// `StepsFeature.shouldReloadWidgets` test.
final class WidgetReloadPolicyTests: XCTestCase {
  // MUTATION: interval is not 60, nil clause missing, `>` instead of `>=`
  // at exactly 60s, or negative skew reloads.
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
