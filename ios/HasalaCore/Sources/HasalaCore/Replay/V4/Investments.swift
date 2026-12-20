import CoreJSON
import CoreTime
import CoreWire
import HasalaText

// Investments: holding_set, holding_event and broker_statement. All three are parent-free kinds
// added at schema 4 with no bump (docs/decisions/sorting-rework.md, "Old rejections", is the
// precedent). The fold validates and stores; it does no sums.
//
// Scales: *_minor is hundredths of the currency. *_micro is millionths: units_micro of one unit,
// price_micro of one major currency unit. Both travel as decimal-integer strings.

extension Grammar {
  public static let holdingKinds = ["listed", "startup", "private", "other", "cash"]
  public static let holdingInstruments = ["safe", "note", "shares", "fund", "other"]
  public static let holdingEventKinds = ["buy", "sell", "mark", "convert", "payout", "writeoff"]
  public static let brokers = ["ibkr"]
  public static let brokerAssets = ["stock", "fund", "bond", "option", "future", "crypto", "other"]

  public static let shortNoteMaxBytes = 280
  public static let brokerKeyMaxBytes = 40
  public static let brokerSymbolMaxBytes = 16
  public static let maxBrokerPositions = 60
  public static let maxBrokerCash = 20
  public static let maxDiscountBp: Int64 = 10_000

  // A listed holding's ticker: 1-16 bytes of A-Z, 0-9, dot and hyphen.
  public static func isSymbol(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...16).contains(u.count) else { return false }
    return u.allSatisfy { ASCII.isUpper($0) || ASCII.isDigit($0) || $0 == 0x2e || $0 == 0x2d }
  }

  // A market: the symbol alphabet and the space ("NASDAQ DUBAI"), with no space at either end.
  public static func isMarket(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...16).contains(u.count), u.first != 0x20, u.last != 0x20 else { return false }
    return u.allSatisfy { ASCII.isUpper($0) || ASCII.isDigit($0) || $0 == 0x2e || $0 == 0x2d || $0 == 0x20 }
  }

  public static func isText(_ s: String, bytes: ClosedRange<Int>) -> Bool {
    bytes.contains(s.utf8.count) && !s.unicodeScalars.contains { ScalarSet.forbidden.contains($0) }
  }

  // A broker position's key: 1-40 bytes of printable ASCII (0x20 to 0x7E) with no space at either
  // end. Printable ASCII makes byte equality, which the duplicate rule uses, the only equality: no
  // Unicode normal form can make two keys look alike.
  public static func isBrokerKey(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...brokerKeyMaxBytes).contains(u.count), u.first != 0x20, u.last != 0x20 else { return false }
    return u.allSatisfy { $0 >= 0x20 && $0 <= 0x7e }
  }

  // A broker position's symbol: free text of 1-16 bytes with no forbidden scalar and no space at
  // either end.
  public static func isBrokerSymbol(_ s: String) -> Bool {
    let u = Array(s.utf8)
    return isText(s, bytes: 1...brokerSymbolMaxBytes) && u.first != 0x20 && u.last != 0x20
  }

  // A currency code as schema 4 writes it: three capital ASCII letters.
  public static func isCurrencyCode(_ s: String) -> Bool {
    let u = Array(s.utf8)
    return u.count == 3 && u.allSatisfy(ASCII.isUpper)
  }
}

extension State {
  // Keyed by id; the last holding_set in log order wins, whole. `active: false` takes the holding
  // out of every total and keeps its events.
  mutating func applyHoldingSet(_ e: LogEntry) throws(PayloadError) {
    let p = try P.object(e.op)
    let id = try P.id03b(p["id"], "id")
    let name = try P.label(p["name"], "name")
    let kind = try P.oneOf(p["kind"], "kind", Grammar.holdingKinds)
    let currency = try P.currency(p, "currency", v: 4)
    let place = P.present(p["place"]) == nil ? nil : try P.label(p["place"], "place")
    var symbol: String?
    if let v = P.present(p["symbol"]) {
      guard kind == "listed" else { throw PayloadError("symbol is only for a listed holding") }
      symbol = try P.symbol(v, "symbol")
    }
    var market: String?
    if let v = P.present(p["market"]) {
      guard kind == "listed" else { throw PayloadError("market is only for a listed holding") }
      market = try P.market(v, "market")
    }
    let instrument =
      P.present(p["instrument"]) == nil ? nil : try P.oneOf(p["instrument"], "instrument", Grammar.holdingInstruments)
    let convertible = instrument == "safe" || instrument == "note"
    var cap: Int64?
    if let v = P.present(p["cap_minor"]) {
      guard convertible else { throw PayloadError("cap_minor is only for a safe or a note") }
      cap = try P.minorV4(v, "cap_minor")
    }
    var discount: Int64?
    if let v = P.present(p["discount_bp"]) {
      guard convertible else { throw PayloadError("discount_bp is only for a safe or a note") }
      discount = try P.intV4(v, "discount_bp", 0...Grammar.maxDiscountBp)
    }
    let note = P.present(p["note"]) == nil ? nil : try P.shortNote(p["note"], "note")
    let active = try P.boolField(p["active"], "active")
    let firstSeq = holdings[id]?.firstSeq ?? e.seq
    holdings[id] = Holding(
      id: id, name: name, kind: kind, currency: currency, place: place, symbol: symbol, market: market,
      instrument: instrument, capMinor: cap, discountBp: discount, note: note, active: active, firstSeq: firstSeq)
  }

  // Keyed by id; the last holding_event in log order wins. Which amounts an event carries
  // depends on its kind:
  //
  //   kind      units_micro  amount_minor  price_micro  value_minor
  //   buy       optional     required      -            -
  //   sell      optional     required      -            -
  //   mark      -            -             exactly one of the two
  //   convert   required     -             optional     -
  //   payout    -            required      -            -
  //   writeoff  -            -             -            -
  //
  // `on` is the one date in the op log that may predate 2000: 1900-01-01 to 2099-12-31
  // (CivilDate.holdingEventYears), since a purchase can be that old.
  mutating func applyHoldingEvent(_ e: LogEntry) throws(PayloadError) {
    let p = try P.object(e.op)
    let id = try P.id03b(p["id"], "id")
    let holding = try P.id03b(p["holding"], "holding")
    let on = try P.holdingEventDate(p["on"], "on")
    let kind = try P.oneOf(p["kind"], "kind", Grammar.holdingEventKinds)

    var units: Int64?
    if let v = P.present(p["units_micro"]) {
      guard kind == "buy" || kind == "sell" || kind == "convert" else {
        throw PayloadError("units_micro is only for a buy, a sell or a convert")
      }
      units = try P.microV4(v, "units_micro", positive: true)
    } else if kind == "convert" {
      throw PayloadError("a convert needs units_micro")
    }

    var amount: Int64?
    if kind == "buy" || kind == "sell" || kind == "payout" {
      amount = try P.minorV4(p["amount_minor"], "amount_minor")
    } else if P.present(p["amount_minor"]) != nil {
      throw PayloadError("amount_minor is only for a buy, a sell or a payout")
    }

    var price: Int64?
    if let v = P.present(p["price_micro"]) {
      guard kind == "mark" || kind == "convert" else { throw PayloadError("price_micro is only for a mark or a convert") }
      price = try P.microV4(v, "price_micro")
    }
    var value: Int64?
    if let v = P.present(p["value_minor"]) {
      guard kind == "mark" else { throw PayloadError("value_minor is only for a mark") }
      value = try P.minorV4(v, "value_minor")
    }
    if kind == "mark", (price == nil) == (value == nil) {
      throw PayloadError("a mark carries exactly one of price_micro and value_minor")
    }

    let note = P.present(p["note"]) == nil ? nil : try P.shortNote(p["note"], "note")
    let void = P.present(p["void"]) == nil ? false : try P.boolField(p["void"], "void")

    guard holdings[holding] != nil else {
      anomaly(e.seq, "unknown_entity", "\(e.op.opID): records an event for holding \(holding), which no holding_set introduced")
      return
    }
    if let existing = holdingEvents[id], !utf8Equal(existing.holding, holding) {
      throw PayloadError("event \(id) belongs to another holding")
    }
    let firstSeq = holdingEvents[id]?.firstSeq ?? e.seq
    holdingEvents[id] = HoldingEvent(
      id: id, holding: holding, on: on, kind: kind, unitsMicro: units, amountMinor: amount, priceMicro: price,
      valueMinor: value, note: note, void: void, firstSeq: firstSeq)
  }

  // One statement is kept per connection.
  //
  // - A removal (`removed: true`) is final. It replaces whatever is kept for its connection, whatever
  //   its as_of, and once the kept statement is a removal every later statement for that connection
  //   is ignored, silently. Reconnecting uses a new connection id. A statement written after a
  //   removal is an ordinary race (one phone disconnects while another refreshes), so it raises no
  //   anomaly: a new anomaly kind would stop sync on every phone (Invariants.check).
  // - Among live statements the one with the greatest (as_of, log position) is kept. The fold meets
  //   statements in log order, so a live statement replaces a live kept one unless its as_of is older.
  //
  // A removal carries no positions and no cash. No two positions share a key and no two cash rows a
  // currency, compared byte for byte: the engine builds holding ids from them.
  mutating func applyBrokerStatement(_ e: LogEntry) throws(PayloadError) {
    let p = try P.object(e.op)
    let id = try P.id03b(p["id"], "id")
    let connection = try P.id03b(p["connection"], "connection")
    let broker = try P.oneOf(p["broker"], "broker", Grammar.brokers)
    let label = try P.label(p["label"], "label")
    let asOf = try P.civilDate(p["as_of"], "as_of")
    let base = try P.currency(p, "base", v: 4)

    guard let rows = p["positions"]?.arrayValue, rows.count <= Grammar.maxBrokerPositions else {
      throw PayloadError("positions must be an array of at most \(Grammar.maxBrokerPositions) positions")
    }
    var positions: [BrokerPosition] = []
    var keys: [[UInt8]: Int] = [:]
    for (i, row) in rows.enumerated() {
      let at = "positions[\(i)]"
      let o = try P.object(row, at)
      let key = try P.brokerKey(o["k"], "\(at).k")
      positions.append(
        BrokerPosition(
          key: key,
          symbol: try P.brokerSymbol(o["s"], "\(at).s"),
          name: try P.label(o["n"], "\(at).n"),
          market: P.present(o["m"]) == nil ? nil : try P.market(o["m"], "\(at).m"),
          asset: try P.oneOf(o["a"], "\(at).a", Grammar.brokerAssets),
          currency: try Self.rowCurrency(o, at),
          unitsMicro: try P.microV4(o["u"], "\(at).u", signed: true),
          priceMicro: try P.microV4(o["p"], "\(at).p"),
          costMinor: try P.minorV4(o["b"], "\(at).b", signed: true)))
      if let first = keys.updateValue(i, forKey: Array(key.utf8)) {
        throw PayloadError("\(at).k repeats positions[\(first)].k")
      }
    }

    guard let cashRows = p["cash"]?.arrayValue, cashRows.count <= Grammar.maxBrokerCash else {
      throw PayloadError("cash must be an array of at most \(Grammar.maxBrokerCash) balances")
    }
    var cash: [BrokerCash] = []
    var currencies: [[UInt8]: Int] = [:]
    for (i, row) in cashRows.enumerated() {
      let at = "cash[\(i)]"
      let o = try P.object(row, at)
      let currency = try Self.rowCurrency(o, at)
      cash.append(BrokerCash(currency: currency, amountMinor: try P.minorV4(o["m"], "\(at).m", signed: true)))
      if let first = currencies.updateValue(i, forKey: Array(currency.utf8)) {
        throw PayloadError("\(at).c repeats cash[\(first)].c")
      }
    }

    let removed = P.present(p["removed"]) == nil ? false : try P.boolField(p["removed"], "removed")
    if removed && !(positions.isEmpty && cash.isEmpty) {
      throw PayloadError("a removed statement carries no positions and no cash")
    }

    if let kept = brokerStatements[connection] {
      if kept.removed { return }
      if !removed, let had = CivilDate(wire: kept.asOf), let now = CivilDate(wire: asOf), now < had { return }
    }
    brokerStatements[connection] = BrokerStatement(
      id: id, connection: connection, broker: broker, label: label, asOf: asOf, base: base, positions: positions,
      cash: cash, removed: removed, atSeq: e.seq)
  }

  private static func rowCurrency(_ o: JSONObject, _ at: String) throws(PayloadError) -> String {
    do {
      return try P.currency(o, "c", v: 4)
    } catch {
      throw PayloadError("\(at).\(error.message)")
    }
  }
}
