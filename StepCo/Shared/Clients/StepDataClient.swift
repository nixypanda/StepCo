import ComposableArchitecture
import Foundation

@DependencyClient
struct StepDataClient: Sendable {
  var requestAuthorization: @Sendable () async throws -> Void
  var observeChanges: @Sendable () -> AsyncThrowingStream<Void, any Error> = { .finished() }
  var summaries:
    @Sendable (_ start: Date, _ end: Date, _ settingsHistory: [StepSettingsSnapshot]) async throws
      -> [DayStepSummary]
}

extension StepDataClient {
  static func live(
    service: @escaping @Sendable () async -> any StepDataService,
    calendar: Calendar
  ) -> StepDataClient {
    StepDataClient(
      requestAuthorization: {
        let dataService = await service()
        try await dataService.requestAuthorization()
      },
      observeChanges: {
        AsyncThrowingStream { continuation in
          let task = Task {
            do {
              let dataService = await service()
              try await dataService.startBackgroundDelivery {
                continuation.yield(())
              }

              // Park until cancelled, keeping the service (and its HealthKit observer queries) alive.
              try? await Task.sleep(nanoseconds: UInt64.max)
              withExtendedLifetime(dataService) {}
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
      summaries: { start, end, settingsHistory in
        let dataService = await service()
        return try await dataService.summaries(from: start, through: end) { date in
          StepSettingsHistory.settings(for: date, in: settingsHistory, calendar: calendar)
        }
      }
    )
  }
}

extension StepDataClient: DependencyKey {
  static let liveValue = StepDataClient.live(
    service: { await StepDataClient.makeLiveService() },
    calendar: .current
  )

  static let previewValue = StepDataClient(
    requestAuthorization: {},
    observeChanges: {
      AsyncThrowingStream { _ in }
    },
    summaries: { start, end, settingsHistory in
      let calendar = Calendar.current
      return StepDemoData.summaries(from: start, through: end, calendar: calendar) { date in
        StepSettingsHistory.settings(for: date, in: settingsHistory, calendar: calendar)
      }
    }
  )

  @MainActor
  fileprivate static func makeLiveService() -> any StepDataService {
    #if targetEnvironment(simulator)
      DemoStepDataService(calendar: Calendar.current)
    #else
      HealthKitStepStore(calendar: Calendar.current)
    #endif
  }
}

extension DependencyValues {
  var stepData: StepDataClient {
    get { self[StepDataClient.self] }
    set { self[StepDataClient.self] = newValue }
  }
}
