import ComposableArchitecture
import ConcurrencyExtras
import Foundation

@DependencyClient
struct ActivityClient: Sendable {
  var requestAuthorization: @Sendable () async throws -> Void
  var observeChanges: @Sendable () -> AsyncThrowingStream<Void, any Error> = { .finished() }
  var rawSummaries: @Sendable (_ start: Date, _ end: Date) async throws -> [RawDailyActivity]
}

extension ActivityClient {
  static func live(
    service: @escaping @Sendable () async -> any ActivitySource
  ) -> ActivityClient {
    let cachedSource = LockIsolated<any ActivitySource?>(nil)
    let resolveSource: @Sendable () async -> any ActivitySource = {
      if let cached = cachedSource.value { return cached }
      let resolved = await service()
      return cachedSource.withValue { cached in
        if let cached { return cached }
        cached = resolved
        return resolved
      }
    }
    return ActivityClient(
      requestAuthorization: {
        let activitySource = await resolveSource()
        try await activitySource.requestAuthorization()
      },
      observeChanges: {
        AsyncThrowingStream { continuation in
          let task = Task {
            do {
              let activitySource = await resolveSource()
              try await activitySource.observeChanges {
                continuation.yield(())
              }

              // Park until cancelled, keeping the source (and its HealthKit observers) alive.
              try? await Task.sleep(nanoseconds: UInt64.max)
              withExtendedLifetime(activitySource) {}
            } catch {
              continuation.finish(throwing: error)
              return
            }
          }

          continuation.onTermination = { _ in
            task.cancel()
          }
        }
      },
      rawSummaries: { start, end in
        let activitySource = await resolveSource()
        return try await activitySource.rawDailyActivity(from: start, through: end)
      }
    )
  }
}

extension ActivityClient: DependencyKey {
  static let liveValue = ActivityClient.live(
    service: { await MainActor.run { ActivitySourceFactory.live() } }
  )

  static let previewValue = ActivityClient(
    requestAuthorization: {},
    observeChanges: {
      AsyncThrowingStream { _ in }
    },
    rawSummaries: { start, end in
      let activitySource = await MainActor.run { DemoActivitySource() }
      return try await activitySource.rawDailyActivity(from: start, through: end)
    }
  )
}

extension DependencyValues {
  var activity: ActivityClient {
    get { self[ActivityClient.self] }
    set { self[ActivityClient.self] = newValue }
  }
}
