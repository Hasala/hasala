#if HASALA_MOCKS
  import Foundation
  import HasalaMocks
  import HasalaModels
  import Observation

  /// The mock broker link: it imports Maya's made-up statement and never leaves the app.
  ///
  /// It is connected whenever the ledger holds a live statement. Some values make it fail, so every state
  /// of the connect sheet can be seen: the token `expired`, `invalid`, `blocked`, `refused` or `offline`,
  /// and the query id `0`.
  @MainActor
  @Observable
  final class MockBrokerConnector: BrokerConnecting {
    private(set) var sync: BrokerSyncState
    @ObservationIgnored private let store: any LedgerStore
    /// How long a connection or a refresh takes. Zero in tests.
    @ObservationIgnored var delay: Duration
    /// What the next refresh fails with. Nil: it succeeds.
    @ObservationIgnored var nextRefresh: BrokerFailure?
    @ObservationIgnored var now: @MainActor () -> Date = { Date() }
    private(set) var connects = 0
    private(set) var refreshes = 0

    init(store: any LedgerStore, delay: Duration = .milliseconds(700)) {
      self.store = store
      self.delay = delay
      let connected = !store.state.investments.liveStatements.isEmpty
      // Two hours back, so a fresh launch reads "Last synced 2 h ago".
      sync = BrokerSyncState(isConnected: connected, lastSynced: connected ? Date().addingTimeInterval(-2 * 3600) : nil)
    }

    /// Scripts the state the page opens in: a sync that failed some time ago.
    func script(failure: BrokerFailure, lastSynced: Date?) {
      sync.failure = failure
      sync.lastSynced = lastSynced
      nextRefresh = failure
    }

    /// Forgets the token and keeps the statement: what a second iPhone sees once the holdings sync to it.
    func forgetToken() {
      sync = BrokerSyncState()
      nextRefresh = nil
    }

    /// Forgets the connection and its holdings, as if nothing was ever connected.
    func reset() {
      for statement in store.state.investments.liveStatements {
        _ = try? store.apply(.removeBrokerConnection(statement.connection))
      }
      sync = BrokerSyncState()
      nextRefresh = nil
    }

    static func failure(queryID: String, token: String) -> BrokerFailure? {
      if queryID == "0" { return .queryInvalid }
      switch token.lowercased() {
      case "expired": return .tokenExpired
      case "invalid": return .tokenInvalid
      case "blocked": return .ipRestricted
      case "refused": return .refused
      case "offline": return .noAnswer
      default: return nil
      }
    }

    func connect(queryID: String, token: String) async throws {
      connects += 1
      sync.isSyncing = true
      defer { sync.isSyncing = false }
      if delay > .zero { try? await Task.sleep(for: delay) }
      if let failure = Self.failure(queryID: queryID, token: token) { throw failure }
      do {
        try store.apply(.importBrokerStatement(statement()))
      } catch {
        throw BrokerFailure.unreadable()
      }
      nextRefresh = nil
      sync = BrokerSyncState(isConnected: true, lastSynced: now())
    }

    func refresh() async {
      guard sync.isConnected, !sync.isSyncing else { return }
      refreshes += 1
      sync.isSyncing = true
      if delay > .zero { try? await Task.sleep(for: delay) }
      sync.isSyncing = false
      if let failure = nextRefresh {
        sync.failure = failure
        return
      }
      _ = try? store.apply(.importBrokerStatement(statement()))
      sync.failure = nil
      sync.lastSynced = now()
    }

    /// Maya's statement, under the live connection when there is one. A removal is final (contract 11.3),
    /// so a link made again after one is a new connection, as the live connector makes it.
    func statement() -> BrokerStatement {
      var statement = MayaInvestments.statement
      let standing = store.state.investments.standingStatements
      if let live = standing.first(where: { !$0.removed && $0.broker == statement.broker }) {
        statement.connection = live.connection
      } else {
        let removed = Set(standing.filter(\.removed).map(\.connection))
        var turn = 1
        while removed.contains(statement.connection) {
          turn += 1
          statement.connection = "\(MayaInvestments.connection)-\(turn)"
        }
      }
      if statement.connection != MayaInvestments.connection { statement.id += "-" + statement.connection }
      return statement
    }

    func disconnect() async {
      for statement in store.state.investments.liveStatements {
        _ = try? store.apply(.removeBrokerConnection(statement.connection))
      }
      nextRefresh = nil
      sync = BrokerSyncState()
    }
  }
#endif
