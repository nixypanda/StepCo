import Foundation
import XCTest

@testable import StepCo

/// Ported verbatim from the old root `AppGroupTests` onto the landed
/// `StepCo/Core/AppGroup.resolve`.
final class AppGroupTests: XCTestCase {
  private let original = "group.com.nixypanda.StepCo"
  private let renamed = "group.com.nixypanda.StepCo.TEAM123456"

  func testUsesOriginalGroupWhenSignedWithIt() {
    XCTAssertEqual(
      resolve("com.nixypanda.StepCo.widget", accessible: [original]), original)
  }

  func testAppAndWidgetShareRenamedGroupAfterResigning() {
    for bundleIdentifier in [
      "com.nixypanda.StepCo.TEAM123456",
      "com.nixypanda.StepCo.TEAM123456.widget",
      "com.nixypanda.StepCo.TEAM123456.widget.gp",
    ] {
      XCTAssertEqual(
        resolve(bundleIdentifier, accessible: [renamed]), renamed, bundleIdentifier)
    }
  }

  func testFallsBackToOriginalGroupWhenNoneIsAccessible() {
    for bundleIdentifier in [nil, "com.nixypanda.StepCo", "com.nixypanda.StepCo.TEAM123456"] {
      XCTAssertEqual(resolve(bundleIdentifier, accessible: []), original)
    }
  }

  private func resolve(_ bundleIdentifier: String?, accessible: Set<String>) -> String {
    AppGroup.resolve(bundleIdentifier: bundleIdentifier, isAccessible: accessible.contains)
  }
}
