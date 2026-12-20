import CoreTime
import GRDB

// What the projection holds for investments, as the fold left it. The reader adds nothing and does
// no sums: those are the Kit engine's.
//
// Kinds and dates are the wire strings ("listed", "2026-10-09"). A *Minor value is hundredths of
// its currency. A *Micro value is millionths: unitsMicro of one unit, priceMicro of one major
// currency unit. All of them are whole numbers.

public struct HoldingRow: Sendable, Equatable, Identifiable {
  public var id: String
  public var name: String
  public var kind: String
  public var currency: String
  public var place: String?
  public var symbol: String?
  public var market: String?
  public var instrument: String?
  public var capMinor: Int64?
  public var discountBp: Int64?
  public var note: String?
  // false when the holding was removed: it is out of every total, and its events are still listed.
  public var active: Bool
  // The seq at which the holding first appeared. An edit keeps it.
  public var firstSeq: Int64

  public init(
    id: String, name: String, kind: String, currency: String, place: String? = nil, symbol: String? = nil, market: String? = nil,
    instrument: String? = nil, capMinor: Int64? = nil, discountBp: Int64? = nil, note: String? = nil, active: Bool, firstSeq: Int64
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.currency = currency
    self.place = place
    self.symbol = symbol
    self.market = market
    self.instrument = instrument
    self.capMinor = capMinor
    self.discountBp = discountBp
    self.note = note
    self.active = active
    self.firstSeq = firstSeq
  }

  init(_ r: Row) {
    id = r["id"]
    name = r["name"]
    kind = r["kind"]
    currency = r["currency"]
    place = r["place"]
    symbol = r["symbol"]
    market = r["market"]
    instrument = r["instrument"]
    capMinor = r["cap_minor"]
    discountBp = r["discount_bp"]
    note = r["note"]
    active = r["active"]
    firstSeq = r["first_seq"]
  }
}

public struct HoldingEventRow: Sendable, Equatable, Identifiable {
  public var id: String
  public var holding: String
  // The civil date the event happened on.
  public var on: String
  public var kind: String
  public var unitsMicro: Int64?
  public var amountMinor: Int64?
  public var priceMicro: Int64?
  public var valueMinor: Int64?
  public var note: String?
  public var void: Bool
  // The seq at which the event first appeared. A later write of the same id (a void, say) keeps it,
  // so the event keeps its place among others dated the same day.
  public var seq: Int64

  public init(
    id: String, holding: String, on: String, kind: String, unitsMicro: Int64? = nil, amountMinor: Int64? = nil,
    priceMicro: Int64? = nil, valueMinor: Int64? = nil, note: String? = nil, void: Bool, seq: Int64
  ) {
    self.id = id
    self.holding = holding
    self.on = on
    self.kind = kind
    self.unitsMicro = unitsMicro
    self.amountMinor = amountMinor
    self.priceMicro = priceMicro
    self.valueMinor = valueMinor
    self.note = note
    self.void = void
    self.seq = seq
  }

  init(_ r: Row) {
    id = r["id"]
    holding = r["holding"]
    on = r["on_date"]
    kind = r["kind"]
    unitsMicro = r["units_micro"]
    amountMinor = r["amount_minor"]
    priceMicro = r["price_micro"]
    valueMinor = r["value_minor"]
    note = r["note"]
    void = r["void"]
    seq = r["seq"]
  }

  // `on` as a date, read with the one wider range the op log has: 1900-01-01 to 2099-12-31
  // (CivilDate.holdingEventYears). Read it here, not with CivilDate(wire:), which starts at 2000.
  public var onDate: CivilDate? { CivilDate(wire: on, years: CivilDate.holdingEventYears) }
}

public struct BrokerPositionRow: Sendable, Equatable {
  // Stable for this position from one statement of the connection to the next.
  public var key: String
  public var symbol: String
  public var name: String
  public var market: String?
  public var asset: String
  public var currency: String
  // Negative for a short position.
  public var unitsMicro: Int64
  public var priceMicro: Int64
  // The cost basis, in `currency`.
  public var costMinor: Int64

  public init(
    key: String, symbol: String, name: String, market: String? = nil, asset: String, currency: String, unitsMicro: Int64,
    priceMicro: Int64, costMinor: Int64
  ) {
    self.key = key
    self.symbol = symbol
    self.name = name
    self.market = market
    self.asset = asset
    self.currency = currency
    self.unitsMicro = unitsMicro
    self.priceMicro = priceMicro
    self.costMinor = costMinor
  }

  init(_ r: Row) {
    key = r["key"]
    symbol = r["symbol"]
    name = r["name"]
    market = r["market"]
    asset = r["asset"]
    currency = r["currency"]
    unitsMicro = r["units_micro"]
    priceMicro = r["price_micro"]
    costMinor = r["cost_minor"]
  }
}

public struct BrokerCashRow: Sendable, Equatable {
  public var currency: String
  public var amountMinor: Int64

  public init(currency: String, amountMinor: Int64) {
    self.currency = currency
    self.amountMinor = amountMinor
  }

  init(_ r: Row) {
    currency = r["currency"]
    amountMinor = r["amount_minor"]
  }
}

// The one statement kept for a connection: a removal, which is final, or else the live statement
// with the greatest (asOf, seq).
public struct BrokerStatementRow: Sendable, Equatable, Identifiable {
  public var connection: String
  public var id: String
  public var broker: String
  public var label: String
  // The civil date the statement is for.
  public var asOf: String
  public var base: String
  // true when the connection was removed: there is nothing to show for it.
  public var removed: Bool
  // The seq of this statement.
  public var seq: Int64
  // In the statement's order.
  public var positions: [BrokerPositionRow]
  public var cash: [BrokerCashRow]

  public init(
    connection: String, id: String, broker: String, label: String, asOf: String, base: String, removed: Bool, seq: Int64,
    positions: [BrokerPositionRow] = [], cash: [BrokerCashRow] = []
  ) {
    self.connection = connection
    self.id = id
    self.broker = broker
    self.label = label
    self.asOf = asOf
    self.base = base
    self.removed = removed
    self.seq = seq
    self.positions = positions
    self.cash = cash
  }

  init(_ r: Row, positions: [BrokerPositionRow], cash: [BrokerCashRow]) {
    connection = r["connection"]
    id = r["id"]
    broker = r["broker"]
    label = r["label"]
    asOf = r["as_of"]
    base = r["base"]
    removed = r["removed"]
    seq = r["seq"]
    self.positions = positions
    self.cash = cash
  }

  // `asOf` as a date: 2000-01-01 to 2099-12-31, the range of every op log date but holding_event.on.
  public var asOfDate: CivilDate? { CivilDate(wire: asOf) }
}

// Each list is in log order: holdings and events by first appearance, statements by the first
// appearance of their connection. Removed holdings, void events and removed connections are
// included, marked as such.
public struct InvestmentRows: Sendable, Equatable {
  public var holdings: [HoldingRow]
  public var events: [HoldingEventRow]
  public var statements: [BrokerStatementRow]

  public static let empty = InvestmentRows()

  public init(holdings: [HoldingRow] = [], events: [HoldingEventRow] = [], statements: [BrokerStatementRow] = []) {
    self.holdings = holdings
    self.events = events
    self.statements = statements
  }

  public var isEmpty: Bool { holdings.isEmpty && events.isEmpty && statements.isEmpty }
}

extension LedgerReader {
  // The three lists come from one read of the database, so they are of the same projection.
  public func investments() throws -> InvestmentRows {
    try db.read { db in
      let holdings = try Row.fetchAll(db, sql: "SELECT * FROM holding ORDER BY first_seq, rowid").map { HoldingRow($0) }
      let events = try Row.fetchAll(db, sql: "SELECT * FROM holding_event ORDER BY seq, rowid").map { HoldingEventRow($0) }
      let statements = try Row.fetchAll(db, sql: "SELECT * FROM broker_statement ORDER BY rowid").map { r in
        let connection: String = r["connection"]
        let positions = try Row.fetchAll(
          db, sql: "SELECT * FROM broker_position WHERE connection = ? ORDER BY ord", arguments: [connection]
        ).map { BrokerPositionRow($0) }
        let cash = try Row.fetchAll(
          db, sql: "SELECT * FROM broker_cash WHERE connection = ? ORDER BY ord", arguments: [connection]
        ).map { BrokerCashRow($0) }
        return BrokerStatementRow(r, positions: positions, cash: cash)
      }
      return InvestmentRows(holdings: holdings, events: events, statements: statements)
    }
  }
}
