import CorePrimitives
import CoreStore
import Foundation
import HasalaModels
import Synchronization
import Testing

@testable import Hasala

// The live link to the owner's dashboard, against fakes: a dashboard that keeps the rules of the real one, a
// Keychain in memory, a clock that moves only when a test moves it, and defaults of the test's own. Nothing
// here reaches the network or the real Keychain. Every shop, bank, amount and key is made up.
@MainActor
@Suite("Live dashboard link against a fake dashboard")
struct DashboardLinkTests {
  typealias Sync = DevicePrefsStore.DashboardSync

  // MARK: Fakes

  /// Stands in for the owner's dashboard and keeps its rules: the first key that sends is the one it takes
  /// from then on, a send replaces what it holds, and a delete removes both. With no key there, any may delete.
  ///
  /// It does as it is asked at once. The answer waits at the door, so a test can hold it back.
  nonisolated final class Dashboard: DashboardTransport {
    enum Asked: Sendable, Equatable {
      case put(Data, key: String)
      case delete(key: String)

      var key: String {
        switch self {
        case .put(_, let key), .delete(let key): key
        }
      }
    }

    enum Trouble: Sendable, Equatable {
      /// The request does not arrive, or is turned away. The dashboard does nothing.
      case refuses(DashboardFailure)
      /// The dashboard does as it is asked, and its answer is lost.
      case losesItsAnswer
    }

    private struct State {
      var key: String?
      var document: Data?
      var trouble: Trouble?
      var asked: [Asked] = []
      var stopped = 0
    }

    private let state = Mutex(State())
    let door = LiveBrokerConnectorTests.Door()

    var asked: [Asked] { state.withLock { $0.asked } }
    var key: String? { state.withLock { $0.key } }
    var document: Data? { state.withLock { $0.document } }
    /// Requests the iPhone gave up while their answer was at the door.
    var stopped: Int { state.withLock { $0.stopped } }

    func trouble(_ trouble: Trouble?) { state.withLock { $0.trouble = trouble } }

    /// The owner resets the link there. The figures stay.
    func forgetTheKey() { state.withLock { $0.key = nil } }

    func put(_ document: Data, key: String) async throws(DashboardFailure) { try await answer(.put(document, key: key)) }
    func delete(key: String) async throws(DashboardFailure) { try await answer(.delete(key: key)) }

    private func answer(_ request: Asked) async throws(DashboardFailure) {
      let refusal = state.withLock { s -> DashboardFailure? in
        s.asked.append(request)
        if case .refuses(let why) = s.trouble { return why }
        if let paired = s.key, paired != request.key { return .otherKey }
        switch request {
        case .put(let document, let key): (s.document, s.key) = (document, key)
        case .delete: (s.document, s.key) = (nil, nil)
        }
        return s.trouble == .losesItsAnswer ? .noAnswer : nil
      }
      await door.pass()
      if Task.isCancelled {
        state.withLock { $0.stopped += 1 }
        throw .noAnswer
      }
      if let refusal { throw refusal }
    }
  }

  /// A Keychain with nothing in it, that takes nothing.
  nonisolated struct TakesNothing: SecretStore {
    func read(_ item: SecretItem) throws(SecretStoreError) -> Data? { nil }
    func write(_ item: SecretItem, _ value: Data) throws(SecretStoreError) { throw .failed(status: -50) }
    func delete(_ item: SecretItem) throws(SecretStoreError) {}
    func accounts(service: String) throws(SecretStoreError) -> [String] { [] }
  }

  /// A ledger a test changes by hand.
  final class Ledger: DashboardLedger {
    private var held: LedgerState
    var loaded = true
    /// Runs when the ledger is read: the last step before a send is put together, off the main actor.
    var onRead: () -> Void = {}

    var state: LedgerState {
      get {
        onRead()
        return held
      }
      set { held = newValue }
    }

    init(_ state: LedgerState) { held = state }

    func add(_ id: TxnID, _ merchant: String = "Example Store", inReview: Bool = false) {
      state.txns.append(DashboardLinkTests.row(id, merchant, inReview: inReview))
    }
  }

  /// Keys in the shape the dashboard asks for, counted up so a test can name them.
  final class Keys {
    private(set) var made = 0

    func next() -> String {
      made += 1
      return DashboardLinkTests.key(made)
    }
  }

  /// One iPhone: its ledger, its Keychain, its defaults, and the dashboard it talks to.
  struct Rig {
    let suite: String
    let defaults: UserDefaults
    let ledger: Ledger
    let secrets = MemorySecretStore()
    let dashboard = Dashboard()
    let time = LiveBrokerConnectorTests.Time(ms: start)
    let keys = Keys()

    var prefs: DevicePrefsStore { DevicePrefsStore(defaults: defaults) }
    var remembered: Sync? { prefs.dashboardSync }
    /// The key in the Keychain.
    var key: String? { (try? secrets.read(.dashboardKey)).map { String(decoding: $0, as: UTF8.self) } }

    /// A launch of the app: a new link over the same ledger, Keychain and defaults.
    func launch(host: String = DashboardLinkTests.host) -> LiveDashboardLink {
      let (time, keys) = (time, keys)
      return LiveDashboardLink(
        host: host, ledger: ledger, secrets: secrets, prefs: prefs, transport: dashboard, clock: { time.date },
        newKey: { keys.next() })
    }

    /// A link that is on, after its first send.
    func turnedOn() async throws -> LiveDashboardLink {
      let c = launch()
      try await c.turnOn()
      return c
    }

    var export: DashboardExport { DashboardExport(ledger.state, sentAt: time.date) }

    /// What the iPhone remembers after a send that worked just now.
    func justSent() throws -> Sync {
      let export = export
      return Sync(
        host: DashboardLinkTests.host, on: true, lastSentMs: time.ms, digest: Hex.encode(sha256(try export.content())),
        sent: export.transactions.count, waiting: export.waiting)
    }

    /// Everything the defaults hold for this iPhone, as text.
    var kept: String {
      (defaults.persistentDomain(forName: suite) ?? [:]).map { key, value in
        "\(key)=" + ((value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)")
      }.sorted().joined(separator: "\n")
    }

    /// Nothing is left on either side, and the link is off.
    func nothingIsLeft(_ c: LiveDashboardLink, _ at: SourceLocation = #_sourceLocation) {
      #expect(dashboard.document == nil && dashboard.key == nil, sourceLocation: at)
      #expect(secrets.count == 0 && kept.isEmpty, sourceLocation: at)
      #expect(c.link == DashboardLinkState(), sourceLocation: at)
    }
  }

  nonisolated static let host = "dashboard.example.com"
  /// Sunday 20 December 2026, 14:00 in the UAE.
  nonisolated static let start: Int64 = 1_797_760_800_000

  nonisolated static func key(_ n: Int) -> String {
    let digits = String(n)
    return String(repeating: "k", count: 43 - digits.count) + digits
  }

  static func row(_ id: TxnID, _ merchant: String, inReview: Bool = false) -> Txn {
    Txn(
      id: id, merchant: merchant, amount: .aed(120_50), postedAt: LocalDateTime(2026, 12, 19, 12, 0), accountID: "card",
      categoryID: "groceries", needsReview: inReview)
  }

  /// Two sorted transactions, and one in Review.
  static func rig(_ name: String = #function, sorted: Bool = true) throws -> Rig {
    let suite = "dashboard.link.tests." + name.filter { $0.isLetter || $0.isNumber }
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    let ledger = Ledger(
      LedgerState(
        categories: [HasalaModels.Category(id: "groceries", name: "Groceries", bucket: .needs, glyph: .groceries)],
        accounts: [Account(id: "card", name: "Example Bank card", shortName: "Example Bank", kind: .credit, balance: .aed(0))],
        txns: [], plan: PlanState(income: .aed(0), payday: 28, startingSplit: [50, 30, 20], budgets: [:]),
        profile: ProfileInfo(displayName: "Test", email: "test@example.com"),
        mailbox: MailboxHealth(status: .working, lastEmail: "now", banks: "Example Bank")))
    if sorted {
      ledger.add("a", "Example Shop")
      ledger.add("b", "Example Pharmacy")
    }
    ledger.add("c", inReview: true)
    return Rig(suite: suite, defaults: defaults, ledger: ledger)
  }

  static func until(_ condition: () -> Bool) async throws { try await LiveBrokerConnectorTests.until(condition) }

  /// What a first send ended with. Nil when it worked.
  static func failure(_ c: LiveDashboardLink) async -> DashboardFailure? {
    do {
      try await c.turnOn()
      return nil
    } catch {
      return error as? DashboardFailure
    }
  }

  /// Whether something was still under way when Hasala stopped asking iOS for time.
  static func busyAtTheEnd(of leaving: Task<Void, Never>, _ c: LiveDashboardLink) -> Task<Bool, Never> {
    Task {
      await leaving.value
      return c.link.isBusy
    }
  }

  // MARK: Turning on

  @Test func nothingLeavesUntilItIsTurnedOn() async throws {
    let r = try Self.rig()
    let c = r.launch()
    #expect(c.link == DashboardLinkState() && c.host == Self.host)
    // Not even a task: a link that is off does no work after a run.
    #expect(c.ledgerChanged() == nil)
    await c.sendNow()
    await c.turnOff()
    #expect(r.dashboard.asked.isEmpty && r.keys.made == 0)
    r.nothingIsLeft(c)
  }

  @Test func turningOnSendsEverythingOnceAndStaysOn() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    #expect(try r.dashboard.asked == [.put(r.export.encoded(), key: Self.key(1))])
    #expect(r.key == Self.key(1) && r.secrets.count == 1)
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 2, waiting: 1))
    #expect(try r.remembered == r.justSent())
    // The next launch says the same, and turning on what is on sends nothing.
    let next = r.launch()
    #expect(next.link == c.link)
    try await next.turnOn()
    #expect(r.dashboard.asked.count == 1)
  }

  @Test(arguments: [DashboardFailure.noAnswer, .notAllowed, .otherKey, .notUnderstood, .dashboardFailed])
  func aFirstSendThatFailsLeavesTheLinkOff(_ why: DashboardFailure) async throws {
    let r = try Self.rig("firstSendFails" + why.rawValue)
    let c = r.launch()
    r.dashboard.trouble(.refuses(why))
    #expect(await Self.failure(c) == why)
    #expect(c.link == DashboardLinkState(failure: why))
    #expect(r.kept.isEmpty && r.launch().link == DashboardLinkState())
    #expect(c.ledgerChanged() == nil)
    // The key stays for the next try.
    r.dashboard.trouble(nil)
    #expect(await Self.failure(c) == nil)
    #expect(c.link.isOn && c.link.failure == nil)
    #expect(r.dashboard.asked.map(\.key) == [Self.key(1), Self.key(1)] && r.keys.made == 1)
  }

  @Test func aFirstSendWhoseAnswerWasLostIsPutRightByTheNext() async throws {
    let r = try Self.rig()
    r.dashboard.trouble(.losesItsAnswer)
    #expect(await Self.failure(r.launch()) == .noAnswer)
    // The dashboard took it, and takes no other key from now on. The iPhone cannot know, so the link is off.
    #expect(r.dashboard.key == Self.key(1) && r.dashboard.document != nil && r.kept.isEmpty)
    // The app closes. The next try goes out under the same key, so the dashboard takes it.
    r.dashboard.trouble(nil)
    let c = r.launch()
    #expect(await Self.failure(c) == nil)
    #expect(c.link.isOn && r.keys.made == 1)
  }

  @Test func withNothingSortedThereIsNothingToSend() async throws {
    let r = try Self.rig(sorted: false)
    let c = r.launch()
    #expect(await Self.failure(c) == .nothingToSend)
    #expect(c.link == DashboardLinkState(failure: .nothingToSend))
    #expect(r.dashboard.asked.isEmpty && r.secrets.count == 0 && r.kept.isEmpty)

    // The same for a link that is on: the owner is told, and what the dashboard holds is not replaced by nothing.
    r.ledger.add("a")
    try await c.turnOn()
    let held = r.dashboard.document
    r.ledger.state.txns = []
    r.time.pass(hours: 1)
    // On its own it says nothing.
    await c.ledgerChanged()?.value
    #expect(c.link.failure == nil)
    await c.sendNow()
    #expect(c.link.isOn && c.link.failure == .nothingToSend && c.link.sent == 1)
    #expect(r.dashboard.asked.count == 1 && r.dashboard.document == held)
  }

  @Test func aLedgerThatHasNotBeenReadIsNeverSent() async throws {
    let r = try Self.rig()
    r.ledger.loaded = false
    #expect(await Self.failure(r.launch()) == .nothingToSend)
    #expect(r.dashboard.asked.isEmpty && r.keys.made == 0)

    r.ledger.loaded = true
    _ = try await r.turnedOn()
    // The next launch, before the store has read the ledger.
    r.ledger.loaded = false
    r.ledger.add("d")
    r.time.pass(hours: 1)
    let c = r.launch()
    #expect(c.ledgerChanged() == nil)
    await c.sendNow()
    #expect(r.dashboard.asked.count == 1)
  }

  // MARK: Sending on its own

  @Test func aChangeGoesOutFifteenMinutesAfterTheLastSend() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d")
    r.time.pass(seconds: 15 * 60 - 1)
    #expect(c.ledgerChanged() == nil)
    r.time.pass(seconds: 1)
    // It returns before anything went out.
    let sending = try #require(c.ledgerChanged())
    #expect(r.dashboard.asked.count == 1)
    await sending.value
    #expect(try r.dashboard.asked.count == 2 && r.dashboard.document == r.export.encoded())
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 3, waiting: 1))
    #expect(try r.remembered == r.justSent())
  }

  @Test func aLedgerThatDidNotChangeIsNotSentAgain() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let before = c.link
    r.time.pass(hours: 5)
    await c.ledgerChanged()?.value
    #expect(r.dashboard.asked.count == 1 && c.link == before)
    // A row that waits in Review is not sent, but how many wait is.
    r.ledger.add("d", inReview: true)
    await c.ledgerChanged()?.value
    #expect(r.dashboard.asked.count == 2 && c.link.sent == 2 && c.link.waiting == 2)
  }

  @Test func aSendThatFailedOnItsOwnIsTriedAgainLater() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let sent = r.time.date
    r.ledger.add("d")
    r.time.pass(hours: 1)
    r.dashboard.trouble(.refuses(.noAnswer))
    await c.ledgerChanged()?.value
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: sent, sent: 2, waiting: 1, failure: .noAnswer))
    // The 15 minutes count from the try, not from the last send that worked.
    #expect(c.ledgerChanged() == nil)
    r.dashboard.trouble(nil)
    r.time.pass(seconds: 15 * 60)
    await c.ledgerChanged()?.value
    #expect(r.dashboard.asked.count == 3)
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 3, waiting: 1))
  }

  @Test(arguments: [DashboardFailure.noAnswer, .notAllowed, .otherKey, .notUnderstood, .dashboardFailed])
  func aFailedSendIsTriedAgainEvenIfNothingChanges(_ why: DashboardFailure) async throws {
    let r = try Self.rig("triedAgain" + why.rawValue)
    let c = try await r.turnedOn()
    r.time.pass(hours: 1)
    r.dashboard.trouble(.refuses(why))
    await c.sendNow()
    #expect(c.link.failure == why)
    r.dashboard.trouble(nil)
    r.time.pass(hours: 1)
    // Also by the next launch.
    let next = r.launch()
    await next.ledgerChanged()?.value
    #expect(next.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 2, waiting: 1))
    #expect(try r.dashboard.asked.count == 3 && r.remembered == r.justSent())
  }

  @Test func aChangeThatIsTakenBackAfterALostAnswerIsPutRight() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let right = r.dashboard.document
    r.ledger.add("d", "Example Mistake")
    r.time.pass(hours: 1)
    r.dashboard.trouble(.losesItsAnswer)
    await c.ledgerChanged()?.value
    #expect(c.link.failure == .noAnswer && r.dashboard.document != right)
    // The ledger is what the dashboard took last, as far as this iPhone knows. The dashboard holds another list.
    r.ledger.state.txns.removeLast()
    r.dashboard.trouble(nil)
    r.time.pass(hours: 1)
    await c.ledgerChanged()?.value
    #expect(try r.dashboard.document == r.export.encoded() && c.link.failure == nil && c.link.sent == 2)
  }

  @Test func aChangeThatIsTakenBackAfterTheAppWentAwayIsPutRight() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d", "Example Mistake")
    r.time.pass(hours: 1)
    r.dashboard.door.shut()
    let sending = try #require(c.ledgerChanged())
    try await Self.until { r.dashboard.door.waiting }
    // iOS closes the app before the answer. The next launch reads what was remembered up to here.
    let next = r.launch()
    r.ledger.state.txns.removeLast()
    #expect(next.link.isOn && next.link.failure == nil && next.link.sent == 2)
    c.shutDown()
    r.dashboard.door.open()
    await sending.value
    r.time.pass(hours: 1)
    await next.ledgerChanged()?.value
    #expect(try r.dashboard.document == r.export.encoded() && r.remembered == r.justSent())
  }

  @Test func whatHoldsNoSortedTransactionForAWhileIsSentAgain() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let txns = r.ledger.state.txns
    r.ledger.state.txns = []
    r.time.pass(hours: 1)
    await c.sendNow()
    #expect(c.link.failure == .nothingToSend)
    r.ledger.state.txns = txns
    await c.ledgerChanged()?.value
    #expect(c.link.failure == nil && r.dashboard.asked.count == 2)
  }

  // MARK: Leaving the screen

  @Test func whatChangedGoesOutWhenHasalaLeavesTheScreen() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.time.pass(seconds: 60)
    // Nothing changed: there is work to look, and nothing goes out.
    await c.leavesScreen()?.value
    #expect(r.dashboard.asked.count == 1)
    // One minute after the last send.
    r.ledger.add("d")
    #expect(c.ledgerChanged() == nil)
    await (try #require(c.leavesScreen())).value
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 3, waiting: 1))
    #expect(try r.dashboard.document == r.export.encoded() && r.remembered == r.justSent())
    // The 15 minutes count from it.
    r.ledger.add("e")
    r.time.pass(seconds: 15 * 60 - 1)
    #expect(c.ledgerChanged() == nil)
    r.time.pass(seconds: 1)
    await c.ledgerChanged()?.value
    #expect(r.dashboard.asked.count == 3 && c.link.sent == 4)
  }

  @Test func leavingTheScreenAsksForNothingWhenNothingMayGoOut() async throws {
    let r = try Self.rig()
    let c = r.launch()
    #expect(c.leavesScreen() == nil)
    try await c.turnOn()
    r.ledger.add("d")
    r.ledger.loaded = false
    #expect(c.leavesScreen() == nil)
    r.ledger.loaded = true
    // An empty list says nothing on its own.
    let txns = r.ledger.state.txns
    r.ledger.state.txns = []
    await c.leavesScreen()?.value
    #expect(c.link.failure == nil && r.dashboard.asked.count == 1)
    r.ledger.state.txns = txns
    c.shutDown()
    #expect(c.leavesScreen() == nil)
    let next = r.launch()
    await next.turnOff()
    #expect(next.leavesScreen() == nil)
    r.nothingIsLeft(next)
  }

  @Test func leavingTheScreenDuringASendWaitsForItAndSendsTheRest() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d")
    r.time.pass(hours: 1)
    r.dashboard.door.shut()
    let first = try #require(c.ledgerChanged())
    try await Self.until { r.dashboard.door.waiting }
    r.ledger.add("e")
    var reads = 0
    r.ledger.onRead = { reads += 1 }
    let last = try #require(c.leavesScreen())
    for _ in 0..<10 { await Task.yield() }
    // The next list is not put together before the first one has landed.
    #expect(reads == 0)
    r.dashboard.door.open()
    await last.value
    await first.value
    #expect(r.dashboard.asked.count == 3 && c.link.sent == 4 && !c.link.isBusy)
    #expect(try r.dashboard.document == r.export.encoded() && r.remembered == r.justSent())
  }

  @Test func leavingTheScreenRightAfterARunWaitsForItsSendAndSendsTheRest() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d")
    r.time.pass(hours: 1)
    r.dashboard.door.shut()
    // Both put a list together at the same time. The second one is longer, so the first is on its way by then.
    var reads = 0
    r.ledger.onRead = { [unowned ledger = r.ledger] in
      reads += 1
      if reads == 2 { for n in 0..<200 { ledger.add(TxnID("e\(n)")) } }
    }
    let first = try #require(c.ledgerChanged())
    let last = try #require(c.leavesScreen())
    let busyAtTheEnd = Self.busyAtTheEnd(of: last, c)
    try await Self.until { r.dashboard.door.waiting }
    try await Task.sleep(for: .milliseconds(200))
    // Never two at once: the dashboard keeps the one that comes last.
    #expect(r.dashboard.asked.count == 2)
    r.dashboard.door.open()
    #expect(await !busyAtTheEnd.value)
    await first.value
    #expect(r.dashboard.asked.count == 3 && c.link.sent == 203)
    #expect(try r.dashboard.document == r.export.encoded() && r.remembered == r.justSent())
  }

  @Test(arguments: [false, true])
  func leavingTheScreenWhileAListIsPutTogetherWaitsForItsSend(first: Bool) async throws {
    let r = try Self.rig()
    let c = first ? r.launch() : try await r.turnedOn()
    r.dashboard.door.shut()
    let sending = Task { if first { _ = await Self.failure(c) } else { await c.sendNow() } }
    // The owner tapped, and is gone before the request is on its way.
    while !c.link.isBusy { await Task.yield() }
    let busyAtTheEnd = Self.busyAtTheEnd(of: try #require(c.leavesScreen()), c)
    try await Self.until { r.dashboard.door.waiting }
    try await Task.sleep(for: .milliseconds(200))
    r.dashboard.door.open()
    #expect(await !busyAtTheEnd.value)
    await sending.value
    #expect(c.link.isOn && r.dashboard.asked.count == (first ? 1 : 2))
  }

  @Test func leavingTheScreenDuringADeleteWaitsForIt() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.door.shut()
    let off = Task { await c.turnOff() }
    try await Self.until { r.dashboard.door.waiting }
    let busyAtTheEnd = Self.busyAtTheEnd(of: try #require(c.leavesScreen()), c)
    try await Task.sleep(for: .milliseconds(200))
    r.dashboard.door.open()
    #expect(await !busyAtTheEnd.value)
    await off.value
    #expect(r.dashboard.asked.count == 2)
    r.nothingIsLeft(c)
  }

  @Test func leavingTheScreenDuringTheFirstSendWaitsForIt() async throws {
    let r = try Self.rig()
    let c = r.launch()
    r.dashboard.door.shut()
    let turningOn = Task { await Self.failure(c) }
    try await Self.until { r.dashboard.door.waiting }
    let last = try #require(c.leavesScreen())
    r.dashboard.door.open()
    await last.value
    #expect(await turningOn.value == nil)
    #expect(c.link.isOn && r.dashboard.asked.count == 1)
  }

  @Test func leavingTheScreenAfterALostFirstAnswerSendsNothingMore() async throws {
    let r = try Self.rig()
    let c = r.launch()
    r.dashboard.trouble(.losesItsAnswer)
    r.dashboard.door.shut()
    let turningOn = Task { await Self.failure(c) }
    try await Self.until { r.dashboard.door.waiting }
    let last = try #require(c.leavesScreen())
    r.dashboard.door.open()
    await last.value
    #expect(await turningOn.value == .noAnswer)
    // The link is off, and what is off sends nothing.
    #expect(!c.link.isOn && r.dashboard.asked.count == 1 && c.leavesScreen() == nil)
  }

  @Test func turningOffWhileHasalaLeavesTheScreenHasTheLastWord() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d")
    let last = try #require(c.leavesScreen())
    await c.turnOff()
    await last.value
    r.nothingIsLeft(c)
  }

  // MARK: The clock

  @Test func aRelaunchCountsFromTheLastSendAndAClockSetBackHoldsNothingUp() async throws {
    let r = try Self.rig()
    _ = try await r.turnedOn()
    r.ledger.add("d")
    r.time.pass(seconds: 60)
    #expect(r.launch().ledgerChanged() == nil)
    r.time.pass(hours: -24)
    await r.launch().ledgerChanged()?.value
    #expect(r.dashboard.asked.count == 2)
  }

  @Test func oneSendAtATime() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d")
    r.time.pass(hours: 1)
    r.dashboard.door.shut()
    // Two runs end close together: both look, one sends.
    let (first, second) = (try #require(c.ledgerChanged()), try #require(c.ledgerChanged()))
    try await Self.until { r.dashboard.door.waiting }
    #expect(c.link.isOn && c.link.isBusy)
    #expect(c.ledgerChanged() == nil)
    await c.sendNow()
    r.dashboard.door.open()
    await first.value
    await second.value
    #expect(r.dashboard.asked.count == 2 && !c.link.isBusy && c.link.sent == 3)
  }

  // MARK: Sending now

  @Test func sendingNowSendsWhatDidNotChangeToo() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.time.pass(seconds: 5)
    await c.sendNow()
    #expect(try r.dashboard.asked.count == 2 && r.dashboard.document == r.export.encoded())
    #expect(try c.link.lastSent == r.time.date && r.remembered == r.justSent())
  }

  @Test func aFailedSendSaysWhyAndLeavesTheLinkOn() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let before = c.link
    for why in [DashboardFailure.noAnswer, .notAllowed, .otherKey, .notUnderstood, .dashboardFailed] {
      r.time.pass(seconds: 5)
      r.dashboard.trouble(.refuses(why))
      await c.sendNow()
      var after = before
      after.failure = why
      #expect(c.link == after)
      // The next launch knows it too.
      #expect(r.launch().link == after)
    }
    // An answer that was lost leaves the last send as it was, and the next one puts it right.
    r.ledger.add("d")
    r.dashboard.trouble(.losesItsAnswer)
    await c.sendNow()
    #expect(c.link.failure == .noAnswer && c.link.lastSent == before.lastSent && c.link.sent == 2)
    r.dashboard.trouble(nil)
    r.time.pass(hours: 1)
    await c.ledgerChanged()?.value
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 3, waiting: 1))
    #expect(try r.keys.made == 1 && r.remembered == r.justSent())
  }

  // MARK: The key

  @Test func aKeychainThatCannotBeReadIsNoReasonForAnotherKey() async throws {
    let r = try Self.rig()
    r.secrets.locked = true
    #expect(await Self.failure(r.launch()) == .locked)
    #expect(r.dashboard.asked.isEmpty && r.keys.made == 0 && r.kept.isEmpty)

    r.secrets.locked = false
    let c = try await r.turnedOn()
    r.secrets.locked = true
    await c.sendNow()
    #expect(c.link.isOn && c.link.failure == .locked && r.dashboard.asked.count == 1)
    // The delete needs the key as well: the copy is still there, and the link is off all the same.
    await c.turnOff()
    #expect(!c.link.isOn && !c.link.isBusy && c.link.leftBehind && c.link.failure == .locked)
    r.secrets.locked = false
    #expect(r.key == Self.key(1) && r.keys.made == 1)
    await c.turnOff()
    r.nothingIsLeft(c)
  }

  @Test func aKeyThatCannotBeKeptIsNotSent() async throws {
    // Sent but not kept, it would pair the dashboard with a key nobody has.
    let r = try Self.rig()
    let c = LiveDashboardLink(
      host: Self.host, ledger: r.ledger, secrets: TakesNothing(), prefs: r.prefs, transport: r.dashboard,
      newKey: { Self.key(1) })
    #expect(await Self.failure(c) == .locked)
    #expect(r.dashboard.asked.isEmpty && !c.link.isOn)
  }

  @Test func aNewKeyIsThirtyTwoRandomBytes() throws {
    let keys = try (0..<40).map { _ in try LiveDashboardLink.randomKey() }
    #expect(Set(keys).count == keys.count)
    #expect(keys.allSatisfy { $0.wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil })
  }

  // MARK: Turning off

  @Test func turningOffDeletesTheCopyAndTheKey() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    await c.turnOff()
    #expect(r.dashboard.asked.last == .delete(key: Self.key(1)) && r.dashboard.asked.count == 2)
    r.nothingIsLeft(c)
    r.ledger.add("d")
    r.time.pass(hours: 1)
    #expect(c.ledgerChanged() == nil)
    // Once more there is nothing to delete, and the next time it is turned on it gets a key of its own.
    await c.turnOff()
    #expect(r.dashboard.asked.count == 2)
    try await c.turnOn()
    #expect(r.dashboard.key == Self.key(2) && r.key == Self.key(2))
  }

  @Test func aCopyThatCouldNotBeDeletedIsRemembered() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let sent = r.time.date
    r.dashboard.trouble(.refuses(.noAnswer))
    await c.turnOff()
    let left = DashboardLinkState(lastSent: sent, sent: 2, waiting: 1, failure: .noAnswer, leftBehind: true)
    #expect(c.link == left && r.key == Self.key(1))
    // The app closes. The next launch says so, sends nothing on its own, and tries again when asked.
    let next = r.launch()
    #expect(next.link == left)
    r.ledger.add("d")
    r.time.pass(hours: 1)
    #expect(next.ledgerChanged() == nil)
    await next.sendNow()
    #expect(r.dashboard.asked.count == 2)
    r.dashboard.trouble(.refuses(.dashboardFailed))
    await next.turnOff()
    #expect(next.link.leftBehind && next.link.failure == .dashboardFailed)
    r.dashboard.trouble(nil)
    await next.turnOff()
    r.nothingIsLeft(next)
  }

  @Test func aDeleteWhoseAnswerWasLostIsAskedForAgain() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.trouble(.losesItsAnswer)
    await c.turnOff()
    // The dashboard forgot everything. The iPhone cannot know, so it keeps the key.
    #expect(r.dashboard.document == nil && r.dashboard.key == nil)
    #expect(c.link.leftBehind && c.link.failure == .noAnswer && r.key == Self.key(1))
    r.dashboard.trouble(nil)
    await c.turnOff()
    r.nothingIsLeft(c)
  }

  @Test func turningOnAgainTakesOverTheCopyThatWasLeft() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.trouble(.refuses(.noAnswer))
    await c.turnOff()
    // A try that fails leaves it as it was: off, with a copy there.
    r.dashboard.trouble(.refuses(.notAllowed))
    #expect(await Self.failure(c) == .notAllowed)
    #expect(!c.link.isOn && c.link.leftBehind && c.link.failure == .notAllowed)
    #expect(r.launch().link == c.link)
    r.dashboard.trouble(nil)
    try await c.turnOn()
    #expect(c.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 2, waiting: 1))
    #expect(try r.keys.made == 1 && r.remembered == r.justSent())
  }

  @Test func turningOffDuringASendDeletesAfterIt() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.ledger.add("d")
    r.dashboard.door.shut()
    let sending = Task { await c.sendNow() }
    try await Self.until { r.dashboard.door.waiting }
    let off = Task { await c.turnOff() }
    try await Self.until { !c.link.isOn }
    // Off at once, and remembered as off with a copy there: the app may close now. The delete waits for the send.
    #expect(c.link.isBusy && r.remembered?.on == false && r.remembered?.leftBehind == true)
    #expect(r.dashboard.asked.count == 2)
    // Asked twice, it is one delete.
    let again = Task { await c.turnOff() }
    r.dashboard.door.open()
    await sending.value
    await off.value
    await again.value
    // The dashboard said yes to the send. That turned nothing on again.
    #expect(r.dashboard.asked.count == 3 && r.dashboard.asked.last == .delete(key: Self.key(1)))
    r.nothingIsLeft(c)
  }

  @Test func turningOffDuringTheFirstSendTakesItBack() async throws {
    let r = try Self.rig()
    let c = r.launch()
    r.dashboard.door.shut()
    let turningOn = Task { await Self.failure(c) }
    try await Self.until { r.dashboard.door.waiting }
    #expect(c.link == DashboardLinkState(isBusy: true))
    let off = Task { await c.turnOff() }
    try await Self.until { r.remembered?.leftBehind == true }
    r.dashboard.door.open()
    #expect(await turningOn.value == .noAnswer)
    await off.value
    #expect(r.dashboard.asked.count == 2)
    r.nothingIsLeft(c)
  }

  @Test func turningOffWhileTheFirstSendIsPutTogetherLeavesNothing() async throws {
    let r = try Self.rig()
    let c = r.launch()
    let turningOn = Task { await Self.failure(c) }
    while !c.link.isBusy { await Task.yield() }
    await c.turnOff()
    #expect(await turningOn.value == .noAnswer)
    // As a rule nothing went out. On a busy machine the send may have been quicker, and was taken back.
    #expect(r.dashboard.asked.isEmpty || r.dashboard.asked.last == .delete(key: Self.key(1)))
    r.nothingIsLeft(c)
  }

  // MARK: Closing the account

  @Test func closingTheAccountStopsASendAndChangesNothing() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    let before = try #require(r.remembered)
    r.ledger.add("d")
    r.time.pass(hours: 1)
    r.dashboard.door.shut()
    let sending = try #require(c.ledgerChanged())
    try await Self.until { r.dashboard.door.waiting }
    // Nobody knows which list is there until the answer comes.
    var unsure = before
    unsure.digest = nil
    #expect(r.remembered == unsure)
    c.shutDown()
    #expect(!c.link.isBusy)
    r.dashboard.door.open()
    await sending.value
    #expect(r.dashboard.stopped == 1 && r.remembered == unsure)
    // A closed link asks for nothing more.
    r.time.pass(hours: 1)
    #expect(c.ledgerChanged() == nil)
    await c.sendNow()
    await c.turnOff()
    #expect(await Self.failure(c) == .noAnswer)
    #expect(r.dashboard.asked.count == 2 && r.remembered == unsure)
    // The same account comes back: the change still waits to be sent, and goes out under the same key.
    let next = r.launch()
    await next.ledgerChanged()?.value
    #expect(next.link == DashboardLinkState(isOn: true, lastSent: r.time.date, sent: 3, waiting: 1) && r.keys.made == 1)
  }

  @Test func closingTheAccountBeforeASendWentOutSendsNothing() async throws {
    let r = try Self.rig()
    let c = r.launch()
    r.ledger.onRead = { c.shutDown() }
    #expect(await Self.failure(c) == .noAnswer)
    #expect(r.dashboard.asked.isEmpty && r.keys.made == 0)
    r.nothingIsLeft(c)

    // The same for a send on its own.
    r.ledger.onRead = {}
    let on = try await r.turnedOn()
    let before = r.remembered
    r.ledger.add("d")
    r.time.pass(hours: 1)
    r.ledger.onRead = { on.shutDown() }
    await on.ledgerChanged()?.value
    #expect(r.dashboard.asked.count == 1 && r.remembered == before)
  }

  @Test func signingOutDuringTheFirstSendLeavesTheLinkOffAndKeepsTheKey() async throws {
    let r = try Self.rig()
    let c = r.launch()
    r.dashboard.door.shut()
    let turningOn = Task { await Self.failure(c) }
    try await Self.until { r.dashboard.door.waiting }
    c.shutDown()
    r.prefs.forgetAccountData()
    r.dashboard.door.open()
    #expect(await turningOn.value == .noAnswer)
    #expect(r.kept.isEmpty)
    // The dashboard had taken it, and knows the key. Whoever signs in next starts with the link off, and can
    // still turn it on.
    #expect(r.dashboard.key == Self.key(1) && r.key == Self.key(1))
    let next = r.launch()
    #expect(next.link == DashboardLinkState())
    try await next.turnOn()
    #expect(next.link.isOn && r.keys.made == 1)
  }

  @Test func theDeleteGoesOutEvenIfTheAccountClosesMeanwhile() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.door.shut()
    let sending = Task { await c.sendNow() }
    try await Self.until { r.dashboard.door.waiting }
    let off = Task { await c.turnOff() }
    try await Self.until { !c.link.isOn }
    // An erase: the account closes, and the Keychain and the defaults are emptied.
    c.shutDown()
    r.secrets.removeAll()
    r.prefs.forgetAccountData()
    r.dashboard.door.open()
    await sending.value
    await off.value
    #expect(r.dashboard.asked.last == .delete(key: Self.key(1)) && r.keys.made == 1)
    #expect(r.dashboard.document == nil && r.dashboard.key == nil && r.secrets.count == 0 && r.kept.isEmpty)
  }

  @Test func aDeleteAnsweredAfterASignOutLeavesTheNextLinkAlone() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.door.shut()
    let off = Task { await c.turnOff() }
    try await Self.until { r.dashboard.door.waiting }
    c.shutDown()
    r.prefs.forgetAccountData()
    // Whoever signs in next turns the link on, and the dashboard takes that, before the first answer is here.
    let next = r.launch()
    let turningOn = Task { await Self.failure(next) }
    try await Self.until { r.dashboard.asked.count == 3 }
    r.dashboard.door.open()
    await off.value
    #expect(await turningOn.value == nil)
    // "It is deleted" was about the copy before. The key the dashboard knows now is still here.
    #expect(r.dashboard.key == Self.key(1) && r.key == Self.key(1) && r.keys.made == 1)
    #expect(next.link.isOn)
    #expect(try r.remembered == r.justSent())
  }

  // MARK: The app closed between two steps

  @Test func anAppThatClosedBeforeTheDeleteOffersItAgain() async throws {
    let r = try Self.rig()
    _ = try await r.turnedOn()
    var stopped = try r.justSent()
    stopped.on = false
    stopped.leftBehind = true
    r.prefs.setDashboardSync(stopped)
    let c = r.launch()
    #expect(!c.link.isOn && c.link.leftBehind && c.link.failure == nil)
    await c.turnOff()
    r.nothingIsLeft(c)

    // It closed after the delete, before it forgot that a copy was left: asking again is harmless.
    r.prefs.setDashboardSync(stopped)
    let next = r.launch()
    await next.turnOff()
    r.nothingIsLeft(next)
  }

  @Test func anotherIPhoneThatTookOverIsSaidPlainlyAndKeepsItsList() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    // The owner resets the link there and turns it on on another iPhone, whose first send replaces everything.
    let (theirs, theirKey) = (Data("another iPhone's list".utf8), Self.key(99))
    r.dashboard.forgetTheKey()
    try await r.dashboard.put(theirs, key: theirKey)
    await c.sendNow()
    #expect(c.link.isOn && c.link.failure == .otherKey)
    // Nothing of this iPhone's is there any more, so nothing is left to delete. It says why, and only once.
    await c.turnOff()
    #expect(c.link == DashboardLinkState(failure: .otherKey) && r.launch().link == DashboardLinkState())
    #expect(r.secrets.count == 0 && r.kept.isEmpty)
    #expect(r.dashboard.document == theirs && r.dashboard.key == theirKey)
  }

  @Test func aCopyLeftBehindIsGoneOnceAnotherIPhoneTookOver() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.trouble(.refuses(.noAnswer))
    await c.turnOff()
    #expect(c.link.leftBehind && c.link.failure == .noAnswer)
    r.dashboard.trouble(nil)
    r.dashboard.forgetTheKey()
    try await r.dashboard.put(Data("another iPhone's list".utf8), key: Self.key(99))
    let next = r.launch()
    await next.turnOff()
    #expect(next.link == DashboardLinkState(failure: .otherKey) && r.dashboard.key == Self.key(99))
  }

  @Test func aKeyThatIsGoneIsSaidPlainlyAndAResetLinksTheNextOne() async throws {
    // The defaults came over from another iPhone, and its Keychain did not.
    let r = try Self.rig()
    _ = try await r.turnedOn()
    r.secrets.removeAll()
    let c = r.launch()
    await c.sendNow()
    #expect(c.link.isOn && c.link.failure == .otherKey && r.dashboard.key == Self.key(1))
    // The owner resets the link there, as the message says.
    r.dashboard.forgetTheKey()
    await c.sendNow()
    #expect(try c.link.isOn && c.link.failure == nil && r.dashboard.document == r.export.encoded())
    #expect(r.dashboard.key == Self.key(2) && r.key == Self.key(2))
  }

  @Test func anotherAddressIsTurnedOnByItself() async throws {
    // A build with another address: what was agreed to was the first one.
    let r = try Self.rig()
    _ = try await r.turnedOn()
    r.ledger.add("d")
    r.time.pass(hours: 1)
    let other = r.launch(host: "other.example.com")
    #expect(other.link == DashboardLinkState() && other.ledgerChanged() == nil)
    await other.sendNow()
    #expect(r.dashboard.asked.count == 1)
    // A build with the first address finds it on.
    #expect(r.launch().link.isOn)
    try await other.turnOn()
    #expect(r.remembered?.host == "other.example.com" && r.launch().link == DashboardLinkState())
  }

  // MARK: What is kept, and where

  @Test func nothingOfATransactionAndNoKeyIsKeptOutsideTheKeychain() async throws {
    let r = try Self.rig()
    let c = try await r.turnedOn()
    r.dashboard.trouble(.refuses(.otherKey))
    await c.sendNow()
    #expect(r.kept.contains("lastSentMs") && r.kept.contains("otherKey"))
    for word in ["Example", "Groceries", "12050", "2026-12", Self.key(1)] { #expect(!r.kept.contains(word), "\(word)") }
    let failure = try #require(c.link.failure)
    let said = String(describing: failure) + String(reflecting: failure) + failure.message(host: "a host")
    for word in ["Example", "Groceries", Self.key(1), Self.host] { #expect(!said.contains(word), "\(word)") }
  }

  @Test func leavingTheAccountForgetsTheLink() async throws {
    let r = try Self.rig()
    _ = try await r.turnedOn()
    r.prefs.forgetAccountData()
    #expect(r.kept.isEmpty && r.launch().link == DashboardLinkState())
    // A link that is off and left nothing behind is nothing to remember, whatever else it says.
    r.prefs.setDashboardSync(Sync(host: Self.host, lastSentMs: 1, sent: 2, failure: "noAnswer"))
    #expect(r.kept.isEmpty)
  }

  // MARK: With the account service

  @Test func signingOutTurnsTheLinkOffAndKeepsTheKey() async throws {
    let server = MiniHasalad(invite: LiveAccountServiceTests.invite)
    let env = LiveAccountServiceTests.phone(server)
    let (account, _) = try await LiveAccountServiceTests.signUp(server, env)
    try env.secrets.store.write(.dashboardKey, Data(Self.key(1).utf8))
    let prefs = DevicePrefsStore()
    prefs.setDashboardSync(Sync(host: Self.host, on: true, lastSentMs: Self.start))
    await account.signOut()
    #expect(prefs.dashboardSync == nil)
    #expect(try env.secrets.store.read(.dashboardKey) == Data(Self.key(1).utf8))
  }
}

// Stands in for the network: answers for hosts under dashboard.invalid, by the host's first label. Each test
// uses a host of its own, so tests that run side by side do not see each other's requests.
//
//   status-N-…  status N, with a cookie and a body that names the address
//   moved-…     307 to another host, which asks for the same request again there
//   same-…      308 to another path on the same host
//   down-…      no connection, with an error that names the address
//   slow-…      never answers
nonisolated final class DashboardStub: URLProtocol, @unchecked Sendable {
  struct Seen: Sendable {
    var request: URLRequest
    var body: Data?
  }

  private static let seen = Mutex<[Seen]>([])

  static func requests(to host: String) -> [Seen] { seen.withLock { $0.filter { $0.request.url?.host() == host } } }

  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host()?.hasSuffix(".dashboard.invalid") == true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let request = self.request
    let body = Self.body(request)
    Self.seen.withLock { $0.append(Seen(request: request, body: body)) }
    let url = request.url!
    let host = url.host() ?? ""
    let label = host.split(separator: ".").first?.split(separator: "-").map(String.init) ?? []
    switch label.first {
    case "moved": redirect(307, to: URL(string: "https://stolen-\(host)/hasala.json")!)
    case "same": redirect(308, to: URL(string: "https://\(host)/elsewhere.json")!)
    case "down":
      client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: url]))
    case "slow": break
    default: answer(label.count > 1 ? Int(label[1]) ?? 204 : 204, url)
    }
  }

  override func stopLoading() {}

  /// URLSession hands a stub the body as a stream.
  private static func body(_ request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var out = Data()
    var piece = [UInt8](repeating: 0, count: 4096)
    while case let n = stream.read(&piece, maxLength: piece.count), n > 0 { out.append(contentsOf: piece[..<n]) }
    return out
  }

  private func answer(_ status: Int, _ url: URL) {
    let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Set-Cookie": "session=1"])!
    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
    if status != 204 { client?.urlProtocol(self, didLoad: Data("No: \(url)".utf8)) }
    client?.urlProtocolDidFinishLoading(self)
  }

  private func redirect(_ status: Int, to target: URL) {
    let r = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
    var next = request
    next.url = target
    client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: r)
    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Suite("The transport to the dashboard")
struct DashboardTransportTests {
  nonisolated static let key = DashboardLinkTests.key(1)
  nonisolated static let document = Data(#"{"format":"hasala.transactions"}"#.utf8)

  static func transport(_ label: String, scheme: String = "https") -> URLSessionDashboardTransport {
    URLSessionDashboardTransport(
      address: URL(string: "\(scheme)://\(label).dashboard.invalid")!, timeoutSeconds: 5, protocolClasses: [DashboardStub.self])
  }

  static func seen(_ label: String) -> [DashboardStub.Seen] { DashboardStub.requests(to: "\(label).dashboard.invalid") }

  static func put(_ t: URLSessionDashboardTransport) async -> DashboardFailure? {
    do {
      try await t.put(document, key: key)
      return nil
    } catch {
      return error
    }
  }

  static func delete(_ t: URLSessionDashboardTransport) async -> DashboardFailure? {
    do {
      try await t.delete(key: key)
      return nil
    } catch {
      return error
    }
  }

  @Test func aSendIsOnePutOfTheDocumentUnderTheKey() async throws {
    let t = Self.transport("ok-put")
    #expect(await Self.put(t) == nil)
    #expect(await Self.put(t) == nil)
    let seen = Self.seen("ok-put")
    #expect(seen.count == 2)
    for one in seen {
      #expect(one.request.httpMethod == "PUT")
      #expect(one.request.url?.absoluteString == "https://ok-put.dashboard.invalid/hasala.json")
      #expect(one.request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.key)")
      #expect(one.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
      #expect(one.request.value(forHTTPHeaderField: "User-Agent") == "Hasala")
      #expect(one.request.value(forHTTPHeaderField: "Accept-Language") == "en")
      // The first answer set a cookie. It is not kept, so the second request carries none.
      #expect(one.request.value(forHTTPHeaderField: "Cookie") == nil)
      #expect(one.body == Self.document)
    }
  }

  @Test func aDeleteCarriesTheKeyAndNothingElse() async throws {
    #expect(await Self.delete(Self.transport("ok-delete")) == nil)
    let seen = Self.seen("ok-delete")
    #expect(seen.map(\.request.httpMethod) == ["DELETE"])
    let request = try #require(seen.first?.request)
    #expect(request.url?.absoluteString == "https://ok-delete.dashboard.invalid/hasala.json")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.key)")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
    #expect(seen.first?.body?.isEmpty != false)
  }

  @Test func theRequestAsItIsBuilt() throws {
    // With or without the slash, the address is a host and the app adds the path.
    for address in ["https://dashboard.example.com", "https://dashboard.example.com/"] {
      let t = URLSessionDashboardTransport(address: URL(string: address)!)
      let put = try #require(t.urlRequest("PUT", key: Self.key, document: Self.document))
      #expect(put.url?.absoluteString == "https://dashboard.example.com/hasala.json")
      #expect(put.httpBody == Self.document && !put.httpShouldHandleCookies)
      #expect(put.cachePolicy == .reloadIgnoringLocalCacheData)
      let fields = ["User-Agent": "Hasala", "Accept-Language": "en", "Authorization": "Bearer \(Self.key)"]
      #expect(put.allHTTPHeaderFields == fields.merging(["Content-Type": "application/json"]) { a, _ in a })
      let delete = try #require(t.urlRequest("DELETE", key: Self.key))
      #expect(delete.httpBody == nil && delete.allHTTPHeaderFields == fields)
    }
  }

  nonisolated static let statuses: [(Int, DashboardFailure?)] = [
    (204, nil), (401, .notAllowed), (403, .notAllowed), (409, .otherKey), (400, .notUnderstood), (404, .notUnderstood),
    (405, .notUnderstood), (413, .notUnderstood), (415, .notUnderstood), (422, .notUnderstood), (429, .dashboardFailed),
    (500, .dashboardFailed), (502, .dashboardFailed), (503, .dashboardFailed),
    // A page where the empty answer should be is not the dashboard's yes.
    (200, .dashboardFailed), (201, .dashboardFailed),
  ]

  @Test(arguments: statuses)
  func everyStatusMeansOneThing(_ status: Int, _ failure: DashboardFailure?) async {
    #expect(await Self.put(Self.transport("status-\(status)-put")) == failure)
    #expect(await Self.delete(Self.transport("status-\(status)-delete")) == failure)
  }

  @Test(arguments: ["moved", "same"])
  func aRedirectIsNotFollowed(_ kind: String) async {
    #expect(await Self.put(Self.transport("\(kind)-put")) == .dashboardFailed)
    #expect(await Self.delete(Self.transport("\(kind)-delete")) == .dashboardFailed)
    for label in ["\(kind)-put", "\(kind)-delete"] {
      #expect(Self.seen(label).count == 1 && Self.seen("stolen-" + label).isEmpty)
    }
  }

  @Test func theDelegateRefusesARedirect() async throws {
    let from = URL(string: "https://dashboard.example.com/hasala.json")!
    let to = URL(string: "https://elsewhere.invalid/hasala.json")!
    let r = HTTPURLResponse(url: from, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": to.absoluteString])!
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: from)
    let next: URLRequest? = await withCheckedContinuation { c in
      DashboardRefuseRedirects().urlSession(session, task: task, willPerformHTTPRedirection: r, newRequest: URLRequest(url: to)) {
        c.resume(returning: $0)
      }
    }
    #expect(next == nil)
  }

  @Test func anAddressThatIsNotHTTPSSendsNothing() async {
    let t = Self.transport("ok-plain", scheme: "http")
    #expect(t.urlRequest("PUT", key: Self.key, document: Self.document) == nil)
    #expect(await Self.put(t) == .noAnswer)
    #expect(await Self.delete(t) == .noAnswer)
    #expect(Self.seen("ok-plain").isEmpty)
  }

  @Test func noConnectionIsNoAnswerAndSaysNothingOfTheRequest() async throws {
    let failure = try #require(await Self.put(Self.transport("down-put")))
    #expect(failure == .noAnswer)
    #expect(await Self.delete(Self.transport("down-delete")) == .noAnswer)
    let said = String(describing: failure) + String(reflecting: failure) + failure.localizedDescription
    for word in [Self.key, "dashboard.invalid", "https", "hasala.json"] { #expect(!said.contains(word), "\(word)") }
  }

  @Test func aRequestThatIsGivenUpIsNoAnswer() async throws {
    let t = Self.transport("slow-put")
    let sending = Task { await Self.put(t) }
    try await DashboardLinkTests.until { !Self.seen("slow-put").isEmpty }
    sending.cancel()
    #expect(await sending.value == .noAnswer)
  }

  @Test func theSessionKeepsNothingAndDoesNotWait() {
    let c = URLSessionDashboardTransport(address: URL(string: "https://dashboard.example.com")!).session.configuration
    #expect(c.httpCookieStorage == nil && !c.httpShouldSetCookies && c.httpCookieAcceptPolicy == .never)
    #expect(c.urlCache == nil && c.urlCredentialStorage == nil && c.requestCachePolicy == .reloadIgnoringLocalCacheData)
    #expect(c.timeoutIntervalForRequest == 30)
    #expect(!c.waitsForConnectivity)
  }
}
