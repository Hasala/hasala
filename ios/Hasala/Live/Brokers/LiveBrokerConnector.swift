import CoreBrokers
import CorePrimitives
import CoreStore
import CoreTime
import Foundation
import HasalaModels
import Observation
import Synchronization

/// A store that can say whether an edit's op was written. The live store writes the op after it shows the
/// edit, and takes the edit back when the op is refused; the connector waits for that before it calls a
/// sync a success.
@MainActor
protocol ConfirmingLedgerStore: AnyObject {
  /// Applies the edit and waits for its op: false when it was refused and the edit taken back.
  func applyConfirmed(_ edit: LedgerEdit) async throws(ActionError) -> Bool
}

extension LiveLedgerStore: ConfirmingLedgerStore {}

/// The live link to Interactive Brokers. It fetches the Flex report straight from this iPhone, keeps the
/// query id and the token in this iPhone's Keychain, and writes what the report holds as one statement.
///
/// The report's bytes name the account and its holder. They are fetched, read and mapped off the main
/// actor and then let go: only the mapped statement comes back. Nothing here logs. A failure is one of
/// nine plain cases and carries no text from the broker, no address, no token and no query id; an
/// unreadable report names at most the field of the broker's query it lacks. What this iPhone remembers
/// between launches is times, a count, the name of a case and that field's name.
///
/// There is one connection. Its id is the one the ledger's live statement already has, so a second iPhone
/// that connects the same account adds to it instead of adding the account again. Two iPhones that
/// connected before either had the other's statement leave two; every iPhone then keeps the one whose id
/// sorts first, byte for byte, and one that holds a token under the other moves to it and removes its own.
@MainActor
@Observable
final class LiveBrokerConnector: BrokerConnecting {
  nonisolated static let broker = "ibkr"
  /// One fetch can use 9 of the 10 requests a minute the broker allows, so the next waits a minute. A fetch
  /// that ended at its first request used one, so the next can start at once.
  nonisolated static let fetchGapMs: Int64 = 60_000
  /// A statement is a day's close, so twice a day is as often as coming back to the app asks for one.
  nonisolated static let refreshAfterMs: Int64 = 12 * 60 * 60 * 1000

  private(set) var sync = BrokerSyncState()

  @ObservationIgnored private let store: any HasalaModels.LedgerStore
  @ObservationIgnored private let secrets: any SecretStore
  @ObservationIgnored private let prefs: DevicePrefsStore
  @ObservationIgnored private let transport: any FlexTransport
  @ObservationIgnored private let clock: @MainActor () -> Date
  @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
  @ObservationIgnored private let newID: @MainActor (_ prefix: String) -> String
  /// When the last fetch that asked for the report ended, in this run of the app.
  @ObservationIgnored private var lastFetchMs: Int64?
  /// Goes up when the connection is removed or the account closes, so a fetch still in the air writes
  /// nothing when it lands.
  @ObservationIgnored private var epoch = 0
  @ObservationIgnored private var closed = false

  /// `transport`, `secrets`, `clock` and `sleep` are the only ways out of the app and into the Keychain,
  /// so a test that gives all four touches neither the network nor the real Keychain.
  init(
    store: any HasalaModels.LedgerStore, secrets: any SecretStore, prefs: DevicePrefsStore,
    transport: any FlexTransport = URLSessionFlexTransport(), clock: @escaping @MainActor () -> Date = { Date() },
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    newID: @escaping @MainActor (_ prefix: String) -> String = LiveBrokerConnector.randomID
  ) {
    self.store = store
    self.secrets = secrets
    self.prefs = prefs
    self.transport = transport
    self.clock = clock
    self.sleep = sleep
    self.newID = newID
    reconcile()
  }

  /// An id the way the op author mints one: the prefix and 32 hex digits.
  static func randomID(_ prefix: String) -> String {
    if let bytes = try? SystemRandom().bytes(16) { return prefix + Hex.encode(bytes) }
    return prefix + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
  }

  // MARK: BrokerConnecting

  func connect(queryID: String, token: String) async throws {
    let queryID = queryID.trimmingCharacters(in: .whitespacesAndNewlines)
    let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !token.isEmpty else { throw BrokerFailure.tokenInvalid }
    guard !queryID.isEmpty else { throw BrokerFailure.queryInvalid }
    guard !closed, !sync.isSyncing else { throw BrokerFailure.notReady }

    let started = epoch
    sync.isSyncing = true
    let fetched = await fetch(token: token, queryID: queryID)
    // Removed or signed out while the report was on its way: nothing of it is kept.
    guard started == epoch else { throw BrokerFailure.noAnswer }
    sync.isSyncing = false
    let mapped = try fetched.outcome.get()

    reconcile()
    let connection = keptConnection ?? newID("bc_")
    do {
      try secrets.write(.flexToken(connection: connection), Data(token.utf8))
      try secrets.write(.flexQuery(connection: connection), Data(queryID.utf8))
    } catch {
      // Half a pair is no connection: both go, and the user can try again.
      forget(connection)
      restore()
      throw BrokerFailure.noAnswer
    }
    // This iPhone links one account. A connection it held before is let go, and one of its own still live
    // beside the one it joins is removed, so the account is not counted twice.
    let live = Set(liveStatements.map(\.connection))
    for other in Self.held(secrets) where other != connection {
      forget(other)
      if live.contains(other) { _ = try? store.apply(.removeBrokerConnection(other)) }
    }
    let written: Bool
    do {
      written = try await write(mapped, to: connection)
    } catch {
      written = false
    }
    guard started == epoch else { throw BrokerFailure.noAnswer }
    guard written else {
      forget(connection)
      restore()
      throw BrokerFailure.unreadable()
    }
    succeeded(mapped)
  }

  func refresh() async { await refresh(automatic: false) }

  func disconnect() async {
    epoch += 1
    for statement in liveStatements { _ = try? store.apply(.removeBrokerConnection(statement.connection)) }
    Self.forgetSecrets(secrets)
    prefs.setBrokerSync(nil)
    sync = BrokerSyncState()
  }

  // MARK: Beyond the protocol

  /// The app came to the front. A statement is fetched when this iPhone holds a token, the last one came
  /// in 12 hours ago or more, and nothing stands in the way that only the user can fix.
  func appBecameActive() async { await refresh(automatic: true) }

  /// The account is closing (sign-out, or the runtime going away): a fetch in the air writes nothing when
  /// it lands. The Keychain items and the remembered times are the account service's to forget.
  func shutDown() {
    closed = true
    epoch += 1
    if sync.isSyncing || sync.isWaiting {
      sync.isSyncing = false
      sync.isWaiting = false
    }
  }

  /// Forgets everything this iPhone keeps for a broker link: the Keychain items and the remembered times.
  /// For sign-out, where the account's data stays on the iPhone and its broker token must not.
  static func forgetDeviceData(secrets: any SecretStore, defaults: UserDefaults = .standard) {
    forgetSecrets(secrets)
    DevicePrefsStore(defaults: defaults).setBrokerSync(nil)
  }

  nonisolated static func forgetSecrets(_ secrets: any SecretStore) {
    for connection in held(secrets) {
      try? secrets.delete(.flexToken(connection: connection))
      try? secrets.delete(.flexQuery(connection: connection))
    }
  }

  /// Every connection this iPhone holds a token or a query id for. A Keychain that cannot be read just
  /// now holds none for the moment.
  nonisolated static func held(_ secrets: any SecretStore) -> [String] {
    var found: Set<String> = []
    for service in SecretItem.brokerServices { found.formUnion((try? secrets.accounts(service: service)) ?? []) }
    return found.sorted()
  }

  // MARK: Refreshing

  private func refresh(automatic: Bool) async {
    guard !closed, !sync.isSyncing else { return }
    reconcile()
    merge()
    // No token here: this iPhone shows what another one fetched, never refreshes it and never says why not.
    guard let holder = heldConnections()?.first else { return }
    let now = nowMs()
    if automatic {
      // A token, a query or an IP limit to put right: asking again cannot help, so nothing is asked on
      // its own until the user connects again, or asks.
      if sync.failure?.stops == true { return }
      if let last = prefs.brokerSync.lastSyncedMs, now >= last, now - last < Self.refreshAfterMs { return }
      // Inside the minute a tap waits its turn. Nobody is waiting for this one, so it lets the turn go.
      if fetchWaitMs(at: now) > 0 { return }
    }
    let kept: (token: String, queryID: String)
    switch credentials(holder) {
    case .values(let token, let queryID): kept = (token, queryID)
    case .locked: return
    case .missing:
      forget(holder)
      restore()
      return
    }

    let started = epoch
    sync.isSyncing = true
    let fetched = await fetch(token: kept.token, queryID: kept.queryID)
    guard started == epoch else { return }
    sync.isSyncing = false
    switch fetched.outcome {
    case .failure(let why):
      failed(why, polledMs: fetched.polledMs)
    case .success(let mapped):
      // The ledger may have moved while the report was on its way: a removal that arrived is final.
      reconcile()
      guard heldConnections()?.contains(holder) == true else { return }
      let connection = adopted(from: holder)
      let written: Bool
      do {
        written = try await write(mapped, to: connection)
      } catch {
        written = false
      }
      guard started == epoch else { return }
      // A statement the log refused is no sync: the screens went back to what the log holds, and the
      // time of the last statement stays as it was.
      if written { succeeded(mapped) } else { failed(.unreadable(), polledMs: fetched.polledMs) }
    }
  }

  /// What one fetch brought, and when it ended if it asked for the report itself.
  private struct Fetched {
    var outcome: Result<FlexImport.Mapped, BrokerFailure>
    /// Nil when it ended at the first request.
    var polledMs: Int64?
  }

  /// One fetch, never within a minute of the last one that asked for the report. A tap on Connect or
  /// Refresh that comes sooner sits the rest of the minute out here, and the screens say so. The bytes stay
  /// off the main actor: what crosses back is the mapped statement or a plain failure.
  private func fetch(token: String, queryID: String) async -> Fetched {
    let entered = epoch
    let wait = fetchWaitMs(at: nowMs())
    if wait > 0 {
      sync.isWaiting = true
      let slept: Bool
      do {
        try await sleep(.milliseconds(wait))
        slept = true
      } catch {
        slept = false
      }
      // Removed or signed out while it waited: the token is no longer this iPhone's to send.
      guard entered == epoch else { return Fetched(outcome: .failure(.noAnswer)) }
      sync.isWaiting = false
      guard slept else { return Fetched(outcome: .failure(.noAnswer)) }
    }
    let today = LocalClock.localDate(nowMs())
    let watch = PollWatch(transport)
    let client = FlexClient(transport: watch, sleep: sleep)
    let outcome = await Task.detached(priority: .userInitiated) {
      await FlexImport.load(client, token: token, queryID: queryID, today: today)
    }.value
    guard watch.askedForReport else { return Fetched(outcome: outcome) }
    let ended = nowMs()
    lastFetchMs = ended
    return Fetched(outcome: outcome, polledMs: ended)
  }

  /// How long until the next fetch may start. The last one that asked for the report is the latest this
  /// iPhone knows of: one in this run, the last statement that came in, or the last try that got that far.
  private func fetchWaitMs(at now: Int64) -> Int64 {
    let kept = prefs.brokerSync
    guard let last = [lastFetchMs, kept.lastSyncedMs, kept.polledMs].compactMap({ $0 }).max(), now >= last else { return 0 }
    return max(0, Self.fetchGapMs - (now - last))
  }

  /// Writes the statement, unless the ledger already shows this day, these positions and this cash, or a
  /// later day. True when it stands in the log, or nothing needed writing; false when the log refused it.
  private func write(_ mapped: FlexImport.Mapped, to connection: String) async throws(ActionError) -> Bool {
    if let shown = liveStatements.first(where: { $0.connection == connection }) {
      if mapped.asOf < shown.asOf { return true }
      if mapped.asOf == shown.asOf, mapped.base == shown.base, mapped.positions == shown.positions,
        mapped.cash == shown.cash
      {
        return true
      }
    }
    let statement = BrokerStatement(
      id: newID("bs_"), connection: connection, broker: Self.broker, label: BrokerCopy.name, asOf: mapped.asOf,
      base: mapped.base, positions: mapped.positions, cash: mapped.cash)
    if let confirming = store as? any ConfirmingLedgerStore {
      return try await confirming.applyConfirmed(.importBrokerStatement(statement))
    }
    try store.apply(.importBrokerStatement(statement))
    return true
  }

  private func succeeded(_ mapped: FlexImport.Mapped) {
    let now = nowMs()
    prefs.setBrokerSync(DevicePrefsStore.BrokerSync(lastSyncedMs: now, leftOut: mapped.leftOut > 0 ? mapped.leftOut : nil))
    sync = BrokerSyncState(
      isConnected: true, isSyncing: false, lastSynced: Self.date(now), failure: nil, leftOut: mapped.leftOut)
  }

  /// A failure never clears anything: the holdings stay, and so do the time of the last statement and what
  /// it left out. A fetch that asked for the report counts towards the minute.
  private func failed(_ why: BrokerFailure, polledMs: Int64?) {
    var kept = prefs.brokerSync
    kept.failure = why.name
    kept.missing = why.missing
    if let polledMs { kept.polledMs = polledMs }
    prefs.setBrokerSync(kept)
    sync.failure = why
  }

  // MARK: The connection

  /// The ledger's statements from this broker, removed ones included.
  private var statements: [BrokerStatement] {
    store.state.investments.standingStatements.filter { $0.broker == Self.broker }
  }

  private var liveStatements: [BrokerStatement] { statements.filter { !$0.removed } }

  /// The live connection every iPhone keeps: the one whose id sorts first, byte for byte. Every iPhone reads
  /// the same ledger, so they agree on it.
  private var keptConnection: String? {
    liveStatements.map(\.connection).min { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
  }

  /// The connections this iPhone holds a token for. Nil when the Keychain cannot be read just now.
  private func heldConnections() -> [String]? {
    (try? secrets.accounts(service: SecretItem.flexToken(connection: "").service))?.sorted()
  }

  /// Brings what this iPhone holds in line with the ledger. A connection removed here or on another
  /// device is gone for good, so its token goes too and this iPhone's next refresh cannot bring it back.
  private func reconcile() {
    let removed = Set(statements.filter(\.removed).map(\.connection))
    for connection in Self.held(secrets) where removed.contains(connection) { forget(connection) }
    restore()
  }

  /// One account linked twice, from two iPhones that each connected before they had the other's statement:
  /// this iPhone, holding the token for a live connection that is not the kept one, moves its two values
  /// to the kept one and removes its own, so the account counts once everywhere.
  private func merge() {
    guard let kept = keptConnection, let held = heldConnections() else { return }
    let live = Set(liveStatements.map(\.connection))
    for holder in held where holder != kept && live.contains(holder) {
      guard move(holder, to: kept) else { continue }
      _ = try? store.apply(.removeBrokerConnection(holder))
    }
  }

  /// The connection the statement belongs to. When the ledger keeps the account under another id than the
  /// one this iPhone connected under (another iPhone connected it first, or this iPhone's own statement
  /// never reached the log), this iPhone moves to it, and removes its own if that is still live.
  private func adopted(from holder: String) -> String {
    guard let kept = keptConnection, kept != holder, move(holder, to: kept) else { return holder }
    if liveStatements.contains(where: { $0.connection == holder }) {
      _ = try? store.apply(.removeBrokerConnection(holder))
    }
    return kept
  }

  /// Moves the two values this iPhone keeps under one connection to another. False when there are none
  /// to move, or the Keychain would not take them: nothing changes then.
  private func move(_ from: String, to: String) -> Bool {
    guard case .values(let token, let queryID) = credentials(from) else { return false }
    do {
      try secrets.write(.flexToken(connection: to), Data(token.utf8))
      try secrets.write(.flexQuery(connection: to), Data(queryID.utf8))
    } catch {
      forget(to)
      return false
    }
    forget(from)
    return true
  }

  private enum Kept {
    case values(token: String, queryID: String)
    /// One of the two is not there.
    case missing
    /// The Keychain cannot be read just now.
    case locked
  }

  private func credentials(_ connection: String) -> Kept {
    do {
      guard let token = try secrets.read(.flexToken(connection: connection)),
        let queryID = try secrets.read(.flexQuery(connection: connection)), !token.isEmpty, !queryID.isEmpty
      else { return .missing }
      return .values(token: String(decoding: token, as: UTF8.self), queryID: String(decoding: queryID, as: UTF8.self))
    } catch {
      return .locked
    }
  }

  private func forget(_ connection: String) {
    try? secrets.delete(.flexToken(connection: connection))
    try? secrets.delete(.flexQuery(connection: connection))
  }

  /// What the screens see, from what this iPhone holds. With no token there is nothing to say: no time, no
  /// failure, and nothing remembered. A Keychain that cannot be read just now says nothing and forgets
  /// nothing.
  private func restore() {
    var next = BrokerSyncState(isSyncing: sync.isSyncing, isWaiting: sync.isWaiting)
    if let held = heldConnections() {
      if held.isEmpty {
        // A query id with no token beside it is no use to anyone.
        if !Self.held(secrets).isEmpty { Self.forgetSecrets(secrets) }
        if prefs.brokerSync != DevicePrefsStore.BrokerSync() { prefs.setBrokerSync(nil) }
      } else {
        let kept = prefs.brokerSync
        next.isConnected = true
        next.lastSynced = kept.lastSyncedMs.map(Self.date)
        next.failure = kept.failure.flatMap { BrokerFailure(name: $0, missing: kept.missing) }
        next.leftOut = kept.leftOut ?? 0
      }
    }
    if next != sync { sync = next }
  }

  // MARK: Time and names

  private func nowMs() -> Int64 { Int64((clock().timeIntervalSince1970 * 1000).rounded(.down)) }

  private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

  /// A failure is remembered by the name of its case. An unreadable report's field is kept beside it.
  nonisolated static func name(_ failure: BrokerFailure) -> String { failure.name }

  nonisolated static func failure(named name: String) -> BrokerFailure? { BrokerFailure(name: name) }
}

/// The transport for one fetch: it passes every request on, and notes whether one asked for the report
/// itself. A fetch that ended at its first request used one of the broker's requests for the minute, so
/// the next may start at once; one that asked for the report may have used nine.
private final class PollWatch: FlexTransport {
  private let inner: any FlexTransport
  private let asked = Mutex(false)

  init(_ inner: any FlexTransport) { self.inner = inner }

  var askedForReport: Bool { asked.withLock { $0 } }

  func send(_ request: FlexRequest) async throws(FlexTransportError) -> FlexHTTPResponse {
    if request.endpoint == .getStatement { asked.withLock { $0 = true } }
    return try await inner.send(request)
  }
}
