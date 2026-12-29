import Foundation
import WatchConnectivity

protocol GoalSyncSession: AnyObject {
  var activationState: WCSessionActivationState { get }
  var receivedApplicationContext: [String: Any] { get }
  var delegate: WCSessionDelegate? { get set }

  func activate()
  func updateApplicationContext(_ applicationContext: [String: Any]) throws
}

extension WCSession: GoalSyncSession {}

// Lock-guarded continuation storage makes the adapter safe to use from
// WatchConnectivity delegate callbacks arriving on arbitrary queues.
final class WatchConnectivityGoalSync: NSObject, WCSessionDelegate, GoalSyncSource,
  @unchecked Sendable
{
  private enum Key {
    static let settingsHistory = GoalHistoryCodec.settingsHistoryKey
  }

  /// Shared live adapter: single instance keeps the `WCSessionDelegate` alive.
  static func liveShared() -> WatchConnectivityGoalSync {
    #if os(iOS)
      let publishesSettings = true
    #else
      let publishesSettings = false
    #endif
    return WatchConnectivityGoalSync(
      session: WCSession.isSupported() ? WCSession.default : nil,
      publishesSettings: publishesSettings
    )
  }

  private let session: GoalSyncSession?
  private let publishesSettings: Bool
  private let lock = NSLock()
  private var continuation: AsyncStream<GoalSyncEvent>.Continuation?
  private var continuationToken: UUID?
  private var pending: [GoalSyncEvent] = []

  init(session: GoalSyncSession?, publishesSettings: Bool) {
    self.session = session
    self.publishesSettings = publishesSettings
    super.init()

    guard let session else { return }

    session.delegate = self
    session.activate()
  }

  func events() -> AsyncStream<GoalSyncEvent> {
    // NOTE: `AsyncStream.finished` (swift-concurrency-extras, previously available transitively
    // via ComposableArchitecture) is intentionally not used here; Infrastructure must not
    // depend on TCA's transitive modules.
    guard session != nil else { return AsyncStream { $0.finish() } }

    let token = UUID()

    return AsyncStream { continuation in
      self.lock.lock()
      let previousContinuation = self.continuation
      self.continuation = continuation
      self.continuationToken = token
      let bufferedEvents = self.pending
      self.pending.removeAll()
      for event in bufferedEvents {
        continuation.yield(event)
      }
      self.lock.unlock()

      previousContinuation?.finish()

      continuation.onTermination = { [weak self] _ in
        guard let self else { return }

        self.lock.lock()
        if self.continuationToken == token {
          self.continuation = nil
          self.continuationToken = nil
        }
        self.lock.unlock()
      }
    }
  }

  func publish(_ history: GoalHistory) {
    guard publishesSettings else { return }
    guard let session, session.activationState == .activated else { return }
    guard let data = GoalHistoryCodec.encodeLegacy(history) else { return }

    try? session.updateApplicationContext([
      Key.settingsHistory: data
    ])
  }

  fileprivate func yield(_ event: GoalSyncEvent) {
    lock.lock()
    defer { lock.unlock() }

    if let continuation {
      continuation.yield(event)
    } else {
      pending.append(event)
    }
  }

  func activationDidComplete(
    _ activationState: WCSessionActivationState,
    receivedContext: [String: Any]
  ) {
    guard activationState == .activated else { return }

    if let history = history(from: receivedContext) {
      yield(.received(history))
    }
    yield(.activated)
  }

  func didReceiveApplicationContext(_ applicationContext: [String: Any]) {
    guard let history = history(from: applicationContext) else { return }
    yield(.received(history))
  }

  #if os(iOS)
    func sessionDidDeactivate() {
      session?.activate()
    }
  #endif

  fileprivate func history(
    from applicationContext: [String: Any]
  ) -> GoalHistory? {
    guard let data = applicationContext[Key.settingsHistory] as? Data,
      let history = GoalHistoryCodec.decode(data)
    else {
      return nil
    }

    return history
  }
}

extension WatchConnectivityGoalSync {
  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    activationDidComplete(
      activationState,
      receivedContext: session.receivedApplicationContext
    )
  }

  func session(
    _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
  ) {
    didReceiveApplicationContext(applicationContext)
  }

  #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
      sessionDidDeactivate()
    }

    /// Goals sent before the watch app was installed were refused, so send them again.
    func sessionWatchStateDidChange(_ session: WCSession) {
      yield(.activated)
    }
  #endif
}
