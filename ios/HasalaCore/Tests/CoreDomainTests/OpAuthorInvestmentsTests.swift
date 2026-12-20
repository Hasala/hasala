import CoreJSON
import CoreReplay
import CoreTime
import CoreWire
import Foundation
import HasalaText
import Testing

@testable import CoreDomain

// Synthetic data: fictional companies, no account identifier of any kind.
@Suite("OpAuthor: investments")
struct OpAuthorInvestmentsTests {
  typealias A = OpAuthor

  static func d(_ s: String) -> CivilDate { CivilDate(wire: s)! }

  static func payload(_ op: Op) -> String { JSONWriter().string(op.payload) }

  static let investmentTypes: [OpType] = [.holdingSet, .holdingEvent, .brokerStatement]

  // Each op in a blob of its own, the way the pusher sends these kinds.
  static func fold(_ ops: [Op], into s: inout State) throws {
    for op in ops { try Replay.foldOps([op], seq: s.cursors.hot + 1, writerID: w, into: &s) }
  }

  static func position(_ key: String = "100001", name: String = "Example Holdings") -> A.BrokerPositionDraft {
    A.BrokerPositionDraft(
      key: key, symbol: "EXMPL", name: name, market: "NASDAQ", asset: .stock, currency: "USD", unitsMicro: 45_000_000,
      priceMicro: 168_000_000, costMinor: 544_500)
  }

  static func statement(
    _ id: String = "bs_1", connection: String = "bc_1", asOf: String = "2026-10-09", positions: [A.BrokerPositionDraft] = [position()],
    cash: [A.BrokerCashDraft] = [A.BrokerCashDraft(currency: "AED", amountMinor: 108_664)], removed: Bool = false
  ) -> A.BrokerStatementDraft {
    A.BrokerStatementDraft(
      id: id, connection: connection, label: "Interactive Brokers", asOf: d(asOf), base: "USD", positions: positions, cash: cash,
      removed: removed)
  }

  // What a call did: refused outright, or what build() made of it.
  enum Outcome: Equatable {
    case built
    case refused(String)
    case tooLarge(Int)
    case invalid(String)
    case other
  }

  static func outcome(_ f: (inout OpAuthor) throws(AuthorError) -> Void) -> Outcome {
    var a = OpAuthor(ctx())
    do {
      try f(&a)
      _ = try a.build()
      return .built
    } catch {
      switch error {
      case .refused(let why): return .refused(why)
      case .opTooLarge(_, let bytes): return .tooLarge(bytes)
      case .invalidOp(let why): return .invalid(why)
      case .random: return .other
      }
    }
  }

  static func isRefused(_ o: Outcome) -> Bool {
    if case .refused = o { return true }
    return false
  }

  @Test("new ids carry their prefix and are Ids")
  func ids() throws {
    let a = OpAuthor(ctx())
    let made = [try a.newHoldingID(), try a.newHoldingEventID(), try a.newBrokerConnectionID(), try a.newBrokerStatementID()]
    #expect(made.map { String($0.prefix(3)) } == ["hd_", "he_", "bc_", "bs_"])
    for id in made { #expect(id.utf8.count == 35 && Grammar.isID(id)) }
    #expect(Set(made.map { $0.dropFirst(3) }).count == 4)
  }

  @Test("the enums are the fold's closed sets, in its spelling")
  func closedSets() {
    #expect(A.HoldingKind.allCases.map(\.rawValue) == Grammar.holdingKinds)
    #expect(A.HoldingInstrument.allCases.map(\.rawValue) == Grammar.holdingInstruments)
    #expect(A.HoldingEventKind.allCases.map(\.rawValue) == Grammar.holdingEventKinds)
    #expect(A.Broker.allCases.map(\.rawValue) == Grammar.brokers)
    #expect(A.BrokerAsset.allCases.map(\.rawValue) == Grammar.brokerAssets)
    #expect(A.HoldingKind.privateCompany.rawValue == "private")
  }

  // The canary's investment lines, written through the author.
  static func canary(_ a: inout OpAuthor) throws(AuthorError) {
    try a.setHolding(
      id: "hd_qamar",
      A.HoldingDraft(name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe, capMinor: 800_000_000, discountBp: 2000))
    try a.setHoldingEvent(id: "he_1", A.HoldingEventDraft(holding: "hd_qamar", on: d("2025-03-14"), kind: .buy, amountMinor: 1_000_000))
    try a.setHoldingEvent(
      id: "he_2",
      A.HoldingEventDraft(holding: "hd_qamar", on: d("2026-03-14"), kind: .mark, valueMinor: 1_000_000, note: "Last round price"))
    try a.setHolding(
      id: "hd_listed",
      A.HoldingDraft(
        name: "Example Holdings", kind: .listed, currency: "AED", place: "Broker app", symbol: "EXMPL", market: "NASDAQ DUBAI",
        instrument: .shares, note: "Bought in two lots"))
    try a.setHoldingEvent(
      id: "he_3",
      A.HoldingEventDraft(holding: "hd_listed", on: d("2026-01-05"), kind: .buy, unitsMicro: 1_200_000_000, amountMinor: 1_224_000))
    try a.setHoldingEvent(id: "he_4", A.HoldingEventDraft(holding: "hd_listed", on: d("2026-10-09"), kind: .mark, priceMicro: 13_450_000))
    let sale = A.HoldingEventDraft(holding: "hd_listed", on: d("2026-10-09"), kind: .sell, unitsMicro: 200_000_000, amountMinor: 270_000)
    try a.setHoldingEvent(id: "he_5", sale)
    var voided = sale
    voided.void = true
    try a.setHoldingEvent(id: "he_5", voided)
    try a.setHoldingEvent(
      id: "he_6",
      A.HoldingEventDraft(holding: "hd_qamar", on: d("2026-06-01"), kind: .convert, unitsMicro: 5_000_000_000, priceMicro: 2_000_000))
    try a.setHoldingEvent(id: "he_7", A.HoldingEventDraft(holding: "hd_qamar", on: d("2026-09-01"), kind: .payout, amountMinor: 1_500_000))
    try a.setHoldingEvent(id: "he_8", A.HoldingEventDraft(holding: "hd_listed", on: d("2026-10-10"), kind: .writeoff))
    try a.setHoldingEvent(id: "he_9", A.HoldingEventDraft(holding: "hd_missing", on: d("2026-10-10"), kind: .buy, amountMinor: 100))
    try a.setHoldingEvent(id: "he_1", A.HoldingEventDraft(holding: "hd_listed", on: d("2025-03-14"), kind: .buy, amountMinor: 1_000_000))
    try a.setHolding(
      id: "hd_listed",
      A.HoldingDraft(
        name: "Example Holdings PJSC", kind: .listed, currency: "AED", symbol: "EXMPL", market: "DFM", instrument: .shares, active: false))
    try a.setBrokerStatement(
      A.BrokerStatementDraft(
        id: "bs_2", connection: "bc_1", label: "Interactive Brokers", asOf: d("2026-10-09"), base: "USD",
        positions: [
          position(),
          A.BrokerPositionDraft(
            key: "SMPL B.", symbol: "SMPL B", name: "Sample Fund", asset: .fund, currency: "USD", unitsMicro: -9_000_000,
            priceMicro: 604_000_000, costMinor: -493_200),
        ],
        cash: [A.BrokerCashDraft(currency: "AED", amountMinor: 108_664), A.BrokerCashDraft(currency: "USD", amountMinor: -2500)]))
    try a.setBrokerStatement(
      statement("bs_1", asOf: "2026-10-08", positions: [], cash: [A.BrokerCashDraft(currency: "USD", amountMinor: 1)]))
    try a.setBrokerStatement(
      statement(
        "bs_3", connection: "bc_2",
        positions: [
          A.BrokerPositionDraft(
            key: "other", symbol: "OTHER", name: "3 other holdings", asset: .other, currency: "USD", unitsMicro: 1_000_000,
            priceMicro: 1_250_000_000, costMinor: 100_000)
        ], cash: []))
    try a.setBrokerStatement(statement("bs_4", connection: "bc_2", positions: [], cash: [], removed: true))
    try a.setBrokerStatement(
      statement(
        "bs_5", connection: "bc_2", asOf: "2026-10-10",
        positions: [
          A.BrokerPositionDraft(
            key: "other", symbol: "OTHER", name: "3 other holdings", asset: .other, currency: "USD", unitsMicro: 1_000_000,
            priceMicro: 1_300_000_000, costMinor: 100_000)
        ], cash: []))
    try a.setBrokerStatement(
      A.BrokerStatementDraft(
        id: "bs_6", connection: "bc_3", label: "Interactive Brokers 2", asOf: d("2026-10-09"), base: "AED",
        positions: [
          A.BrokerPositionDraft(
            key: "000042", symbol: "ABND", name: "Zenith Bond 2030", market: "LSE", asset: .bond, currency: "EUR", unitsMicro: 10_000_000,
            priceMicro: 98_500_000, costMinor: 990_000)
        ],
        cash: [A.BrokerCashDraft(currency: "EUR", amountMinor: -1250)]))
    try a.setBrokerStatement(
      A.BrokerStatementDraft(id: "bs_7", connection: "bc_3", label: "Interactive Brokers 2", asOf: d("2026-10-01"), base: "AED", removed: true))
    try a.setHolding(id: "hd_family", A.HoldingDraft(name: "Family Trading Co", kind: .privateCompany, currency: "AED", instrument: .shares))
    try a.setHoldingEvent(
      id: "he_10", A.HoldingEventDraft(holding: "hd_family", on: CivilDate(year: 1900, month: 1, day: 1)!, kind: .buy, amountMinor: 5_000_000))
  }

  // The canary's investment ops, and which of them the fold refuses on their own: the lines that pin
  // the rules the first build did not have.
  static func canaryOps() -> (taken: [Op], refused: [Op]) {
    let all = FoldCanary.log().flatMap(\.ops).filter { investmentTypes.contains($0.type) }
    return (all.filter { Replay.payloadProblem($0) == nil }, all.filter { Replay.payloadProblem($0) != nil })
  }

  @Test("the payloads are the canary's, key for key")
  func canaryPayloads() throws {
    var a = OpAuthor(ctx())
    try Self.canary(&a)
    let ops = try a.build().ops
    let canary = Self.canaryOps().taken
    #expect(canary.count == 23 && ops.count == canary.count)
    #expect(ops.map(\.type) == canary.map(\.type))
    for (mine, theirs) in zip(ops, canary) {
      #expect(Self.payload(mine) == Self.payload(theirs), "\(theirs.opID)")
      #expect(mine.v == 4 && mine.entity == nil && mine.parentVersion == nil && mine.ingestID == nil)
    }
    // Three of them spelt out, so the bytes are pinned here as well as against the canary.
    #expect(
      Self.payload(ops[0])
        == #"{"id":"hd_qamar","name":"Qamar Labs","kind":"startup","currency":"USD","place":null,"symbol":null,"market":null,"instrument":"safe","cap_minor":"800000000","discount_bp":2000,"note":null,"active":true}"#
    )
    #expect(
      Self.payload(ops[2])
        == #"{"id":"he_2","holding":"hd_qamar","on":"2026-03-14","kind":"mark","value_minor":"1000000","note":"Last round price","void":false}"#
    )
    #expect(
      Self.payload(ops[14])
        == #"{"id":"bs_2","connection":"bc_1","broker":"ibkr","label":"Interactive Brokers","as_of":"2026-10-09","base":"USD","positions":[{"k":"100001","s":"EXMPL","n":"Example Holdings","m":"NASDAQ","a":"stock","c":"USD","u":"45000000","p":"168000000","b":"544500"},{"k":"SMPL B.","s":"SMPL B","n":"Sample Fund","a":"fund","c":"USD","u":"-9000000","p":"604000000","b":"-493200"}],"cash":[{"c":"AED","m":"108664"},{"c":"USD","m":"-2500"}]}"#
    )
    #expect(Self.payload(ops[17]).hasSuffix(#""positions":[],"cash":[],"removed":true}"#))
    #expect(Self.payload(ops[22]) == #"{"id":"he_10","holding":"hd_family","on":"1900-01-01","kind":"buy","amount_minor":"5000000","void":false}"#)
    // Folded one blob each, they leave what the canary leaves: the same three collections but for the seqs.
    var s = State()
    try Self.fold(ops, into: &s)
    #expect(s.anomalies.map(\.kind) == ["unknown_entity", "invalid_payload"])
    let want = FoldCanary.state()
    func unplaced(_ h: Holding) -> Holding {
      var h = h
      h.firstSeq = 0
      return h
    }
    func unplaced(_ e: HoldingEvent) -> HoldingEvent {
      var e = e
      e.firstSeq = 0
      return e
    }
    func unplaced(_ b: BrokerStatement) -> BrokerStatement {
      var b = b
      b.atSeq = 0
      return b
    }
    #expect(s.holdings.values.map(unplaced) == want.holdings.values.map(unplaced))
    #expect(s.holdingEvents.values.map(unplaced) == want.holdingEvents.values.map(unplaced))
    #expect(s.brokerStatements.values.map(unplaced) == want.brokerStatements.values.map(unplaced))
  }

  @Test("the canary lines the fold refuses: the author refuses each at the call, or fits its text so the fold takes it")
  func canaryRefusals() throws {
    let refused = Self.canaryOps().refused
    #expect(
      refused.map(\.opID) == [
        "canary-v4-107", "canary-v4-108", "canary-v4-109", "canary-v4-110", "canary-v4-111", "canary-v4-112", "canary-v4-115",
      ])
    let stock = A.BrokerPositionDraft(
      key: "100001", symbol: "EXMPL", name: "Example Holdings", asset: .stock, currency: "USD", unitsMicro: 1_000_000,
      priceMicro: 168_000_000, costMinor: 16_800)
    var twice = stock
    twice.unitsMicro = 2_000_000
    twice.costMinor = 33_600
    let fund = A.BrokerPositionDraft(
      key: "100002", symbol: "SMPL", name: "Sample Fund", asset: .fund, currency: "USD", unitsMicro: 1_000_000, priceMicro: 604_000_000,
      costMinor: 60_400)
    func tried(_ d: A.BrokerStatementDraft) -> Outcome { Self.outcome { a throws(AuthorError) in try a.setBrokerStatement(d) } }
    // 107: a key twice. 108: a currency twice. 109: a space at the end of a key. 112: a removal with a cash row.
    #expect(
      tried(Self.statement("bs_8", connection: "bc_4", positions: [stock, twice], cash: []))
        == .refused("positions[1]: the same key as positions[0]"))
    #expect(
      tried(
        Self.statement(
          "bs_9", connection: "bc_4", positions: [],
          cash: [A.BrokerCashDraft(currency: "USD", amountMinor: 100), A.BrokerCashDraft(currency: "USD", amountMinor: 200)]))
        == .refused("cash[1]: the same currency as cash[0]"))
    var spaced = fund
    spaced.key = "100002 "
    #expect(
      tried(Self.statement("bs_10", connection: "bc_4", positions: [spaced], cash: []))
        == .refused("positions[0]: the key must be 1 to 40 bytes of printable ASCII with no space at either end"))
    #expect(
      tried(Self.statement("bs_13", connection: "bc_5", positions: [], cash: [A.BrokerCashDraft(currency: "USD", amountMinor: 5)], removed: true))
        == .refused("a removed connection carries no positions and no cash"))
    // 115: a day before 1900.
    let early = try #require(CivilDate(year: 1899, month: 12, day: 31))
    #expect(
      Self.outcome { a throws(AuthorError) in
        try a.setHoldingEvent(id: "he_11", A.HoldingEventDraft(holding: "hd_family", on: early, kind: .buy, amountMinor: 5_000_000))
      } == .refused("the date must be from 1 Jan 1900 to 31 Dec 2099"))
    // 110 and 111: a broker's symbol and market are fitted, never refused, so the author writes them without the space.
    var symbol = fund
    symbol.symbol = " SMPL"
    var market = fund
    market.market = "NYSE "
    var a = OpAuthor(ctx())
    try a.setBrokerStatement(Self.statement("bs_11", connection: "bc_4", positions: [symbol], cash: []))
    try a.setBrokerStatement(Self.statement("bs_12", connection: "bc_4", positions: [market], cash: []))
    let ops = try a.build().ops
    #expect(ops[0].payload["positions"]?.arrayValue?.first?["s"]?.stringValue == "SMPL")
    #expect(ops[1].payload["positions"]?.arrayValue?.first?["m"]?.stringValue == "NYSE")
    var s = State()
    try Self.fold(ops, into: &s)
    #expect(s.anomalies.isEmpty && s.brokerStatements["bc_4"]?.id == "bs_12")
  }

  @Test("build() gives these kinds no entity and no ingest id, and each op passes the wire codec")
  func envelope() throws {
    var a = OpAuthor(ctx())
    try Self.canary(&a)
    let blob = try a.build()
    for op in blob.ops {
      #expect(op.type.travelsAlone && op.type.isParentFree)
      let again = try OpCodec.decodeBlobOps(try OpCodec.encodeBlobOps([op]))
      #expect(again == [op])
      #expect(Replay.payloadProblem(op) == nil)
    }
  }

  @Test("typed text is tidied: trimmed, an empty optional left out, a symbol and a market in capitals")
  func tidied() throws {
    var a = OpAuthor(ctx())
    try a.setHolding(
      id: "hd_1",
      A.HoldingDraft(
        name: "  Example Holdings  ", kind: .listed, currency: "AED", place: "   ", symbol: " exmpl ", market: " nasdaq \t dubai ",
        note: " \n "))
    try a.setHolding(
      id: "hd_2",
      A.HoldingDraft(name: "Lumen Data", kind: .privateCompany, currency: "USD", place: " Pre-IPO broker ", symbol: "", market: " ", note: " Two lots\nof 30 "))
    try a.setHoldingEvent(id: "he_1", A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-10-09"), kind: .writeoff, note: "  "))
    try a.setHoldingEvent(id: "he_2", A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-10-09"), kind: .writeoff, note: " Gone "))
    try a.setBrokerStatement(
      A.BrokerStatementDraft(id: "bs_1", connection: "bc_1", label: "  Interactive Brokers ", asOf: Self.d("2026-10-09"), base: "USD"))
    let ops = try a.build().ops
    #expect(
      Self.payload(ops[0])
        == #"{"id":"hd_1","name":"Example Holdings","kind":"listed","currency":"AED","place":null,"symbol":"EXMPL","market":"NASDAQ DUBAI","instrument":null,"cap_minor":null,"discount_bp":null,"note":null,"active":true}"#
    )
    #expect(
      Self.payload(ops[1])
        == #"{"id":"hd_2","name":"Lumen Data","kind":"private","currency":"USD","place":"Pre-IPO broker","symbol":null,"market":null,"instrument":null,"cap_minor":null,"discount_bp":null,"note":"Two lots\nof 30","active":true}"#
    )
    #expect(Self.payload(ops[2]) == #"{"id":"he_1","holding":"hd_1","on":"2026-10-09","kind":"writeoff","void":false}"#)
    #expect(Self.payload(ops[3]) == #"{"id":"he_2","holding":"hd_1","on":"2026-10-09","kind":"writeoff","note":"Gone","void":false}"#)
    #expect(
      Self.payload(ops[4])
        == #"{"id":"bs_1","connection":"bc_1","broker":"ibkr","label":"Interactive Brokers","as_of":"2026-10-09","base":"USD","positions":[],"cash":[]}"#
    )
    var s = State()
    try Self.fold(ops, into: &s)
    #expect(s.anomalies.isEmpty, "\(s.anomalies)")
    #expect(s.holdings["hd_2"]?.note == "Two lots\nof 30" && s.brokerStatements["bc_1"]?.label == "Interactive Brokers")
  }

  @Test("a holding's life: added with a buy and a mark, edited, an event voided, then removed")
  func lifecycle() throws {
    var s = State()
    var a = OpAuthor(ctx())
    let id = try a.newHoldingID()
    let draft = A.HoldingDraft(name: "Example Holdings", kind: .listed, currency: "AED", symbol: "EXMPL", market: "DFM")
    try a.setHolding(id: id, draft)
    let buy = try a.newHoldingEventID(), mark = try a.newHoldingEventID()
    let bought = A.HoldingEventDraft(holding: id, on: Self.d("2026-01-05"), kind: .buy, unitsMicro: 1_200_000_000, amountMinor: 1_224_000)
    try a.setHoldingEvent(id: buy, bought)
    try a.setHoldingEvent(id: mark, A.HoldingEventDraft(holding: id, on: Self.d("2026-10-09"), kind: .mark, priceMicro: 13_450_000))
    #expect(a.count == 3)
    try Self.fold(try a.build().ops, into: &s)
    #expect(s.holdings[id]?.active == true && s.holdingEvents[buy]?.amountMinor == 1_224_000 && s.holdingEvents[mark]?.priceMicro == 13_450_000)
    #expect(s.holdingEvents[buy]?.firstSeq == 2 && s.holdingEvents[mark]?.firstSeq == 3)

    var b = OpAuthor(ctx(own: now + 100))
    var edited = draft
    edited.name = "Example Holdings PJSC"
    edited.place = "Broker app"
    try b.setHolding(id: id, edited)
    var voided = bought
    voided.void = true
    try b.setHoldingEvent(id: buy, voided)
    try Self.fold(try b.build().ops, into: &s)
    #expect(s.holdings[id]?.name == "Example Holdings PJSC" && s.holdings[id]?.place == "Broker app" && s.holdings[id]?.firstSeq == 1)
    #expect(s.holdingEvents[buy]?.void == true && s.holdingEvents[buy]?.firstSeq == 2)

    var c = OpAuthor(ctx(own: now + 200))
    edited.active = false
    try c.setHolding(id: id, edited)
    try Self.fold(try c.build().ops, into: &s)
    #expect(s.holdings[id]?.active == false && s.holdingEvents.count == 2 && s.anomalies.isEmpty)
  }

  @Test("the author takes a holding exactly when the fold does", arguments: A.HoldingKind.allCases)
  func holdingMatrix(_ kind: A.HoldingKind) throws {
    let instruments: [A.HoldingInstrument?] = [nil] + A.HoldingInstrument.allCases
    var taken = 0
    for instrument in instruments {
      for bits in 0..<16 {
        let symbol = bits & 1 != 0 ? "EXMPL" : nil, market = bits & 2 != 0 ? "DFM" : nil
        let cap: Int64? = bits & 4 != 0 ? 800_000_000 : nil, discount: Int64? = bits & 8 != 0 ? 2000 : nil
        let draft = A.HoldingDraft(
          name: "Example", kind: kind, currency: "AED", symbol: symbol, market: market, instrument: instrument, capMinor: cap,
          discountBp: discount)
        let listedOnly = kind == .listed || (symbol == nil && market == nil)
        let convertibleOnly = instrument == .safe || instrument == .note || (cap == nil && discount == nil)
        let got = Self.outcome { a throws(AuthorError) in try a.setHolding(id: "hd_1", draft) }
        #expect(got == .built || Self.isRefused(got), "\(draft): \(got)")
        #expect((got == .built) == (listedOnly && convertibleOnly), "\(draft): \(got)")
        // The fold, given the same keys by a writer that does not check, agrees.
        var raw: [(String, String)] = [("id", "\"hd_1\""), ("name", "\"Example\""), ("kind", "\"\(kind.rawValue)\""), ("currency", "\"AED\"")]
        if let symbol { raw.append(("symbol", "\"\(symbol)\"")) }
        if let market { raw.append(("market", "\"\(market)\"")) }
        if let instrument { raw.append(("instrument", "\"\(instrument.rawValue)\"")) }
        if let cap { raw.append(("cap_minor", "\"\(cap)\"")) }
        if let discount { raw.append(("discount_bp", "\(discount)")) }
        raw.append(("active", "true"))
        #expect(Self.foldTakes("holding_set", raw) == (got == .built), "\(draft)")
        if got == .built { taken += 1 }
      }
    }
    // Listed: 4 symbol and market choices; SAFE and note: 4 cap and discount choices, the other four instruments one.
    #expect(taken == (kind == .listed ? 4 : 1) * (2 * 4 + 4))
  }

  // Folds one raw op after a holding hd_1 exists, and says whether the fold took it without a notice.
  static func foldTakes(_ type: String, _ pairs: [(String, String)]) -> Bool {
    var s = State()
    let json = "{" + pairs.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}"
    func body(_ type: String, _ payload: String, _ id: String) -> [UInt8] {
      Array(
        #"{"v":4,"kind":"ops","ops":[{"v":4,"type":"\#(type)","op_id":"\#(id)","authored_at":"2026-10-09T10:00:00.000Z","parent_version":null,"payload":\#(payload)}]}"#
          .utf8)
    }
    let holding = #"{"id":"hd_1","name":"Example","kind":"other","currency":"AED","active":true}"#
    do {
      if type != "holding_set" {
        try Replay.foldBlob(PositionedBlob(writerID: w, writerCounter: 1, seq: 1, body: body("holding_set", holding, "op-1")), into: &s)
      }
      try Replay.foldBlob(PositionedBlob(writerID: w, writerCounter: 2, seq: 2, body: body(type, json, "op-2")), into: &s)
    } catch {
      return false
    }
    return s.anomalies.isEmpty && s.unreadable.isEmpty
  }

  @Test("the author takes an event exactly when the fold does", arguments: A.HoldingEventKind.allCases)
  func eventMatrix(_ kind: A.HoldingEventKind) throws {
    var taken = 0
    for bits in 0..<16 {
      let units: Int64? = bits & 1 != 0 ? 1_200_000_000 : nil, amount: Int64? = bits & 2 != 0 ? 1_224_000 : nil
      let price: Int64? = bits & 4 != 0 ? 13_450_000 : nil, value: Int64? = bits & 8 != 0 ? 1_000_000 : nil
      let draft = A.HoldingEventDraft(
        holding: "hd_1", on: Self.d("2026-10-09"), kind: kind, unitsMicro: units, amountMinor: amount, priceMicro: price, valueMinor: value)
      let want: Bool
      switch kind {
      case .buy, .sell: want = amount != nil && price == nil && value == nil
      case .mark: want = units == nil && amount == nil && (price == nil) != (value == nil)
      case .convert: want = units != nil && amount == nil && value == nil
      case .payout: want = units == nil && amount != nil && price == nil && value == nil
      case .writeoff: want = bits == 0
      }
      let got = Self.outcome { a throws(AuthorError) in try a.setHoldingEvent(id: "he_1", draft) }
      #expect(got == .built || Self.isRefused(got), "\(draft): \(got)")
      #expect((got == .built) == want, "\(draft): \(got)")
      var raw: [(String, String)] = [("id", "\"he_1\""), ("holding", "\"hd_1\""), ("on", "\"2026-10-09\""), ("kind", "\"\(kind.rawValue)\"")]
      if let units { raw.append(("units_micro", "\"\(units)\"")) }
      if let amount { raw.append(("amount_minor", "\"\(amount)\"")) }
      if let price { raw.append(("price_micro", "\"\(price)\"")) }
      if let value { raw.append(("value_minor", "\"\(value)\"")) }
      #expect(Self.foldTakes("holding_event", raw) == want, "\(draft)")
      if want { taken += 1 }
    }
    let ways: [A.HoldingEventKind: Int] = [.buy: 2, .sell: 2, .mark: 2, .convert: 2, .payout: 1, .writeoff: 1]
    #expect(taken == ways[kind])
  }

  @Test("author-side refusals: signs, ranges, grammar and text; a refused call adds nothing")
  func refusals() throws {
    let listed = A.HoldingDraft(name: "Example Holdings", kind: .listed, currency: "AED", symbol: "EXMPL", market: "DFM")
    let safe = A.HoldingDraft(name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe, capMinor: 1, discountBp: 1)
    func holding(_ base: A.HoldingDraft, _ change: (inout A.HoldingDraft) -> Void) -> Outcome {
      var d = base
      change(&d)
      var a = OpAuthor(ctx())
      do {
        try a.setHolding(id: "hd_1", d)
      } catch {
        #expect(a.count == 0)
        if case .refused(let why) = error { return .refused(why) }
        return .other
      }
      return Self.outcome { b throws(AuthorError) in try b.setHolding(id: "hd_1", d) }
    }
    #expect(holding(listed) { _ in } == .built && holding(safe) { _ in } == .built)
    #expect(holding(listed) { $0.symbol = "EX MPL" } == .refused("symbol: 1 to 16 letters, digits, dots or hyphens"))
    #expect(holding(listed) { $0.symbol = "ABCDEFGH.1234-567" } == .refused("symbol: 1 to 16 letters, digits, dots or hyphens"))
    #expect(holding(listed) { $0.symbol = "EXMPL\u{e9}" } == .refused("symbol: 1 to 16 letters, digits, dots or hyphens"))
    #expect(holding(listed) { $0.symbol = "ABCDEFGH.1234-56" } == .built)
    #expect(holding(listed) { $0.market = "NASDAQ/DUBAI" } == .refused("market: 1 to 16 letters, digits, dots, hyphens or spaces"))
    #expect(holding(listed) { $0.market = "NASDAQ DUBAI 1234" } == .refused("market: 1 to 16 letters, digits, dots, hyphens or spaces"))
    #expect(holding(listed) { $0.kind = .other } == .refused("only a listed holding has a symbol or a market"))
    #expect(holding(safe) { $0.symbol = "QMR" } == .refused("only a listed holding has a symbol or a market"))
    #expect(holding(safe) { $0.instrument = .shares } == .refused("only a SAFE or a note has a cap or a discount"))
    #expect(holding(safe) { $0.instrument = nil } == .refused("only a SAFE or a note has a cap or a discount"))
    #expect(holding(safe) { $0.capMinor = -1 } == .refused("the cap cannot be negative"))
    #expect(holding(safe) { $0.capMinor = 0 } == .built && holding(safe) { $0.capMinor = .max } == .built)
    #expect(holding(safe) { $0.discountBp = -1 } == .refused("the discount must be 0 to 10000 basis points"))
    #expect(holding(safe) { $0.discountBp = 10_001 } == .refused("the discount must be 0 to 10000 basis points"))
    #expect(holding(safe) { $0.discountBp = 0 } == .built && holding(safe) { $0.discountBp = 10_000 } == .built)
    #expect(holding(safe) { $0.instrument = .note } == .built)
    // A note is 280 bytes at most, counted after trimming.
    #expect(holding(listed) { $0.note = String(repeating: "n", count: 280) } == .built)
    #expect(holding(listed) { $0.note = "  " + String(repeating: "n", count: 280) + "  " } == .built)
    #expect(holding(listed) { $0.note = String(repeating: "n", count: 281) } == .refused("note: tooManyBytes(max: 280)"))
    #expect(holding(listed) { $0.note = String(repeating: "\u{e9}", count: 141) } == .refused("note: tooManyBytes(max: 280)"))
    #expect(holding(listed) { $0.note = String(repeating: "n", count: 3000) } == .refused("note: tooManyBytes(max: 280)"))
    // Text the fold would refuse is refused by build(), with the rule it broke.
    #expect(Self.isRefused(holding(listed) { $0.name = "   " }))
    #expect(holding(listed) { $0.name = String(repeating: "N", count: 65) } == .refused("name: tooManyScalars(max: 64)"))
    #expect(holding(listed) { $0.name = "Ex\u{7}ample" } == .refused("name: forbiddenScalar(7)"))
    #expect(holding(listed) { $0.place = String(repeating: "P", count: 65) } == .refused("place: tooManyScalars(max: 64)"))
    #expect(holding(listed) { $0.note = "Two\u{202e}lots" } == .refused("note: forbiddenScalar(8238)"))
    // A currency the fold would refuse is refused at the call.
    for bad in ["aed", "AE", "AEDX", "", " AED", "A\u{c9}D"] {
      #expect(holding(listed) { $0.currency = bad } == .refused("currency: three capital letters, such as AED"), "\(bad)")
    }

    func event(_ kind: A.HoldingEventKind, _ change: (inout A.HoldingEventDraft) -> Void) -> Outcome {
      var d = A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-10-09"), kind: kind)
      change(&d)
      var a = OpAuthor(ctx())
      do {
        try a.setHoldingEvent(id: "he_1", d)
      } catch {
        #expect(a.count == 0)
        if case .refused(let why) = error { return .refused(why) }
        return .other
      }
      return Self.outcome { b throws(AuthorError) in try b.setHoldingEvent(id: "he_1", d) }
    }
    #expect(event(.buy) { $0.amountMinor = 0 } == .built)
    #expect(event(.buy) { _ in } == .refused("a buy, a sale or a payout needs an amount"))
    #expect(event(.sell) { $0.unitsMicro = 5 } == .refused("a buy, a sale or a payout needs an amount"))
    #expect(event(.payout) { _ in } == .refused("a buy, a sale or a payout needs an amount"))
    #expect(event(.buy) { $0.amountMinor = -1 } == .refused("the amount cannot be negative"))
    #expect(event(.buy) { $0.amountMinor = 1; $0.unitsMicro = 0 } == .refused("the units must be more than 0"))
    #expect(event(.sell) { $0.amountMinor = 1; $0.unitsMicro = -5 } == .refused("the units must be more than 0"))
    #expect(event(.convert) { _ in } == .refused("a conversion needs its units"))
    #expect(event(.convert) { $0.unitsMicro = 0 } == .refused("the units must be more than 0"))
    #expect(event(.convert) { $0.unitsMicro = 1; $0.priceMicro = 0 } == .built)
    #expect(event(.convert) { $0.unitsMicro = 1; $0.priceMicro = -1 } == .refused("the price cannot be negative"))
    #expect(event(.convert) { $0.unitsMicro = 1; $0.amountMinor = 1 } == .refused("only a buy, a sale or a payout carries an amount"))
    #expect(event(.mark) { $0.priceMicro = 1; $0.unitsMicro = 1 } == .refused("only a buy, a sale or a conversion carries units"))
    #expect(event(.mark) { $0.priceMicro = 1; $0.amountMinor = 1 } == .refused("only a buy, a sale or a payout carries an amount"))
    #expect(event(.mark) { _ in } == .refused("a mark carries either a price or a value"))
    #expect(event(.mark) { $0.priceMicro = 1; $0.valueMinor = 1 } == .refused("a mark carries either a price or a value"))
    #expect(event(.mark) { $0.valueMinor = -1 } == .refused("the value cannot be negative"))
    #expect(event(.mark) { $0.priceMicro = -1 } == .refused("the price cannot be negative"))
    #expect(event(.mark) { $0.valueMinor = 0 } == .built && event(.mark) { $0.priceMicro = 0 } == .built)
    #expect(event(.buy) { $0.amountMinor = 1; $0.priceMicro = 1 } == .refused("only a mark or a conversion carries a price"))
    #expect(event(.buy) { $0.amountMinor = 1; $0.valueMinor = 1 } == .refused("only a mark carries a value"))
    #expect(event(.payout) { $0.amountMinor = 1; $0.unitsMicro = 1 } == .refused("only a buy, a sale or a conversion carries units"))
    #expect(event(.writeoff) { $0.amountMinor = 1 } == .refused("only a buy, a sale or a payout carries an amount"))
    #expect(event(.writeoff) { $0.note = String(repeating: "n", count: 281) } == .refused("note: tooManyBytes(max: 280)"))
    #expect(event(.writeoff) { $0.note = "a\u{0}b" } == .refused("note: forbiddenScalar(0)"))
    #expect(event(.writeoff) { $0.void = true } == .built)
    // An event's date is from 1 Jan 1900 to 31 Dec 2099, the one date in the op log that may predate 2000.
    for (y, m, day, ok) in [
      (1900, 1, 1, true), (1999, 12, 31, true), (2000, 1, 1, true), (2099, 12, 31, true), (1904, 2, 29, true),
      (1899, 12, 31, false), (2100, 1, 1, false), (0, 1, 1, false), (9999, 12, 31, false), (1800, 6, 1, false),
    ] {
      let on = try #require(CivilDate(year: y, month: m, day: day))
      let got = event(.writeoff) { $0.on = on }
      #expect(got == (ok ? Outcome.built : Outcome.refused("the date must be from 1 Jan 1900 to 31 Dec 2099")), "\(on)")
    }
    // The author does not refuse a future date: the app does, with a sentence the form can show.
    #expect(event(.writeoff) { $0.on = Self.d("2099-06-01") } == .built)
    // An id the fold would refuse is an author bug, caught by build().
    if case .invalid(let why) = event(.writeoff, { $0.holding = "hd 1" }) {
      #expect(why.contains("holding must be an Id"))
    } else {
      Issue.record("a holding id with a space was not caught")
    }
  }

  @Test("a statement's limits: 60 positions, 20 balances, the key grammar, no repeats, no rows on a removal, its dates")
  func statementRefusals() throws {
    func tried(_ d: A.BrokerStatementDraft) -> Outcome {
      var a = OpAuthor(ctx())
      do {
        try a.setBrokerStatement(d)
      } catch {
        #expect(a.count == 0)
        switch error {
        case .refused(let why): return .refused(why)
        case .opTooLarge(_, let bytes): return .tooLarge(bytes)
        default: return .other
        }
      }
      return Self.outcome { b throws(AuthorError) in try b.setBrokerStatement(d) }
    }
    let small = { (i: Int) in
      A.BrokerPositionDraft(key: "k\(i)", symbol: "S\(i)", name: "N\(i)", asset: .stock, currency: "USD", unitsMicro: 1, priceMicro: 1, costMinor: 1)
    }
    let coin = A.BrokerCashDraft(currency: "USD", amountMinor: 1)
    let twenty = [
      "AED", "USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "SGD", "HKD", "INR", "SAR", "QAR", "KWD", "BHD", "OMR",
    ].map { A.BrokerCashDraft(currency: $0, amountMinor: 1) }
    #expect(tried(Self.statement(positions: (0..<60).map(small), cash: twenty)) == .built)
    #expect(tried(Self.statement(positions: (0..<61).map(small))) == .refused("a statement holds at most 60 positions"))
    #expect(tried(Self.statement(cash: Array(repeating: coin, count: 21))) == .refused("a statement holds at most 20 cash balances"))
    #expect(tried(Self.statement(removed: true)) == .refused("a removed connection carries no positions and no cash"))
    #expect(tried(Self.statement(positions: [], removed: true)) == .refused("a removed connection carries no positions and no cash"))
    #expect(tried(Self.statement(positions: [], cash: [], removed: true)) == .built)
    let grammar = "the key must be 1 to 40 bytes of printable ASCII with no space at either end"
    #expect(tried(Self.statement(positions: [Self.position(""), small(1)])) == .refused("positions[0]: \(grammar)"))
    #expect(
      tried(Self.statement(positions: [small(0), Self.position(String(repeating: "k", count: 41))])) == .refused("positions[1]: \(grammar)"))
    for bad in ["k\u{7}", " ", "   ", " 100001", "100001 ", "CAF\u{c9}", "CAFE\u{301}", "k\u{7f}", "k\tk", "k\u{a0}k", "k\nk"] {
      #expect(tried(Self.statement(positions: [Self.position(bad)])) == .refused("positions[0]: \(grammar)"), "\(bad.debugDescription)")
    }
    #expect(tried(Self.statement(positions: [Self.position(String(repeating: "k", count: 40))])) == .built)
    #expect(tried(Self.statement(positions: [Self.position("SMPL B.ARCA ~!{}")])) == .built)
    // Two rows with one key, or two balances in one currency, compared byte for byte as the fold does.
    #expect(
      tried(Self.statement(positions: [small(0), Self.position("k1"), small(1)])) == .refused("positions[2]: the same key as positions[1]"))
    #expect(tried(Self.statement(positions: [Self.position("ab"), Self.position("AB")])) == .built)
    #expect(
      tried(Self.statement(cash: [coin, A.BrokerCashDraft(currency: "AED", amountMinor: 0), coin])) == .refused("cash[2]: the same currency as cash[0]"))
    var negative = Self.position()
    negative.priceMicro = -1
    #expect(tried(Self.statement(positions: [negative])) == .refused("positions[0]: the price cannot be negative"))
    // A blank symbol is the key, which the grammar keeps from being blank.
    var blank = Self.position("100009")
    blank.symbol = " \t "
    #expect(tried(Self.statement(positions: [blank])) == .built)
    var spaces = Self.position("   ")
    spaces.symbol = " \t "
    #expect(tried(Self.statement(positions: [spaces])) == .refused("positions[0]: \(grammar)"))
    // A bad label is refused as a label, before anything is measured or added.
    var label = Self.statement()
    label.label = "   "
    if case .refused(let why) = tried(label) { #expect(why.hasPrefix("label: ")) } else { Issue.record("an empty label was taken") }
    label.label = String(repeating: "L", count: 65)
    #expect(tried(label) == .refused("label: tooManyScalars(max: 64)"))
    label.label = String(repeating: "L", count: 9000)
    #expect(tried(label) == .refused("label: tooManyScalars(max: 64)"))
    label.label = "Interactive\u{7}Brokers"
    #expect(tried(label) == .refused("label: forbiddenScalar(7)"))
    // A currency the fold would refuse is refused at the call: the base, a row's, a balance's.
    for bad in ["usd", "US", "USDT", "", "U$D"] {
      var base = Self.statement()
      base.base = bad
      #expect(tried(base) == .refused("base: three capital letters, such as USD"), "\(bad)")
      var row = Self.position()
      row.currency = bad
      #expect(tried(Self.statement(positions: [row])) == .refused("positions[0]: the currency must be three capital letters"), "\(bad)")
      #expect(
        tried(Self.statement(cash: [coin, A.BrokerCashDraft(currency: bad, amountMinor: 1)]))
          == .refused("cash[1]: the currency must be three capital letters"), "\(bad)")
    }
    // as_of: 2000 to 2099, and no later than tomorrow by the author's clock (ctx() is 10 Oct 2026, 13:40 in the UAE).
    let dates: [(Int, Int, Int, Outcome)] = [
      (2026, 10, 11, .built), (2000, 1, 1, .built), (2026, 10, 12, .refused("as_of is later than tomorrow")),
      (2099, 12, 31, .refused("as_of is later than tomorrow")), (1999, 12, 31, .refused("as_of must be from 1 Jan 2000 to 31 Dec 2099")),
      (1900, 1, 1, .refused("as_of must be from 1 Jan 2000 to 31 Dec 2099")),
    ]
    for (y, m, day, want) in dates {
      var dated = Self.statement()
      dated.asOf = try #require(CivilDate(year: y, month: m, day: day))
      #expect(tried(dated) == want, "\(dated.asOf)")
    }
    // A removal is dated too: by the kept statement's day, which is never later than tomorrow.
    var removal = Self.statement(positions: [], cash: [], removed: true)
    removal.asOf = Self.d("2026-10-12")
    #expect(tried(removal) == .refused("as_of is later than tomorrow"))
    // Tomorrow is the author's local day plus one: at 23:59 in the UAE on 10 Oct, the 11th is still the last day taken.
    var late = OpAuthor(AuthorContext(writerID: w, nowMs: now + 10 * 3_600_000 + 19 * 60_000, ownLastMs: nil, maxAuthored: [:], random: Counter()))
    var eleventh = Self.statement()
    eleventh.asOf = Self.d("2026-10-11")
    try late.setBrokerStatement(eleventh)
    var twelfth = eleventh
    twelfth.asOf = Self.d("2026-10-12")
    #expect(throws: AuthorError.refused("as_of is later than tomorrow")) { try late.setBrokerStatement(twelfth) }
    var midnight = OpAuthor(AuthorContext(writerID: w, nowMs: now + 10 * 3_600_000 + 20 * 60_000, ownLastMs: nil, maxAuthored: [:], random: Counter()))
    try midnight.setBrokerStatement(twelfth)
    #expect(late.count == 1 && midnight.count == 1)
    // An id is the author's to mint: a bad one is an author bug, caught by build().
    if case .invalid(let why) = tried(Self.statement(connection: "bc 1")) { #expect(why.contains("connection must be an Id")) } else { Issue.record("connection") }
  }

  @Test("a broker's own text is fitted to what the op carries, so a long description does not cost the statement")
  func brokerText() throws {
    #expect(A.brokerText("  VANGUARD   S&P 500\tETF \n", maxScalars: 64, maxBytes: 256) == "VANGUARD S&P 500 ETF")
    #expect(A.brokerText("A\u{7}B\u{202e}C\u{feff}", maxScalars: 64, maxBytes: 256) == "ABC")
    #expect(A.brokerText("", maxScalars: 64, maxBytes: 256) == "" && A.brokerText(" \u{a0}\u{3000} ", maxScalars: 64, maxBytes: 256) == "")
    // Cut on a scalar, never leaving a space at the end.
    #expect(A.brokerText("abc def", maxScalars: 3, maxBytes: 99) == "abc")
    #expect(A.brokerText("abc def", maxScalars: 4, maxBytes: 99) == "abc")
    #expect(A.brokerText("abc def", maxScalars: 5, maxBytes: 99) == "abc d")
    #expect(A.brokerText("abc def", maxScalars: 99, maxBytes: 4) == "abc")
    #expect(A.brokerText("ab\u{e9}", maxScalars: 99, maxBytes: 3) == "ab" && A.brokerText("ab\u{e9}", maxScalars: 99, maxBytes: 4) == "ab\u{e9}")
    // Composed first: e and a combining acute are one scalar, two bytes.
    #expect(A.brokerText("cafe\u{301}", maxScalars: 4, maxBytes: 99) == "caf\u{e9}")
    let long = String(repeating: "Example Holdings ", count: 10)
    let name = A.brokerText(long, maxScalars: TextRules.labelMaxScalars, maxBytes: TextRules.labelMaxBytes)
    #expect(name.unicodeScalars.count == 64 && name.hasSuffix("Example Holdi") && TextRules.checkLabel(name) == nil)
    let wide = A.brokerText(String(repeating: "\u{1f600}", count: 80), maxScalars: TextRules.labelMaxScalars, maxBytes: TextRules.labelMaxBytes)
    #expect(wide.unicodeScalars.count == 64 && wide.utf8.count == 256 && TextRules.checkLabel(wide) == nil)

    var q = Self.position()
    q.symbol = "EXMPL  261218C00250000"
    #expect(A.brokerSymbol(q) == "EXMPL 261218C002" && A.brokerSymbol(q).utf8.count == 16)
    q.symbol = " "
    #expect(A.brokerSymbol(q) == "100001")
    q.key = "EXMPL 261218C00250000.CBOE"
    #expect(A.brokerSymbol(q) == "EXMPL 261218C002")
    q.name = "\t"
    #expect(A.brokerName(q) == "EXMPL 261218C002")
    q.name = long
    #expect(A.brokerName(q) == name)
    for (given, want) in [("nasdaq", "NASDAQ"), ("  nyse   arca ", "NYSE ARCA"), ("NASDAQ.NMS", "NASDAQ.NMS"), ("LSE-AIM", "LSE-AIM")] {
      q.market = given
      #expect(A.brokerMarket(q) == want)
    }
    for given in ["", "   ", "N/A", "NASDAQ DUBAI 1234", "BOLSA M\u{c9}XICO"] {
      q.market = given
      #expect(A.brokerMarket(q) == nil, "\(given)")
    }
    q.market = nil
    #expect(A.brokerMarket(q) == nil)

    // A statement with text like that builds and folds with no notice, and its key is kept as given.
    var messy = Self.position("EXMPL 261218C00250000.CBOE", name: long + "\u{7}")
    messy.symbol = "exmpl  261218C00250000"
    messy.market = "cboe/c2"
    var a = OpAuthor(ctx())
    try a.setBrokerStatement(Self.statement(positions: [messy]))
    let ops = try a.build().ops
    var s = State()
    try Self.fold(ops, into: &s)
    let row = try #require(s.brokerStatements["bc_1"]?.positions.first)
    #expect(row.key == "EXMPL 261218C00250000.CBOE" && row.symbol == "exmpl 261218C002" && row.name == name && row.market == nil)
    #expect(s.anomalies.isEmpty, "\(s.anomalies)")
  }

  // The author must never write an op the fold refuses because of its text: build() would call that an
  // author bug (invalidOp), and on another phone it would be a notice.
  @Test("whatever text is typed or a broker sends, the author refuses it or writes an op the fold takes")
  func textIsRefusedOrTaken() throws {
    var texts = [
      "", " ", "\t", "a", "A", "\u{e9}", "e\u{301}", "\u{0}", "a\u{7}b", "\u{202e}abc", "\u{feff}", "x\u{2028}y", "\n", "a\nb", "a\r\nb",
      "NASDAQ DUBAI", "nasdaq.dubai-1", "  spaced   out  ", "\u{a0}x\u{a0}", "\u{3000}", "\u{1f600}", "\u{ff21}\u{ff22}", "A_B", "A/B",
      "\"quoted\"", "back\\slash", "\u{200b}", "a\u{200d}b", "\u{fffd}", "\u{e000}", "\u{10ffff}", "\u{d7ff}", "\u{df}", "\u{130}", "\u{1c5}",
      "EXMPL 261218C00250000", "exmpl\u{301}", "\u{301}", "a\u{85}b", "a\u{2029}b", "\u{1f1e6}\u{1f1ea}",
    ]
    for n in [15, 16, 17, 39, 40, 41, 63, 64, 65, 127, 128, 129, 255, 256, 257, 279, 280, 281, 2000] {
      for unit in ["a", "\u{e9}", "\u{20ac}", "\u{1f600}", "a ", "A.", "e\u{301}"] { texts.append(String(repeating: unit, count: n)) }
    }
    let day = Self.d("2026-10-09")
    var built = 0
    var refused = 0
    func check(_ what: String, _ text: String, _ write: (inout OpAuthor) throws(AuthorError) -> Void) {
      var a = OpAuthor(ctx())
      let ops: [Op]
      do {
        try a.setHolding(id: "hd_1", A.HoldingDraft(name: "Example Holdings", kind: .listed, currency: "AED"))
        try write(&a)
        ops = try a.build().ops
      } catch {
        if case .refused = error { refused += 1 } else { Issue.record("\(what) \(text.debugDescription.prefix(60)): \(error)") }
        return
      }
      built += 1
      var s = State()
      do {
        try Self.fold(ops, into: &s)
      } catch {
        Issue.record("\(what) \(text.debugDescription.prefix(60)): the fold stopped, \(error)")
      }
      #expect(s.anomalies.isEmpty && s.unreadable.isEmpty, "\(what) \(text.debugDescription.prefix(60)): \(s.anomalies)")
      #expect(s.holdings.count + s.holdingEvents.count + s.brokerStatements.count == 2, "\(what) \(text.debugDescription.prefix(60))")
    }
    for t in texts {
      func holding(_ what: String, _ change: (inout A.HoldingDraft) -> Void) {
        var d = A.HoldingDraft(name: "Lumen Data", kind: .listed, currency: "USD")
        change(&d)
        check(what, t) { a throws(AuthorError) in try a.setHolding(id: "hd_2", d) }
      }
      holding("name") { $0.name = t }
      holding("place") { $0.place = t }
      holding("symbol") { $0.symbol = t }
      holding("market") { $0.market = t }
      holding("note") { $0.note = t }
      check("event note", t) { a throws(AuthorError) in
        try a.setHoldingEvent(id: "he_1", A.HoldingEventDraft(holding: "hd_1", on: day, kind: .writeoff, note: t))
      }
      var labelled = Self.statement()
      labelled.label = t
      check("label", t) { a throws(AuthorError) in try a.setBrokerStatement(labelled) }
      func row(_ what: String, _ change: (inout A.BrokerPositionDraft) -> Void) {
        var q = Self.position()
        change(&q)
        check(what, t) { a throws(AuthorError) in try a.setBrokerStatement(Self.statement(positions: [Self.position("100002"), q])) }
      }
      row("row key") { $0.key = t }
      row("row symbol") { $0.symbol = t }
      row("row name") { $0.name = t }
      row("row market") { $0.market = t }
      row("row symbol and key") { $0.symbol = t; $0.key = t }
    }
    #expect(built + refused == texts.count * 12)
    // A broker's symbol, name and market are always fitted, so those three never cost the statement.
    #expect(built > texts.count * 3 && refused > texts.count)
  }

  @Test("a statement over the op size cap is refused by the author with opTooLarge, and nothing is added")
  func sizeCap() throws {
    let longName = String(repeating: "Example Holdings ", count: 4).trimmingCharacters(in: .whitespaces)
    #expect(longName.utf8.count == 67 && A.brokerText(longName, maxScalars: 64, maxBytes: 256).utf8.count == 64)
    let rows = (0..<60).map { Self.position("k\($0)", name: longName) }
    let big = Self.statement(positions: rows)
    let bytes = try A.brokerStatementBytes(big)
    #expect(bytes > A.maxOpBytes)

    var a = OpAuthor(ctx())
    try a.setHolding(id: "hd_1", A.HoldingDraft(name: "Example Holdings", kind: .other, currency: "AED"))
    #expect(throws: AuthorError.opTooLarge(type: "broker_statement", bytes: bytes)) { try a.setBrokerStatement(big) }
    #expect(a.count == 1)

    // The caller trims and asks again, on the same author.
    var kept = rows
    while try A.brokerStatementBytes(Self.statement(positions: kept)) > A.maxOpBytes { kept.removeLast() }
    #expect(kept.count < 60 && kept.count > 30)
    try a.setBrokerStatement(Self.statement(positions: kept))
    #expect(a.count == 2)
    let built = try a.build().ops
    #expect(built.map(\.type) == [.holdingSet, .brokerStatement])
    #expect(A.canonicalSize(built[1]) == (try A.brokerStatementBytes(Self.statement(positions: kept))))
    #expect(A.canonicalSize(built[1]) <= A.maxOpBytes)
  }

  @Test("the size the author measures is the size build() measures, to the byte, at the cap")
  func sizeCapBoundary() throws {
    // Forty-odd rows a little under the cap, then keys padded one byte at a time to land on it.
    var rows = (0..<45).map { Self.position("k\($0)", name: String(repeating: "N", count: 64)) }
    while try A.brokerStatementBytes(Self.statement(positions: rows)) > A.maxOpBytes - 40 { rows.removeLast() }
    var spare = A.maxOpBytes - (try A.brokerStatementBytes(Self.statement(positions: rows)))
    #expect(spare >= 40 && spare <= rows.count * 30)
    for i in rows.indices where spare > 0 {
      let pad = min(spare, 40 - rows[i].key.utf8.count)
      rows[i].key += String(repeating: "x", count: pad)
      spare -= pad
    }
    #expect(spare == 0)
    let atCap = Self.statement(positions: rows)
    #expect(try A.brokerStatementBytes(atCap) == A.maxOpBytes)
    var a = OpAuthor(ctx())
    try a.setBrokerStatement(atCap)
    let op = try #require(try a.build().ops.first)
    #expect(A.canonicalSize(op) == A.maxOpBytes)
    var s = State()
    try Self.fold([op], into: &s)
    #expect(s.anomalies.isEmpty && s.brokerStatements["bc_1"]?.positions.count == rows.count)

    // One byte more is one byte over.
    var over = rows
    let last = try #require(over.indices.last { over[$0].key.utf8.count < 40 })
    over[last].key += "x"
    var b = OpAuthor(ctx())
    #expect(throws: AuthorError.opTooLarge(type: "broker_statement", bytes: A.maxOpBytes + 1)) {
      try b.setBrokerStatement(Self.statement(positions: over))
    }
    #expect(b.count == 0)
  }

  @Test("no account identifier has a place in a statement: the draft has no field for one")
  func noAccountIdentifier() throws {
    var a = OpAuthor(ctx())
    try a.setBrokerStatement(Self.statement())
    let op = try #require(try a.build().ops.first)
    let keys = try #require(op.payload.objectValue).keys
    #expect(keys == ["id", "connection", "broker", "label", "as_of", "base", "positions", "cash"])
    let row = try #require(op.payload["positions"]?.arrayValue?.first?.objectValue)
    #expect(row.keys == ["k", "s", "n", "m", "a", "c", "u", "p", "b"])
    let cash = try #require(op.payload["cash"]?.arrayValue?.first?.objectValue)
    #expect(cash.keys == ["c", "m"])
  }
}
