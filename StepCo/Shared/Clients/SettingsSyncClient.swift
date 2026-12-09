import ComposableArchitecture
import Foundation
import WatchConnectivity

enum SettingsSyncEvent: Equatable, Sendable {
  case received([StepSettingsSnapshot])
  case activated
}

@DependencyClient
struct SettingsSyncClient: Sendable {
  var events: @Sendable () -> AsyncStream<SettingsSyncEvent> = { .finished }
  var publish: @Sendable ([StepSettingsSnapshot]) -> Void
}

extension SettingsSyncClient {
  static func makeLive(
    session: StepSettingsSyncSession?,
    publishesSettings: Bool
  ) -> SettingsSyncClient {
    SettingsSyncAdapter(session: session, publishesSettings: publishesSettings).client
  }
}

extension SettingsSyncClient: DependencyKey {
  static let liveValue = SettingsSyncClient.makeLive(
    session: WCSession.isSupported() ? WCSession.default : nil,
    publishesSettings: SettingsSyncDefaults.publishesSettings
  )

  static let previewValue = SettingsSyncClient(
    events: { .finished },
    publish: { _ in }
  )
}

extension DependencyValues {
  var settingsSync: SettingsSyncClient {
    get { self[SettingsSyncClient.self] }
    set { self[SettingsSyncClient.self] = newValue }
  }
}

protocol StepSettingsSyncSession: AnyObject {
  var activationState: WCSessionActivationState { get }
  var receivedApplicationContext: [String: Any] { get }
  var delegate: WCSessionDelegate? { get set }

  func activate()
  func updateApplicationContext(_ applicationContext: [String: Any]) throws
}

extension WCSession: StepSettingsSyncSession {}

private enum SettingsSyncDefaults {
  #if os(iOS)
    static let publishesSettings = true
  #else
    static let publishesSettings = false
  #endif
}

// Lock-guarded continuation storage makes the adapter safe to use from
// WatchConnectivity delegate callbacks arriving on arbitrary queues.
final class SettingsSyncAdapter: NSObject, WCSessionDelegate, @unchecked Sendable {
  private enum Key {
    static let settingsHistory = "settingsHistory"
  }

  var client: SettingsSyncClient {
    SettingsSyncClient(
      events: { self.events() },
      publish: { history in self.publish(history) }
    )
  }

  private let session: StepSettingsSyncSession?
  private let publishesSettings: Bool
  private let lock = NSLock()
  private var continuation: AsyncStream<SettingsSyncEvent>.Continuation?
  private var continuationToken: UUID?
  private var pending: [SettingsSyncEvent] = []

  init(session: StepSettingsSyncSession?, publishesSettings: Bool) {
    self.session = session
    self.publishesSettings = publishesSettings
    super.init()

    guard let session else { return }

    session.delegate = self
    session.activate()
  }

  func events() -> AsyncStream<SettingsSyncEvent> {
    guard session != nil else { return .finished }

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

  func publish(_ history: [StepSettingsSnapshot]) {
    guard publishesSettings else { return }
    guard let session, session.activationState == .activated else { return }
    guard let data = try? JSONEncoder().encode(history) else { return }

    try? session.updateApplicationContext([
      Key.settingsHistory: data
    ])
  }

  fileprivate func yield(_ event: SettingsSyncEvent) {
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
  ) -> [StepSettingsSnapshot]? {
    guard let data = applicationContext[Key.settingsHistory] as? Data,
      let history = try? JSONDecoder().decode([StepSettingsSnapshot].self, from: data)
    else {
      return nil
    }

    return history
  }
}

extension SettingsSyncAdapter {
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
  #endif
}
