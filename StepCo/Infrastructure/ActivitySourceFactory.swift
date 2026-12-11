import Foundation

@MainActor
enum ActivitySourceFactory {
  static func live() -> any ActivitySource {
    #if targetEnvironment(simulator)
      DemoActivitySource()
    #else
      #if canImport(HealthKit)
        HealthKitActivitySource()
      #else
        DemoActivitySource()
      #endif
    #endif
  }
}
