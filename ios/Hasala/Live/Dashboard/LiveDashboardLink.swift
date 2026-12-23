import CorePrimitives
import CoreStore
import Foundation
import HasalaModels
import Observation

/// A ledger that can say whether it has been read. The live store is empty until it has, and an empty
/// ledger must not go out as if it were the owner's.
@MainActor
protocol DashboardLedger: AnyObject {
  var state: LedgerState { get }
  var loaded: Bool { get }
}

extension LiveLedgerStore: DashboardLedger {}

/// The live link to the owner's own dashboard. It sends the sorted transactions straight from this iPhone
/// to the one address the app was built with, and only once the owner has turned it on.
///
/// Every send holds everything and replaces the last one, so one that is lost, or that comes twice, does no
/// harm: the next one puts it right. Nothing here logs, and a failure is one of a few plain cases.
///
/// The dashboard remembers the first key it meets and takes no other. The key is therefore made once, before
/// the first send, and goes only after the dashboard has said that the copy is gone, or that another install
/// is linked there now. A send whose answer was lost may have been taken, a Keychain that cannot be read may
/// hold a key, and a sign-out deletes nothing there: none of them is a reason to make another key.
///
/// What this iPhone remembers between launches (`DevicePrefsStore.DashboardSync`) always leads on:
/// - on: written once the dashboard took a send. A failed send adds its failure and forgets what the last one
///   held, so the next one tries again.
/// - off, with a copy left behind: written before the delete goes out, so an app that closes in between still
///   offers the delete.
/// - nothing: the link was never turned on, the dashboard deleted its copy or is linked to another install, or
///   the account left. Also after a first send that failed: if only its answer was lost, turning the link on
///   again puts it right.
@MainActor
@Observable
final class LiveDashboardLink: DashboardLinking {
  private typealias Sync = DevicePrefsStore.DashboardSync

  /// Sorting a list changes the ledger again and again. What goes out on its own waits this long after the
  /// last try, or until Hasala leaves the screen.
  nonisolated static let gapMs: Int64 = 15 * 60 * 1000

  private(set) var link = DashboardLinkState()
  let host: String

  @ObservationIgnored private let ledger: any DashboardLedger
  @ObservationIgnored private let secrets: any SecretStore
  @ObservationIgnored private let prefs: DevicePrefsStore
  @ObservationIgnored private let transport: any DashboardTransport
  @ObservationIgnored private let clock: @MainActor () -> Date
  @ObservationIgnored private let newKey: @MainActor () throws -> String
  /// When the last send went out, in this run of the app.
  @ObservationIgnored private var triedMs: Int64?
  /// The send on its way. Its value is why it failed.
  @ObservationIgnored private var sending: Task<DashboardFailure?, Never>?
  /// The delete on its way, with its wait for a send to end.
  @ObservationIgnored private var deleting: Task<Void, Never>?
  /// Goes up when the link is turned off or the account closes, so the answer to a request still in the air
  /// changes nothing when it lands.
  @ObservationIgnored private var epoch = 0
  @ObservationIgnored private var closed = false

  /// `transport` and `secrets` are the only ways out of the app and into the Keychain, so a test that gives
  /// both touches neither the network nor the real Keychain.
  init(
    host: String, ledger: any DashboardLedger, secrets: any SecretStore, prefs: DevicePrefsStore,
    transport: any DashboardTransport, clock: @escaping @MainActor () -> Date = { Date() },
    newKey: @escaping @MainActor () throws -> String = LiveDashboardLink.randomKey
  ) {
    self.host = host
    self.ledger = ledger
    self.secrets = secrets
    self.prefs = prefs
    self.transport = transport
    self.clock = clock
    self.newKey = newKey
    link = Self.shown(kept)
  }

  /// The shape the dashboard asks for: 32 random bytes as base64url, 43 characters.
  static func randomKey() throws -> String { Base64.encodeURL(try SystemRandom().bytes(32)) }

  // MARK: DashboardLinking

  func turnOn() async throws {
    guard !closed, !link.isBusy else { throw DashboardFailure.noAnswer }
    guard !link.isOn else { return }
    if let why = await sendEverything() { throw why }
  }

  func sendNow() async {
    guard !closed, link.isOn, !link.isBusy else { return }
    _ = await sendEverything()
  }

  func turnOff() async {
    if let deleting { return await deleting.value }
    guard !closed else { return }
    epoch += 1
    guard link.isOn || link.leftBehind || sending != nil else {
      // A first send that was still being put together stops here. It left nothing anywhere.
      if link.isBusy { link.isBusy = false }
      return
    }
    // Remembered before anything else. Until the dashboard says otherwise, its copy is still there.
    var next = kept
    next.on = false
    next.leftBehind = true
    prefs.setDashboardSync(next)
    link.isOn = false
    link.isBusy = true

    let started = epoch
    // Read now: an erase that follows takes the key out of the Keychain before the delete goes out.
    let key = ownKey()
    let earlier = sending
    sending = nil
    let work = Task {
      // The dashboard does one thing after another, so a delete that goes out after the send has ended has
      // the last word. It goes out even if the account closes meanwhile: the owner asked for it.
      _ = await earlier?.value
      let why = await delete(key)
      guard started == epoch else { return }
      deleting = nil
      // If another install is linked there, its first send replaced what this one had sent, so nothing is left.
      if why == nil || why == .otherKey {
        try? secrets.delete(.dashboardKey)
        remember(Sync(host: host))
      }
      if let why { failed(why) }
    }
    deleting = work
    await work.value
  }

  // MARK: Beyond the protocol

  /// The ledger may have changed. It goes out when the link is on, it differs from what the dashboard took
  /// last, and the last try was 15 minutes ago or more. This returns at once: the work is in the task, and
  /// there is none when nothing is due.
  @discardableResult
  func ledgerChanged() -> Task<Void, Never>? {
    guard isDue else { return nil }
    return Task { await sendIfChanged() }
  }

  /// Hasala leaves the screen. What changed since the last send goes out now, whenever that was: the owner is
  /// done with the list, and the next chance may be days away. What is under way comes first, also a first
  /// send or a delete. The task is what iOS has to wait for, and there is none when nothing can go out.
  func leavesScreen() -> Task<Void, Never>? {
    guard link.isBusy || maySend else { return nil }
    return Task {
      repeat {
        // Until the answer is remembered: a request ends a little earlier, and nothing may go out in between.
        while link.isBusy { try? await Task.sleep(for: .milliseconds(100)) }
        await sendIfChanged(atOnce: true)
        // Another send can start while this list is put together. It comes first then, and may hold less.
      } while link.isBusy
    }
  }

  /// The account is closing (sign-out, or the runtime going away): a send in the air is stopped, and no
  /// answer changes anything any more. What this iPhone remembers is the account service's to forget.
  func shutDown() {
    closed = true
    epoch += 1
    sending?.cancel()
    sending = nil
    if link.isBusy { link.isBusy = false }
  }

  // MARK: Sending

  /// A send the owner asked for: everything, changed or not. Nil when the dashboard took it.
  private func sendEverything() async -> DashboardFailure? {
    let started = epoch
    link.isBusy = true
    let prepared = await prepare()
    // Turned off or signed out before it went out: nothing leaves.
    guard started == epoch else { return .noAnswer }
    switch prepared {
    case .success(let export): return await send(export)
    case .failure(let why): return failed(why)
    }
  }

  private func sendIfChanged(atOnce: Bool = false) async {
    let started = epoch
    guard case .success(let export) = await prepare(), started == epoch, atOnce ? maySend : isDue,
      export.digest != kept.digest
    else { return }
    _ = await send(export)
  }

  private var maySend: Bool { !closed && link.isOn && !link.isBusy && ledger.loaded }

  private var isDue: Bool {
    guard maySend else { return false }
    guard let last = triedMs ?? kept.lastSentMs else { return true }
    let now = nowMs()
    // A clock that was set back must not hold the next send up.
    return now < last || now - last >= Self.gapMs
  }

  private func send(_ export: Export) async -> DashboardFailure? {
    let started = epoch
    triedMs = nowMs()
    guard let key = ownKey() else { return failed(.locked) }
    // Until the dashboard says that it took this list, nobody knows which one it holds. Without a digest the
    // next send goes out even if the owner takes the change back, or the app is gone before the answer.
    if kept.digest != nil {
      var next = kept
      next.digest = nil
      prefs.setDashboardSync(next)
    }
    link.isBusy = true
    let transport = self.transport
    // A task of its own, so a screen that goes away does not stop the send.
    let task = Task { () -> DashboardFailure? in
      do throws(DashboardFailure) {
        try await transport.put(export.document, key: key)
        return nil
      } catch {
        return error
      }
    }
    sending = task
    let why = await task.value
    // Turned off or signed out while it was on its way: whatever the answer is, the link stays off.
    guard started == epoch else { return .noAnswer }
    sending = nil
    if let why { return failed(why) }
    remember(
      Sync(host: host, on: true, lastSentMs: nowMs(), digest: export.digest, sent: export.sent, waiting: export.waiting))
    return nil
  }

  private func delete(_ key: String?) async -> DashboardFailure? {
    guard let key else { return .locked }
    do {
      try await transport.delete(key: key)
      return nil
    } catch {
      return error
    }
  }

  // MARK: What is sent

  nonisolated private struct Export: Sendable {
    var document: Data
    /// SHA-256 of the document without its time.
    var digest: String
    var sent: Int
    var waiting: Int
  }

  /// The ledger as the dashboard reads it, put together and hashed off the main actor. A ledger that has not
  /// been read, or holds no sorted transaction, is nothing to send.
  private func prepare() async -> Result<Export, DashboardFailure> {
    guard ledger.loaded else { return .failure(.nothingToSend) }
    let state = ledger.state
    let now = clock()
    return await Task.detached(priority: .userInitiated) { () -> Result<Export, DashboardFailure> in
      let export = DashboardExport(state, sentAt: now)
      guard !export.transactions.isEmpty else { return .failure(.nothingToSend) }
      guard let document = try? export.encoded(), let content = try? export.content() else {
        return .failure(.notUnderstood)
      }
      return .success(
        Export(
          document: document, digest: Hex.encode(sha256(content)), sent: export.transactions.count, waiting: export.waiting))
    }.value
  }

  // MARK: The key

  /// The key the dashboard knows this iPhone by, made the first time one is needed. Nil when the Keychain
  /// cannot be read or written just now, which is not the same as a Keychain without a key.
  private func ownKey() -> String? {
    do {
      if let held = try secrets.read(.dashboardKey) { return String(decoding: held, as: UTF8.self) }
      let made = try newKey()
      try secrets.write(.dashboardKey, Data(made.utf8))
      return made
    } catch {
      return nil
    }
  }

  // MARK: What is remembered

  /// Nothing, when what is remembered was agreed to for another host: the owner turns the link on again,
  /// and sees where the transactions would go.
  private var kept: Sync {
    guard let sync = prefs.dashboardSync, sync.host == host else { return Sync(host: host) }
    return sync
  }

  private func remember(_ sync: Sync) {
    prefs.setDashboardSync(sync)
    link = Self.shown(sync)
  }

  /// What the dashboard took before stays on show. Its digest goes, so the next sync tries again even if
  /// nothing changes until then.
  @discardableResult
  private func failed(_ why: DashboardFailure) -> DashboardFailure {
    var next = kept
    next.failure = why.rawValue
    next.digest = nil
    remember(next)
    return why
  }

  private static func shown(_ sync: Sync) -> DashboardLinkState {
    DashboardLinkState(
      isOn: sync.on, lastSent: sync.lastSentMs.map(date), sent: sync.sent, waiting: sync.waiting,
      failure: sync.failure.flatMap(DashboardFailure.init(rawValue:)), leftBehind: sync.leftBehind)
  }

  // MARK: Time

  private func nowMs() -> Int64 { Int64((clock().timeIntervalSince1970 * 1000).rounded(.down)) }

  private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }
}
