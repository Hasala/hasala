import Foundation
import HasalaModels
import Observation

/// Connecting a broker, and looking after the connection once there is one.
///
/// The query id and the token live here only while the sheet is open. They are never shown again, never
/// logged, and `clear` drops them when the sheet closes.
@MainActor
@Observable
final class ConnectBrokerModel {
  private let app: AppModel
  @ObservationIgnored private var memo = Memo<Int, InvestmentsSnapshot>()
  /// The wall clock, for "Last synced 2 h ago".
  @ObservationIgnored var clock: @MainActor () -> Date = { Date() }

  var queryID = ""
  var token = ""
  /// Why the last try to connect failed.
  private(set) var failure: BrokerFailure?
  private(set) var isConnecting = false
  private(set) var isRemoving = false

  init(app: AppModel) { self.app = app }

  // MARK: What the sheet shows

  var sync: BrokerSyncState { app.brokers?.sync ?? BrokerSyncState() }

  private var snapshot: InvestmentsSnapshot {
    memo.value(for: app.store.revision) { InvestmentsEngine.snapshot(app.store.state, now: app.store.now) }
  }

  /// The statement in the ledger, when there is one. It can be here with no token on this iPhone: another
  /// of your devices fetched it.
  var connection: BrokerConnectionRow? { snapshot.connections.first }
  var name: String { connection?.label ?? BrokerCopy.name }

  /// The two fields show until this iPhone keeps values that work.
  var asksForValues: Bool { !sync.isConnected || sync.failure?.stops == true }
  /// There is something to look after: a kept token, or a statement in the ledger.
  var hasConnection: Bool { sync.isConnected || connection != nil }
  var canRefresh: Bool { sync.isConnected && sync.failure?.stops != true }
  var isBusy: Bool { isConnecting || isRemoving || sync.isSyncing }

  /// What went wrong, for the line above the button: the last try to connect, else the last sync.
  var shownFailure: BrokerFailure? { failure ?? (sync.isConnected ? sync.failure : nil) }

  enum Status: Equatable {
    case connected
    case failed
    /// The holdings are here, and this iPhone has no token to refresh them with.
    case elsewhere
  }

  var status: Status? {
    guard hasConnection else { return nil }
    if !sync.isConnected { return .elsewhere }
    return sync.failure == nil ? .connected : .failed
  }

  var statusLine: String {
    switch status {
    case .connected: "Connected"
    case .failed: sync.failure?.stops == true ? "Needs a new connection" : "Couldn't sync"
    case .elsewhere: "Not refreshed from this iPhone"
    case nil: ""
    }
  }

  /// "2 h ago", "3 days ago"
  var lastSynced: String? { sync.lastSynced.map { RelativeTime.ago($0, now: clock()) } }
  /// "9 Oct 2026"
  var pricesAsOf: String? { connection.map { InvestmentsCopy.date($0.asOf) } }
  var holdingsLine: String? {
    guard let connection else { return nil }
    return connection.holdings == 1 ? "1 holding" : "\(connection.holdings) holdings"
  }

  /// "2 futures or CFD positions aren't counted.", from the last statement this iPhone fetched.
  var leftOutLine: String? { sync.isConnected && connection != nil ? BrokerCopy.leftOut(sync.leftOut) : nil }
  /// Said while a fetch waits its turn: the broker allows a few requests a minute.
  var waitingLine: String? { sync.isWaiting ? BrokerCopy.waiting : nil }

  var removeTitle: String { "Remove \(name)?" }
  /// The token stays on the iPhone that holds it until Hasala opens there, and works at the broker until
  /// it expires or is deleted in Client Portal.
  var removeMessage: String {
    sync.isConnected
      ? "Its holdings leave Investments on all your devices and its token is deleted from this iPhone. To cancel the token itself, delete it in Client Portal."
      : "Its holdings leave Investments on all your devices. The iPhone that fetched them deletes its token the next time Hasala opens there."
  }

  // MARK: The two values

  private var trimmedQuery: String { queryID.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

  var canConnect: Bool { app.brokers != nil && !trimmedQuery.isEmpty && !trimmedToken.isEmpty && !isBusy }

  /// A query id is a number. Anything else typed or pasted is dropped.
  static func queryID(_ typed: String) -> String {
    String(typed.compactMap { MoneyFormat.typedDigit($0).map { Character(String($0)) } }.prefix(24))
  }

  /// Drops both values and the failure they caused.
  func clear() {
    queryID = ""
    token = ""
    failure = nil
  }

  // MARK: Actions

  /// True once connected. A refused token is dropped; anything else can be tried again as typed.
  func connect() async -> Bool {
    guard let brokers = app.brokers, canConnect else { return false }
    isConnecting = true
    failure = nil
    defer { isConnecting = false }
    do {
      try await brokers.connect(queryID: trimmedQuery, token: trimmedToken)
    } catch {
      let why = (error as? BrokerFailure) ?? .noAnswer
      failure = why
      if why == .tokenExpired || why == .tokenInvalid || why == .refused { token = "" }
      return false
    }
    clear()
    app.say(BrokerCopy.connected)
    return true
  }

  /// Fetches a new statement now. A failure shows above the buttons; nothing is lost.
  func refresh() async {
    guard let brokers = app.brokers, canRefresh, !isBusy else { return }
    await brokers.refresh()
    if brokers.sync.failure == nil { app.say(BrokerCopy.refreshed) }
  }

  /// Forgets the token and removes the connection's holdings. Asked about first.
  func remove() async -> Bool {
    guard let brokers = app.brokers, hasConnection, !isRemoving else { return false }
    let name = name
    isRemoving = true
    defer { isRemoving = false }
    await brokers.disconnect()
    clear()
    app.say("Removed \(name)")
    return true
  }
}
