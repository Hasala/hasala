// Investments: holdings you track yourself, what happened to each, and read-only broker statements.
// Money is in minor units (hundredths, every currency). Units and prices are in millionths (`…Micro`):
// millionths of one unit, and of one major currency unit. See `FixedPoint`.

public typealias HoldingID = String
public typealias HoldingEventID = String

public enum HoldingKind: String, Sendable, Hashable, Codable, CaseIterable {
  case listed, startup
  case privateCompany = "private"
  case other, cash
}

public enum HoldingInstrument: String, Sendable, Hashable, Codable, CaseIterable {
  case safe, note, shares, fund, other

  /// A SAFE or a convertible note: it carries a cap and a discount, and has no price until it converts.
  public var convertsLater: Bool { self == .safe || self == .note }
}

public struct HoldingFacts: Sendable, Hashable, Codable {
  public var name: String
  public var kind: HoldingKind
  public var currency: String
  /// Where it is held. Nil means you hold it yourself.
  public var place: String?
  /// For a listed holding only.
  public var symbol: String?
  /// For a listed holding only: "DFM", "NASDAQ".
  public var market: String?
  public var instrument: HoldingInstrument?
  /// The valuation cap of a SAFE or a note.
  public var capMinor: Int64?
  /// The discount of a SAFE or a note, in basis points: 2000 is 20%.
  public var discountBP: Int?
  public var note: String?

  public init(
    name: String, kind: HoldingKind, currency: String, place: String? = nil, symbol: String? = nil,
    market: String? = nil, instrument: HoldingInstrument? = nil, capMinor: Int64? = nil, discountBP: Int? = nil,
    note: String? = nil
  ) {
    self.name = name
    self.kind = kind
    self.currency = currency
    self.place = place
    self.symbol = symbol
    self.market = market
    self.instrument = instrument
    self.capMinor = capMinor
    self.discountBP = discountBP
    self.note = note
  }
}

public struct Holding: Sendable, Hashable, Codable, Identifiable {
  public var id: HoldingID
  public var facts: HoldingFacts
  /// False takes the holding out of every total and list. Its events stay.
  public var active: Bool
  /// Its place in the log.
  public var order: Int

  public init(id: HoldingID, facts: HoldingFacts, active: Bool = true, order: Int = 0) {
    self.id = id
    self.facts = facts
    self.active = active
    self.order = order
  }
}

public enum HoldingEventKind: String, Sendable, Hashable, Codable, CaseIterable {
  case buy, sell, mark, convert, payout, writeoff
}

public struct HoldingEvent: Sendable, Hashable, Codable, Identifiable {
  public var id: HoldingEventID
  public var holding: HoldingID
  public var on: LocalDate
  public var kind: HoldingEventKind
  /// On a conversion, and on a buy or a sale when known.
  public var unitsMicro: Int64?
  /// What was paid or received: on a buy, a sale and a payout.
  public var amountMinor: Int64?
  /// The price of one unit: on a mark (or `valueMinor`), and on a conversion when known.
  public var priceMicro: Int64?
  /// The worth of the whole holding: on a mark (or `priceMicro`).
  public var valueMinor: Int64?
  public var note: String?
  /// A void event counts for nothing and is not listed.
  public var void: Bool
  /// Its place in the log. Events on the same day count in this order.
  public var order: Int

  public init(
    id: HoldingEventID, holding: HoldingID, on: LocalDate, kind: HoldingEventKind, unitsMicro: Int64? = nil,
    amountMinor: Int64? = nil, priceMicro: Int64? = nil, valueMinor: Int64? = nil, note: String? = nil,
    void: Bool = false, order: Int = 0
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
    self.order = order
  }
}

public struct BrokerPosition: Sendable, Hashable, Codable {
  /// Stable within its connection. The holding's id is "<connection>:<key>".
  public var key: String
  public var symbol: String
  public var name: String
  public var market: String?
  /// `stock`, `fund`, `bond`, `option`, `future`, `crypto` or `other`.
  public var asset: String
  public var currency: String
  /// Negative for a short position.
  public var unitsMicro: Int64
  public var priceMicro: Int64
  /// The cost basis, in `currency`.
  public var costMinor: Int64

  public init(
    key: String, symbol: String, name: String, market: String? = nil, asset: String, currency: String,
    unitsMicro: Int64, priceMicro: Int64, costMinor: Int64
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
}

public struct BrokerCash: Sendable, Hashable, Codable {
  public var currency: String
  public var amountMinor: Int64

  public init(currency: String, amountMinor: Int64) {
    self.currency = currency
    self.amountMinor = amountMinor
  }
}

/// What a broker held at one day's close. It carries no account identifier of any kind.
public struct BrokerStatement: Sendable, Hashable, Codable, Identifiable {
  public var id: String
  public var connection: String
  /// "ibkr"
  public var broker: String
  /// "Interactive Brokers". It is the place of every holding in the statement.
  public var label: String
  public var asOf: LocalDate
  public var base: String
  public var positions: [BrokerPosition]
  public var cash: [BrokerCash]
  /// True means the connection was removed: it has nothing to show.
  public var removed: Bool

  public init(
    id: String, connection: String, broker: String, label: String, asOf: LocalDate, base: String,
    positions: [BrokerPosition] = [], cash: [BrokerCash] = [], removed: Bool = false
  ) {
    self.id = id
    self.connection = connection
    self.broker = broker
    self.label = label
    self.asOf = asOf
    self.base = base
    self.positions = positions
    self.cash = cash
    self.removed = removed
  }

  public static let maxPositions = 60
  public static let maxCash = 20
}

public struct InvestmentsState: Sendable, Hashable, Codable {
  public var holdings: [Holding]
  public var events: [HoldingEvent]
  public var statements: [BrokerStatement]

  public init(holdings: [Holding] = [], events: [HoldingEvent] = [], statements: [BrokerStatement] = []) {
    self.holdings = holdings
    self.events = events
    self.statements = statements
  }

  public static let empty = InvestmentsState()

  public func holding(_ id: HoldingID) -> Holding? { holdings.first { $0.id == id } }

  public func event(_ id: HoldingEventID) -> HoldingEvent? { events.first { $0.id == id } }

  /// The statement that stands for each connection (contract 11.3). A removal replaces whatever stands,
  /// whatever its `asOf`, and is final: every statement after it for that connection is ignored. Among live
  /// statements the greatest `asOf` stands, and on a tie the one later in the list (list order is log
  /// order): an older `asOf` that arrives later does not replace a newer one.
  public var standingStatements: [BrokerStatement] {
    var order: [String] = []
    var standing: [String: BrokerStatement] = [:]
    for statement in statements {
      if let held = standing[statement.connection] {
        if held.removed { continue }
        if statement.removed || statement.asOf >= held.asOf { standing[statement.connection] = statement }
      } else {
        order.append(statement.connection)
        standing[statement.connection] = statement
      }
    }
    return order.compactMap { standing[$0] }
  }

  /// What a connection shows today. A removed statement that stands leaves its connection with nothing to show.
  public var liveStatements: [BrokerStatement] { standingStatements.filter { !$0.removed } }
}

/// A new holding: its facts and first buy, and a mark when you know what it is worth today. Give a price of
/// one unit (with units) or the value of the whole holding, not both.
public struct HoldingDraft: Sendable, Hashable {
  public var facts: HoldingFacts
  public var boughtOn: LocalDate
  public var putInMinor: Int64
  public var unitsMicro: Int64?
  public var nowPriceMicro: Int64?
  public var nowValueMinor: Int64?

  public init(
    facts: HoldingFacts, boughtOn: LocalDate, putInMinor: Int64, unitsMicro: Int64? = nil,
    nowPriceMicro: Int64? = nil, nowValueMinor: Int64? = nil
  ) {
    self.facts = facts
    self.boughtOn = boughtOn
    self.putInMinor = putInMinor
    self.unitsMicro = unitsMicro
    self.nowPriceMicro = nowPriceMicro
    self.nowValueMinor = nowValueMinor
  }
}

/// Something that happened to a holding. Each kind takes only its own figures: see `refusal`.
public struct HoldingEventDraft: Sendable, Hashable {
  public var on: LocalDate
  public var kind: HoldingEventKind
  public var unitsMicro: Int64?
  public var amountMinor: Int64?
  public var priceMicro: Int64?
  public var valueMinor: Int64?
  public var note: String?

  public init(
    on: LocalDate, kind: HoldingEventKind, unitsMicro: Int64? = nil, amountMinor: Int64? = nil,
    priceMicro: Int64? = nil, valueMinor: Int64? = nil, note: String? = nil
  ) {
    self.on = on
    self.kind = kind
    self.unitsMicro = unitsMicro
    self.amountMinor = amountMinor
    self.priceMicro = priceMicro
    self.valueMinor = valueMinor
    self.note = note
  }
}
