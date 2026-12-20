import CoreBrokers
import CoreDomain
import enum CoreReplay.Grammar
import CoreStore
import CoreTime
import CryptoKit
import Foundation
import HasalaMocks
import HasalaModels
import Observation
import Synchronization
import Testing

@testable import Hasala

// The live Interactive Brokers link, against fakes: a broker that answers from a script, a Keychain in
// memory, a clock that moves only when a test or a wait moves it, and defaults of the test's own. Nothing
// here reaches the network or the real Keychain. Every account, holder, token, query id, position and
// amount is made up.
@MainActor
@Suite("Live broker connector against fakes")
struct LiveBrokerConnectorTests {
  // MARK: Fakes

  /// The time. It moves only when a test moves it, or when something waits: a wait takes no time here, it
  /// is noted and the clock moves by it.
  nonisolated final class Time: Sendable {
    private let state: Mutex<(ms: Int64, waits: [Int64])>

    init(ms: Int64) { state = Mutex((ms, [])) }

    var ms: Int64 { state.withLock { $0.ms } }
    var date: Date { LiveBrokerConnectorTests.date(ms) }
    /// Every wait so far, in milliseconds.
    var waits: [Int64] { state.withLock { $0.waits } }

    func pass(hours: Int64 = 0, seconds: Int64 = 0) {
      state.withLock { $0.ms += hours * 3_600_000 + seconds * 1_000 }
    }

    func wait(_ d: Duration) {
      let ms = d.components.seconds * 1_000 + d.components.attoseconds / 1_000_000_000_000_000
      state.withLock {
        $0.ms += ms
        $0.waits.append(ms)
      }
    }
  }

  /// Holds the broker's answers back until a test lets them through.
  nonisolated final class Door: Sendable {
    private let state = Mutex<(shut: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    var waiting: Bool { state.withLock { !$0.waiters.isEmpty } }

    func shut() { state.withLock { $0.shut = true } }

    func pass() async {
      await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
        let go = state.withLock { s -> Bool in
          if !s.shut { return true }
          s.waiters.append(k)
          return false
        }
        if go { k.resume() }
      }
    }

    func open() {
      let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
        s.shut = false
        defer { s.waiters = [] }
        return s.waiters
      }
      for k in waiters { k.resume() }
    }
  }

  /// Stands in for the broker's two endpoints. It answers from a script and keeps what it was asked.
  nonisolated final class Broker: FlexTransport {
    enum Answer: Sendable {
      case body(Data)
      case status(Int)
      /// No answer at all.
      case down
    }

    struct Asked: Sendable, Equatable {
      var endpoint: FlexRequest.Endpoint
      var token: String
      var query: String
      var atMs: Int64
      var onMain: Bool
    }

    private struct Script {
      var send: Answer
      var get: [Answer]
      var asked: [Asked] = []
    }

    private let script: Mutex<Script>
    private let time: Time
    let door = Door()

    init(time: Time) {
      self.time = time
      script = Mutex(Script(send: .body(Flex.accepted()), get: [.body(Flex.report())]))
    }

    var asked: [Asked] { script.withLock { $0.asked } }
    /// When each fetch began.
    var began: [Int64] { asked.filter { $0.endpoint == .sendRequest }.map(\.atMs) }

    /// What the broker says from now on. Each ask for the report takes the next answer; the last one stands.
    func answer(send: Answer = .body(Flex.accepted()), get: [Answer] = []) {
      script.withLock {
        $0.send = send
        $0.get = get
      }
    }

    func answer(report: Data) { answer(get: [.body(report)]) }

    func send(_ request: FlexRequest) async throws(FlexTransportError) -> FlexHTTPResponse {
      let now = time.ms
      script.withLock {
        $0.asked.append(
          Asked(endpoint: request.endpoint, token: request.token, query: request.query, atMs: now, onMain: Thread.isMainThread))
      }
      await door.pass()
      let answer = script.withLock { s -> Answer in
        switch request.endpoint {
        case .sendRequest:
          return s.send
        case .getStatement:
          guard let next = s.get.first else { return .down }
          if s.get.count > 1 { s.get.removeFirst() }
          return next
        }
      }
      switch answer {
      case .body(let data): return FlexHTTPResponse(status: 200, body: data)
      case .status(let code): return FlexHTTPResponse(status: code)
      case .down: throw .failed
      }
    }
  }

  /// Invented Flex replies. What a real report names and Hasala never keeps is in `named`.
  nonisolated enum Flex {
    static let token = "222222222222222222222222"
    static let queryID = "1234567"
    static let reference = "9876543210"
    static let account = "U0000000"
    static let alias = "Sample alias"
    static let holder = "Maya Example"
    static let email = "maya@example.test"
    static let street = "1 Example Street"
    static let named = [account, alias, holder, email, street]

    struct Row: Sendable {
      var conid: String
      var symbol: String
      var name: String
      var category = "STK"
      var sub: String?
      var exchange: String? = "NASDAQ"
      var currency = "USD"
      var rate: String? = "1"
      var units: String
      var price: String
      var multiplier = "1"
      var cost: String
    }

    /// Friday's close: three holdings, a position of nothing, and a currency pair the broker files under
    /// cash. Neither of the last two is a holding.
    static let friday: [Row] = [
      Row(conid: "700001", symbol: "NVDA", name: "NVIDIA CORP", units: "45", price: "168", cost: "5445"),
      Row(conid: "700002", symbol: "AAPL", name: "APPLE INC", units: "30", price: "246", cost: "5850"),
      Row(
        conid: "700003", symbol: "VOO", name: "VANGUARD S&P 500 ETF", sub: "ETF", exchange: "ARCA", units: "9", price: "604",
        cost: "4932"),
      Row(conid: "700008", symbol: "EXM", name: "EXAMPLE CORP", units: "0", price: "12.5", cost: "0"),
      Row(
        conid: "700009", symbol: "EUR.USD", name: "EUR.USD", category: "CASH", exchange: "IDEALFX", units: "1000",
        price: "1.08", cost: "1070"),
    ]
    static let fridayCash = [("AED", "1086.64"), ("GBP", "0")]

    /// What Friday's report is as a statement.
    static let holdings: [BrokerPosition] = [
      BrokerPosition(
        key: "700001", symbol: "NVDA", name: "NVIDIA CORP", market: "NASDAQ", asset: "stock", currency: "USD",
        unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 5_445_00),
      BrokerPosition(
        key: "700002", symbol: "AAPL", name: "APPLE INC", market: "NASDAQ", asset: "stock", currency: "USD",
        unitsMicro: 30_000_000, priceMicro: 246_000_000, costMinor: 5_850_00),
      BrokerPosition(
        key: "700003", symbol: "VOO", name: "VANGUARD S&P 500 ETF", market: "ARCA", asset: "fund", currency: "USD",
        unitsMicro: 9_000_000, priceMicro: 604_000_000, costMinor: 4_932_00),
    ]
    static let balances = [BrokerCash(currency: "AED", amountMinor: 1_086_64)]

    static let futures: [Row] = [
      Row(
        conid: "700020", symbol: "ESZ6", name: "ES DEC26", category: "FUT", exchange: "CME", units: "2", price: "5800",
        multiplier: "50", cost: "580000"),
      Row(
        conid: "700021", symbol: "NQZ6", name: "NQ DEC26", category: "FUT", exchange: "CME", units: "-1", price: "20500",
        multiplier: "20", cost: "-410000"),
    ]

    static func accepted() -> Data {
      Data(
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <FlexStatementResponse timestamp="10 October, 2026 05:40 AM EDT">
        <Status>Success</Status>
        <ReferenceCode>\(reference)</ReferenceCode>
        <url>https://elsewhere.invalid/AccountManagement/FlexWebService/GetStatement</url>
        </FlexStatementResponse>
        """.utf8)
    }

    /// A refusal. Its message names the account, as the broker's own might.
    static func refused(_ code: Int) -> Data {
      Data(
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <FlexStatementResponse timestamp="10 October, 2026 05:40 AM EDT">
        <Status>Fail</Status>
        <ErrorCode>\(code)</ErrorCode>
        <ErrorMessage>The statement for \(account) could not be made.</ErrorMessage>
        </FlexStatementResponse>
        """.utf8)
    }

    static func escaped(_ s: String) -> String {
      s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func element(_ name: String, _ attributes: [(String, String)], closed: Bool = true) -> String {
      "<\(name) " + attributes.map { "\($0.0)=\"\(escaped($0.1))\"" }.joined(separator: " ") + (closed ? " />\n" : ">\n")
    }

    static func position(_ r: Row, day: String) -> String {
      var a = [("accountId", account), ("acctAlias", alias), ("currency", r.currency)]
      if let rate = r.rate { a.append(("fxRateToBase", rate)) }
      a.append(("assetCategory", r.category))
      if let sub = r.sub { a.append(("subCategory", sub)) }
      a += [("symbol", r.symbol), ("description", r.name), ("conid", r.conid)]
      if let exchange = r.exchange { a.append(("listingExchange", exchange)) }
      a += [
        ("multiplier", r.multiplier), ("reportDate", day), ("position", r.units), ("markPrice", r.price),
        ("costBasisMoney", r.cost), ("levelOfDetail", "SUMMARY"),
      ]
      return element("OpenPosition", a)
    }

    /// An Activity Flex report for one account, as the broker sends it: the account and its holder are
    /// named on the statement, in the account information and on every row.
    static func report(
      day: String = "20261009", base: String = "USD", rows: [Row] = friday, cash: [(String, String)] = fridayCash
    ) -> Data {
      var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<FlexQueryResponse queryName=\"Hasala\" type=\"AF\">\n"
      out += "<FlexStatements count=\"1\">\n"
      out += element(
        "FlexStatement",
        [("accountId", account), ("fromDate", day), ("toDate", day), ("period", "LastBusinessDay"), ("whenGenerated", "\(day);034512")],
        closed: false)
      out += element(
        "AccountInformation",
        [
          ("accountId", account), ("acctAlias", alias), ("currency", base), ("name", holder), ("primaryEmail", email),
          ("street", street),
        ])
      out += "<CashReport>\n"
      for (currency, ending) in cash {
        out += element(
          "CashReportCurrency",
          [
            ("accountId", account), ("acctAlias", alias), ("currency", currency), ("levelOfDetail", "Currency"),
            ("fromDate", day), ("toDate", day), ("endingCash", ending),
          ])
      }
      out += "</CashReport>\n<OpenPositions>\n"
      for row in rows { out += position(row, day: day) }
      out += "</OpenPositions>\n</FlexStatement>\n</FlexStatements>\n</FlexQueryResponse>\n"
      return Data(out.utf8)
    }

    /// Friday's report from a query that leaves one field of its positions out.
    static func report(without attribute: String) -> Data {
      let text = String(decoding: report(), as: UTF8.self)
      return Data(text.replacingOccurrences(of: " \(attribute)=\"[^\"]*\"", with: "", options: .regularExpression).utf8)
    }
  }

  /// The ledger, with a note of every edit it was asked for.
  @Observable
  final class Ledger: HasalaModels.LedgerStore, ConfirmingLedgerStore {
    let inner: InMemoryLedger
    private(set) var edits: [LedgerEdit] = []
    /// Refuses a statement, as a store that could not take it would.
    @ObservationIgnored var refuses = false
    /// Takes a statement and then loses it, as the live store does when the op author refuses what its
    /// patch showed: the edit is taken back and the write reports that it failed.
    @ObservationIgnored var dropsWrites = false
    @ObservationIgnored private(set) var dropped: [LedgerEdit] = []

    init(_ state: LedgerState) { inner = InMemoryLedger(state: state) }

    var state: LedgerState { inner.state }
    var now: LocalDateTime { inner.now }
    var revision: Int { inner.revision }

    @discardableResult
    func apply(_ edit: LedgerEdit) throws(ActionError) -> UndoToken? {
      if refuses, case .importBrokerStatement = edit { throw .refused("refused by the test") }
      edits.append(edit)
      return try inner.apply(edit)
    }

    func applyConfirmed(_ edit: LedgerEdit) async throws(ActionError) -> Bool {
      guard dropsWrites else {
        try apply(edit)
        return true
      }
      dropped.append(edit)
      return false
    }

    func undo(_ token: UndoToken) { inner.undo(token) }

    var imported: [BrokerStatement] {
      edits.compactMap { if case .importBrokerStatement(let s) = $0 { s } else { nil } }
    }
    var removed: [String] {
      edits.compactMap { if case .removeBrokerConnection(let c) = $0 { c } else { nil } }
    }
    var statements: [BrokerStatement] { state.investments.statements }
    var live: [BrokerStatement] { state.investments.liveStatements }
  }

  /// Ids in the shape the author mints, counted up so a test can name them.
  final class IDs {
    private(set) var minted: Int

    /// `start` sets where the count begins, so two iPhones mint ids of their own.
    init(from start: Int = 0) { minted = start }

    func next(_ prefix: String) -> String {
      minted += 1
      return Self.id(prefix, minted)
    }

    static func id(_ prefix: String, _ n: Int) -> String {
      let digits = String(n)
      return prefix + String(repeating: "0", count: 32 - digits.count) + digits
    }
  }

  /// One iPhone: its ledger, its Keychain, its defaults, and the broker it talks to.
  struct Rig {
    let suite: String
    let defaults: UserDefaults
    let ledger: Ledger
    let secrets = MemorySecretStore()
    let broker: Broker
    let time: Time
    var ids = IDs()

    var prefs: DevicePrefsStore { DevicePrefsStore(defaults: defaults) }
    var remembered: DevicePrefsStore.BrokerSync { prefs.brokerSync }

    /// A launch of the app: a new connector over the same ledger, Keychain and defaults.
    func connector() -> LiveBrokerConnector {
      let (time, ids) = (time, ids)
      return LiveBrokerConnector(
        store: ledger, secrets: secrets, prefs: prefs, transport: broker, clock: { time.date }, sleep: { time.wait($0) },
        newID: { ids.next($0) })
    }

    @discardableResult
    func connected() async throws -> LiveBrokerConnector {
      let c = connector()
      try await c.connect(queryID: Flex.queryID, token: Flex.token)
      return c
    }

    /// Everything the defaults hold for this iPhone, as text.
    var kept: String {
      (defaults.persistentDomain(forName: suite) ?? [:]).map { key, value in
        "\(key)=" + ((value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)")
      }.sorted().joined(separator: "\n")
    }

    /// Nothing is kept anywhere: no value in the Keychain, nothing remembered, nothing written.
    func keptNothing(_ c: LiveBrokerConnector, _ note: Comment? = nil, _ at: SourceLocation = #_sourceLocation) {
      #expect(secrets.count == 0, note, sourceLocation: at)
      #expect(ledger.edits.isEmpty, note, sourceLocation: at)
      #expect(remembered == DevicePrefsStore.BrokerSync(), note, sourceLocation: at)
      #expect(kept.isEmpty, note, sourceLocation: at)
      #expect(c.sync == BrokerSyncState(), note, sourceLocation: at)
    }
  }

  /// Saturday 10 October 2026, 13:40 in the UAE. Friday's report is the last business day's.
  nonisolated static let today = CivilDate(year: 2026, month: 10, day: 10)!
  nonisolated static let friday = CivilDate(year: 2026, month: 10, day: 9)!
  nonisolated static let start: Int64 = LocalClock.startOfDay(today) + (13 * 60 + 40) * 60_000
  static let none = DevicePrefsStore.BrokerSync()

  nonisolated static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

  static func rig(_ name: String = #function, investments: InvestmentsState = .empty, ids: IDs = IDs()) throws -> Rig {
    let suite = "broker.connector.tests." + name.filter { $0.isLetter || $0.isNumber }
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    var state = MayaLedger.state
    state.investments = investments
    let time = Time(ms: start)
    return Rig(suite: suite, defaults: defaults, ledger: Ledger(state), broker: Broker(time: time), time: time, ids: ids)
  }

  static func until(_ condition: () -> Bool) async throws {
    for _ in 0..<250 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("the condition never held")
  }

  /// A statement another iPhone fetched: in the ledger, with no token for it on this one.
  static func synced(_ connection: String, broker: String = "ibkr") -> BrokerStatement {
    BrokerStatement(
      id: "bs_" + connection, connection: connection, broker: broker, label: "Interactive Brokers",
      asOf: LocalDate(2026, 10, 8), base: "USD", positions: [Flex.holdings[0]], cash: [])
  }

  // MARK: Connecting

  @Test func connectingKeepsBothValuesAndImportsOneStatement() async throws {
    let r = try Self.rig()
    let c = r.connector()
    #expect(LocalClock.localDate(Self.start) == Self.today)
    #expect(c.sync == BrokerSyncState())
    try await c.connect(queryID: " \(Flex.queryID)\n", token: "\t\(Flex.token)  ")

    // Both values went out trimmed, in one fetch, off the main actor.
    #expect(r.broker.asked.map(\.endpoint) == [.sendRequest, .getStatement])
    #expect(r.broker.asked.map(\.token) == [Flex.token, Flex.token])
    #expect(r.broker.asked.map(\.query) == [Flex.queryID, Flex.reference])
    #expect(r.broker.asked.allSatisfy { !$0.onMain })

    // One statement under a new connection, with what Friday's report holds and nothing that is not a holding.
    let connection = IDs.id("bc_", 1)
    #expect(
      r.ledger.edits == [
        .importBrokerStatement(
          BrokerStatement(
            id: IDs.id("bs_", 2), connection: connection, broker: "ibkr", label: "Interactive Brokers",
            asOf: LocalDate(2026, 10, 9), base: "USD", positions: Flex.holdings, cash: Flex.balances))
      ])
    #expect(r.ledger.live.map(\.connection) == [connection])

    // The two values are in the Keychain under the connection, and that is all the Keychain holds.
    #expect(try r.secrets.read(.flexToken(connection: connection)) == Data(Flex.token.utf8))
    #expect(try r.secrets.read(.flexQuery(connection: connection)) == Data(Flex.queryID.utf8))
    #expect(r.secrets.count == 2)

    // What this iPhone remembers is a time.
    let landed = Self.start + 3_000
    #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: landed))
    #expect(c.sync == BrokerSyncState(isConnected: true, isSyncing: false, lastSynced: Self.date(landed), failure: nil, leftOut: 0))
  }

  @Test func aReportThatIsStillBeingMadeIsWaitedFor() async throws {
    let r = try Self.rig()
    let c = r.connector()
    r.broker.answer(get: [.body(Flex.refused(1019)), .body(Flex.refused(1019)), .body(Flex.report())])
    try await c.connect(queryID: Flex.queryID, token: Flex.token)
    #expect(r.broker.asked.map(\.endpoint) == [.sendRequest, .getStatement, .getStatement, .getStatement])
    #expect(r.time.waits == [3_000, 3_000, 3_000])
    #expect(r.ledger.imported.map(\.positions) == [Flex.holdings])
    #expect(c.sync.isConnected && c.sync.failure == nil)
  }

  @Test func everyRefusalIsAFailureTheScreensKnowAndKeepsNothing() async throws {
    let asked = Broker.Answer.body(Flex.accepted())
    var bad = Flex.friday
    bad[1].price = "abc"
    let balances = (0..<21).map { ("CA" + String(UnicodeScalar(UInt8(65 + $0))), "1.00") }
    let cases: [(String, Broker.Answer, [Broker.Answer], BrokerFailure)] = [
      ("the token has expired", .body(Flex.refused(1012)), [], .tokenExpired),
      ("the token is not known", .body(Flex.refused(1015)), [], .tokenInvalid),
      ("the query is not known", .body(Flex.refused(1014)), [], .queryInvalid),
      ("the token is tied to another address", .body(Flex.refused(1013)), [], .ipRestricted),
      ("too many requests", .body(Flex.refused(1018)), [], .rateLimited),
      ("too many requests, by status", .status(429), [], .rateLimited),
      ("the report cannot be made just now", .body(Flex.refused(1019)), [], .notReady),
      ("the report is never ready", asked, [.body(Flex.refused(1019))], .notReady),
      ("the token expires between the two calls", asked, [.body(Flex.refused(1012))], .tokenExpired),
      ("the token is not valid", .body(Flex.refused(1020)), [], .tokenInvalid),
      ("another of the broker's refusals", .body(Flex.refused(1003)), [], .refused),
      ("a refusal between the two calls", asked, [.body(Flex.refused(1025))], .refused),
      ("a code nobody knows", .body(Flex.refused(1099)), [], .noAnswer),
      ("the broker's server fails", .status(500), [], .noAnswer),
      ("a redirect", .status(302), [], .noAnswer),
      ("offline", .down, [], .noAnswer),
      ("offline between the two calls", asked, [.down], .noAnswer),
      // A page that is no Flex reply where the reference should be is the broker not answering.
      ("an answer that is not a Flex reply", .body(Data("<html><body>Sign in</body></html>".utf8)), [], .noAnswer),
      ("a report as CSV", asked, [.body(Data("ClientAccountID,Symbol\n\(Flex.account),NVDA\n".utf8))], .unreadable()),
      ("a report with no statement", asked, [.body(Data("<FlexQueryResponse queryName=\"Hasala\" type=\"AF\" />".utf8))], .unreadable()),
      ("a price that is not a number", asked, [.body(Flex.report(rows: bad))], .unreadable()),
      ("a statement dated after tomorrow", asked, [.body(Flex.report(day: "20261012"))], .unreadable()),
      ("a statement dated before 2000", asked, [.body(Flex.report(day: "19991231"))], .unreadable()),
      ("more balances than a statement holds", asked, [.body(Flex.report(cash: balances))], .unreadable()),
      // A field the query leaves out is named, as the broker's query editor names it.
      ("a report with no cost", asked, [.body(Flex.report(without: "costBasisMoney"))], .unreadable(missing: Self.cost)),
    ]
    for (i, (name, send, get, want)) in cases.enumerated() {
      let r = try Self.rig("refusal\(i)")
      let c = r.connector()
      r.broker.answer(send: send, get: get)
      await #expect(throws: want, "\(name)") { try await c.connect(queryID: Flex.queryID, token: Flex.token) }
      r.keptNothing(c, "\(name)")
    }
    // The failure says nothing of what went wrong beyond its own name, and at most a field of the query.
    #expect(BrokerFailure.allCases.count == 9)
    #expect(Set(cases.map(\.3.name)) == Set(BrokerFailure.allCases.map(\.name)))
  }

  /// The field the broker's query editor ticks for a position's cost.
  static let cost = BrokerReportField(name: "Cost Basis Money", section: "Open Positions")

  @Test func anUnreadableReportSaysWhatTheQueryLacks() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    let landed = Self.start + 3_000
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report(without: "costBasisMoney"))
    await c.refresh()
    let want = BrokerFailure.unreadable(missing: Self.cost)
    #expect(c.sync.failure == want)
    #expect(want.message() == "The report has no Cost Basis Money. Add it to Open Positions in your Flex Query.")
    #expect(
      BrokerFailure.unreadable().message()
        == "The report couldn't be read. Check the query has Open Positions and Cash Report with every field, in XML.")
    // What is kept is the case's name and the field's two words, and a relaunch says the same.
    #expect(
      r.remembered
        == DevicePrefsStore.BrokerSync(lastSyncedMs: landed, failure: "unreadable", missing: Self.cost, polledMs: r.time.ms))
    #expect(r.connector().sync == BrokerSyncState(isConnected: true, lastSynced: Self.date(landed), failure: want))
    #expect(BrokerFailure(name: "unreadable", missing: Self.cost) == want && BrokerFailure(name: "unreadable") == .unreadable())
    // The next statement that lands clears both.
    r.broker.answer(report: Flex.report())
    r.time.pass(seconds: 60)
    await c.refresh()
    #expect(c.sync.failure == nil && r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: r.time.ms))
  }

  @Test func theRefusalsSayWhatToCheck() {
    #expect(BrokerFailure.refused.message() == "Interactive Brokers refused those values. Check the Query ID and copy the token again.")
    #expect(BrokerFailure.refused.stops)
    #expect(BrokerCopy.waiting == "Waiting a minute for Interactive Brokers")
    #expect(BrokerCopy.leftOut(0) == nil)
    #expect(BrokerCopy.leftOut(1) == "1 futures or CFD position isn't counted.")
    #expect(BrokerCopy.leftOut(3) == "3 futures or CFD positions aren't counted.")
  }

  @Test func oneFetchStaysInsideWhatTheBrokerAllowsInAMinute() async throws {
    let r = try Self.rig()
    let c = r.connector()
    r.broker.answer(get: [.body(Flex.refused(1019))])
    await #expect(throws: BrokerFailure.notReady) { try await c.connect(queryID: Flex.queryID, token: Flex.token) }
    // One ask for the report and eight for the result, three seconds apart: 9 of the 10 a minute.
    #expect(r.broker.asked.count == 9)
    #expect(r.time.waits == Array(repeating: 3_000, count: 8))
  }

  @Test func anEmptyValueIsRefusedBeforeAnythingIsAsked() async throws {
    let r = try Self.rig()
    let c = r.connector()
    await #expect(throws: BrokerFailure.tokenInvalid) { try await c.connect(queryID: Flex.queryID, token: " \n ") }
    await #expect(throws: BrokerFailure.queryInvalid) { try await c.connect(queryID: "\t", token: Flex.token) }
    #expect(r.broker.asked.isEmpty)
    r.keptNothing(c)
  }

  @Test func aStatementDatedTomorrowIsTaken() async throws {
    // The broker's day can be ahead of the one here.
    let r = try Self.rig()
    let c = r.connector()
    r.broker.answer(report: Flex.report(day: "20261011"))
    try await c.connect(queryID: Flex.queryID, token: Flex.token)
    #expect(r.ledger.imported.map(\.asOf) == [LocalDate(2026, 10, 11)])
  }

  @Test func aKeychainThatCannotBeWrittenKeepsNothing() async throws {
    let r = try Self.rig()
    let c = r.connector()
    r.secrets.locked = true
    await #expect(throws: BrokerFailure.noAnswer) { try await c.connect(queryID: Flex.queryID, token: Flex.token) }
    r.secrets.locked = false
    // The values are kept before the statement is written, so a statement never arrives without them.
    r.keptNothing(c)
  }

  @Test func aStatementTheLedgerRefusesKeepsNothing() async throws {
    let r = try Self.rig()
    let c = r.connector()
    r.ledger.refuses = true
    await #expect(throws: BrokerFailure.unreadable()) { try await c.connect(queryID: Flex.queryID, token: Flex.token) }
    r.keptNothing(c)

    // So does one the store showed and then lost, because the log would not take it.
    let lost = try Self.rig("aStatementTheLogLoses")
    let l = lost.connector()
    lost.ledger.dropsWrites = true
    await #expect(throws: BrokerFailure.unreadable()) { try await l.connect(queryID: Flex.queryID, token: Flex.token) }
    #expect(lost.ledger.dropped.count == 1)
    lost.keptNothing(l)
  }

  @Test func aStatementTheLogRefusesIsNoSync() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    let landed = Self.start + 3_000
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report(cash: [("AED", "2000")]))
    r.ledger.dropsWrites = true
    await c.refresh()

    // The report came in, but its statement never reached the log: the last sync is still the one before,
    // and the screens say the report couldn't be kept.
    #expect(r.ledger.dropped.count == 1 && r.ledger.edits.count == 1)
    #expect(r.ledger.live.map(\.cash) == [Flex.balances])
    #expect(c.sync == BrokerSyncState(isConnected: true, lastSynced: Self.date(landed), failure: .unreadable()))
    #expect(
      r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: landed, failure: "unreadable", polledMs: r.time.ms))
    #expect(r.connector().sync == BrokerSyncState(isConnected: true, lastSynced: Self.date(landed), failure: .unreadable()))

    // The next statement the log takes is the sync.
    r.ledger.dropsWrites = false
    r.time.pass(seconds: 60)
    await c.refresh()
    #expect(c.sync.failure == nil && c.sync.lastSynced == Self.date(r.time.ms) && r.ledger.edits.count == 2)
    #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: r.time.ms))
  }

  // MARK: Refreshing

  @Test func twoFetchesAreNeverLessThanAMinuteApart() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    let t = Self.start

    // Asked for at once, the next fetch sits the minute out.
    await c.refresh()
    #expect(r.broker.began == [t, t + 63_000])
    #expect(r.time.waits == [3_000, 60_000, 3_000])
    #expect(c.sync.failure == nil && c.sync.lastSynced == Self.date(t + 66_000))

    // With part of the minute gone it waits for the rest.
    r.time.pass(seconds: 45)
    await c.refresh()
    #expect(r.broker.began == [t, t + 63_000, t + 126_000])
    #expect(r.time.waits == [3_000, 60_000, 3_000, 15_000, 3_000])

    // A minute on, it goes at once.
    r.time.pass(seconds: 60)
    await c.refresh()
    #expect(r.broker.began.last == t + 189_000)
    #expect(r.time.waits.suffix(2) == [3_000, 3_000])

    // A try that ended at its first request used one of the broker's requests, not nine: the next goes at
    // once.
    r.broker.answer(send: .status(503))
    r.time.pass(seconds: 60)
    await c.refresh()
    #expect(c.sync.failure == .noAnswer && r.broker.began.last == t + 252_000)
    r.broker.answer(report: Flex.report())
    await c.refresh()
    #expect(r.broker.began.suffix(2) == [t + 252_000, t + 252_000])
    #expect(c.sync.failure == nil && c.sync.lastSynced == Self.date(t + 255_000))

    // One that asked for the report counts, failed or not, and so does one before a relaunch.
    r.broker.answer(get: [.body(Data("ClientAccountID,Symbol\n".utf8))])
    r.time.pass(seconds: 60)
    await c.refresh()
    #expect(c.sync.failure == .unreadable() && r.broker.began.last == t + 315_000)
    let relaunched = r.connector()
    r.broker.answer(report: Flex.report())
    await relaunched.refresh()
    #expect(r.broker.began.last == t + 378_000)
    #expect(r.time.waits.suffix(2) == [60_000, 3_000])
    #expect(relaunched.sync.failure == nil)

    // Coming back to the app inside the minute asks for nothing: nobody is waiting for that one.
    r.time.pass(hours: 13)
    r.broker.answer(get: [.body(Data("ClientAccountID,Symbol\n".utf8))])
    await relaunched.appBecameActive()
    #expect(relaunched.sync.failure == .unreadable())
    let began = r.broker.began
    r.broker.answer(report: Flex.report())
    r.time.pass(seconds: 30)
    await relaunched.appBecameActive()
    #expect(r.broker.began == began && relaunched.sync.failure == .unreadable())
    r.time.pass(seconds: 30)
    await relaunched.appBecameActive()
    #expect(r.broker.began.count == began.count + 1 && relaunched.sync.failure == nil)

    // Every fetch began a minute or more after the last one that asked for the report ended.
    var fetches: [[Broker.Asked]] = []
    for asked in r.broker.asked {
      if asked.endpoint == .sendRequest || fetches.isEmpty { fetches.append([asked]) } else { fetches[fetches.count - 1].append(asked) }
    }
    #expect(fetches.count == r.broker.began.count)
    var polled: Int64?
    for fetch in fetches {
      if let polled, let start = fetch.first?.atMs { #expect(start - polled >= 60_000) }
      if fetch.count > 1 { polled = fetch.last?.atMs }
    }
  }

  /// Holds a connector for a closure that runs before it exists.
  @MainActor
  final class Seen {
    weak var connector: LiveBrokerConnector?
    var waiting: [Bool] = []
  }

  @Test func aTapInsideTheMinuteSaysItIsWaiting() async throws {
    let r = try Self.rig()
    try await r.connected()
    let time = r.time
    let ids = r.ids
    let seen = Seen()
    // Each wait notes whether the screens were told of it, then lets the time pass.
    let c = LiveBrokerConnector(
      store: r.ledger, secrets: r.secrets, prefs: r.prefs, transport: r.broker, clock: { time.date },
      sleep: { d in
        await MainActor.run { seen.waiting.append(seen.connector?.sync.isWaiting ?? false) }
        time.wait(d)
      }, newID: { ids.next($0) })
    seen.connector = c
    await c.refresh()
    // The minute's wait is said; the broker's three seconds are not.
    #expect(seen.waiting == [true, false])
    #expect(!c.sync.isWaiting && c.sync.failure == nil)
    #expect(r.time.waits.suffix(2) == [60_000, 3_000])

    // A tap after a try that ended at its first request waits for nothing, and says nothing.
    r.broker.answer(send: .body(Flex.refused(1018)))
    r.time.pass(seconds: 60)
    await c.refresh()
    #expect(c.sync.failure == .rateLimited)
    r.broker.answer(report: Flex.report())
    await c.refresh()
    #expect(seen.waiting == [true, false, false] && c.sync.failure == nil)
  }

  @Test func comingBackToTheAppRefreshesAfterTwelveHours() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    let landed = Self.start + 3_000
    let twelveHours: Int64 = 12 * 3_600_000

    // A second short of twelve hours since the statement came in: nothing is asked.
    r.time.pass(hours: 12, seconds: -1)
    await c.appBecameActive()
    #expect(r.broker.asked.count == 2 && c.sync.lastSynced == Self.date(landed))

    // Twelve hours: one fetch.
    r.time.pass(seconds: 1)
    await c.appBecameActive()
    #expect(r.broker.began == [Self.start, landed + twelveHours])
    #expect(c.sync.lastSynced == Self.date(landed + twelveHours + 3_000))
    #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: landed + twelveHours + 3_000))

    // And not again until twelve more have gone, however often the app comes back, relaunched or not.
    await c.appBecameActive()
    r.time.pass(hours: 6)
    await c.appBecameActive()
    let relaunched = r.connector()
    r.time.pass(hours: 6, seconds: -1)
    await relaunched.appBecameActive()
    #expect(r.broker.began.count == 2)
    r.time.pass(seconds: 1)
    await relaunched.appBecameActive()
    #expect(r.broker.began.count == 3)

    // Asked for, it does not wait for the twelve hours.
    r.time.pass(hours: 1)
    await relaunched.refresh()
    #expect(r.broker.began.count == 4)
  }

  @Test func aFailedRefreshKeepsEverythingAndSaysWhy() async throws {
    let asked = Broker.Answer.body(Flex.accepted())
    let cases: [(Broker.Answer, [Broker.Answer], BrokerFailure)] = [
      (.body(Flex.refused(1012)), [], .tokenExpired),
      (.body(Flex.refused(1015)), [], .tokenInvalid),
      (.body(Flex.refused(1014)), [], .queryInvalid),
      (.body(Flex.refused(1013)), [], .ipRestricted),
      (.body(Flex.refused(1003)), [], .refused),
      (.body(Flex.refused(1019)), [], .notReady),
      (.status(429), [], .rateLimited),
      (.down, [], .noAnswer),
      (asked, [.body(Data("ClientAccountID,Symbol\n\(Flex.account),NVDA\n".utf8))], .unreadable()),
    ]
    #expect(Set(cases.map(\.2)) == Set(BrokerFailure.allCases))
    for (send, get, want) in cases {
      let name = LiveBrokerConnector.name(want)
      let r = try Self.rig("refresh" + name)
      let c = try await r.connected()
      let landed = Self.start + 3_000
      let shown = r.ledger.statements

      r.time.pass(hours: 13)
      r.broker.answer(send: send, get: get)
      await c.refresh()
      // The holdings, the two values and the time of the last statement all stay. Only the reason is new.
      #expect(c.sync == BrokerSyncState(isConnected: true, isSyncing: false, lastSynced: Self.date(landed), failure: want, leftOut: 0))
      #expect(r.ledger.statements == shown && r.ledger.edits.count == 1)
      #expect(r.secrets.count == 2)
      // A try that asked for the report is kept as the time it ended; one that ended at its first request
      // is not, as it holds the next one up for nothing.
      let polled: Int64? = get.isEmpty ? nil : r.time.ms
      #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: landed, failure: name, polledMs: polled))
      // A relaunch says the same.
      #expect(r.connector().sync == BrokerSyncState(isConnected: true, lastSynced: Self.date(landed), failure: want))

      // The next statement that comes in clears it.
      r.broker.answer(report: Flex.report())
      await c.refresh()
      #expect(c.sync.failure == nil && c.sync.lastSynced == Self.date(r.time.ms))
      #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: r.time.ms))
    }
  }

  @Test func afterAStopFailureNothingIsAskedOnItsOwnUntilTheUserConnectsAgain() async throws {
    let stops: [(Int, BrokerFailure)] = [
      (1012, .tokenExpired), (1015, .tokenInvalid), (1014, .queryInvalid), (1013, .ipRestricted), (1003, .refused),
    ]
    #expect(Set(stops.map(\.1)) == Set(BrokerFailure.allCases.filter(\.stops)))
    for (code, want) in stops {
      let r = try Self.rig("stop\(code)")
      let c = try await r.connected()
      r.time.pass(hours: 13)
      r.broker.answer(send: .body(Flex.refused(code)))
      await c.appBecameActive()
      #expect(c.sync.failure == want && c.sync.isConnected)
      let asked = r.broker.asked.count

      // The broker would answer now, but only the user can put this right: nothing asks, today or after
      // a relaunch, however long it has been.
      r.broker.answer(report: Flex.report())
      r.time.pass(hours: 13)
      await c.appBecameActive()
      let relaunched = r.connector()
      #expect(relaunched.sync.failure == want && relaunched.sync.isConnected)
      r.time.pass(hours: 48)
      await relaunched.appBecameActive()
      #expect(r.broker.asked.count == asked)
      #expect(relaunched.sync.failure == want && r.ledger.edits.count == 1)

      // Connecting again, with new values, clears it and the refreshes start again.
      try await relaunched.connect(queryID: "7654321", token: "111111111111111111111111")
      #expect(relaunched.sync.failure == nil && relaunched.sync.isConnected)
      #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: r.time.ms))
      let connection = try #require(r.ledger.live.first?.connection)
      #expect(try r.secrets.read(.flexToken(connection: connection)) == Data("111111111111111111111111".utf8))
      #expect(try r.secrets.read(.flexQuery(connection: connection)) == Data("7654321".utf8))
      #expect(r.secrets.count == 2 && r.ledger.live.count == 1)
      r.time.pass(hours: 12)
      await relaunched.appBecameActive()
      #expect(r.broker.asked.count == asked + 4)
      #expect(r.broker.asked.last?.token == "111111111111111111111111")
    }
  }

  @Test func aFailureThatIsNotAStopIsTriedAgainOnItsOwn() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    r.time.pass(hours: 13)
    r.broker.answer(send: .body(Flex.refused(1019)))
    await c.appBecameActive()
    #expect(c.sync.failure == .notReady)
    r.broker.answer(report: Flex.report())
    r.time.pass(seconds: 60)
    await c.appBecameActive()
    #expect(c.sync.failure == nil && r.broker.began.count == 3)
  }

  @Test func anUnchangedStatementWritesNothing() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    let connection = IDs.id("bc_", 1)
    #expect(r.ledger.imported.map(\.id) == [IDs.id("bs_", 2)])

    // The same day, the same positions and the same cash: the fetch counts, and nothing is written.
    r.time.pass(hours: 13)
    await c.appBecameActive()
    #expect(r.broker.asked.count == 4 && r.ledger.edits.count == 1)
    #expect(c.sync.failure == nil && c.sync.lastSynced == Self.date(r.time.ms))

    // The same day with other cash is a new statement for the same connection.
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report(cash: [("AED", "2000")]))
    await c.appBecameActive()
    #expect(r.ledger.imported.map(\.id) == [IDs.id("bs_", 2), IDs.id("bs_", 3)])
    #expect(r.ledger.live.map(\.cash) == [[BrokerCash(currency: "AED", amountMinor: 2_000_00)]])

    // So is the same day with a position that moved.
    var moved = Flex.friday
    moved[0].units = "50"
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report(rows: moved, cash: [("AED", "2000")]))
    await c.appBecameActive()
    #expect(r.ledger.imported.count == 3 && r.ledger.live.first?.positions.first?.unitsMicro == 50_000_000)

    // And a later day.
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report(day: "20261011", rows: moved, cash: [("AED", "2000")]))
    await c.appBecameActive()
    #expect(r.ledger.imported.count == 4 && r.ledger.live.map(\.asOf) == [LocalDate(2026, 10, 11)])

    // A day older than the one shown changes nothing, and is no failure.
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report())
    await c.appBecameActive()
    #expect(r.broker.asked.count == 12 && r.ledger.imported.count == 4)
    #expect(c.sync.failure == nil && c.sync.lastSynced == Self.date(r.time.ms))

    // It was one connection throughout, and one statement stands.
    #expect(Set(r.ledger.imported.map(\.connection)) == [connection])
    #expect(r.ledger.statements.count == 1 && r.ids.minted == 5)
  }

  // MARK: The connection

  @Test func aStatementAnotherIPhoneFetchedIsShownAndNeverRefreshedFromHere() async throws {
    let r = try Self.rig(investments: InvestmentsState(statements: [Self.synced("bc_elsewhere")]))
    let c = r.connector()
    // No token here: not connected, nothing to refresh with, and no failure to show for it.
    r.time.pass(hours: 13)
    await c.appBecameActive()
    await c.refresh()
    #expect(r.broker.asked.isEmpty)
    #expect(r.ledger.live.map(\.connection) == ["bc_elsewhere"])
    r.keptNothing(c)

    // Connecting here joins that connection, so the account is not added a second time.
    try await c.connect(queryID: Flex.queryID, token: Flex.token)
    #expect(r.ledger.imported.map(\.connection) == ["bc_elsewhere"])
    #expect(r.ledger.statements.count == 1 && r.ledger.live.map(\.positions) == [Flex.holdings])
    #expect(try r.secrets.read(.flexToken(connection: "bc_elsewhere")) == Data(Flex.token.utf8))
    #expect(try r.secrets.read(.flexQuery(connection: "bc_elsewhere")) == Data(Flex.queryID.utf8))
    #expect(r.secrets.count == 2 && c.sync.isConnected)
    // No connection id was minted, only the statement's.
    #expect(r.ids.minted == 1)
  }

  @Test func theSameStatementFromAnotherIPhoneIsJoinedWithoutWritingIt() async throws {
    var theirs = Self.synced("bc_elsewhere")
    theirs.asOf = LocalDate(2026, 10, 9)
    theirs.positions = Flex.holdings
    theirs.cash = Flex.balances
    let r = try Self.rig(investments: InvestmentsState(statements: [theirs]))
    let c = try await r.connected()
    #expect(r.ledger.edits.isEmpty && r.ledger.statements == [theirs])
    #expect(LiveBrokerConnector.held(r.secrets) == ["bc_elsewhere"] && c.sync.isConnected)
  }

  @Test func aRemovedConnectionIsNeverUsedAgain() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    await c.disconnect()
    try await c.connect(queryID: Flex.queryID, token: Flex.token)
    // The removal stands as the record, and the new link has an id of its own.
    #expect(r.ledger.statements.map(\.connection) == [IDs.id("bc_", 1), IDs.id("bc_", 3)])
    #expect(r.ledger.statements.map(\.removed) == [true, false])
    #expect(LiveBrokerConnector.held(r.secrets) == [IDs.id("bc_", 3)] && r.secrets.count == 2)
    #expect(c.sync.isConnected && c.sync.failure == nil)
  }

  @Test func removingTheConnectionTakesItsHoldingsAndForgetsBothValues() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    let connection = IDs.id("bc_", 1)
    await c.disconnect()

    #expect(r.ledger.removed == [connection])
    #expect(r.ledger.live.isEmpty)
    let gone = try #require(r.ledger.statements.first)
    #expect(gone.removed && gone.positions.isEmpty && gone.cash.isEmpty && gone.asOf == LocalDate(2026, 10, 9))
    #expect(r.secrets.count == 0)
    #expect(r.remembered == Self.none && r.kept.isEmpty)
    #expect(c.sync == BrokerSyncState())

    // Nothing is asked for afterwards, now or after a relaunch.
    r.time.pass(hours: 13)
    await c.appBecameActive()
    await c.refresh()
    let relaunched = r.connector()
    await relaunched.appBecameActive()
    #expect(r.broker.asked.count == 2 && relaunched.sync == BrokerSyncState())
    // Removing again finds nothing to remove.
    await relaunched.disconnect()
    #expect(r.ledger.removed == [connection])
  }

  @Test func removingWorksWithNoTokenOnThisIPhone() async throws {
    // Two live connections from this broker (two iPhones each connected before they had synced), and one
    // from somewhere else.
    let r = try Self.rig(
      investments: InvestmentsState(statements: [
        Self.synced("bc_one"), Self.synced("conn_other", broker: "elsewhere"), Self.synced("bc_two"),
      ]))
    let c = r.connector()
    #expect(c.sync == BrokerSyncState())
    await c.disconnect()
    #expect(r.ledger.removed == ["bc_one", "bc_two"])
    #expect(r.ledger.live.map(\.connection) == ["conn_other"])
    #expect(r.broker.asked.isEmpty && r.secrets.count == 0 && c.sync == BrokerSyncState())
  }

  @Test func aRemovalMadeOnAnotherDeviceForgetsTheTokenHere() async throws {
    // While the app is open: the removal arrives by sync, and the next refresh finds it.
    let open = try Self.rig("removedElsewhereOpen")
    let c = try await open.connected()
    _ = try open.ledger.inner.apply(.removeBrokerConnection(IDs.id("bc_", 1)))
    open.time.pass(hours: 13)
    await c.refresh()
    #expect(open.broker.asked.count == 2)
    #expect(open.secrets.count == 0 && open.remembered == Self.none && c.sync == BrokerSyncState())
    #expect(open.ledger.live.isEmpty && open.ledger.edits.count == 1)

    // At a launch: the connector finds it before anything is shown.
    let closed = try Self.rig("removedElsewhereClosed")
    try await closed.connected()
    _ = try closed.ledger.inner.apply(.removeBrokerConnection(IDs.id("bc_", 1)))
    let relaunched = closed.connector()
    #expect(closed.secrets.count == 0 && closed.remembered == Self.none && relaunched.sync == BrokerSyncState())
    closed.time.pass(hours: 13)
    await relaunched.appBecameActive()
    #expect(closed.broker.asked.count == 2)
  }

  @Test func aRemovalWhileAReportIsOnItsWayWritesNothingWhenItLands() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    r.time.pass(hours: 13)
    r.broker.door.shut()
    let landing = Task { await c.refresh() }
    try await Self.until { r.broker.door.waiting }
    #expect(c.sync.isSyncing)

    // A second ask while one is in the air is not a second fetch.
    await c.refresh()
    await c.appBecameActive()
    await #expect(throws: BrokerFailure.notReady) { try await c.connect(queryID: Flex.queryID, token: Flex.token) }
    #expect(r.broker.asked.count == 3)

    await c.disconnect()
    #expect(c.sync == BrokerSyncState())
    r.broker.door.open()
    await landing.value
    #expect(r.ledger.imported.count == 1 && r.ledger.removed.count == 1 && r.ledger.live.isEmpty)
    #expect(r.secrets.count == 0 && r.remembered == Self.none && c.sync == BrokerSyncState())

    // A fetch that fails after the removal leaves no failure behind either: there is no connection for it
    // to be about.
    let failing = try Self.rig("removedWhileFailing")
    let f = try await failing.connected()
    failing.time.pass(hours: 13)
    failing.broker.answer(send: .body(Flex.refused(1012)))
    failing.broker.door.shut()
    let failed = Task { await f.appBecameActive() }
    try await Self.until { failing.broker.door.waiting }
    await f.disconnect()
    failing.broker.door.open()
    await failed.value
    #expect(failing.remembered == Self.none && failing.kept.isEmpty && f.sync == BrokerSyncState())
    #expect(failing.secrets.count == 0 && failing.ledger.live.isEmpty)
  }

  @Test func closingTheAccountWhileConnectingKeepsNothing() async throws {
    let r = try Self.rig()
    let c = r.connector()
    r.broker.door.shut()
    let landing = Task { () -> BrokerFailure? in
      do {
        try await c.connect(queryID: Flex.queryID, token: Flex.token)
        return nil
      } catch {
        return error as? BrokerFailure
      }
    }
    try await Self.until { r.broker.door.waiting }
    #expect(c.sync.isSyncing)
    c.shutDown()
    #expect(!c.sync.isSyncing)
    r.broker.door.open()
    #expect(await landing.value == .noAnswer)
    r.keptNothing(c)

    // A closed connector asks for nothing more.
    await #expect(throws: BrokerFailure.notReady) { try await c.connect(queryID: Flex.queryID, token: Flex.token) }
    await c.refresh()
    await c.appBecameActive()
    #expect(r.broker.asked.count == 2)
  }

  @Test func aLaunchShowsWhatThisIPhoneHolds() async throws {
    let r = try Self.rig()
    r.broker.answer(report: Flex.report(rows: Flex.friday + Flex.futures))
    let c = try await r.connected()
    let landed = Self.start + 3_000
    #expect(c.sync == BrokerSyncState(isConnected: true, isSyncing: false, lastSynced: Self.date(landed), failure: nil, leftOut: 2))

    // A relaunch knows the connection, the time, and how many positions the last report left out: a count
    // kept beside the time, and nothing else of the report.
    #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: landed, leftOut: 2))
    #expect(r.connector().sync == BrokerSyncState(isConnected: true, lastSynced: Self.date(landed), leftOut: 2))

    // A Keychain that cannot be read just now says nothing, forgets nothing and asks for nothing.
    r.secrets.locked = true
    let locked = r.connector()
    r.time.pass(hours: 13)
    await locked.appBecameActive()
    await locked.refresh()
    #expect(locked.sync == BrokerSyncState() && r.broker.asked.count == 2)
    r.secrets.locked = false
    #expect(r.secrets.count == 2 && r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: landed, leftOut: 2))
    await locked.appBecameActive()
    #expect(locked.sync.isConnected && locked.sync.failure == nil && r.broker.asked.count == 4)
    // That statement left out as many, so the count stands; one that leaves none out clears it.
    #expect(locked.sync.leftOut == 2)
    r.time.pass(hours: 13)
    r.broker.answer(report: Flex.report())
    await locked.appBecameActive()
    #expect(locked.sync.leftOut == 0 && r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: r.time.ms))
    #expect(r.connector().sync.leftOut == 0)
  }

  @Test func halfAPairIsNoConnection() async throws {
    // A token with no query id beside it: found when a statement is next due, and forgotten.
    let r = try Self.rig("tokenAlone")
    try await r.connected()
    try r.secrets.delete(.flexQuery(connection: IDs.id("bc_", 1)))
    let c = r.connector()
    #expect(c.sync.isConnected)
    r.time.pass(hours: 13)
    await c.appBecameActive()
    #expect(r.broker.asked.count == 2 && r.secrets.count == 0)
    #expect(r.remembered == Self.none && c.sync == BrokerSyncState())
    // The holdings another device may still refresh are left alone.
    #expect(r.ledger.live.count == 1 && r.ledger.edits.count == 1)

    // A query id with no token: forgotten at the next launch.
    let other = try Self.rig("queryAlone")
    try await other.connected()
    try other.secrets.delete(.flexToken(connection: IDs.id("bc_", 1)))
    #expect(other.connector().sync == BrokerSyncState())
    #expect(other.secrets.count == 0 && other.remembered == Self.none)
  }

  @Test func aTokenKeptUnderAnotherIdMovesToTheLedgersConnection() async throws {
    // This iPhone's own statement never reached the ledger, and the ledger has the account under the id
    // another iPhone gave it.
    let r = try Self.rig(investments: InvestmentsState(statements: [Self.synced("bc_theirs")]))
    try r.secrets.write(.flexToken(connection: "bc_mine"), Data(Flex.token.utf8))
    try r.secrets.write(.flexQuery(connection: "bc_mine"), Data(Flex.queryID.utf8))
    let c = r.connector()
    #expect(c.sync.isConnected)
    await c.appBecameActive()
    #expect(r.ledger.imported.map(\.connection) == ["bc_theirs"] && r.ledger.statements.count == 1)
    #expect(LiveBrokerConnector.held(r.secrets) == ["bc_theirs"] && r.secrets.count == 2)
    #expect(try r.secrets.read(.flexToken(connection: "bc_theirs")) == Data(Flex.token.utf8))
    #expect(c.sync.isConnected && c.sync.failure == nil)
  }

  @Test func twoIPhonesThatConnectedAtOnceEndWithOneConnection() async throws {
    // Each connected the same account before it had the other's statement, so the log has it twice.
    let a = try Self.rig("twoPhonesA")
    let b = try Self.rig("twoPhonesB", ids: IDs(from: 100))
    let ca = try await a.connected()
    let cb = try await b.connected()
    let first = IDs.id("bc_", 1)
    let second = IDs.id("bc_", 101)
    _ = try a.ledger.inner.apply(.importBrokerStatement(try #require(b.ledger.imported.first)))
    _ = try b.ledger.inner.apply(.importBrokerStatement(try #require(a.ledger.imported.first)))
    #expect(Set(a.ledger.live.map(\.connection)) == [first, second])
    #expect(Set(b.ledger.live.map(\.connection)) == [first, second])

    // Both keep the one whose id sorts first, byte for byte. The iPhone holding a token for the other moves
    // its two values to it and removes its own; the one that holds the kept id changes nothing.
    a.time.pass(hours: 13)
    b.time.pass(hours: 13)
    await ca.appBecameActive()
    await cb.appBecameActive()
    #expect(a.ledger.removed.isEmpty && LiveBrokerConnector.held(a.secrets) == [first])
    #expect(b.ledger.removed == [second] && b.ledger.live.map(\.connection) == [first])
    #expect(LiveBrokerConnector.held(b.secrets) == [first] && b.secrets.count == 2)
    #expect(try b.secrets.read(.flexToken(connection: first)) == Data(Flex.token.utf8))
    #expect(try b.secrets.read(.flexQuery(connection: first)) == Data(Flex.queryID.utf8))
    // The statement under the kept id already says what the report says, so neither writes another.
    #expect(a.ledger.imported.count == 1 && b.ledger.imported.count == 1)

    // Once the removal reaches the first iPhone, both show the account once and both still refresh it.
    _ = try a.ledger.inner.apply(.removeBrokerConnection(second))
    #expect(a.ledger.live.map(\.connection) == [first])
    a.time.pass(hours: 13)
    b.time.pass(hours: 13)
    a.broker.answer(report: Flex.report(day: "20261011"))
    b.broker.answer(report: Flex.report(day: "20261011"))
    await ca.appBecameActive()
    await cb.appBecameActive()
    #expect(a.ledger.imported.last?.connection == first && b.ledger.imported.last?.connection == first)
    #expect(ca.sync.isConnected && cb.sync.isConnected && ca.sync.failure == nil && cb.sync.failure == nil)
    #expect(a.ledger.removed.isEmpty && b.ledger.removed == [second])
  }

  @Test func leavingTheAccountForgetsTheTokenAndWhatWasRemembered() async throws {
    let r = try Self.rig()
    try await r.connected()
    LiveBrokerConnector.forgetDeviceData(secrets: r.secrets, defaults: r.defaults)
    #expect(r.secrets.count == 0 && r.remembered == Self.none && r.kept.isEmpty)
    // The ledger is the account's and is left as it was.
    #expect(r.ledger.edits.count == 1 && r.ledger.live.count == 1)
    #expect(r.connector().sync == BrokerSyncState())

    // The account's own data wipe forgets what was remembered too.
    try await r.connected()
    #expect(r.remembered != Self.none)
    r.prefs.forgetAccountData()
    #expect(r.remembered == Self.none)
  }

  @Test func signingOutForgetsTheBrokerToken() async throws {
    let server = MiniHasalad(invite: LiveAccountServiceTests.invite)
    let env = LiveAccountServiceTests.phone(server)
    let (account, _) = try await LiveAccountServiceTests.signUp(server, env)
    try env.secrets.store.write(.flexToken(connection: IDs.id("bc_", 1)), Data(Flex.token.utf8))
    try env.secrets.store.write(.flexQuery(connection: IDs.id("bc_", 1)), Data(Flex.queryID.utf8))
    #expect(LiveBrokerConnector.held(env.secrets.store) == [IDs.id("bc_", 1)])
    await account.signOut()
    // Whoever signs in next on this iPhone does not inherit it.
    #expect(LiveBrokerConnector.held(env.secrets.store).isEmpty)
  }

  @Test func aNewIdIsItsPrefixAndThirtyTwoHexDigits() {
    // The shape the op author mints, which is the shape the tests' counted ids have too.
    let ids = (0..<40).map { _ in LiveBrokerConnector.randomID("bc_") }
    #expect(Set(ids).count == ids.count)
    #expect(ids.allSatisfy { $0.hasPrefix("bc_") && $0.utf8.count == 35 })
    #expect(ids.allSatisfy { $0.dropFirst(3).allSatisfy { "0123456789abcdef".contains($0) } })
    #expect(IDs.id("bs_", 12).utf8.count == 35 && IDs.id("bs_", 12).hasSuffix("0012"))
  }

  // MARK: What is kept, and where

  @Test func nothingOfTheReportOrTheTwoValuesIsKeptOutsideTheKeychain() async throws {
    let r = try Self.rig()
    let c = try await r.connected()
    r.time.pass(hours: 13)
    // The broker's refusal names the account in its message.
    r.broker.answer(send: .body(Flex.refused(1012)))
    await c.refresh()

    // The defaults hold a time and the name of a case.
    #expect(r.remembered == DevicePrefsStore.BrokerSync(lastSyncedMs: Self.start + 3_000, failure: "tokenExpired"))
    #expect(r.kept.contains("lastSyncedMs") && r.kept.contains("tokenExpired"))
    // The ledger holds the statement, which names no account and no holder.
    let ledger = String(decoding: try JSONEncoder().encode(r.ledger.state.investments), as: UTF8.self)
    #expect(ledger.contains("NVDA"))
    let failure = try #require(c.sync.failure)
    let said = [String(describing: failure), String(reflecting: failure), failure.message(), failure.note(lastSynced: nil)]
    for secret in Flex.named + [Flex.token, Flex.queryID, Flex.reference, "elsewhere.invalid"] {
      #expect(!r.kept.contains(secret), "\(secret) in the defaults")
      #expect(!ledger.contains(secret), "\(secret) in the ledger")
      #expect(!said.contains { $0.contains(secret) }, "\(secret) in the failure")
    }
    // Nothing of the report is in the defaults either.
    for word in ["NVDA", "NVIDIA", "AAPL", "VOO", "700001", "USD", "AED", "5445", "1086"] { #expect(!r.kept.contains(word)) }
    // A failure is remembered by the name of its case, and only a name it knows is read back.
    for failure in BrokerFailure.allCases {
      #expect(LiveBrokerConnector.failure(named: LiveBrokerConnector.name(failure)) == failure)
    }
    #expect(LiveBrokerConnector.failure(named: Flex.account) == nil)
  }

  @Test func overTheLiveStoreAStatementIsOneOpThatNamesNoAccount() async throws {
    let l = try await LiveInvestmentsTests.live()
    let suite = "broker.connector.tests.livestore"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    let time = Time(ms: Self.start)
    let broker = Broker(time: time)
    let secrets = MemorySecretStore()
    let ids = IDs()
    let c = LiveBrokerConnector(
      store: l.store, secrets: secrets, prefs: DevicePrefsStore(defaults: defaults), transport: broker,
      clock: { time.date }, sleep: { time.wait($0) }, newID: { ids.next($0) })
    let before = try l.pending().count

    try await c.connect(queryID: Flex.queryID, token: Flex.token)
    await l.store.writesFinished()
    #expect(!l.failed.raised)
    var ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["broker_statement"])
    let first = try #require(l.investments.liveStatements.first)
    #expect(first.connection == IDs.id("bc_", 1) && first.id == IDs.id("bs_", 2))
    #expect(first.positions == Flex.holdings && first.cash == Flex.balances)
    #expect(try l.mapped() == l.investments)
    #expect(LiveBrokerConnector.held(secrets) == [first.connection])
    let op = String(decoding: try #require(ops.first).opJSON, as: UTF8.self)
    #expect(op.contains("NVDA"))
    for secret in Flex.named + [Flex.token, Flex.queryID, Flex.reference] { #expect(!op.contains(secret), "\(secret) in the op") }

    // The same statement the next day: fetched, and no op.
    time.pass(hours: 13)
    await c.appBecameActive()
    await l.store.writesFinished()
    #expect(broker.asked.count == 4 && c.sync.failure == nil)
    #expect(try l.pending().count == before + 1)

    // Removing it is one more op, and the log then shows no connection.
    await c.disconnect()
    await l.store.writesFinished()
    ops = try l.written(since: before)
    #expect(ops.map(\.opType) == ["broker_statement", "broker_statement"])
    #expect(try LiveInvestmentsTests.payload(try #require(ops.last))["removed"]?.boolValue == true)
    #expect(try l.mapped().liveStatements.isEmpty && l.investments.liveStatements.isEmpty)
    #expect(secrets.count == 0 && c.sync == BrokerSyncState())

    // Connecting again is a new connection, whatever the fold makes of the old one.
    try await c.connect(queryID: Flex.queryID, token: Flex.token)
    await l.store.writesFinished()
    #expect(!l.failed.raised)
    let second = try #require(l.investments.liveStatements.first)
    #expect(second.connection == IDs.id("bc_", 3) && l.investments.liveStatements.count == 1)
    #expect(try l.mapped() == l.investments)
    #expect(LiveBrokerConnector.held(secrets) == [second.connection])
  }

  // MARK: A report as a statement

  static func held(
    _ key: String, _ symbol: String = "EX", units: Int64 = 1_000_000, price: Int64 = 100_000_000, cost: Int64 = 90_00,
    currency: String = "USD", rate: Int64? = 1_000_000, asset: FlexStatement.Asset = .stock, isCash: Bool = false,
    isLeftOut: Bool = false
  ) -> FlexStatement.Position {
    FlexStatement.Position(
      key: key, symbol: symbol, name: "Example", asset: asset, currency: currency, unitsMicro: units, priceMicro: price,
      costMinor: cost, baseRateMicro: rate, isCash: isCash, isLeftOut: isLeftOut)
  }

  /// What `held` is once it is in a statement.
  static func kept(_ p: FlexStatement.Position, key: String? = nil) -> BrokerPosition {
    BrokerPosition(
      key: key ?? p.key, symbol: p.symbol, name: p.name, market: p.market, asset: p.asset.rawValue, currency: p.currency,
      unitsMicro: p.unitsMicro, priceMicro: p.priceMicro, costMinor: p.costMinor)
  }

  static func mapped(_ positions: [FlexStatement.Position], cash: [FlexStatement.Cash] = []) throws -> FlexImport.Mapped {
    try FlexImport.map(FlexStatement(asOf: friday, base: "USD", positions: positions, cash: cash), today: today)
  }

  /// The first 11 hex digits of the text's SHA-256, worked out here and not by the code under test.
  static func digest(_ text: String) -> String {
    let digits = Array("0123456789abcdef")
    let hex = SHA256.hash(data: Data(text.utf8)).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }
    return String(hex.prefix(11))
  }

  /// What the positions are worth in the base currency, in minor units, when every one can be put there.
  static func worth(_ rows: [(units: Int64, price: Int64, rate: Int64)]) -> Int128 {
    rows.reduce(0) { $0 + BrokerStatementFit.inBase(FixedPoint.worthMinor(unitsMicro: $1.units, priceMicro: $1.price), rateMicro: $1.rate) }
  }

  @Test func theBrokersErrorsAreTheFailuresTheScreensKnow() {
    let want: [(FlexError, BrokerFailure)] = [
      (.tokenExpired, .tokenExpired), (.tokenInvalid, .tokenInvalid), (.queryInvalid, .queryInvalid),
      (.ipRestricted, .ipRestricted), (.notReady, .notReady), (.rateLimited, .rateLimited),
      // A server that fails and a network that does not answer are both "no answer".
      (.server(1003), .noAnswer), (.server(500), .noAnswer), (.server(302), .noAnswer), (.network, .noAnswer),
      // The broker's other documented refusals say to check both values.
      (.refused, .refused),
      // An answer that cannot be read is "unreadable".
      (.malformed, .unreadable()),
    ]
    for (error, failure) in want { #expect(FlexImport.failure(error) == failure) }

    // A report the parser refuses is "unreadable", naming a field only when the query left it out of a
    // section the person can tick it in.
    let report: [(FlexStatementError, BrokerFailure)] = [
      (.missingField(.costBasisMoney), .unreadable(missing: Self.cost)),
      (.missingField(.endingCash), .unreadable(missing: BrokerReportField(name: "Ending Cash", section: "Cash Report"))),
      (.missingField(.toDate), .unreadable()),
      (.badNumber(.markPrice), .unreadable()), (.badCurrency(.currency), .unreadable()), (.badDate(.reportDate), .unreadable()),
      (.notXML, .unreadable()), (.notAStatement, .unreadable()), (.tooLarge, .unreadable()),
    ]
    for (error, failure) in report { #expect(FlexImport.failure(error) == failure) }
  }

  @Test func whatIsNotAHoldingIsLeftOut() throws {
    let nvda = Self.held("700001", "NVDA", units: 45_000_000, price: 168_000_000, cost: 5_445_00)
    let other = Self.held("700007", "EXOTH", asset: .other)
    let m = try Self.mapped(
      [
        nvda,
        // A position of nothing.
        Self.held("700002", "NONE", units: 0),
        // A currency pair and a currency balance: the cash rows already count that money.
        Self.held("700003", "EUR.USD", units: 1_000_000_000, price: 1_080_000, asset: .other, isCash: true),
        Self.held("700004", "USD", units: -250_000_000, price: 1_000_000, asset: .other, isCash: true),
        // Futures and CFDs: their gains and losses settle into cash. Left out, and counted.
        Self.held("700005", "ESZ6", units: 2_000_000, price: 290_000_000_000, asset: .future, isLeftOut: true),
        Self.held("700006", "NQZ6", units: -1_000_000, price: 410_000_000_000, asset: .future, isLeftOut: true),
        Self.held("700009", "EXCFD", units: 100_000_000, price: 12_000_000, asset: .other, isLeftOut: true),
        // Anything else the broker has no better name for stays, as it is.
        other,
        // A future of nothing is nothing, not a position left out.
        Self.held("700008", "CLZ6", units: 0, asset: .future, isLeftOut: true),
      ],
      cash: [
        .init(currency: "AED", amountMinor: 1_086_64), .init(currency: "USD", amountMinor: 0),
        .init(currency: "EUR", amountMinor: -250_01), .init(currency: "AED", amountMinor: 13_36),
        .init(currency: "CHF", amountMinor: 5_00), .init(currency: "CHF", amountMinor: -5_00),
      ])
    #expect(m.positions == [Self.kept(nvda), Self.kept(other)])
    #expect(m.leftOut == 3)
    // A balance of nothing is dropped, and one currency is one row.
    #expect(m.cash == [BrokerCash(currency: "AED", amountMinor: 1_100_00), BrokerCash(currency: "EUR", amountMinor: -250_01)])
    #expect(m.asOf == LocalDate(2026, 10, 9) && m.base == "USD")
    #expect(try Self.mapped([]) == FlexImport.Mapped(asOf: LocalDate(2026, 10, 9), base: "USD", positions: [], cash: [], leftOut: 0))
  }

  @Test func futuresLeftOutAreCountedOnTheConnection() async throws {
    let r = try Self.rig()
    r.broker.answer(report: Flex.report(rows: Flex.friday + Flex.futures))
    let c = try await r.connected()
    #expect(c.sync.leftOut == 2)
    #expect(r.ledger.imported.map(\.positions) == [Flex.holdings])
    // A failed refresh leaves the count as it was; the next statement sets it again.
    r.time.pass(hours: 13)
    r.broker.answer(send: .down)
    await c.refresh()
    #expect(c.sync.leftOut == 2 && c.sync.failure == .noAnswer)
    r.time.pass(seconds: 60)
    r.broker.answer(report: Flex.report(rows: Flex.friday + [Flex.futures[0]]))
    await c.refresh()
    #expect(c.sync.leftOut == 1 && c.sync.failure == nil)
    r.time.pass(seconds: 60)
    r.broker.answer(report: Flex.report())
    await c.refresh()
    #expect(c.sync.leftOut == 0)
    // The holdings never changed, so one statement was written.
    #expect(r.ledger.edits.count == 1)
  }

  @Test func keysFitTheOpAndAreNeverUsedTwice() throws {
    let exact = String(repeating: "B", count: 40)
    let long = String(repeating: "A", count: 41)
    let twin = String(repeating: "C", count: 40)
    let accented = String(repeating: "é", count: 21)
    let wide = "AB" + String(repeating: "界", count: 13)
    let raw = [
      exact, long, twin + "1", twin + "2", "other", "700001", "700001", "700001", accented, wide, "bad\u{7}key",
      "700001~" + Self.digest("700001"), "cash:USD",
    ]
    let positions = raw.enumerated().map { Self.held($1, "EX\($0)") }
    let keys = try Self.mapped(positions).positions.map(\.key)

    // A key that fits is kept as it is, so it is the same from one statement to the next.
    #expect(keys[0] == exact)
    // A longer one is its first 28 bytes, "~" and the first 11 hex digits of its SHA-256.
    #expect(keys[1] == String(repeating: "A", count: 28) + "~" + Self.digest(long))
    // Two that begin alike still differ.
    #expect(keys[2] == String(repeating: "C", count: 28) + "~" + Self.digest(twin + "1"))
    #expect(keys[3] == String(repeating: "C", count: 28) + "~" + Self.digest(twin + "2"))
    // "other" is the folded row's, so no position of the broker's has it.
    #expect(keys[4] == "other~" + Self.digest("other"))
    // A key the report uses twice is used once here.
    #expect(keys[5] == "700001")
    #expect(keys[6] == "700001~" + Self.digest("700001"))
    #expect(keys[7] == "700001~" + Self.digest("700001\u{1f}1"))
    // A key is printable ASCII, so only that part of one is kept, and the digest tells it apart.
    #expect(keys[8] == "~" + Self.digest(accented))
    #expect(keys[9] == "AB~" + Self.digest(wide))
    // What an op cannot carry is taken out.
    #expect(keys[10] == "badkey~" + Self.digest("bad\u{7}key"))
    // A key that is already another's shortened form is told apart from it.
    let twice = "700001~" + Self.digest("700001")
    #expect(keys[11] == twice + "~" + Self.digest(twice))
    // No position takes the id the page gives a cash row.
    #expect(keys[12] == "cash:USD~" + Self.digest("cash:USD"))
    #expect(!BrokerStatementFit.fits("cash:USD") && BrokerStatementFit.fits("cashUSD"))

    #expect(Set(keys).count == raw.count)
    // Every key is one the op carries, and none is a cash row's ("cash:" and a currency): a shortened key
    // ends in its digest.
    #expect(keys.allSatisfy { (1...40).contains($0.utf8.count) && Grammar.isBrokerKey($0) })
    #expect(!keys.contains { $0.hasPrefix(BrokerStatementFit.cashPrefix) && $0.utf8.count == 8 })
    // The same report gives the same keys the next day.
    #expect(try Self.mapped(positions).positions.map(\.key) == keys)
    // Everything else about a position is left as it was.
    #expect(try Self.mapped(positions).positions == zip(positions, keys).map { Self.kept($0, key: $1) })
  }

  @Test func theLargestStayAndOneRowStandsForTheRest() throws {
    // Seventy positions. One is in pounds and the report gives no rate for it; one is in euros and one in
    // yen, with rates; the rest are in the base currency, some marked as worth 1 of it and some not.
    var positions = [
      Self.held("700000", "GBX", units: 1_000_000, price: 1_000_000, cost: 1_00, currency: "GBP", rate: nil),
      // 1,000.00 EUR at 1.25 is 1,250.00 USD.
      Self.held("700001", "EUX", units: 10_000_000, price: 100_000_000, cost: 900_00, currency: "EUR", rate: 1_250_000),
      // 150,000.00 JPY, the largest figure of all, is 975.00 USD at 0.0065.
      Self.held("700002", "JPX", units: 100_000_000, price: 1_500_000_000, cost: 140_000_00, currency: "JPY", rate: 6_500),
    ]
    for i in 3...69 {
      // i × 100.00 USD.
      positions.append(
        Self.held("70\(1000 + i)", "EX\(i)", units: Int64(i) * 1_000_000, cost: Int64(i) * 90_00, rate: i % 2 == 0 ? 1_000_000 : nil))
    }
    let m = try Self.mapped(positions)

    // Sixty rows: the pounds, which cannot be put in base terms and so always stay; the 58 worth most in
    // base terms, in the report's order; and one row for the other 11.
    #expect(m.positions.count == 60)
    let stayed = [0, 1] + Array(13...69)
    #expect(Array(m.positions.dropLast()) == stayed.map { Self.kept(positions[$0]) })
    // The yen and the ten smallest in dollars went: 975.00 + 7,500.00 at a cost of 910.00 + 6,750.00.
    #expect(
      m.positions.last
        == BrokerPosition(
          key: "other", symbol: "other", name: "11 other holdings", asset: "other", currency: "USD", unitsMicro: 1_000_000,
          priceMicro: 8_475_000_000, costMinor: 7_660_00))
    #expect(m.leftOut == 0)

    // No value is dropped: what can be put in base terms is worth the same before and after.
    func rows(_ list: [BrokerPosition]) -> [(units: Int64, price: Int64, rate: Int64)] {
      list.filter { $0.currency != "GBP" }.map { p in
        (units: p.unitsMicro, price: p.priceMicro, rate: p.currency == "EUR" ? 1_250_000 : p.currency == "JPY" ? 6_500 : 1_000_000)
      }
    }
    #expect(Self.worth(rows(m.positions)) == Self.worth(rows(positions.map { Self.kept($0) })))
    #expect(Self.worth(rows(m.positions)) == 24_342_500)
    // And the statement can be written as one op.
    let statement = BrokerStatement(
      id: IDs.id("bs_", 1), connection: IDs.id("bc_", 1), broker: "ibkr", label: "Interactive Brokers", asOf: m.asOf,
      base: m.base, positions: m.positions, cash: m.cash)
    #expect(try #require(BrokerStatementFit.bytes(statement)) <= OpAuthor.maxOpBytes)
  }

  @Test func sixtyPositionsThatFitAreAllKept() throws {
    let sixty = (1...60).map { Self.held("70\(1000 + $0)", "EX\($0)", units: Int64($0) * 1_000_000) }
    #expect(try Self.mapped(sixty).positions == sixty.map { Self.kept($0) })

    // One more, and the two worth least become one row: 59 of the broker's and "other". Those two are
    // worth 100.00 and 200.00, and cost 90.00 each.
    let more = sixty + [Self.held("701061", "EX61", units: 61_000_000)]
    let m = try Self.mapped(more)
    #expect(m.positions.count == 60)
    #expect(Array(m.positions.dropLast()) == more.dropFirst(2).map { Self.kept($0) })
    #expect(
      m.positions.last
        == BrokerPosition(
          key: "other", symbol: "other", name: "2 other holdings", asset: "other", currency: "USD", unitsMicro: 1_000_000,
          priceMicro: 300_000_000, costMinor: 180_00))
  }

  @Test func aFoldedRowThatIsMostlyShortIsOneUnitShort() throws {
    // The two smallest, whichever way they point: 20.00 long and 50.00 short. A price is never negative,
    // so the row is one unit short at 30.00.
    var positions = [
      Self.held("700001", "LNG", units: 2_000_000, price: 10_000_000, cost: 18_00),
      Self.held("700002", "SHT", units: -5_000_000, price: 10_000_000, cost: -45_00),
    ]
    positions += (3...61).map { Self.held("70\(1000 + $0)", "EX\($0)", units: Int64($0) * 1_000_000) }
    let m = try Self.mapped(positions)
    #expect(m.positions.count == 60)
    #expect(
      m.positions.last
        == BrokerPosition(
          key: "other", symbol: "other", name: "2 other holdings", asset: "other", currency: "USD", unitsMicro: -1_000_000,
          priceMicro: 30_000_000, costMinor: -27_00))
    // A short position worth more than a long one is kept ahead of it: size is what counts.
    let short = Self.held("700099", "BIG", units: -900_000_000, cost: -80_000_00)
    let ranked = try Self.mapped([short] + positions)
    #expect(ranked.positions.first == Self.kept(short) && ranked.positions.last?.name == "3 other holdings")
  }

  @Test func tooManyPositionsWithNoBaseRateCannotBeKept() throws {
    // Sixty-one positions that cannot be put in base terms: none can be folded, and an op holds sixty.
    let pounds = (1...61).map { Self.held("70\(1000 + $0)", "EX\($0)", currency: "GBP", rate: nil) }
    #expect(throws: BrokerFailure.unreadable()) { try Self.mapped(pounds) }
    #expect(try Self.mapped(Array(pounds.dropLast())).positions.count == 60)
    // Fifty-nine of those and two that can be folded: the two become one row.
    let mixed = Array(pounds.prefix(59)) + [Self.held("702001", "USA"), Self.held("702002", "USB")]
    let m = try Self.mapped(mixed)
    #expect(m.positions.count == 60 && m.positions.last?.name == "2 other holdings")
    #expect(Array(m.positions.dropLast()) == pounds.prefix(59).map { Self.kept($0) })
  }

  @Test func foldingRoundsHalfUpAndNeverUsesAFraction() {
    #expect(BrokerStatementFit.inBase(1, rateMicro: 500_000) == 1)
    #expect(BrokerStatementFit.inBase(1, rateMicro: 499_999) == 0)
    #expect(BrokerStatementFit.inBase(-1, rateMicro: 500_000) == -1)
    #expect(BrokerStatementFit.inBase(-3, rateMicro: 499_999) == -1)
    #expect(BrokerStatementFit.inBase(Int64.max, rateMicro: Int64.max) > 0)
    #expect(BrokerStatementFit.otherName(1) == "1 other holding" && BrokerStatementFit.otherName(11) == "11 other holdings")
    #expect(BrokerStatementFit.otherCount("11 other holdings") == 11 && BrokerStatementFit.otherCount("other") == nil)
    #expect(BrokerStatementFit.head("AB界", bytes: 4) == "AB" && BrokerStatementFit.head("AB界", bytes: 5) == "AB界")
  }

  @Test func moreThanTwentyBalancesCannotBeKept() throws {
    func balances(_ count: Int) -> [FlexStatement.Cash] {
      (0..<count).map { .init(currency: "CA" + String(UnicodeScalar(UInt8(65 + $0))), amountMinor: Int64($0 + 1) * 1_00) }
    }
    #expect(try Self.mapped([], cash: balances(20)).cash.count == 20)
    #expect(throws: BrokerFailure.unreadable()) { try Self.mapped([], cash: balances(21)) }
    // Twenty-one rows of which one is nothing leave twenty.
    var one = balances(21)
    one[4].amountMinor = 0
    #expect(try Self.mapped([], cash: one).cash.count == 20)
  }

  @Test func aStatementDatedAfterTomorrowIsNotOne() throws {
    func dated(_ day: CivilDate?) throws -> LocalDate {
      try FlexImport.map(FlexStatement(asOf: try #require(day), base: "USD"), today: Self.today).asOf
    }
    #expect(try dated(Self.today) == LocalDate(2026, 10, 10))
    #expect(try dated(Self.today.adding(days: 1)) == LocalDate(2026, 10, 11))
    #expect(throws: BrokerFailure.unreadable()) { try dated(Self.today.adding(days: 2)) }
    #expect(throws: BrokerFailure.unreadable()) { try dated(CivilDate(year: 2027, month: 1, day: 1)) }
    // A statement from long ago is still a statement, back to 2000, the first year an op's date can name.
    #expect(try dated(CivilDate(year: 2019, month: 3, day: 29)) == LocalDate(2019, 3, 29))
    #expect(try dated(CivilDate(year: 2000, month: 1, day: 1)) == LocalDate(2000, 1, 1))
    #expect(throws: BrokerFailure.unreadable()) { try dated(CivilDate(year: 1999, month: 12, day: 31)) }
  }

  @Test func aRowTheOpWouldRefuseMakesTheReportUnreadable() throws {
    #expect(throws: BrokerFailure.unreadable()) { try Self.mapped([Self.held("700001", price: -1)]) }
    #expect(throws: BrokerFailure.unreadable()) { try Self.mapped([Self.held("700001", currency: "usd")]) }
    #expect(throws: BrokerFailure.unreadable()) { try Self.mapped([Self.held("700001", currency: "US")]) }
    #expect(throws: BrokerFailure.unreadable()) { try Self.mapped([], cash: [.init(currency: "usd", amountMinor: 1)]) }
    #expect(throws: BrokerFailure.unreadable()) {
      try FlexImport.map(FlexStatement(asOf: Self.friday, base: "US"), today: Self.today)
    }
    // A symbol and a name of any length are fitted, not refused.
    var wordy = Self.held("700001", "A SYMBOL LONGER THAN SIXTEEN BYTES")
    wordy.name = String(repeating: "Example ", count: 20)
    wordy.market = "not a market!"
    let m = try Self.mapped([wordy])
    #expect(m.positions.first?.symbol == "A SYMBOL LONGER")
    #expect(m.positions.first?.name.unicodeScalars.count == 63 && m.positions.first?.market == nil)
  }
}
