import Foundation
import Testing

@testable import StepCo

struct AppGroupTests {
  private static let original = "group.com.nixypanda.StepCo"
  private static let renamed = "group.com.nixypanda.StepCo.TEAM123456"

  @Test
  func usesOriginalGroupWhenSignedWithIt() {
    #expect(
      resolve("com.nixypanda.StepCo.widget", accessible: [Self.original]) == Self.original)
  }

  @Test(
    "App and widget share renamed group after resigning",
    arguments: [
      "com.nixypanda.StepCo.TEAM123456",
      "com.nixypanda.StepCo.TEAM123456.widget",
      "com.nixypanda.StepCo.TEAM123456.widget.gp",
    ])
  func appAndWidgetShareRenamedGroupAfterResigning(bundleIdentifier: String) {
    #expect(
      resolve(bundleIdentifier, accessible: [Self.renamed]) == Self.renamed, "\(bundleIdentifier)")
  }

  @Test(
    "Falls back to original group when none is accessible",
    arguments: [nil, "com.nixypanda.StepCo", "com.nixypanda.StepCo.TEAM123456"] as [String?])
  func fallsBackToOriginalGroupWhenNoneIsAccessible(bundleIdentifier: String?) {
    #expect(resolve(bundleIdentifier, accessible: []) == Self.original)
  }

  private func resolve(_ bundleIdentifier: String?, accessible: Set<String>) -> String {
    AppGroup.resolve(bundleIdentifier: bundleIdentifier, isAccessible: accessible.contains)
  }
}
