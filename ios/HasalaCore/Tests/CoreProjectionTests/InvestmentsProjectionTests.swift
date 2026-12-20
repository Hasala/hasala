import CoreCategorize
import CoreDomain
import CoreReplay
import CoreTime
import CoreWire
import GRDB
import Testing

@testable import CoreProjection

// Synthetic data: fictional companies, no account identifier of any kind.

// A log of investment ops: written by OpAuthor, then folded one op to a blob, the way the pusher
// sends these kinds. So each op has a seq of its own, counted from 1.
struct InvestmentLog {
  static let writer = "ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  static let nowMs: Int64 = 1_791_625_200_000

  var state = State()
  var ownLast: Int64?
  let random = CountingRandom()

  func context() -> AuthorContext {
    AuthorContext(writerID: Self.writer, nowMs: Self.nowMs, ownLastMs: ownLast, maxAuthored: [:], random: random)
  }

  // Writes ops and leaves them out of the fold, as the outbox holds them until they are pushed.
  mutating func author(_ write: (inout OpAuthor) throws -> Void) throws -> [Op] {
    var a = OpAuthor(context())
    try write(&a)
    let blob = try a.build()
    ownLast = blob.lastAuthoredMs
    return blob.ops
  }

  mutating func commit(_ write: (inout OpAuthor) throws -> Void) throws {
    for op in try author(write) {
      try Replay.foldOps([op], seq: state.cursors.hot + 1, writerID: Self.writer, into: &state)
    }
  }
}

@Suite("projection of investments")
struct InvestmentsProjectionTests {
  typealias A = OpAuthor

  static let dictionary = try! MerchantDictionary.bundled().get()
  static let investmentTables = ["holding", "holding_event", "broker_statement", "broker_position", "broker_cash"]

  static func d(_ s: String) -> CivilDate { CivilDate(wire: s)! }

  static func project(_ s: State, pending: [[Op]] = [], into db: DatabaseQueue) throws {
    try Projector.project(s, pending: pending, writerID: InvestmentLog.writer, dictionary: dictionary, projectedAtMs: 0, into: db)
  }

  static func projected(_ s: State, pending: [[Op]] = []) throws -> (DatabaseQueue, LedgerReader) {
    let db = try Projector.open(path: nil)
    try project(s, pending: pending, into: db)
    return (db, LedgerReader(db))
  }

  // What the reader must give for a state: every record with every field, in the fold's order.
  static func rows(of s: State) -> InvestmentRows {
    InvestmentRows(
      holdings: s.holdings.values.map { h in
        HoldingRow(
          id: h.id, name: h.name, kind: h.kind, currency: h.currency, place: h.place, symbol: h.symbol, market: h.market,
          instrument: h.instrument, capMinor: h.capMinor, discountBp: h.discountBp, note: h.note, active: h.active,
          firstSeq: h.firstSeq)
      },
      events: s.holdingEvents.values.map { e in
        HoldingEventRow(
          id: e.id, holding: e.holding, on: e.on, kind: e.kind, unitsMicro: e.unitsMicro, amountMinor: e.amountMinor,
          priceMicro: e.priceMicro, valueMinor: e.valueMinor, note: e.note, void: e.void, seq: e.firstSeq)
      },
      statements: s.brokerStatements.values.map { b in
        BrokerStatementRow(
          connection: b.connection, id: b.id, broker: b.broker, label: b.label, asOf: b.asOf, base: b.base, removed: b.removed,
          seq: b.atSeq,
          positions: b.positions.map { p in
            BrokerPositionRow(
              key: p.key, symbol: p.symbol, name: p.name, market: p.market, asset: p.asset, currency: p.currency,
              unitsMicro: p.unitsMicro, priceMicro: p.priceMicro, costMinor: p.costMinor)
          },
          cash: b.cash.map { BrokerCashRow(currency: $0.currency, amountMinor: $0.amountMinor) })
      })
  }

  static func counts(_ db: DatabaseQueue) throws -> [Int] {
    try db.read { db in try investmentTables.map { try Int.fetchOne(db, sql: "SELECT count(*) FROM \($0)") ?? -1 } }
  }

  static let listed = A.HoldingDraft(
    name: "Example Holdings", kind: .listed, currency: "AED", place: "Broker app", symbol: "EXMPL", market: "DFM", instrument: .shares,
    note: "Bought in two lots")
  static let privateCompany = A.HoldingDraft(
    name: "Lumen Data", kind: .privateCompany, currency: "USD", place: "Pre-IPO broker", instrument: .shares, note: "Two lots\nof 30")
  static let sale = A.HoldingEventDraft(
    holding: "hd_listed", on: d("2026-10-09"), kind: .sell, unitsMicro: 200_000_000, amountMinor: 270_000, note: "Trimmed")

  static func statement(
    _ id: String, connection: String, asOf: String, label: String = "Interactive Brokers", base: String = "USD",
    positions: [A.BrokerPositionDraft] = [], cash: [A.BrokerCashDraft] = [], removed: Bool = false
  ) -> A.BrokerStatementDraft {
    A.BrokerStatementDraft(
      id: id, connection: connection, label: label, asOf: d(asOf), base: base, positions: positions, cash: cash, removed: removed)
  }

  static let stock = A.BrokerPositionDraft(
    key: "100001", symbol: "EXMPL", name: "Example Holdings", market: "NASDAQ", asset: .stock, currency: "USD", unitsMicro: 45_000_000,
    priceMicro: 168_000_000, costMinor: 544_500)
  // A short position: its units and its cost are negative.
  static let shortFund = A.BrokerPositionDraft(
    key: "SMPL B.", symbol: "SMPL B", name: "Sample Fund", asset: .fund, currency: "USD", unitsMicro: -9_000_000,
    priceMicro: 604_000_000, costMinor: -493_200)
  static let bond = A.BrokerPositionDraft(
    key: "000042", symbol: "ABND", name: "Zenith Bond 2030", market: "LSE", asset: .bond, currency: "EUR", unitsMicro: 10_000_000,
    priceMicro: 98_500_000, costMinor: 990_000)
  static let folded = A.BrokerPositionDraft(
    key: "other", symbol: "OTHER", name: "3 other holdings", asset: .other, currency: "AED", unitsMicro: 1_000_000,
    priceMicro: 1_250_000_000, costMinor: 100_000)

  // Four holdings, one of them removed; nine events, one of them void; three connections, one of
  // them removed. The comment on each line is the seq the op is folded at.
  static func portfolio() throws -> InvestmentLog {
    var log = InvestmentLog()
    try log.commit { a in
      try a.setHolding(id: "hd_listed", listed)  // 1
      try a.setHoldingEvent(
        id: "he_buy1",
        A.HoldingEventDraft(holding: "hd_listed", on: d("2026-01-05"), kind: .buy, unitsMicro: 1_200_000_000, amountMinor: 1_224_000))  // 2
      try a.setHoldingEvent(id: "he_mark1", A.HoldingEventDraft(holding: "hd_listed", on: d("2026-10-09"), kind: .mark, priceMicro: 13_450_000))  // 3
      try a.setHolding(
        id: "hd_safe",
        A.HoldingDraft(name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe, capMinor: 800_000_000, discountBp: 2000))  // 4
      try a.setHoldingEvent(id: "he_buy2", A.HoldingEventDraft(holding: "hd_safe", on: d("2025-03-14"), kind: .buy, amountMinor: 1_000_000))  // 5
      try a.setHoldingEvent(
        id: "he_mark2",
        A.HoldingEventDraft(holding: "hd_safe", on: d("2026-03-14"), kind: .mark, valueMinor: 1_000_000, note: "Last round price"))  // 6
      try a.setHoldingEvent(id: "he_sell", sale)  // 7
      try a.setHolding(id: "hd_private", privateCompany)  // 8
      try a.setHoldingEvent(
        id: "he_buy3",
        A.HoldingEventDraft(holding: "hd_private", on: d("2024-08-20"), kind: .buy, unitsMicro: 60_000_000, amountMinor: 555_000))  // 9
      var voided = sale
      voided.void = true
      try a.setHoldingEvent(id: "he_sell", voided)  // 10: the sale is void, and keeps its place
      try a.setHoldingEvent(
        id: "he_convert",
        A.HoldingEventDraft(holding: "hd_safe", on: d("2026-06-01"), kind: .convert, unitsMicro: 5_000_000_000, priceMicro: 2_000_000))  // 11
      try a.setHoldingEvent(id: "he_payout", A.HoldingEventDraft(holding: "hd_safe", on: d("2026-09-01"), kind: .payout, amountMinor: 1_500_000))  // 12
      try a.setHoldingEvent(id: "he_writeoff", A.HoldingEventDraft(holding: "hd_private", on: d("2026-10-10"), kind: .writeoff))  // 13
      var removed = privateCompany
      removed.active = false
      try a.setHolding(id: "hd_private", removed)  // 14: the holding is removed, and its events stay
      try a.setHolding(id: "hd_other", A.HoldingDraft(name: "شركة المثال", kind: .other, currency: "AED"))  // 15
      try a.setBrokerStatement(
        statement("bs_1", connection: "bc_a", asOf: "2026-10-08", positions: [stock], cash: [A.BrokerCashDraft(currency: "USD", amountMinor: 1)]))  // 16
      try a.setBrokerStatement(
        statement("bs_3", connection: "bc_b", asOf: "2026-10-09", label: "Interactive Brokers 2", base: "AED", positions: [folded]))  // 17
      try a.setBrokerStatement(
        statement(
          "bs_2", connection: "bc_a", asOf: "2026-10-09", positions: [stock, shortFund, bond],
          cash: [A.BrokerCashDraft(currency: "USD", amountMinor: -2500), A.BrokerCashDraft(currency: "AED", amountMinor: 108_664)]))  // 18: newer, replaces bs_1
      try a.setBrokerStatement(statement("bs_0", connection: "bc_a", asOf: "2026-10-01", positions: [bond]))  // 19: older, changes nothing
      try a.setBrokerStatement(
        statement("bs_5", connection: "bc_c", asOf: "2026-10-07", positions: [stock], cash: [A.BrokerCashDraft(currency: "USD", amountMinor: 500)]))  // 20
      try a.setBrokerStatement(statement("bs_6", connection: "bc_c", asOf: "2026-10-07", removed: true))  // 21: the connection is removed
    }
    return log
  }

  @Test("holdings, events and statements are read back as the fold left them, field for field")
  func readBack() throws {
    let log = try Self.portfolio()
    #expect(log.state.anomalies.isEmpty, "\(log.state.anomalies)")
    #expect(log.state.cursors.hot == 21)
    let (db, reader) = try Self.projected(log.state)
    let rows = try reader.investments()

    #expect(
      rows.holdings == [
        HoldingRow(
          id: "hd_listed", name: "Example Holdings", kind: "listed", currency: "AED", place: "Broker app", symbol: "EXMPL", market: "DFM",
          instrument: "shares", capMinor: nil, discountBp: nil, note: "Bought in two lots", active: true, firstSeq: 1),
        HoldingRow(
          id: "hd_safe", name: "Qamar Labs", kind: "startup", currency: "USD", place: nil, symbol: nil, market: nil, instrument: "safe",
          capMinor: 800_000_000, discountBp: 2000, note: nil, active: true, firstSeq: 4),
        HoldingRow(
          id: "hd_private", name: "Lumen Data", kind: "private", currency: "USD", place: "Pre-IPO broker", symbol: nil, market: nil,
          instrument: "shares", capMinor: nil, discountBp: nil, note: "Two lots\nof 30", active: false, firstSeq: 8),
        HoldingRow(
          id: "hd_other", name: "شركة المثال", kind: "other", currency: "AED", place: nil, symbol: nil, market: nil, instrument: nil,
          capMinor: nil, discountBp: nil, note: nil, active: true, firstSeq: 15),
      ])

    #expect(
      rows.events == [
        HoldingEventRow(
          id: "he_buy1", holding: "hd_listed", on: "2026-01-05", kind: "buy", unitsMicro: 1_200_000_000, amountMinor: 1_224_000,
          priceMicro: nil, valueMinor: nil, note: nil, void: false, seq: 2),
        HoldingEventRow(
          id: "he_mark1", holding: "hd_listed", on: "2026-10-09", kind: "mark", unitsMicro: nil, amountMinor: nil, priceMicro: 13_450_000,
          valueMinor: nil, note: nil, void: false, seq: 3),
        HoldingEventRow(
          id: "he_buy2", holding: "hd_safe", on: "2025-03-14", kind: "buy", unitsMicro: nil, amountMinor: 1_000_000, priceMicro: nil,
          valueMinor: nil, note: nil, void: false, seq: 5),
        HoldingEventRow(
          id: "he_mark2", holding: "hd_safe", on: "2026-03-14", kind: "mark", unitsMicro: nil, amountMinor: nil, priceMicro: nil,
          valueMinor: 1_000_000, note: "Last round price", void: false, seq: 6),
        // Voided at seq 10: the row says so, and stays where the sale first appeared.
        HoldingEventRow(
          id: "he_sell", holding: "hd_listed", on: "2026-10-09", kind: "sell", unitsMicro: 200_000_000, amountMinor: 270_000,
          priceMicro: nil, valueMinor: nil, note: "Trimmed", void: true, seq: 7),
        HoldingEventRow(
          id: "he_buy3", holding: "hd_private", on: "2024-08-20", kind: "buy", unitsMicro: 60_000_000, amountMinor: 555_000,
          priceMicro: nil, valueMinor: nil, note: nil, void: false, seq: 9),
        HoldingEventRow(
          id: "he_convert", holding: "hd_safe", on: "2026-06-01", kind: "convert", unitsMicro: 5_000_000_000, amountMinor: nil,
          priceMicro: 2_000_000, valueMinor: nil, note: nil, void: false, seq: 11),
        HoldingEventRow(
          id: "he_payout", holding: "hd_safe", on: "2026-09-01", kind: "payout", unitsMicro: nil, amountMinor: 1_500_000, priceMicro: nil,
          valueMinor: nil, note: nil, void: false, seq: 12),
        HoldingEventRow(
          id: "he_writeoff", holding: "hd_private", on: "2026-10-10", kind: "writeoff", unitsMicro: nil, amountMinor: nil,
          priceMicro: nil, valueMinor: nil, note: nil, void: false, seq: 13),
      ])

    // Connections in the order they first appeared, whatever the seq of the statement each one kept.
    #expect(
      rows.statements == [
        BrokerStatementRow(
          connection: "bc_a", id: "bs_2", broker: "ibkr", label: "Interactive Brokers", asOf: "2026-10-09", base: "USD", removed: false,
          seq: 18,
          positions: [
            BrokerPositionRow(
              key: "100001", symbol: "EXMPL", name: "Example Holdings", market: "NASDAQ", asset: "stock", currency: "USD",
              unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 544_500),
            BrokerPositionRow(
              key: "SMPL B.", symbol: "SMPL B", name: "Sample Fund", market: nil, asset: "fund", currency: "USD", unitsMicro: -9_000_000,
              priceMicro: 604_000_000, costMinor: -493_200),
            BrokerPositionRow(
              key: "000042", symbol: "ABND", name: "Zenith Bond 2030", market: "LSE", asset: "bond", currency: "EUR",
              unitsMicro: 10_000_000, priceMicro: 98_500_000, costMinor: 990_000),
          ],
          cash: [BrokerCashRow(currency: "USD", amountMinor: -2500), BrokerCashRow(currency: "AED", amountMinor: 108_664)]),
        BrokerStatementRow(
          connection: "bc_b", id: "bs_3", broker: "ibkr", label: "Interactive Brokers 2", asOf: "2026-10-09", base: "AED",
          removed: false, seq: 17,
          positions: [
            BrokerPositionRow(
              key: "other", symbol: "OTHER", name: "3 other holdings", market: nil, asset: "other", currency: "AED", unitsMicro: 1_000_000,
              priceMicro: 1_250_000_000, costMinor: 100_000)
          ], cash: []),
        BrokerStatementRow(
          connection: "bc_c", id: "bs_6", broker: "ibkr", label: "Interactive Brokers", asOf: "2026-10-07", base: "USD", removed: true,
          seq: 21, positions: [], cash: []),
      ])

    // The same, said the other way: the rows are the state's records, each with every field.
    #expect(rows == Self.rows(of: log.state))
    #expect(!rows.isEmpty)
    #expect(try Self.counts(db) == [4, 9, 3, 4, 2])
    // Text comes back byte for byte.
    #expect(Array(rows.holdings[3].name.utf8) == Array("شركة المثال".utf8))
    #expect(Array(rows.holdings[2].note!.utf8) == Array("Two lots\nof 30".utf8))
    // Nothing else in the projection is touched by these kinds.
    #expect(try reader.accounts().isEmpty && reader.activity().isEmpty)
    #expect(try reader.isUsable())
  }

  @Test("with no investments the reader gives empty lists")
  func none() throws {
    let (db, reader) = try Self.projected(State())
    #expect(try reader.investments() == .empty)
    #expect(try reader.investments().isEmpty)
    #expect(try Self.counts(db) == [0, 0, 0, 0, 0])
  }

  @Test("ops still in the outbox are projected too, and a group's ops keep their order at one seq")
  func pending() throws {
    var log = InvestmentLog()
    try log.commit { a in
      try a.setHolding(id: "hd_listed", Self.listed)  // 1
      try a.setHoldingEvent(id: "he_sell", Self.sale)  // 2
      try a.setBrokerStatement(Self.statement("bs_1", connection: "bc_a", asOf: "2026-10-08", positions: [Self.stock]))  // 3
    }
    let confirmed = log.state
    // One save of two new holdings with their events. Ids are chosen so that no sort by id gives the written order.
    let added = try log.author { a in
      try a.setHolding(id: "hd_zz", A.HoldingDraft(name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .safe))
      try a.setHoldingEvent(id: "he_zz", A.HoldingEventDraft(holding: "hd_zz", on: Self.d("2025-03-14"), kind: .buy, amountMinor: 1_000_000))
      try a.setHoldingEvent(id: "he_mm", A.HoldingEventDraft(holding: "hd_zz", on: Self.d("2026-03-14"), kind: .mark, valueMinor: 1_000_000))
      try a.setHolding(id: "hd_aa", Self.privateCompany)
      try a.setHoldingEvent(id: "he_aa", A.HoldingEventDraft(holding: "hd_aa", on: Self.d("2024-08-20"), kind: .buy, amountMinor: 555_000))
    }
    let voided = try log.author { a in
      var sale = Self.sale
      sale.void = true
      try a.setHoldingEvent(id: "he_sell", sale)
    }
    let renamed = try log.author { a in
      var listed = Self.listed
      listed.name = "Example Holdings PJSC"
      try a.setHolding(id: "hd_listed", listed)
    }
    let newer = try log.author { a in
      try a.setBrokerStatement(
        Self.statement(
          "bs_2", connection: "bc_a", asOf: "2026-10-09", positions: [Self.shortFund, Self.stock],
          cash: [A.BrokerCashDraft(currency: "AED", amountMinor: 108_664)]))
    }
    #expect(added.count == 5 && voided.count == 1 && renamed.count == 1 && newer.count == 1)

    let db = try Projector.open(path: nil)
    let reader = LedgerReader(db)
    try Self.project(confirmed, pending: [added, voided, renamed, newer], into: db)
    let rows = try reader.investments()
    // An edit and a void keep the seq of the first write; what is new takes the seq of its group.
    #expect(rows.holdings.map(\.id) == ["hd_listed", "hd_zz", "hd_aa"])
    #expect(rows.holdings.map(\.firstSeq) == [1, 4, 4])
    #expect(rows.holdings.map(\.name) == ["Example Holdings PJSC", "Qamar Labs", "Lumen Data"])
    #expect(rows.events.map(\.id) == ["he_sell", "he_zz", "he_mm", "he_aa"])
    #expect(rows.events.map(\.seq) == [2, 4, 4, 4])
    #expect(rows.events.map(\.void) == [true, false, false, false])
    #expect(rows.statements.map(\.id) == ["bs_2"] && rows.statements.map(\.seq) == [7])
    #expect(rows.statements[0].positions.map(\.key) == ["SMPL B.", "100001"])
    #expect(rows.statements[0].cash == [BrokerCashRow(currency: "AED", amountMinor: 108_664)])
    let (overlaid, _) = Projector.overlay(confirmed, pending: [added, voided, renamed, newer], writerID: InvestmentLog.writer)
    #expect(overlaid.anomalies.isEmpty, "\(overlaid.anomalies)")
    #expect(rows == Self.rows(of: overlaid))
    let meta = try #require(try reader.meta())
    #expect(meta.cursorHot == 3 && meta.pendingOps == 8)

    // The outbox hands each op over on its own: every one then has a seq of its own, in the order written.
    let single = (added + voided + renamed + newer).map { [$0] }
    try Self.project(confirmed, pending: single, into: db)
    let apart = try reader.investments()
    #expect(apart.holdings.map(\.firstSeq) == [1, 4, 7])
    #expect(apart.events.map(\.id) == ["he_sell", "he_zz", "he_mm", "he_aa"] && apart.events.map(\.seq) == [2, 5, 6, 8])
    #expect(apart.statements.map(\.seq) == [11])
    #expect(apart == Self.rows(of: Projector.overlay(confirmed, pending: single, writerID: InvestmentLog.writer).0))

    // The overlay is rebuilt each time: without the outbox, only what is confirmed is left.
    try Self.project(confirmed, into: db)
    let plain = try reader.investments()
    #expect(plain == Self.rows(of: confirmed))
    #expect(plain.holdings.map(\.name) == ["Example Holdings"] && plain.events.map(\.void) == [false])
    #expect(plain.statements.map(\.id) == ["bs_1"] && plain.statements[0].positions.count == 1 && plain.statements[0].cash.isEmpty)
    #expect(try reader.meta()?.pendingOps == 0)
  }

  @Test("each projection replaces the last: rows that are gone from the state are gone from the tables")
  func replaced() throws {
    var log = try Self.portfolio()
    let db = try Projector.open(path: nil)
    let reader = LedgerReader(db)
    try Self.project(log.state, into: db)
    #expect(try Self.counts(db) == [4, 9, 3, 4, 2])

    // A newer statement with fewer rows: the old rows must not stay behind it.
    try log.commit { a in
      try a.setBrokerStatement(Self.statement("bs_7", connection: "bc_a", asOf: "2026-10-11", positions: [Self.bond]))
    }
    try Self.project(log.state, into: db)
    let rows = try reader.investments()
    #expect(rows == Self.rows(of: log.state))
    #expect(rows.statements[0].id == "bs_7" && rows.statements[0].seq == 22)
    #expect(rows.statements[0].positions.map(\.key) == ["000042"] && rows.statements[0].cash.isEmpty)
    #expect(try Self.counts(db) == [4, 9, 3, 2, 0])

    try Self.project(State(), into: db)
    #expect(try reader.investments() == .empty)
    #expect(try Self.counts(db) == [0, 0, 0, 0, 0])
  }

  @Test("positions and cash keep the statement's order, at the most a statement holds")
  func order() throws {
    func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    // 60 positions whose keys, symbols and names are each in a different order from the rows.
    let positions = (0..<60).map { i in
      let n = (i * 37) % 60
      return A.BrokerPositionDraft(
        key: "k\(two(n))", symbol: "S\(two(59 - n))", name: "Holding \(two((n * 7) % 60))", asset: .stock, currency: "USD",
        unitsMicro: Int64(n + 1) * 1_000_000, priceMicro: Int64(i) * 10_000, costMinor: Int64(n) - 30)
    }
    // Twenty different currencies, in an order of their own.
    let currencies = [
      "USD", "AED", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "SGD", "HKD", "INR", "SAR", "QAR", "KWD", "BHD",
      "OMR",
    ]
    let cash = currencies.enumerated().map { i, c in A.BrokerCashDraft(currency: c, amountMinor: Int64(i) * 100 - 500) }
    var log = InvestmentLog()
    try log.commit { a in
      try a.setBrokerStatement(Self.statement("bs_1", connection: "bc_a", asOf: "2026-10-09", positions: positions, cash: cash))
    }
    #expect(log.state.anomalies.isEmpty, "\(log.state.anomalies)")
    let (db, reader) = try Self.projected(log.state)
    let rows = try reader.investments()
    let read = try #require(rows.statements.first)
    #expect(read.positions.count == 60 && read.cash.count == 20)
    #expect(read.positions.map(\.key) == positions.map(\.key))
    #expect(read.positions.map(\.symbol) == positions.map(\.symbol))
    #expect(read.positions.map(\.name) == positions.map(\.name))
    #expect(read.positions.map(\.unitsMicro) == positions.map(\.unitsMicro))
    #expect(read.positions.map(\.priceMicro) == positions.map(\.priceMicro))
    #expect(read.positions.map(\.costMinor) == positions.map(\.costMinor))
    #expect(read.cash == cash.map { BrokerCashRow(currency: $0.currency, amountMinor: $0.amountMinor) })
    #expect(rows == Self.rows(of: log.state))
    let ords = try db.read { db in
      (
        try Int.fetchAll(db, sql: "SELECT ord FROM broker_position ORDER BY rowid"),
        try Int.fetchAll(db, sql: "SELECT ord FROM broker_cash ORDER BY rowid")
      )
    }
    #expect(ords.0 == Array(1...60) && ords.1 == Array(1...20))
  }

  @Test("minor and micro values are stored as integers, and the largest and smallest come back exact")
  func integers() throws {
    let past53: Int64 = (1 << 53) + 1  // the first whole number a double cannot hold
    var log = InvestmentLog()
    try log.commit { a in
      try a.setHolding(
        id: "hd_1", A.HoldingDraft(name: "Qamar Labs", kind: .startup, currency: "USD", instrument: .note, capMinor: .max, discountBp: 10_000))
      try a.setHoldingEvent(id: "he_1", A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-01-05"), kind: .buy, unitsMicro: .max, amountMinor: .max))
      try a.setHoldingEvent(id: "he_2", A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-01-06"), kind: .mark, priceMicro: .max))
      try a.setHoldingEvent(id: "he_3", A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-01-07"), kind: .mark, valueMinor: past53))
      try a.setHoldingEvent(id: "he_4", A.HoldingEventDraft(holding: "hd_1", on: Self.d("2026-01-08"), kind: .mark, priceMicro: 0))
      try a.setBrokerStatement(
        Self.statement(
          "bs_1", connection: "bc_a", asOf: "2026-10-09",
          positions: [
            A.BrokerPositionDraft(
              key: "100001", symbol: "EXMPL", name: "Example Holdings", asset: .stock, currency: "USD", unitsMicro: .min, priceMicro: .max,
              costMinor: .min),
            A.BrokerPositionDraft(
              key: "100002", symbol: "SMPL", name: "Sample Fund", asset: .fund, currency: "USD", unitsMicro: .max, priceMicro: 0,
              costMinor: .max),
            A.BrokerPositionDraft(
              key: "100003", symbol: "ABND", name: "Zenith Bond 2030", asset: .bond, currency: "USD", unitsMicro: past53,
              priceMicro: past53, costMinor: -past53),
          ],
          cash: [A.BrokerCashDraft(currency: "USD", amountMinor: .min), A.BrokerCashDraft(currency: "AED", amountMinor: .max)]))
    }
    #expect(log.state.anomalies.isEmpty, "\(log.state.anomalies)")
    let (db, reader) = try Self.projected(log.state)
    let rows = try reader.investments()
    #expect(rows == Self.rows(of: log.state))
    #expect(rows.holdings.map(\.capMinor) == [.max] && rows.holdings.map(\.discountBp) == [10_000])
    #expect(rows.events.map(\.unitsMicro) == [.max, nil, nil, nil])
    #expect(rows.events.map(\.amountMinor) == [.max, nil, nil, nil])
    #expect(rows.events.map(\.priceMicro) == [nil, .max, nil, 0])
    #expect(rows.events.map(\.valueMinor) == [nil, nil, past53, nil])
    let positions = try #require(rows.statements.first).positions
    #expect(positions.map(\.unitsMicro) == [.min, .max, past53])
    #expect(positions.map(\.priceMicro) == [.max, 0, past53])
    #expect(positions.map(\.costMinor) == [.min, .max, -past53])
    #expect(rows.statements[0].cash.map(\.amountMinor) == [.min, .max])

    // What SQLite holds: an integer, or nothing where the event carries none. Never a real, never text.
    let columns: [(table: String, column: String, optional: Bool)] = [
      ("holding", "cap_minor", false), ("holding", "discount_bp", false), ("holding", "first_seq", false),
      ("holding_event", "units_micro", true), ("holding_event", "amount_minor", true), ("holding_event", "price_micro", true),
      ("holding_event", "value_minor", true), ("holding_event", "seq", false),
      ("broker_statement", "seq", false), ("broker_position", "ord", false), ("broker_position", "units_micro", false),
      ("broker_position", "price_micro", false), ("broker_position", "cost_minor", false), ("broker_cash", "ord", false),
      ("broker_cash", "amount_minor", false),
    ]
    for c in columns {
      let kinds = try db.read { db in try String.fetchAll(db, sql: "SELECT DISTINCT typeof(\(c.column)) FROM \(c.table)") }
      #expect(Set(kinds) == (c.optional ? ["integer", "null"] : ["integer"]), "\(c.table).\(c.column): \(kinds)")
    }
  }

  @Test("the schema is version 15 and holds the five tables, column for column")
  func schema() throws {
    #expect(ProjectionSchema.version == 15)
    let want: [(table: String, columns: [String], key: [String])] = [
      (
        "holding",
        ["id", "name", "kind", "currency", "place", "symbol", "market", "instrument", "cap_minor", "discount_bp", "note", "active", "first_seq"],
        ["id"]
      ),
      (
        "holding_event",
        ["id", "holding", "on_date", "kind", "units_micro", "amount_minor", "price_micro", "value_minor", "note", "void", "seq"], ["id"]
      ),
      ("broker_statement", ["connection", "id", "broker", "label", "as_of", "base", "removed", "seq"], ["connection"]),
      (
        "broker_position",
        ["connection", "ord", "key", "symbol", "name", "market", "asset", "currency", "units_micro", "price_micro", "cost_minor"],
        ["connection", "ord"]
      ),
      ("broker_cash", ["connection", "ord", "currency", "amount_minor"], ["connection", "ord"]),
    ]
    #expect(want.map(\.table) == Self.investmentTables)
    let db = try Projector.open(path: nil)
    for t in want {
      #expect(ProjectionSchema.tables.contains(t.table), "\(t.table)")
      let info = try db.read { db in try Row.fetchAll(db, sql: "PRAGMA table_info(\(t.table))") }
      #expect(info.map { $0["name"] as String } == t.columns, "\(t.table)")
      let key = info.filter { ($0["pk"] as Int) > 0 }.sorted { ($0["pk"] as Int) < ($1["pk"] as Int) }.map { $0["name"] as String }
      #expect(key == t.key, "\(t.table)")
    }
    // A statement's rows come after it in the list, so they are emptied and dropped before it.
    let at = { (t: String) in ProjectionSchema.tables.firstIndex(of: t) ?? -1 }
    #expect(at("broker_statement") >= 0 && at("broker_statement") < at("broker_position") && at("broker_statement") < at("broker_cash"))
  }

  @Test("a projection from version 14 has no investment tables; it is rebuilt with them before it is written")
  func olderVersion() throws {
    let log = try Self.portfolio()
    let db = try Projector.open(path: nil)
    let reader = LedgerReader(db)
    try Self.project(State(), into: db)
    try db.write { db in
      for t in Self.investmentTables.reversed() { try db.execute(sql: "DROP TABLE \(t)") }
      try db.execute(sql: "UPDATE projection_meta SET value = '14' WHERE key = 'projection_version'")
    }
    #expect(try reader.isUsable() == false)
    #expect(throws: (any Error).self) { try reader.investments() }
    try Self.project(log.state, into: db)
    #expect(try reader.isUsable())
    #expect(try reader.meta()?.version == 15)
    #expect(try reader.investments() == Self.rows(of: log.state))
  }

  @Test("the fold canary's investments are read back as folded")
  func canary() throws {
    let s = FoldCanary.state()
    #expect(s.holdings.count == 3 && s.holdingEvents.count == 9 && s.brokerStatements.count == 3)
    let (_, reader) = try Self.projected(s)
    let rows = try reader.investments()
    #expect(rows == Self.rows(of: s))
    #expect(rows.holdings.map(\.id) == ["hd_qamar", "hd_listed", "hd_family"] && rows.holdings.map(\.active) == [true, false, true])
    #expect(rows.events.first { $0.id == "he_5" }?.void == true)
    // The one date that may predate 2000 reads back with the wider reader, and only with it.
    let early = try #require(rows.events.first { $0.id == "he_10" })
    #expect(early.on == "1900-01-01" && early.onDate == CivilDate(year: 1900, month: 1, day: 1) && CivilDate(wire: early.on) == nil)
    #expect(rows.events.allSatisfy { $0.onDate?.wire == $0.on })
    #expect(rows.statements.map(\.connection) == ["bc_1", "bc_2", "bc_3"] && rows.statements.map(\.removed) == [false, true, true])
    #expect(rows.statements.map(\.asOfDate) == [CivilDate(wire: "2026-10-09"), CivilDate(wire: "2026-10-09"), CivilDate(wire: "2026-10-01")])
    #expect(rows.statements.dropFirst().allSatisfy { $0.positions.isEmpty && $0.cash.isEmpty })
    #expect(rows.statements[0].positions.map(\.unitsMicro) == [45_000_000, -9_000_000])
    #expect(rows.statements[0].cash == [BrokerCashRow(currency: "AED", amountMinor: 108_664), BrokerCashRow(currency: "USD", amountMinor: -2500)])
  }

  @Test("a removed statement that still carries rows is refused by the fold, so the tables never hold one")
  func removedWithRows() throws {
    // The author never writes this, and the fold refuses it: a removal carries no positions and no cash.
    let live =
      #"{"v":4,"type":"broker_statement","op_id":"op-1","authored_at":"2026-10-10T08:00:00.000Z","parent_version":null,"payload":{"id":"bs_1","connection":"bc_a","broker":"ibkr","label":"Interactive Brokers","as_of":"2026-10-09","base":"USD","positions":[{"k":"100001","s":"EXMPL","n":"Example Holdings","a":"stock","c":"USD","u":"45000000","p":"168000000","b":"544500"}],"cash":[{"c":"USD","m":"1"}]}}"#
    let removal = live.replacingOccurrences(of: "op-1", with: "op-2").replacingOccurrences(of: "bs_1", with: "bs_2")
      .replacingOccurrences(of: #""cash":[{"c":"USD","m":"1"}]}"#, with: #""cash":[{"c":"USD","m":"1"}],"removed":true}"#)
    var s = State()
    for (seq, op) in [(Int64(1), live), (2, removal)] {
      try Replay.foldBlob(
        PositionedBlob(writerID: InvestmentLog.writer, writerCounter: seq, seq: seq, body: Array(#"{"v":4,"kind":"ops","ops":[\#(op)]}"#.utf8)),
        into: &s)
    }
    #expect(s.anomalies.map(\.kind) == ["invalid_payload"] && s.anomalies.first?.atSeq == 2 && s.unreadable.isEmpty)
    let (_, reader) = try Self.projected(s)
    let rows = try reader.investments()
    #expect(rows == Self.rows(of: s))
    let read = try #require(rows.statements.first)
    #expect(rows.statements.count == 1 && read.id == "bs_1" && !read.removed && read.positions.count == 1 && read.cash.count == 1)
  }
}
