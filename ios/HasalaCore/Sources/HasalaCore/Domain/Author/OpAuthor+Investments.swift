import CoreJSON
import CoreReplay
import CoreTime
import CoreWire
import Foundation
import HasalaText

// Investments: holding_set, holding_event and broker_statement.
//
// Money is in minor units (hundredths of the currency). Units and prices are in micro units
// (millionths): 1.5 shares is 1_500_000, a price of 13.45 is 13_450_000. No floating point.
//
// Each of these ops travels in a blob of its own (OpType.travelsAlone), so build() may hold several
// and the pusher still sends them one by one, in order.
extension OpAuthor {
  public func newHoldingID() throws(AuthorError) -> String { "hd_" + (try randomHex()) }

  public func newHoldingEventID() throws(AuthorError) -> String { "he_" + (try randomHex()) }

  public func newBrokerConnectionID() throws(AuthorError) -> String { "bc_" + (try randomHex()) }

  public func newBrokerStatementID() throws(AuthorError) -> String { "bs_" + (try randomHex()) }

  public enum HoldingKind: String, Sendable, Equatable, CaseIterable {
    case listed, startup, privateCompany = "private", other, cash
  }

  public enum HoldingInstrument: String, Sendable, Equatable, CaseIterable {
    case safe, note, shares, fund, other
  }

  public struct HoldingDraft: Sendable, Equatable {
    public var name: String
    public var kind: HoldingKind
    public var currency: String
    public var place: String?
    public var symbol: String?
    public var market: String?
    public var instrument: HoldingInstrument?
    public var capMinor: Int64?
    public var discountBp: Int64?
    public var note: String?
    public var active: Bool

    public init(
      name: String, kind: HoldingKind, currency: String, place: String? = nil, symbol: String? = nil, market: String? = nil,
      instrument: HoldingInstrument? = nil, capMinor: Int64? = nil, discountBp: Int64? = nil, note: String? = nil,
      active: Bool = true
    ) {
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
    }
  }

  // Writes the whole holding: the last holding_set for an id wins, key for key, so every key is
  // written and an absent optional is written as null. To remove a holding, write it again with
  // `active: false`; its events stay in the log.
  // Text is tidied as typed text is elsewhere: trimmed, and an optional with nothing left is absent.
  // A symbol and a market are also put in capitals, which is the only spelling the op carries.
  // A currency that is not three capital letters, or a wrong combination, sign or range, is refused
  // here and adds nothing. A name, place or note the text rules refuse is refused by build(), as a
  // label is elsewhere.
  public mutating func setHolding(id: String, _ d: HoldingDraft) throws(AuthorError) {
    if !Grammar.isCurrencyCode(d.currency) { throw .refused("currency: three capital letters, such as AED") }
    let symbol = Self.typed(d.symbol).map(ASCII.uppercased)
    let market = Self.typed(d.market).map { ASCII.uppercased($0.collapsingGoSpace) }
    if d.kind != .listed && (symbol != nil || market != nil) {
      throw .refused("only a listed holding has a symbol or a market")
    }
    if let symbol, !Grammar.isSymbol(symbol) { throw .refused("symbol: 1 to 16 letters, digits, dots or hyphens") }
    if let market, !Grammar.isMarket(market) { throw .refused("market: 1 to 16 letters, digits, dots, hyphens or spaces") }
    let convertible = d.instrument == .safe || d.instrument == .note
    if !convertible && (d.capMinor != nil || d.discountBp != nil) {
      throw .refused("only a SAFE or a note has a cap or a discount")
    }
    if let cap = d.capMinor, cap < 0 { throw .refused("the cap cannot be negative") }
    if let bp = d.discountBp, !(0...Grammar.maxDiscountBp).contains(bp) {
      throw .refused("the discount must be 0 to 10000 basis points")
    }
    let typedNote = try Self.shortNote(d.note)
    // Nothing above has touched the author. From here a bad text is refused by build(), as a label is elsewhere.
    let name = label(d.name, "name")
    var place: String?
    if let typed = Self.typed(d.place) { place = label(typed, "place") }
    var note: String?
    if let typedNote { note = self.note(typedNote, "note") }
    add(
      .holdingSet,
      [
        ("id", .string(id)), ("name", .string(name)), ("kind", .string(d.kind.rawValue)), ("currency", .string(d.currency)),
        ("place", place.map(JSONValue.string) ?? .null), ("symbol", symbol.map(JSONValue.string) ?? .null),
        ("market", market.map(JSONValue.string) ?? .null),
        ("instrument", d.instrument.map { .string($0.rawValue) } ?? .null),
        ("cap_minor", d.capMinor.map { .string(String($0)) } ?? .null),
        ("discount_bp", d.discountBp.map { .number(JSONNumber($0)) } ?? .null),
        ("note", note.map(JSONValue.string) ?? .null), ("active", .bool(d.active)),
      ])
  }

  public enum HoldingEventKind: String, Sendable, Equatable, CaseIterable {
    case buy, sell, mark, convert, payout, writeoff
  }

  // What each kind carries:
  //
  //   kind      unitsMicro  amountMinor  priceMicro  valueMinor
  //   buy       optional    required     -           -
  //   sell      optional    required     -           -
  //   mark      -           -            exactly one of the two
  //   convert   required    -            optional    -
  //   payout    -           required     -           -
  //   writeoff  -           -            -           -
  //
  // Amounts and values are in the holding's own currency.
  public struct HoldingEventDraft: Sendable, Equatable {
    public var holding: String
    public var on: CivilDate
    public var kind: HoldingEventKind
    public var unitsMicro: Int64?
    public var amountMinor: Int64?
    public var priceMicro: Int64?
    public var valueMinor: Int64?
    public var note: String?
    public var void: Bool

    public init(
      holding: String, on: CivilDate, kind: HoldingEventKind, unitsMicro: Int64? = nil, amountMinor: Int64? = nil,
      priceMicro: Int64? = nil, valueMinor: Int64? = nil, note: String? = nil, void: Bool = false
    ) {
      self.holding = holding
      self.on = on
      self.kind = kind
      self.unitsMicro = unitsMicro
      self.amountMinor = amountMinor
      self.priceMicro = priceMicro
      self.valueMinor = valueMinor
      self.note = note
      self.void = void
    }
  }

  // Writes the whole event: the last holding_event for an id wins. To void an event, write it again
  // with `void: true`. An event keeps its holding: the fold refuses an id that comes back under
  // another one. Its date is from 1 Jan 1900 to 31 Dec 2099 (CivilDate.holdingEventYears), the one
  // date in the op log that may predate 2000; the author does not refuse a future date.
  public mutating func setHoldingEvent(id: String, _ d: HoldingEventDraft) throws(AuthorError) {
    if Grammar.holdingEventDate(d.on.wire) == nil { throw .refused("the date must be from 1 Jan 1900 to 31 Dec 2099") }
    let kind = d.kind
    let takesUnits = kind == .buy || kind == .sell || kind == .convert
    let takesAmount = kind == .buy || kind == .sell || kind == .payout
    let takesPrice = kind == .mark || kind == .convert
    if d.unitsMicro != nil && !takesUnits { throw .refused("only a buy, a sale or a conversion carries units") }
    if kind == .convert && d.unitsMicro == nil { throw .refused("a conversion needs its units") }
    if let units = d.unitsMicro, units <= 0 { throw .refused("the units must be more than 0") }
    if takesAmount && d.amountMinor == nil { throw .refused("a buy, a sale or a payout needs an amount") }
    if !takesAmount && d.amountMinor != nil { throw .refused("only a buy, a sale or a payout carries an amount") }
    if let amount = d.amountMinor, amount < 0 { throw .refused("the amount cannot be negative") }
    if d.priceMicro != nil && !takesPrice { throw .refused("only a mark or a conversion carries a price") }
    if let price = d.priceMicro, price < 0 { throw .refused("the price cannot be negative") }
    if d.valueMinor != nil && kind != .mark { throw .refused("only a mark carries a value") }
    if let value = d.valueMinor, value < 0 { throw .refused("the value cannot be negative") }
    if kind == .mark && (d.priceMicro == nil) == (d.valueMinor == nil) {
      throw .refused("a mark carries either a price or a value")
    }
    let typedNote = try Self.shortNote(d.note)
    var note: String?
    if let typedNote { note = self.note(typedNote, "note") }
    var p: [(String, JSONValue)] = [
      ("id", .string(id)), ("holding", .string(d.holding)), ("on", .string(d.on.wire)), ("kind", .string(kind.rawValue)),
    ]
    if let units = d.unitsMicro { p.append(("units_micro", .string(String(units)))) }
    if let amount = d.amountMinor { p.append(("amount_minor", .string(String(amount)))) }
    if let price = d.priceMicro { p.append(("price_micro", .string(String(price)))) }
    if let value = d.valueMinor { p.append(("value_minor", .string(String(value)))) }
    if let note { p.append(("note", .string(note))) }
    p.append(("void", .bool(d.void)))
    add(.holdingEvent, p)
  }

  public enum Broker: String, Sendable, Equatable, CaseIterable {
    case ibkr
  }

  public enum BrokerAsset: String, Sendable, Equatable, CaseIterable {
    case stock, fund, bond, option, future, crypto, other
  }

  public struct BrokerPositionDraft: Sendable, Equatable {
    // Stable for this position from one statement to the next, and one per position.
    public var key: String
    public var symbol: String
    public var name: String
    public var market: String?
    public var asset: BrokerAsset
    public var currency: String
    // Negative for a short position.
    public var unitsMicro: Int64
    public var priceMicro: Int64
    // The cost basis, in `currency`.
    public var costMinor: Int64

    public init(
      key: String, symbol: String, name: String, market: String? = nil, asset: BrokerAsset, currency: String, unitsMicro: Int64,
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
  }

  public struct BrokerCashDraft: Sendable, Equatable {
    public var currency: String
    public var amountMinor: Int64

    public init(currency: String, amountMinor: Int64) {
      self.currency = currency
      self.amountMinor = amountMinor
    }
  }

  // One statement of one broker connection. It carries no account identifier of any kind, not even
  // a masked one: `connection` is an id minted on the phone (newBrokerConnectionID).
  public struct BrokerStatementDraft: Sendable, Equatable {
    public var id: String
    public var connection: String
    public var broker: Broker
    public var label: String
    public var asOf: CivilDate
    public var base: String
    public var positions: [BrokerPositionDraft]
    public var cash: [BrokerCashDraft]
    // The connection was removed, for good: the fold keeps a removal whatever its asOf and ignores
    // every later statement for the connection, so reconnecting uses a new connection id. A removal
    // carries no positions and no cash.
    public var removed: Bool

    public init(
      id: String, connection: String, broker: Broker = .ibkr, label: String, asOf: CivilDate, base: String,
      positions: [BrokerPositionDraft] = [], cash: [BrokerCashDraft] = [], removed: Bool = false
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
  }

  // A broker's own text, fitted to what the op carries: composed (NFC), runs of white space made
  // one space, forbidden scalars dropped, and cut to the limits on a scalar boundary. The result
  // has no space at either end. A long description must not cost the user the whole statement.
  public static func brokerText(_ s: String, maxScalars: Int, maxBytes: Int) -> String {
    var out = String.UnicodeScalarView()
    var scalars = 0
    var bytes = 0
    var pendingSpace = false
    for u in s.precomposedStringWithCanonicalMapping.unicodeScalars {
      if ScalarSet.goSpace.contains(u) || u.properties.isWhitespace {
        pendingSpace = scalars > 0
        continue
      }
      if ScalarSet.forbidden.contains(u) { continue }
      let lead = pendingSpace ? 1 : 0
      if scalars + lead + 1 > maxScalars || bytes + lead + UTF8.width(u) > maxBytes { break }
      if pendingSpace { out.append(" ") }
      out.append(u)
      scalars += lead + 1
      bytes += lead + UTF8.width(u)
      pendingSpace = false
    }
    return String(out)
  }

  // The symbol a position is written with: the broker's, fitted to 16 bytes; the key when it has none.
  public static func brokerSymbol(_ p: BrokerPositionDraft) -> String {
    let max = Grammar.brokerSymbolMaxBytes
    let symbol = brokerText(p.symbol, maxScalars: max, maxBytes: max)
    return symbol.isEmpty ? brokerText(p.key, maxScalars: max, maxBytes: max) : symbol
  }

  // The name a position is written with: the broker's, fitted to a label; its symbol when it has none.
  public static func brokerName(_ p: BrokerPositionDraft) -> String {
    let name = brokerText(p.name, maxScalars: TextRules.labelMaxScalars, maxBytes: TextRules.labelMaxBytes)
    return name.isEmpty ? brokerSymbol(p) : name
  }

  // The market a position is written with, in capitals; nil when the broker gave none or gave one
  // the op cannot carry (a market is 1 to 16 bytes of A-Z, 0-9, dot, hyphen and space, with no space
  // at either end; collapsingGoSpace leaves none there).
  public static func brokerMarket(_ p: BrokerPositionDraft) -> String? {
    guard let m = p.market.map({ ASCII.uppercased($0.collapsingGoSpace) }), Grammar.isMarket(m) else { return nil }
    return m
  }

  // Everything the fold refuses in a statement, refused here first. as_of later than tomorrow needs
  // the clock, so setBrokerStatement checks that.
  static func statementPayload(_ d: BrokerStatementDraft, label: String) throws(AuthorError) -> [(String, JSONValue)] {
    if Grammar.civilDate(d.asOf.wire) == nil { throw .refused("as_of must be from 1 Jan 2000 to 31 Dec 2099") }
    if !Grammar.isCurrencyCode(d.base) { throw .refused("base: three capital letters, such as USD") }
    if d.positions.count > Grammar.maxBrokerPositions {
      throw .refused("a statement holds at most \(Grammar.maxBrokerPositions) positions")
    }
    if d.cash.count > Grammar.maxBrokerCash { throw .refused("a statement holds at most \(Grammar.maxBrokerCash) cash balances") }
    if d.removed && !(d.positions.isEmpty && d.cash.isEmpty) {
      throw .refused("a removed connection carries no positions and no cash")
    }
    var positions: [JSONValue] = []
    var keys: [[UInt8]: Int] = [:]
    for (i, q) in d.positions.enumerated() {
      if !Grammar.isBrokerKey(q.key) {
        throw .refused(
          "positions[\(i)]: the key must be 1 to \(Grammar.brokerKeyMaxBytes) bytes of printable ASCII with no space at either end")
      }
      // Byte for byte, as the fold compares them.
      if let first = keys.updateValue(i, forKey: Array(q.key.utf8)) {
        throw .refused("positions[\(i)]: the same key as positions[\(first)]")
      }
      if !Grammar.isCurrencyCode(q.currency) { throw .refused("positions[\(i)]: the currency must be three capital letters") }
      if q.priceMicro < 0 { throw .refused("positions[\(i)]: the price cannot be negative") }
      let symbol = brokerSymbol(q)
      if symbol.isEmpty { throw .refused("positions[\(i)]: no symbol and no key to show in its place") }
      var o: [(String, JSONValue)] = [
        ("k", .string(q.key)), ("s", .string(symbol)), ("n", .string(brokerName(q))),
      ]
      if let m = brokerMarket(q) { o.append(("m", .string(m))) }
      o.append(("a", .string(q.asset.rawValue)))
      o.append(("c", .string(q.currency)))
      o.append(("u", .string(String(q.unitsMicro))))
      o.append(("p", .string(String(q.priceMicro))))
      o.append(("b", .string(String(q.costMinor))))
      positions.append(.object(JSONObject(o)))
    }
    var cash: [JSONValue] = []
    var currencies: [[UInt8]: Int] = [:]
    for (i, c) in d.cash.enumerated() {
      if !Grammar.isCurrencyCode(c.currency) { throw .refused("cash[\(i)]: the currency must be three capital letters") }
      if let first = currencies.updateValue(i, forKey: Array(c.currency.utf8)) {
        throw .refused("cash[\(i)]: the same currency as cash[\(first)]")
      }
      cash.append(.object(JSONObject([("c", .string(c.currency)), ("m", .string(String(c.amountMinor)))])))
    }
    var p: [(String, JSONValue)] = [
      ("id", .string(d.id)), ("connection", .string(d.connection)), ("broker", .string(d.broker.rawValue)),
      ("label", .string(label)), ("as_of", .string(d.asOf.wire)), ("base", .string(d.base)), ("positions", .array(positions)),
      ("cash", .array(cash)),
    ]
    if d.removed { p.append(("removed", .bool(true))) }
    return p
  }

  // The size build() measures for an op of this type and payload. An op id is always 26 bytes and
  // an authored_at 24, so the size does not depend on when the op is built.
  static func opBytes(_ type: OpType, _ payload: [(String, JSONValue)]) -> Int {
    canonicalSize(
      Op(
        v: SchemaVersion.author, type: type, opID: String(repeating: "0", count: 26), authoredAt: "2000-01-01T00:00:00.000Z",
        payload: .object(JSONObject(payload))))
  }

  // The bytes this statement takes as an op, to compare with maxOpBytes before authoring it. A
  // caller with too many positions folds some into one and asks again.
  public static func brokerStatementBytes(_ d: BrokerStatementDraft) throws(AuthorError) -> Int {
    opBytes(.brokerStatement, try statementPayload(d, label: UserText.normalize(d.label)))
  }

  // Writes one statement. Whatever it throws, nothing is added. Everything the fold would refuse is
  // AuthorError.refused here: a bad label; an as_of outside 2000 to 2099, or later than tomorrow by
  // this author's clock (the local date, UTC+4); a base or row currency that is not three capital
  // letters; a key outside the grammar (Grammar.isBrokerKey); a key, or a cash currency, that comes
  // twice; a negative price; positions or cash on a removal. A statement over the op size cap is
  // AuthorError.opTooLarge: trim the draft and call again.
  public mutating func setBrokerStatement(_ d: BrokerStatementDraft) throws(AuthorError) {
    let label = UserText.normalize(d.label)
    if let bad = TextRules.checkLabel(label) { throw .refused("label: \(bad)") }
    if let tomorrow = LocalClock.localDate(context.nowMs)?.adding(days: 1), tomorrow < d.asOf {
      throw .refused("as_of is later than tomorrow")
    }
    let p = try Self.statementPayload(d, label: label)
    let bytes = Self.opBytes(.brokerStatement, p)
    if bytes > Self.maxOpBytes { throw .opTooLarge(type: OpType.brokerStatement.rawValue, bytes: bytes) }
    add(.brokerStatement, p)
  }

  // Typed text that may be absent: trimmed, and nil when nothing is left.
  static func typed(_ s: String?) -> String? {
    guard let s else { return nil }
    let t = UserText.normalize(s)
    return t.isEmpty ? nil : t
  }

  // A typed note that may be absent: trimmed, nil when nothing is left, refused over 280 bytes.
  static func shortNote(_ typed: String?) throws(AuthorError) -> String? {
    guard let n = Self.typed(typed) else { return nil }
    if n.utf8.count > Grammar.shortNoteMaxBytes {
      throw .refused("note: \(TextViolation.tooManyBytes(max: Grammar.shortNoteMaxBytes))")
    }
    return n
  }
}
