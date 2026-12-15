import Foundation
import Testing
import WatchConnectivity

@testable import StepCo

@MainActor
struct WatchConnectivityGoalSyncTests {
  private func context(_ history: GoalHistory) throws -> [String: Any] {
    ["settingsHistory": try #require(GoalHistoryCodec.encode(history))] as [String: Any]
  }

  /// Fixtures are UTC days; codec decode renormalizes in `.current`.
  private func normalized(_ history: GoalHistory) -> GoalHistory {
    GoalHistory(snapshots: history.snapshots)
  }

  /// Proves a stream has ended: subscribing a second stream finishes the
  /// previous continuation, so the first iterator must yield nil.
  private func assertStreamEnded(
    _ iterator: AsyncStream<GoalSyncEvent>.Iterator,
    sync: WatchConnectivityGoalSync,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    let second = sync.events().makeAsyncIterator()
    let drain = Task {
      var iterator = second
      return await iterator.next()
    }
    var iterator = iterator
    let event = await iterator.next()
    #expect(event == nil, sourceLocation: sourceLocation)
    drain.cancel()
    _ = await drain.value
  }

  private func makeSync(
    state: WCSessionActivationState = .activated,
    publishesSettings: Bool = true
  ) -> (FakeGoalSyncSession, WatchConnectivityGoalSync) {
    let fake = FakeGoalSyncSession()
    fake.activationState = state
    return (fake, WatchConnectivityGoalSync(session: fake, publishesSettings: publishesSettings))
  }

  @Test func activationYieldsReceivedThenActivatedAndActivatesOnce() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let (fake, sync) = makeSync()
    fake.receivedApplicationContext = try context(h1)

    #expect(fake.activateCount == 1)
    #expect(fake.delegate != nil)
    #expect((fake.delegate as? WatchConnectivityGoalSync) === sync)

    var iterator = sync.events().makeAsyncIterator()
    sync.activationDidComplete(.activated, receivedContext: fake.receivedApplicationContext)
    let first = await iterator.next()
    #expect(first == .received(normalized(h1)))
    let second = await iterator.next()
    #expect(second == .activated)
    #expect(fake.activateCount == 1)
  }

  @Test func activationWithoutValidContextOrInactiveYieldsOnlyActivated() async throws {
    let h = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let cases: [(String, [(WCSessionActivationState, [String: Any])])] = [
      ("empty", [(.activated, [:])]),
      ("undecodable", [(.activated, ["settingsHistory": Data("nope".utf8)])]),
      ("inactive then activated", [(.inactive, try context(h)), (.activated, [:])]),
    ]
    for (name, steps) in cases {
      let (_, sync) = makeSync()
      for (state, receivedContext) in steps {
        sync.activationDidComplete(state, receivedContext: receivedContext)
      }
      var iterator = sync.events().makeAsyncIterator()
      let first = await iterator.next()
      #expect(first == .activated, "\(name)")
      await assertStreamEnded(iterator, sync: sync)
    }
  }

  /// Pins the legacy wire array under "settingsHistory" for older watch builds.
  @Test func publishWhenActivatedWritesLegacyWireFormat() throws {
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])
    let (fake, sync) = makeSync()

    #expect(fake.updatedContexts.isEmpty)
    sync.publish(h2)

    #expect(fake.updatedContexts.count == 1)
    let data = try #require(fake.updatedContexts[0]["settingsHistory"] as? Data)
    let array = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    #expect(array.count == 2)
    #expect((array.first?["targetSteps"] as? NSNumber)?.intValue == 6_000)
    #expect((array.last?["targetSteps"] as? NSNumber)?.intValue == 8_000)
    #expect(array.first?["effectiveDate"] != nil)
    let decoded = try #require(GoalHistoryCodec.decode(data))
    #expect(decoded.snapshots.map(\.goal) == h2.snapshots.map(\.goal))
    #expect(
      decoded.snapshots.map(\.effectiveDate)
        == h2.snapshots.map { CalendarDay($0.effectiveDate.date, calendar: .current) })
  }

  @Test(
    "Publish is no-op when not activated or publishing disabled",
    arguments: [
      ("inactive", WCSessionActivationState.inactive, true),
      ("publishing disabled", WCSessionActivationState.activated, false),
    ])
  func publishIsNoOpWhenNotActivatedOrPublishingDisabled(
    _ name: String,
    _ state: WCSessionActivationState,
    _ publishes: Bool
  ) throws {
    let h2 = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    let (fake, sync) = makeSync(state: state, publishesSettings: publishes)
    sync.publish(h2)
    sync.activationDidComplete(.activated, receivedContext: [:])
    #expect(fake.updatedContexts.isEmpty, "\(name)")
    #expect(fake.updateAttempts == 0, "\(name)")
  }

  @Test func didReceiveApplicationContextHandlesPayloads() async throws {
    let h3 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 15), 7_000),
    ])
    let legacyData = Data(
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
        .utf8)
    let legacyExpected = try #require(GoalHistoryCodec.decode(legacyData))
    let outOfRange = Data(
      #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":50001}]}"#.utf8)
    let cases: [(String, [String: Any], GoalSyncEvent?)] = [
      ("new format", try context(h3), .received(normalized(h3))),
      ("legacy array", ["settingsHistory": legacyData], .received(legacyExpected)),
      ("empty", [:], nil),
      ("non-data", ["settingsHistory": "not-data"], nil),
      ("junk", ["settingsHistory": Data("junk".utf8)], nil),
      ("out of range", ["settingsHistory": outOfRange], nil),
    ]
    for (name, payload, expected) in cases {
      let (_, sync) = makeSync()
      var iterator = sync.events().makeAsyncIterator()
      sync.didReceiveApplicationContext(payload)
      if let expected {
        let first = await iterator.next()
        #expect(first == expected, "\(name)")
      }
      await assertStreamEnded(iterator, sync: sync)
    }
  }

  @Test func eventsBeforeFirstSubscriberAreBufferedInOrder() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let (fake, sync) = makeSync()
    fake.receivedApplicationContext = try context(h1)

    sync.activationDidComplete(.activated, receivedContext: try context(h1))

    var iterator = sync.events().makeAsyncIterator()
    let first = await iterator.next()
    #expect(first == .received(normalized(h1)))
    let second = await iterator.next()
    #expect(second == .activated)
    await assertStreamEnded(iterator, sync: sync)
    #expect(fake.activateCount == 1)
  }

  @Test func eventsAfterFirstSubscriberTerminatesAreBufferedForNextSubscriber() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])
    let (_, sync) = makeSync()

    var iterator = sync.events().makeAsyncIterator()
    sync.didReceiveApplicationContext(try context(h1))
    let first = await iterator.next()
    #expect(first == .received(normalized(h1)))

    let pendingNext = Task {
      var iterator = iterator
      return await iterator.next()
    }
    pendingNext.cancel()
    let cancelledResult = await pendingNext.value
    #expect(cancelledResult == nil)

    sync.didReceiveApplicationContext(try context(h2))

    var secondIterator = sync.events().makeAsyncIterator()
    let buffered = await secondIterator.next()
    #expect(buffered == .received(normalized(h2)))
    await assertStreamEnded(secondIterator, sync: sync)
  }

  @Test func publishIgnoresSessionErrors() throws {
    let h2 = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    let (fake, sync) = makeSync()
    fake.updateError = GoalSyncPublishTestError.sample

    sync.publish(h2)

    #expect(fake.updateAttempts == 1)
    #expect(fake.updatedContexts.isEmpty)
  }

  @Test func unsupportedSessionFinishesEventsImmediately() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let sync = WatchConnectivityGoalSync(session: nil, publishesSettings: true)

    var iterator = sync.events().makeAsyncIterator()
    let event = await iterator.next()
    #expect(event == nil)

    sync.publish(h1)
  }

  @Test func sessionDidDeactivateReactivatesOnIOS() {
    #if os(iOS)
      let (fake, sync) = makeSync(publishesSettings: false)
      #expect(fake.activateCount == 1)
      sync.sessionDidDeactivate()
      #expect(fake.activateCount == 2)
    #endif
  }
}

private final class FakeGoalSyncSession: GoalSyncSession {
  var activationState: WCSessionActivationState = .activated
  var receivedApplicationContext: [String: Any] = [:]
  weak var delegate: WCSessionDelegate?
  private(set) var activateCount = 0
  var updatedContexts: [[String: Any]] = []
  var updateError: Error?
  private(set) var updateAttempts = 0

  func activate() {
    activateCount += 1
  }

  func updateApplicationContext(_ applicationContext: [String: Any]) throws {
    updateAttempts += 1
    if let updateError { throw updateError }
    updatedContexts.append(applicationContext)
  }
}

private enum GoalSyncPublishTestError: LocalizedError {
  case sample
  var errorDescription: String? { "Sample error" }
}
