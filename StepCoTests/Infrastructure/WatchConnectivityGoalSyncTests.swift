import WatchConnectivity
import XCTest

@testable import StepCo

/// Tests for `WatchConnectivityGoalSync` (Infrastructure), driven through a
/// fake `GoalSyncSession`. Ports the 12 old `SettingsSyncClientTests`
/// scenarios onto the landed adapter: the sync type itself is the
/// `GoalSyncSource` (`events()`/`publish(_:)`), and delegate-event tests
/// drive its internal forwarding seams — `activationDidComplete(_:receivedContext:)`,
/// `didReceiveApplicationContext(_:)`, and (iOS) `sessionDidDeactivate()` —
/// exactly the methods the real `WCSessionDelegate` callbacks forward to
/// (activation passing the session's `receivedApplicationContext`, mirrored
/// here by passing the fake session's context explicitly).
@MainActor
final class WatchConnectivityGoalSyncTests: XCTestCase {
  private func context(_ history: GoalHistory) throws -> [String: Any] {
    ["settingsHistory": try XCTUnwrap(GoalHistoryCodec.encode(history))] as [String: Any]
  }

  /// Fixtures are UTC days; codec decode renormalizes in `.current` (F2),
  /// so received events carry the `.current`-normalized rebuild.
  private func normalized(_ history: GoalHistory) -> GoalHistory {
    GoalHistory(snapshots: history.snapshots)
  }

  /// Proves a stream has ended with no further event: subscribing a second
  /// stream makes the adapter finish the previous continuation, after which
  /// the first iterator must yield nil (any buffered event would be delivered
  /// before nil). The drain task exists only to trigger the second stream's
  /// build under lazy-build semantics; it is cancelled before returning.
  private func assertStreamEnded(
    _ iterator: AsyncStream<GoalSyncEvent>.Iterator,
    sync: WatchConnectivityGoalSync
  ) async {
    let second = sync.events().makeAsyncIterator()
    let drain = Task {
      var iterator = second
      return await iterator.next()
    }
    var iterator = iterator
    let event = await iterator.next()
    XCTAssertNil(event)
    drain.cancel()
    _ = await drain.value
  }

  // MUTATION: activated yielded before received, received context ignored, or
  // `activate()` never called.
  func testActivationYieldsReceivedThenActivatedAndActivatesOnce() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    fake.receivedApplicationContext = try context(h1)
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    XCTAssertEqual(fake.activateCount, 1)
    XCTAssertNotNil(fake.delegate)
    XCTAssertTrue((fake.delegate as? WatchConnectivityGoalSync) === sync)

    var iterator = sync.events().makeAsyncIterator()
    sync.activationDidComplete(.activated, receivedContext: fake.receivedApplicationContext)

    let first = await iterator.next()
    XCTAssertEqual(first, .received(normalized(h1)))
    let second = await iterator.next()
    XCTAssertEqual(second, .activated)
    XCTAssertEqual(fake.activateCount, 1)
  }

  // MUTATION: publishes under a different key, encodes the new storage
  // object format instead of the legacy wire array (older watch builds
  // must keep decoding it), or publishes on init instead of on `publish`.
  // Pins the wire format: legacy `[{effectiveDate, targetSteps}]` array
  // bytes under "settingsHistory" that `GoalHistoryCodec.decode` reads
  // back (normalized) to the published history.
  func testPublishWhenActivatedWritesLegacyWireFormat() throws {
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    XCTAssertTrue(fake.updatedContexts.isEmpty)
    sync.publish(h2)

    XCTAssertEqual(fake.updatedContexts.count, 1)
    let data = try XCTUnwrap(fake.updatedContexts[0]["settingsHistory"] as? Data)
    let array = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    XCTAssertEqual(array.count, 2)
    XCTAssertEqual((array.first?["targetSteps"] as? NSNumber)?.intValue, 6_000)
    XCTAssertEqual((array.last?["targetSteps"] as? NSNumber)?.intValue, 8_000)
    XCTAssertNotNil(array.first?["effectiveDate"])
    // Codec decodes the legacy wire bytes back to the published history
    // (normalized in `.current`; fixtures are UTC days).
    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(data))
    XCTAssertEqual(decoded.snapshots.map(\.goal), h2.snapshots.map(\.goal))
    XCTAssertEqual(
      decoded.snapshots.map(\.effectiveDate),
      h2.snapshots.map { CalendarDay($0.effectiveDate.date, calendar: .current) })
  }

  // MUTATION: `updateApplicationContext` called without checking `.activated`
  // (would throw/be busy in production).
  func testPublishWhenNotActivatedIsNoOp() throws {
    let h2 = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    let fake = FakeGoalSyncSession()
    fake.activationState = .inactive
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    sync.publish(h2)

    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // MUTATION: force-cast/force-decode crashes on (b)–(d), or yields
  // `.received` for junk.
  func testDidReceiveApplicationContextYieldsOnlyValidHistories() async throws {
    let h3 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 15), 7_000),
    ])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    var iterator = sync.events().makeAsyncIterator()
    sync.didReceiveApplicationContext(try context(h3))
    sync.didReceiveApplicationContext([:])
    sync.didReceiveApplicationContext(["settingsHistory": "not-data"])
    sync.didReceiveApplicationContext(["settingsHistory": Data("junk".utf8)])

    let first = await iterator.next()
    XCTAssertEqual(first, .received(normalized(h3)))
    await assertStreamEnded(iterator, sync: sync)
  }

  // MUTATION: gate ignored → watch would echo received histories back to iOS
  // (update loop).
  func testPublishDisabledWhenPublishesSettingsIsFalse() throws {
    let h2 = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: false)

    sync.publish(h2)
    sync.activationDidComplete(.activated, receivedContext: [:])

    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // Buffering (a): events delivered before the first subscriber buffer in
  // order and are delivered to that first subscriber.
  // MUTATION: pre-subscription events are dropped, or delivered out of order.
  func testEventsBeforeFirstSubscriberAreBufferedInOrder() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    fake.receivedApplicationContext = try context(h1)
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    // No subscriber yet: activation completes first, buffering
    // `.received(h1)` then `.activated` for the first subscriber.
    sync.activationDidComplete(.activated, receivedContext: try context(h1))

    var iterator = sync.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .received(normalized(h1)))
    let second = await iterator.next()
    XCTAssertEqual(second, .activated)
    await assertStreamEnded(iterator, sync: sync)
    XCTAssertEqual(fake.activateCount, 1)
  }

  // Buffering (b): events arriving after the first subscriber terminates
  // buffer for the next subscriber.
  // MUTATION: post-termination events are dropped (yielded to the dead
  // continuation) instead of buffered in `pending`.
  func testEventsAfterFirstSubscriberTerminatesAreBufferedForNextSubscriber() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let h2 = Fixtures.history([
      (Fixtures.day(2026, 5, 1), 6_000),
      (Fixtures.day(2026, 5, 20), 8_000),
    ])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    // First subscriber consumes one live event, then a pending next() is
    // cancelled to terminate that subscriber deterministically.
    var iterator = sync.events().makeAsyncIterator()
    sync.didReceiveApplicationContext(try context(h1))
    let first = await iterator.next()
    XCTAssertEqual(first, .received(normalized(h1)))

    let pendingNext = Task {
      var iterator = iterator
      return await iterator.next()
    }
    pendingNext.cancel()
    let cancelledResult = await pendingNext.value
    XCTAssertNil(cancelledResult)

    // No subscriber now: this event must buffer for the next subscriber.
    sync.didReceiveApplicationContext(try context(h2))

    var secondIterator = sync.events().makeAsyncIterator()
    let buffered = await secondIterator.next()
    XCTAssertEqual(buffered, .received(normalized(h2)))
    await assertStreamEnded(secondIterator, sync: sync)
  }

  // MUTATION: publish propagates the session error (crash/throw escapes)
  // instead of ignoring it (`try?`).
  func testPublishIgnoresSessionErrors() throws {
    let h2 = Fixtures.history([(Fixtures.day(2026, 5, 20), 8_000)])
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    fake.updateError = GoalSyncPublishTestError.sample
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    sync.publish(h2)  // must not throw/crash

    XCTAssertEqual(fake.updateAttempts, 1)
    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // MUTATION: nil session (WatchConnectivity unsupported) yields events or
  // crashes on publish instead of a finished stream + no-op.
  func testUnsupportedSessionFinishesEventsImmediately() async throws {
    let h1 = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let sync = WatchConnectivityGoalSync(session: nil, publishesSettings: true)

    var iterator = sync.events().makeAsyncIterator()
    let event = await iterator.next()
    XCTAssertNil(event)

    sync.publish(h1)  // must not crash
  }

  // MUTATION: activation yields a spurious `.received` when there is no
  // decodable context.
  func testActivationWithoutContextDeliversOnlyActivated() async throws {
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    fake.receivedApplicationContext = [:]
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    sync.activationDidComplete(.activated, receivedContext: fake.receivedApplicationContext)

    var iterator = sync.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .activated)
    await assertStreamEnded(iterator, sync: sync)

    // Same outcome when the context at activation is undecodable.
    let undecodableFake = FakeGoalSyncSession()
    undecodableFake.activationState = .activated
    let undecodableSync = WatchConnectivityGoalSync(
      session: undecodableFake, publishesSettings: true)
    undecodableSync.activationDidComplete(
      .activated, receivedContext: ["settingsHistory": Data("nope".utf8)])
    var undecodableIterator = undecodableSync.events().makeAsyncIterator()
    let undecodableFirst = await undecodableIterator.next()
    XCTAssertEqual(undecodableFirst, .activated)
    await assertStreamEnded(undecodableIterator, sync: undecodableSync)
  }

  // MUTATION: a non-activated completion yields an event (the later
  // `.activated` would then be the second event, not the first).
  func testActivationInInactiveStateDeliversNothing() async throws {
    let h = Fixtures.history([(Fixtures.day(2026, 5, 1), 6_000)])
    let fake = FakeGoalSyncSession()
    fake.activationState = .inactive
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    // Even with a decodable context, a non-activated completion yields nothing.
    sync.activationDidComplete(.inactive, receivedContext: try context(h))
    sync.activationDidComplete(.activated, receivedContext: [:])

    var iterator = sync.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .activated)
    await assertStreamEnded(iterator, sync: sync)
  }

  // MUTATION: `sessionDidDeactivate` does not re-activate the injected
  // session (iOS must re-activate after deactivation), or activates it more
  // than once.
  func testSessionDidDeactivateReactivatesOnIOS() {
    #if os(iOS)
      let fake = FakeGoalSyncSession()
      let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: false)

      XCTAssertEqual(fake.activateCount, 1)
      sync.sessionDidDeactivate()
      XCTAssertEqual(fake.activateCount, 2)
    #endif
  }

  // MUTATION: legacy array payloads under "settingsHistory" are dropped
  // instead of decoding through the codec fallback (watch running an older
  // build would stop syncing after the iOS upgrade).
  func testDidReceiveLegacyArrayPayloadYieldsConvertedHistory() async throws {
    let legacyJSON =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    let legacyData = Data(legacyJSON.utf8)
    let expected = try XCTUnwrap(GoalHistoryCodec.decode(legacyData))
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)

    var iterator = sync.events().makeAsyncIterator()
    sync.didReceiveApplicationContext(["settingsHistory": legacyData] as [String: Any])

    let first = await iterator.next()
    XCTAssertEqual(first, .received(expected))
  }

  // MUTATION: out-of-range new-format payloads are force-decoded into a
  // history (or mapped to a default goal) instead of being dropped. The
  // second-subscriber trick proves no event was buffered: subscribing again
  // finishes the first stream, and any buffered event would arrive before
  // the nil terminator.
  func testDidReceiveOutOfRangeGoalPayloadIsDropped() async {
    let fake = FakeGoalSyncSession()
    fake.activationState = .activated
    let sync = WatchConnectivityGoalSync(session: fake, publishesSettings: true)
    // New object format with goal 50001 (outside StepGoal.validRange):
    // StepGoal's Decodable throws, the codec returns nil, nothing is yielded.
    let payload = Data(#"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":50001}]}"#.utf8)

    let iterator = sync.events().makeAsyncIterator()
    sync.didReceiveApplicationContext(["settingsHistory": payload] as [String: Any])
    await assertStreamEnded(iterator, sync: sync)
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
