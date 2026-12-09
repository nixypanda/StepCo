import WatchConnectivity
import XCTest

@testable import StepCo

/// Adapter-level tests for `SettingsSyncClient`'s live seam (TEST_PLAN_1 §8,
/// Y1–Y6, plus the two addendum buffering tests). Ports the deleted
/// `StepSettingsSyncTests` intent onto `SettingsSyncAdapter(session:publishesSettings:)`
/// + `.client`, driven through a fake `StepSettingsSyncSession`.
///
/// Delegate-event tests drive the adapter through its internal forwarding
/// seams — `activationDidComplete(_:receivedContext:)`,
/// `didReceiveApplicationContext(_:)`, and (iOS) `sessionDidDeactivate()` —
/// exactly the methods the real `WCSessionDelegate` callbacks forward to
/// (activation passing the session's `receivedApplicationContext`, mirrored
/// here by passing the fake session's context explicitly).
@MainActor
final class SettingsSyncClientTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private func makeDate(year: Int, month: Int, day: Int) throws -> Date {
    try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
  }

  private func snap(year: Int, month: Int, day: Int, targetSteps: Int) throws
    -> StepSettingsSnapshot
  {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day),
      targetSteps: targetSteps)
  }

  private func context(_ history: [StepSettingsSnapshot]) throws -> [String: Any] {
    ["settingsHistory": try JSONEncoder().encode(history)] as [String: Any]
  }

  /// Proves a stream has ended with no further event: subscribing a second
  /// stream makes the adapter finish the previous continuation, after which
  /// the first iterator must yield nil (any buffered event would be delivered
  /// before nil). The drain task exists only to trigger the second stream's
  /// build under lazy-build semantics; it is cancelled before returning.
  private func assertStreamEnded(
    _ iterator: AsyncStream<SettingsSyncEvent>.Iterator,
    client: SettingsSyncClient
  ) async {
    let second = client.events().makeAsyncIterator()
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
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    fake.receivedApplicationContext = try context(h1)
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    XCTAssertEqual(fake.activateCount, 1)
    XCTAssertNotNil(fake.delegate)
    XCTAssertTrue((fake.delegate as? SettingsSyncAdapter) === adapter)

    var iterator = adapter.client.events().makeAsyncIterator()
    adapter.activationDidComplete(.activated, receivedContext: fake.receivedApplicationContext)

    let first = await iterator.next()
    XCTAssertEqual(first, .received(h1))
    let second = await iterator.next()
    XCTAssertEqual(second, .activated)
    XCTAssertEqual(fake.activateCount, 1)
  }

  // MUTATION: publishes under a different key, encodes something else (e.g.
  // plist), or publishes on init instead of on `publish`.
  func testPublishWhenActivatedWritesDecodableContext() throws {
    let h2 = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
    ]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    XCTAssertTrue(fake.updatedContexts.isEmpty)
    adapter.client.publish(h2)

    XCTAssertEqual(fake.updatedContexts.count, 1)
    let data = try XCTUnwrap(fake.updatedContexts[0]["settingsHistory"] as? Data)
    XCTAssertEqual(
      try JSONDecoder().decode([StepSettingsSnapshot].self, from: data), h2)
  }

  // MUTATION: `updateApplicationContext` called without checking `.activated`
  // (would throw/be busy in production).
  func testPublishWhenNotActivatedIsNoOp() throws {
    let h2 = [try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000)]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .inactive
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    adapter.client.publish(h2)

    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // MUTATION: yields received/activated for `.inactive`/`.notPaired` completions.
  func testNonActivatedCompletionYieldsNothing() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .inactive
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    // Even with a decodable context, a non-activated completion yields nothing.
    adapter.activationDidComplete(.inactive, receivedContext: try context(h1))

    let iterator = adapter.client.events().makeAsyncIterator()
    await assertStreamEnded(iterator, client: adapter.client)
    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // MUTATION: force-cast/force-decode crashes on (b)–(d), or yields
  // `.received([])` for junk.
  func testDidReceiveApplicationContextYieldsOnlyValidHistories() async throws {
    let h3 = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 15, targetSteps: 7_000),
    ]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    var iterator = adapter.client.events().makeAsyncIterator()
    adapter.didReceiveApplicationContext(try context(h3))
    adapter.didReceiveApplicationContext([:])
    adapter.didReceiveApplicationContext(["settingsHistory": "not-data"])
    adapter.didReceiveApplicationContext(["settingsHistory": Data("junk".utf8)])

    let first = await iterator.next()
    XCTAssertEqual(first, .received(h3))
    await assertStreamEnded(iterator, client: adapter.client)
  }

  // MUTATION: gate ignored → watch would echo received histories back to iOS
  // (update loop).
  func testPublishDisabledWhenPublishesSettingsIsFalse() throws {
    let h2 = [try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000)]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: false)

    adapter.client.publish(h2)
    adapter.activationDidComplete(.activated, receivedContext: [:])

    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // Addendum buffering (a): events delivered before the first subscriber
  // buffer in order and are delivered to that first subscriber.
  // MUTATION: pre-subscription events are dropped, or delivered out of order.
  func testEventsBeforeFirstSubscriberAreBufferedInOrder() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    fake.receivedApplicationContext = try context(h1)
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    // No subscriber yet: activation completes first, buffering
    // `.received(h1)` then `.activated` for the first subscriber.
    adapter.activationDidComplete(.activated, receivedContext: try context(h1))

    var iterator = adapter.client.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .received(h1))
    let second = await iterator.next()
    XCTAssertEqual(second, .activated)
    await assertStreamEnded(iterator, client: adapter.client)
    XCTAssertEqual(fake.activateCount, 1)
  }

  // Addendum buffering (b): events arriving after the first subscriber
  // terminates buffer for the next subscriber.
  // MUTATION: post-termination events are dropped (yielded to the dead
  // continuation) instead of buffered in `pending`.
  func testEventsAfterFirstSubscriberTerminatesAreBufferedForNextSubscriber() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let h2 = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
    ]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    // First subscriber consumes one live event, then a pending next() is
    // cancelled to terminate that subscriber deterministically.
    var iterator = adapter.client.events().makeAsyncIterator()
    adapter.didReceiveApplicationContext(try context(h1))
    let first = await iterator.next()
    XCTAssertEqual(first, .received(h1))

    let pendingNext = Task {
      var iterator = iterator
      return await iterator.next()
    }
    pendingNext.cancel()
    let cancelledResult = await pendingNext.value
    XCTAssertNil(cancelledResult)

    // No subscriber now: this event must buffer for the next subscriber.
    adapter.didReceiveApplicationContext(try context(h2))

    var secondIterator = adapter.client.events().makeAsyncIterator()
    let buffered = await secondIterator.next()
    XCTAssertEqual(buffered, .received(h2))
    await assertStreamEnded(secondIterator, client: adapter.client)
  }

  // Plan 2 E8: MUTATION: publish propagates the session error (crash/throw
  // escapes) instead of ignoring it as the old code did (`try?`).
  func testPublishIgnoresSessionErrors() throws {
    let h2 = [try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000)]
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    fake.updateError = SyncPublishTestError.sample
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    adapter.client.publish(h2)  // must not throw/crash

    XCTAssertEqual(fake.updateAttempts, 1)
    XCTAssertTrue(fake.updatedContexts.isEmpty)
  }

  // Plan 2 E9: MUTATION: nil session (WatchConnectivity unsupported) yields
  // events or crashes on publish instead of a finished stream + no-op.
  func testUnsupportedSessionFinishesEventsImmediately() async throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let client = SettingsSyncClient.makeLive(session: nil, publishesSettings: true)

    var iterator = client.events().makeAsyncIterator()
    let event = await iterator.next()
    XCTAssertNil(event)

    client.publish(h1)  // must not crash
  }

  // Plan 2 E2: MUTATION: activation yields a spurious `.received` (e.g. empty
  // history) when there is no decodable context.
  func testActivationWithoutContextDeliversOnlyActivated() async throws {
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    fake.receivedApplicationContext = [:]
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    adapter.activationDidComplete(.activated, receivedContext: fake.receivedApplicationContext)

    var iterator = adapter.client.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .activated)
    await assertStreamEnded(iterator, client: adapter.client)
  }

  // Plan 2 E11: MUTATION: a non-activated completion yields an event (the
  // later `.activated` would then be the second event, not the first).
  func testActivationInInactiveStateDeliversNothing() async throws {
    let fake = FakeSettingsSyncSession()
    fake.activationState = .inactive
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    adapter.activationDidComplete(.inactive, receivedContext: [:])
    adapter.activationDidComplete(.activated, receivedContext: [:])

    var iterator = adapter.client.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .activated)
    await assertStreamEnded(iterator, client: adapter.client)
  }

  // Plan 2 E3: MUTATION: undecodable received context at activation is
  // force-decoded (crash), yields `.received([])`, or suppresses `.activated`.
  func testActivationWithUndecodableContextDeliversOnlyActivated() async throws {
    let fake = FakeSettingsSyncSession()
    fake.activationState = .activated
    let adapter = SettingsSyncAdapter(session: fake, publishesSettings: true)

    adapter.activationDidComplete(
      .activated, receivedContext: ["settingsHistory": Data("nope".utf8)])

    var iterator = adapter.client.events().makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first, .activated)
    await assertStreamEnded(iterator, client: adapter.client)
  }

  // Plan 2 E10: MUTATION: `sessionDidDeactivate` does not re-activate the
  // injected session (iOS must re-activate after deactivation), or activates
  // it more than once.
  func testSessionDidDeactivateReactivatesOnIOS() {
    #if os(iOS)
      let fake = FakeSettingsSyncSession()
      let adapter = SettingsSyncAdapter(session: fake, publishesSettings: false)

      XCTAssertEqual(fake.activateCount, 1)
      adapter.sessionDidDeactivate()
      XCTAssertEqual(fake.activateCount, 2)
    #endif
  }
}

private final class FakeSettingsSyncSession: StepSettingsSyncSession {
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

private enum SyncPublishTestError: LocalizedError {
  case sample
  var errorDescription: String? { "Sample error" }
}
