import Foundation

#if canImport(HealthKit)
  import HealthKit

  @MainActor
  final class HealthKitActivitySource: ActivitySource {
    private let store = HKHealthStore()
    private let currentCalendar: () -> Calendar
    private var observerQueries: [HKObserverQuery] = []

    /// Read on every fetch: a stored calendar would keep the time zone the app launched in.
    init(currentCalendar: @escaping () -> Calendar = { .current }) {
      self.currentCalendar = currentCalendar
    }

    func requestAuthorization() async throws {
      guard HKHealthStore.isHealthDataAvailable() else {
        throw StepTrackingError.healthDataUnavailable
      }

      let reads = Set<HKObjectType>(quantityTypes)

      try await store.requestAuthorization(toShare: [], read: reads)
    }

    func observeChanges(onChange: @escaping @MainActor () async -> Void) async throws {
      guard HKHealthStore.isHealthDataAvailable() else {
        throw StepTrackingError.healthDataUnavailable
      }

      for type in quantityTypes {
        try await enableBackgroundDelivery(for: type)
      }

      // A subscription cancelled while waiting above must not replace a newer one's queries.
      try Task.checkCancellation()
      observerQueries.forEach(store.stop)
      observerQueries = quantityTypes.map { type in
        let query = HKObserverQuery(sampleType: type, predicate: nil) {
          _, completionHandler, error in
          guard error == nil else {
            completionHandler()
            return
          }

          Task {
            await onChange()
            completionHandler()
          }
        }

        store.execute(query)
        return query
      }
    }

    func rawDailyActivity(from startDate: Date, through endDate: Date) async throws
      -> [RawDailyActivity]
    {
      let calendar = currentCalendar()
      let days = CalendarDay.days(from: startDate, through: endDate, calendar: calendar).map(\.date)
      async let steps = quantities(for: .stepCount, unit: .count(), days: days, calendar: calendar)
      async let distance = quantities(
        for: .distanceWalkingRunning, unit: .meter(), days: days, calendar: calendar)

      let stepValues = try await steps
      let distanceValues = try await distance

      return days.map { date in
        let meters = distanceValues[calendar.startOfDay(for: date)] ?? 0

        return RawDailyActivity(
          day: CalendarDay(date, calendar: calendar),
          steps: Self.stepCount(stepValues[calendar.startOfDay(for: date)]),
          distanceKilometers: meters / 1_000
        )
      }
    }

    /// `Int(_:)` traps on values it can't hold, and Health accepts samples of any size.
    nonisolated static func stepCount(_ value: Double?) -> Int {
      guard let value, value > 0 else { return 0 }
      return Int(min(value, 10_000_000))
    }

    private func quantities(
      for identifier: HKQuantityTypeIdentifier,
      unit: HKUnit,
      days: [Date],
      calendar: Calendar
    ) async throws -> [Date: Double] {
      guard let firstDay = days.first,
        let lastDay = days.last,
        let type = HKQuantityType.quantityType(forIdentifier: identifier)
      else {
        return [:]
      }

      let start = calendar.startOfDay(for: firstDay)
      let end =
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay)) ?? Date()
      let predicate = HKQuery.predicateForSamples(withStart: start, end: end)

      return try await withCheckedThrowingContinuation { continuation in
        let query = HKStatisticsCollectionQuery(
          quantityType: type,
          quantitySamplePredicate: predicate,
          options: .cumulativeSum,
          anchorDate: start,
          intervalComponents: DateComponents(day: 1)
        )

        query.initialResultsHandler = { _, collection, error in
          if let error {
            continuation.resume(throwing: error)
            return
          }

          var values: [Date: Double] = [:]
          collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
            values[calendar.startOfDay(for: statistics.startDate)] =
              statistics.sumQuantity()?.doubleValue(for: unit) ?? 0
          }

          continuation.resume(returning: values)
        }

        store.execute(query)
      }
    }

    private var quantityTypes: [HKQuantityType] {
      [
        HKQuantityType(.stepCount),
        HKQuantityType(.distanceWalkingRunning),
      ]
    }

    private func enableBackgroundDelivery(for type: HKQuantityType) async throws {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, Error>) in
        store.enableBackgroundDelivery(for: type, frequency: .immediate) { success, error in
          if let error {
            continuation.resume(throwing: error)
            return
          }

          if success {
            continuation.resume()
          } else {
            continuation.resume(throwing: StepTrackingError.authorizationDenied)
          }
        }
      }
    }

  }
#endif
