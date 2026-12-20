import CoreJSON
import CoreMailbox
import CoreTemplate
import CoreTestSupport
import Foundation

/// One day in milliseconds, shared by the mailbox tests.
let day: Int64 = 86_400_000

enum SpecTemplates {
  static let mail = BundledTemplates.load(channel: .mail).templates
}

/// A store that can fail the way a phone does: the app dies while a message is being
/// parsed, a read of the state fails, a write is refused. Everything else goes to `base`.
actor FaultStore: MailboxPersistence {
  let base: any MailboxPersistence
  private var dieOnParse = false
  private(set) var victims: [String] = []
  private var stateReadsToFail = 0
  private var commitsToFail = 0

  init(_ base: any MailboxPersistence) { self.base = base }

  func armDieOnParse() { dieOnParse = true }
  func failStateReads(_ n: Int) { stateReadsToFail = n }
  func failCommits(_ n: Int) { commitsToFail = n }
  func calm() {
    dieOnParse = false
    stateReadsToFail = 0
    commitsToFail = 0
  }

  func loadState() async throws(MailboxPersistenceError) -> MailboxState {
    if stateReadsToFail > 0 {
      stateReadsToFail -= 1
      throw MailboxPersistenceError("read")
    }
    return try await base.loadState()
  }
  func commit(_ c: MailboxCommit) async throws(MailboxPersistenceError) {
    if commitsToFail > 0 {
      commitsToFail -= 1
      throw MailboxPersistenceError("write")
    }
    try await base.commit(c)
  }
  func markParsing(_ messageID: String) async throws(MailboxPersistenceError) {
    try await base.markParsing(messageID)
    if dieOnParse {
      // The mark is on disk; the process dies before the parse returns.
      dieOnParse = false
      victims.append(messageID)
      throw MailboxPersistenceError("died")
    }
  }
  func accounted(among ids: [String]) async throws(MailboxPersistenceError) -> Set<String> {
    try await base.accounted(among: ids)
  }
  func staged(limit: Int) async throws(MailboxPersistenceError) -> [ParsedMail] { try await base.staged(limit: limit) }
  func stagedCount() async throws(MailboxPersistenceError) -> Int { try await base.stagedCount() }
  func setAsideRecords() async throws(MailboxPersistenceError) -> [SetAsideRecord] { try await base.setAsideRecords() }
  func unreadableRecords() async throws(MailboxPersistenceError) -> [UnreadableRecord] { try await base.unreadableRecords() }
  func bankHealth() async throws(MailboxPersistenceError) -> [BankHealthRow] { try await base.bankHealth() }
  func senderAddresses() async throws(MailboxPersistenceError) -> [String] { try await base.senderAddresses() }
  func addSenderAddress(_ address: String) async throws(MailboxPersistenceError) { try await base.addSenderAddress(address) }
  func isParsing(_ messageID: String) async throws(MailboxPersistenceError) -> Bool { try await base.isParsing(messageID) }
  func clearParsing(_ messageID: String) async throws(MailboxPersistenceError) { try await base.clearParsing(messageID) }
  func strikes(messageID: String) async throws(MailboxPersistenceError) -> Int { try await base.strikes(messageID: messageID) }
  func pendingRetires() async throws(MailboxPersistenceError) -> [MailboxRetirePlan] { try await base.pendingRetires() }
  func heldRetires() async throws(MailboxPersistenceError) -> [MailboxRetirePlan] { try await base.heldRetires() }
  func pendingImports() async throws(MailboxPersistenceError) -> [PendingImport] { try await base.pendingImports() }
  func unparsedSenders() async throws(MailboxPersistenceError) -> [String: String] { try await base.unparsedSenders() }
  func loadReader() async throws(MailboxPersistenceError) -> MailReaderState? { try await base.loadReader() }
}

/// A phone: a rig whose engine can be restarted with the config it was made with,
/// over a store that can fail.
final class Phone: @unchecked Sendable {
  let rig: Rig
  let faults: FaultStore
  let config: MailboxEngineConfig
  var engine: MailboxEngine

  init(backend: Backend, config: @escaping (inout MailboxEngineConfig) -> Void = { _ in }) {
    var wrapped: FaultStore?
    rig = Rig(
      backend: backend, config: config,
      wrapStore: { base in
        let f = FaultStore(base)
        wrapped = f
        return f
      }, templates: SpecTemplates.mail)
    faults = wrapped!
    var c = MailboxEngineConfig(grantID: "00000000-0000-4000-8000-000000000001", buildTopic: nil)
    config(&c)
    self.config = c
    engine = rig.engine
  }

  /// A new process: a new engine and token cache over the same store and keychain.
  func restart() {
    let oauth = GoogleOAuthClient(
      config: GmailOAuthConfig(
        clientID: "synthetic-client.apps.googleusercontent.com", redirectScheme: "com.googleusercontent.apps.synthetic-client"),
      http: rig.gmail)
    let clock = rig.clock
    engine = MailboxEngine(
      config: config, oauth: oauth, tokens: RefreshingGmailTokenProvider(oauth: oauth, store: rig.keychain, clock: clock),
      gmailHTTP: rig.gmail, store: rig.store, ledger: rig.ledger, server: rig.server, stepUp: FakeStepUp(),
      categorizer: NoCategorizer(), templates: SpecTemplates.mail, clock: clock, random: CountingRandom(),
      readerKeys: rig.readerKeys, sleep: { ms in clock.advance(ms) })
  }

  func connect(days: Int, pastMail: MailboxPastMail = .read) async -> ConnectResult {
    let engine = self.engine
    let gmail = rig.gmail
    return await Task { await engine.connect(presenter: FakePresenter(gmail: gmail), backfillDays: days, pastMail: pastMail) }
      .value
  }

  /// Runs a cycle in its own task, as the app does, so a store that kills the cycle
  /// kills only that task.
  func cycle(_ trigger: MailboxTrigger, deadlineMs: Int64? = nil) async -> CycleReport {
    let engine = self.engine
    return await Task { await engine.runCycle(trigger: trigger, deadlineMs: deadlineMs) }.value
  }

  /// The state as the base store holds it, past any injected read fault.
  func state() async -> MailboxState { (try? await faults.base.loadState()) ?? MailboxState() }
}

extension MailboxIngestDraft {
  /// The parts of a draft two backends must agree on.
  var fingerprint: String {
    "\(messageID)|\(needsReview)|\(String(decoding: JSONWriter().bytes(.object(payload)), as: UTF8.self))"
  }
}
