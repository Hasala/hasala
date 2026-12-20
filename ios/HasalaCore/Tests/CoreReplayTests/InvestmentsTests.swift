import CoreJSON
import CoreWire
import Foundation
import Testing

@testable import CoreReplay

// A payload as ordered keys and raw JSON text, so a test can change or drop one key.
struct Fields {
  var pairs: [(String, String)]

  init(_ pairs: [(String, String)]) { self.pairs = pairs }

  // `raw` is JSON text; nil drops the key.
  func with(_ key: String, _ raw: String?) -> Fields {
    var out = self
    if let i = out.pairs.firstIndex(where: { $0.0 == key }) {
      if let raw { out.pairs[i].1 = raw } else { out.pairs.remove(at: i) }
    } else if let raw {
      out.pairs.append((key, raw))
    }
    return out
  }

  var json: String { "{" + pairs.map { #""\#($0.0)":\#($0.1)"# }.joined(separator: ",") + "}" }
}

func q(_ s: String) -> String { "\"" + s + "\"" }

// Synthetic payloads: fictional companies, no account identifier of any kind.
enum Inv {
  static let listed = Fields([
    ("id", q("hd_1")), ("name", q("Example Holdings")), ("kind", q("listed")), ("currency", q("AED")),
    ("place", q("Broker app")), ("symbol", q("EXMPL")), ("market", q("DFM")), ("instrument", q("shares")),
    ("note", q("Two lots")), ("active", "true"),
  ])

  static let safe = Fields([
    ("id", q("hd_2")), ("name", q("Qamar Labs")), ("kind", q("startup")), ("currency", q("USD")),
    ("instrument", q("safe")), ("cap_minor", q("800000000")), ("discount_bp", "2000"), ("active", "true"),
  ])

  static let plain = Fields([("id", q("hd_3")), ("name", q("Lumen Data")), ("kind", q("private")), ("currency", q("USD")), ("active", "true")])

  static func event(_ id: String, holding: String = "hd_1", on: String = "2026-10-09", _ kind: String, _ more: [(String, String)] = []) -> Fields {
    Fields([("id", q(id)), ("holding", q(holding)), ("on", q(on)), ("kind", q(kind))] + more)
  }

  static let position = Fields([
    ("k", q("100001")), ("s", q("EXMPL")), ("n", q("Example Holdings")), ("m", q("NASDAQ")), ("a", q("stock")), ("c", q("USD")),
    ("u", q("45000000")), ("p", q("168000000")), ("b", q("544500")),
  ])

  // A second position, with a key and a symbol of its own.
  static let other = position.with("k", q("100002")).with("s", q("SMPL")).with("n", q("Sample Fund"))

  static let cash = Fields([("c", q("AED")), ("m", q("108664"))])

  static let twentyCurrencies = [
    "AED", "USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "SGD", "HKD", "INR", "SAR", "QAR", "KWD", "BHD", "OMR",
  ]

  static func list(_ rows: [Fields]) -> String { "[" + rows.map(\.json).joined(separator: ",") + "]" }

  static func statement(
    _ id: String = "bs_1", connection: String = "bc_1", asOf: String = "2026-10-09", positions: [Fields] = [position],
    cash: [Fields] = [Inv.cash]
  ) -> Fields {
    Fields([
      ("id", q(id)), ("connection", q(connection)), ("broker", q("ibkr")), ("label", q("Interactive Brokers")),
      ("as_of", q(asOf)), ("base", q("USD")), ("positions", list(positions)), ("cash", list(cash)),
    ])
  }
}

extension Log {
  // Folds one op in a blob of its own, as these kinds travel. Returns the notices it raised, as "kind: detail".
  @discardableResult
  mutating func one(_ type: String, _ payload: Fields, as writer: String = Log.w1) throws -> [String] {
    let before = state.anomalies.count
    try blob(op(type, payload.json, id: Int(seq) + 1), as: writer)
    return state.anomalies.dropFirst(before).map { "\($0.kind): \($0.detail)" }
  }

  // The op is refused as an invalid payload for the reason given, and changes nothing investments keep.
  func refuses(_ type: String, _ payload: Fields, _ why: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
    var probe = self
    let said = try probe.one(type, payload)
    #expect(
      said.count == 1 && said[0].hasPrefix("invalid_payload: \(type) ") && said[0].contains(why), "\(said) for \(payload.json)",
      sourceLocation: sourceLocation)
    #expect(
      probe.state.holdings == state.holdings && probe.state.holdingEvents == state.holdingEvents
        && probe.state.brokerStatements == state.brokerStatements, "state changed for \(payload.json)", sourceLocation: sourceLocation)
  }

  // The op folds with no notice.
  mutating func accepts(
    _ type: String, _ payload: Fields, as writer: String = Log.w1, sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    let said = try one(type, payload, as: writer)
    #expect(said.isEmpty, "\(said) for \(payload.json)", sourceLocation: sourceLocation)
  }
}

@Suite("CoreReplay investments: holding_set")
struct HoldingSetTests {
  @Test("a listed holding, a SAFE and a bare holding fold as written")
  func valid() throws {
    var log = Log()
    try log.accepts("holding_set", Inv.listed)
    try log.accepts("holding_set", Inv.safe)
    try log.accepts("holding_set", Inv.plain)
    #expect(
      log.state.holdings["hd_1"]
        == Holding(
          id: "hd_1", name: "Example Holdings", kind: "listed", currency: "AED", place: "Broker app", symbol: "EXMPL", market: "DFM",
          instrument: "shares", capMinor: nil, discountBp: nil, note: "Two lots", active: true, firstSeq: 1))
    #expect(
      log.state.holdings["hd_2"]
        == Holding(
          id: "hd_2", name: "Qamar Labs", kind: "startup", currency: "USD", place: nil, symbol: nil, market: nil, instrument: "safe",
          capMinor: 800_000_000, discountBp: 2000, note: nil, active: true, firstSeq: 2))
    #expect(
      log.state.holdings["hd_3"]
        == Holding(
          id: "hd_3", name: "Lumen Data", kind: "private", currency: "USD", place: nil, symbol: nil, market: nil, instrument: nil,
          capMinor: nil, discountBp: nil, note: nil, active: true, firstSeq: 3))
    #expect(Array(log.state.holdings.keys) == ["hd_1", "hd_2", "hd_3"])
  }

  @Test("every kind and every instrument is accepted; a null optional reads as absent")
  func closedSets() throws {
    var log = Log()
    for (i, kind) in ["listed", "startup", "private", "other", "cash"].enumerated() {
      try log.accepts("holding_set", Inv.plain.with("id", q("hd_k\(i)")).with("kind", q(kind)))
      #expect(log.state.holdings["hd_k\(i)"]?.kind == kind)
    }
    for (i, instrument) in ["safe", "note", "shares", "fund", "other"].enumerated() {
      try log.accepts("holding_set", Inv.plain.with("id", q("hd_i\(i)")).with("instrument", q(instrument)))
      #expect(log.state.holdings["hd_i\(i)"]?.instrument == instrument)
    }
    var nulls = Inv.plain.with("id", q("hd_n"))
    for key in ["place", "symbol", "market", "instrument", "cap_minor", "discount_bp", "note"] { nulls = nulls.with(key, "null") }
    try log.accepts("holding_set", nulls)
    try log.accepts("holding_set", Inv.plain.with("id", q("hd_b")))
    let bare = try #require(log.state.holdings["hd_b"])
    var same = try #require(log.state.holdings["hd_n"])
    same.id = bare.id
    same.firstSeq = bare.firstSeq
    #expect(bare == same)
    // An unknown key is ignored.
    try log.accepts("holding_set", Inv.plain.with("id", q("hd_u")).with("colour", q("teal")))
    #expect(log.state.holdings["hd_u"] != nil)
  }

  @Test("the limits themselves are accepted")
  func limits() throws {
    var log = Log()
    try log.accepts("holding_set", Inv.listed.with("symbol", q("ABCDEFGH.1234-56")).with("market", q("NASDAQ DUBAI 1.-")))
    #expect(log.state.holdings["hd_1"]?.symbol == "ABCDEFGH.1234-56" && log.state.holdings["hd_1"]?.market == "NASDAQ DUBAI 1.-")
    try log.accepts("holding_set", Inv.listed.with("symbol", q("A")).with("market", q("X")))
    try log.accepts("holding_set", Inv.safe.with("cap_minor", q("0")).with("discount_bp", "0"))
    #expect(log.state.holdings["hd_2"]?.capMinor == 0 && log.state.holdings["hd_2"]?.discountBp == 0)
    try log.accepts("holding_set", Inv.safe.with("instrument", q("note")).with("cap_minor", q("9223372036854775807")).with("discount_bp", "10000"))
    #expect(log.state.holdings["hd_2"]?.capMinor == Int64.max && log.state.holdings["hd_2"]?.discountBp == 10000)
    // A cap or a discount alone is enough.
    try log.accepts("holding_set", Inv.safe.with("cap_minor", nil))
    #expect(log.state.holdings["hd_2"]?.capMinor == nil && log.state.holdings["hd_2"]?.discountBp == 2000)
    try log.accepts("holding_set", Inv.safe.with("discount_bp", nil))
    #expect(log.state.holdings["hd_2"]?.capMinor == 800_000_000 && log.state.holdings["hd_2"]?.discountBp == nil)
    let longest = String(repeating: "n", count: 280)
    try log.accepts("holding_set", Inv.plain.with("note", q(longest)))
    #expect(log.state.holdings["hd_3"]?.note == longest)
    // 280 bytes, not 280 characters: 140 two-byte letters fit.
    try log.accepts("holding_set", Inv.plain.with("note", q(String(repeating: "é", count: 140))))
    try log.accepts("holding_set", Inv.plain.with("note", q(#"Line one\nLine two"#)))
    #expect(log.state.holdings["hd_3"]?.note == "Line one\nLine two")
    try log.accepts("holding_set", Inv.plain.with("name", q(String(repeating: "N", count: 64))).with("place", q(String(repeating: "P", count: 64))))
    #expect(log.kinds.isEmpty)
  }

  @Test("each rule of the table refuses the op and leaves the holding as it was")
  func invalid() throws {
    var log = Log()
    try log.accepts("holding_set", Inv.listed)
    try log.accepts("holding_set", Inv.safe)
    let listed = Inv.listed, safe = Inv.safe, plain = Inv.plain
    let cases: [(Fields, String)] = [
      (listed.with("id", nil), "id must be an Id"),
      (listed.with("id", q("hd 1")), "id must be an Id"),
      (listed.with("id", q("")), "id must be an Id"),
      (listed.with("id", q(String(repeating: "a", count: 65))), "id must be an Id"),
      (listed.with("id", "7"), "id must be an Id"),
      (listed.with("name", nil), "name must be a Label"),
      (listed.with("name", "null"), "name must be a Label"),
      (listed.with("name", q("")), "name is not a Label"),
      (listed.with("name", q(" Example")), "name is not a Label"),
      (listed.with("name", q(String(repeating: "N", count: 65))), "name is not a Label"),
      (listed.with("name", q(#"Ex\u0007ample"#)), "name is not a Label"),
      (listed.with("kind", nil), "kind must be one of listed|startup|private|other|cash"),
      (listed.with("kind", q("Listed")), "kind must be one of"),
      (listed.with("kind", q("crypto")), "kind must be one of"),
      (listed.with("currency", nil), "currency must be a three-letter currency code"),
      (listed.with("currency", q("aed")), "currency must be a CurrencyCode"),
      (listed.with("currency", q("AEDX")), "currency must be a CurrencyCode"),
      (listed.with("currency", q("")), "currency must be a CurrencyCode"),
      (listed.with("place", q("")), "place is not a Label"),
      (listed.with("place", q("Broker ")), "place is not a Label"),
      (listed.with("place", "5"), "place must be a Label"),
      (listed.with("symbol", q("")), "symbol must be 1-16 bytes"),
      (listed.with("symbol", q("exmpl")), "symbol must be 1-16 bytes"),
      (listed.with("symbol", q("EX MPL")), "symbol must be 1-16 bytes"),
      (listed.with("symbol", q("EX/MPL")), "symbol must be 1-16 bytes"),
      (listed.with("symbol", q("ABCDEFGH.1234-567")), "symbol must be 1-16 bytes"),
      (listed.with("symbol", "7"), "symbol must be 1-16 bytes"),
      (listed.with("market", q("")), "market must be 1-16 bytes"),
      (listed.with("market", q("dfm")), "market must be 1-16 bytes"),
      (listed.with("market", q("NASDAQ_DUBAI")), "market must be 1-16 bytes"),
      (listed.with("market", q("NASDAQ DUBAI 1234")), "market must be 1-16 bytes"),
      (listed.with("market", "true"), "market must be 1-16 bytes"),
      // A space inside, never at either end (CORE-6).
      (listed.with("market", q(" ")), "market must be 1-16 bytes of A-Z, 0-9, dot, hyphen and space, with no space at either end"),
      (listed.with("market", q(" DFM")), "with no space at either end"),
      (listed.with("market", q("DFM ")), "with no space at either end"),
      (listed.with("market", q("NASDAQ  DUBAI ")), "with no space at either end"),
      (safe.with("symbol", q("QMR")), "symbol is only for a listed holding"),
      (safe.with("market", q("DFM")), "market is only for a listed holding"),
      (plain.with("kind", q("cash")).with("symbol", q("AED")), "symbol is only for a listed holding"),
      (plain.with("kind", q("other")).with("market", q("ADX")), "market is only for a listed holding"),
      // The "only when" rule comes before the grammar: a bad symbol on another kind is still that rule.
      (safe.with("symbol", q("qmr")), "symbol is only for a listed holding"),
      (listed.with("instrument", q("SAFE")), "instrument must be one of safe|note|shares|fund|other"),
      (listed.with("instrument", q("option")), "instrument must be one of"),
      (listed.with("instrument", "1"), "instrument must be one of"),
      (plain.with("cap_minor", q("800000000")), "cap_minor is only for a safe or a note"),
      (listed.with("cap_minor", q("800000000")), "cap_minor is only for a safe or a note"),
      (safe.with("instrument", q("fund")), "cap_minor is only for a safe or a note"),
      (plain.with("discount_bp", "2000"), "discount_bp is only for a safe or a note"),
      (safe.with("instrument", q("other")).with("cap_minor", nil), "discount_bp is only for a safe or a note"),
      (safe.with("cap_minor", q("-1")), "cap_minor is not a minor amount"),
      (safe.with("cap_minor", q("0800")), "cap_minor is not a minor amount"),
      (safe.with("cap_minor", q("8000.00")), "cap_minor is not a minor amount"),
      (safe.with("cap_minor", q("")), "cap_minor is not a minor amount"),
      (safe.with("cap_minor", q("9223372036854775808")), "cap_minor: exceeds int64"),
      (safe.with("cap_minor", "800000000"), "cap_minor must be a decimal string"),
      (safe.with("discount_bp", "10001"), "discount_bp is 10001, outside 0...10000"),
      (safe.with("discount_bp", "-1"), "discount_bp is -1, outside 0...10000"),
      (safe.with("discount_bp", q("2000")), "discount_bp must be an integer literal"),
      (safe.with("discount_bp", "20.5"), "discount_bp must be an integer literal"),
      (listed.with("note", q("")), "note must be 1-280 bytes"),
      (listed.with("note", q(String(repeating: "n", count: 281))), "note must be 1-280 bytes"),
      (listed.with("note", q(String(repeating: "é", count: 141))), "note must be 1-280 bytes"),
      (listed.with("note", "12"), "note must be 1-280 bytes"),
      (listed.with("note", q(#"Two\u0007lots"#)), "note is not a Note"),
      (listed.with("note", q(#"Two\u202elots"#)), "note is not a Note"),
      (listed.with("active", nil), "active must be a boolean"),
      (listed.with("active", "null"), "active must be a boolean"),
      (listed.with("active", q("true")), "active must be a boolean"),
      (listed.with("active", "1"), "active must be a boolean"),
    ]
    for (payload, why) in cases { try log.refuses("holding_set", payload, why) }
    var notObject = log
    try notObject.blob(op("holding_set", #"["hd_1"]"#, id: 900))
    #expect(notObject.kinds == ["invalid_payload"] && notObject.state.holdings == log.state.holdings)
  }

  @Test("the last holding_set in log order wins, whole, whatever its stamp or its writer; the holding keeps its place")
  func lastWins() throws {
    var log = Log()
    try log.accepts("holding_set", Inv.listed)
    try log.accepts("holding_set", Inv.safe)
    // An older stamp from another writer, later in the log: it still wins, and absent keys clear what was there.
    try log.blob(
      op(
        "holding_set", Inv.plain.with("id", q("hd_1")).with("name", q("Example Holdings PJSC")).with("active", "false").json, id: 50,
        at: "2020-01-01T00:00:00.000Z"), as: Log.w2)
    #expect(
      log.state.holdings["hd_1"]
        == Holding(
          id: "hd_1", name: "Example Holdings PJSC", kind: "private", currency: "USD", place: nil, symbol: nil, market: nil,
          instrument: nil, capMinor: nil, discountBp: nil, note: nil, active: false, firstSeq: 1))
    #expect(Array(log.state.holdings.keys) == ["hd_1", "hd_2"])
    // A refused write changes nothing; the next good one applies.
    try log.refuses("holding_set", Inv.listed.with("active", nil), "active must be a boolean")
    try log.accepts("holding_set", Inv.listed)
    #expect(log.state.holdings["hd_1"]?.name == "Example Holdings" && log.state.holdings["hd_1"]?.active == true)
    #expect(log.state.holdings["hd_1"]?.firstSeq == 1 && log.kinds.isEmpty)
  }

  @Test("two ops in one blob apply in order")
  func oneBlob() throws {
    var log = Log()
    try log.blob(
      op("holding_set", Inv.listed.json, id: 1), op("holding_set", Inv.listed.with("name", q("Second")).json, id: 2),
      op("holding_event", Inv.event("he_1", "buy", [("amount_minor", q("100"))]).json, id: 3))
    #expect(log.state.holdings["hd_1"]?.name == "Second" && log.state.holdings["hd_1"]?.firstSeq == 1)
    #expect(log.state.holdingEvents["he_1"]?.firstSeq == 1 && log.kinds.isEmpty)
  }
}

@Suite("CoreReplay investments: holding_event")
struct HoldingEventTests {
  static func started() throws -> Log {
    var log = Log()
    try log.accepts("holding_set", Inv.listed)
    try log.accepts("holding_set", Inv.safe)
    return log
  }

  @Test("each kind folds with the amounts its row of the table allows")
  func valid() throws {
    var log = try Self.started()
    let u = ("units_micro", q("1200000000")), a = ("amount_minor", q("1224000")), p = ("price_micro", q("13450000"))
    let v = ("value_minor", q("1000000"))
    try log.accepts("holding_event", Inv.event("he_1", "buy", [a]))
    try log.accepts("holding_event", Inv.event("he_2", "buy", [u, a]))
    try log.accepts("holding_event", Inv.event("he_3", "sell", [a]))
    try log.accepts("holding_event", Inv.event("he_4", "sell", [u, a]))
    try log.accepts("holding_event", Inv.event("he_5", "mark", [p]))
    try log.accepts("holding_event", Inv.event("he_6", "mark", [v]))
    try log.accepts("holding_event", Inv.event("he_7", holding: "hd_2", "convert", [u]))
    try log.accepts("holding_event", Inv.event("he_8", holding: "hd_2", "convert", [u, p]))
    try log.accepts("holding_event", Inv.event("he_9", holding: "hd_2", "payout", [a]))
    try log.accepts("holding_event", Inv.event("he_10", holding: "hd_2", "writeoff"))
    func e(_ id: String) -> HoldingEvent? { log.state.holdingEvents[id] }
    #expect(
      e("he_1")
        == HoldingEvent(
          id: "he_1", holding: "hd_1", on: "2026-10-09", kind: "buy", unitsMicro: nil, amountMinor: 1_224_000, priceMicro: nil,
          valueMinor: nil, note: nil, void: false, firstSeq: 3))
    #expect(e("he_2")?.unitsMicro == 1_200_000_000 && e("he_2")?.amountMinor == 1_224_000)
    #expect(e("he_3")?.kind == "sell" && e("he_3")?.unitsMicro == nil && e("he_3")?.amountMinor == 1_224_000)
    #expect(e("he_4")?.unitsMicro == 1_200_000_000)
    #expect(e("he_5")?.priceMicro == 13_450_000 && e("he_5")?.valueMinor == nil && e("he_5")?.amountMinor == nil)
    #expect(e("he_6")?.valueMinor == 1_000_000 && e("he_6")?.priceMicro == nil)
    #expect(e("he_7")?.unitsMicro == 1_200_000_000 && e("he_7")?.priceMicro == nil && e("he_7")?.holding == "hd_2")
    #expect(e("he_8")?.priceMicro == 13_450_000)
    #expect(e("he_9")?.amountMinor == 1_224_000 && e("he_9")?.unitsMicro == nil)
    #expect(
      e("he_10")
        == HoldingEvent(
          id: "he_10", holding: "hd_2", on: "2026-10-09", kind: "writeoff", unitsMicro: nil, amountMinor: nil, priceMicro: nil,
          valueMinor: nil, note: nil, void: false, firstSeq: 12))
    #expect(log.state.holdingEvents.count == 10 && log.kinds.isEmpty)
  }

  @Test("zero amounts, zero prices and the int64 ceiling are accepted; nulls read as absent; a note and a void are kept")
  func edges() throws {
    var log = try Self.started()
    try log.accepts("holding_event", Inv.event("he_1", "buy", [("amount_minor", q("0")), ("units_micro", q("1"))]))
    try log.accepts("holding_event", Inv.event("he_2", "mark", [("price_micro", q("0"))]))
    try log.accepts("holding_event", Inv.event("he_3", "mark", [("value_minor", q("0"))]))
    try log.accepts("holding_event", Inv.event("he_4", "payout", [("amount_minor", q("0"))]))
    try log.accepts("holding_event", Inv.event("he_5", "convert", [("units_micro", q("9223372036854775807")), ("price_micro", q("9223372036854775807"))]))
    #expect(log.state.holdingEvents["he_1"]?.amountMinor == 0 && log.state.holdingEvents["he_1"]?.unitsMicro == 1)
    #expect(log.state.holdingEvents["he_2"]?.priceMicro == 0 && log.state.holdingEvents["he_3"]?.valueMinor == 0)
    #expect(log.state.holdingEvents["he_5"]?.unitsMicro == Int64.max && log.state.holdingEvents["he_5"]?.priceMicro == Int64.max)
    try log.accepts(
      "holding_event",
      Inv.event("he_6", "buy", [("units_micro", "null"), ("amount_minor", q("5")), ("price_micro", "null"), ("value_minor", "null"), ("note", "null"), ("void", "null")]))
    #expect(
      log.state.holdingEvents["he_6"]
        == HoldingEvent(
          id: "he_6", holding: "hd_1", on: "2026-10-09", kind: "buy", unitsMicro: nil, amountMinor: 5, priceMicro: nil, valueMinor: nil,
          note: nil, void: false, firstSeq: 8))
    // A mark with a price and a null value is a price mark.
    try log.accepts("holding_event", Inv.event("he_7", "mark", [("price_micro", q("7")), ("value_minor", "null")]))
    #expect(log.state.holdingEvents["he_7"]?.priceMicro == 7 && log.state.holdingEvents["he_7"]?.valueMinor == nil)
    try log.accepts("holding_event", Inv.event("he_8", on: "2000-01-01", "writeoff", [("note", q(String(repeating: "n", count: 280))), ("void", "true")]))
    #expect(log.state.holdingEvents["he_8"]?.void == true && log.state.holdingEvents["he_8"]?.note?.utf8.count == 280)
    #expect(log.state.holdingEvents["he_8"]?.on == "2000-01-01")
    try log.accepts("holding_event", Inv.event("he_9", on: "2099-12-31", "writeoff"))
    // `on` alone may predate 2000: a purchase can be that old. 1900 is not a leap year; 2000 is.
    try log.accepts("holding_event", Inv.event("he_10", on: "1900-01-01", "buy", [("amount_minor", q("5000000"))]))
    try log.accepts("holding_event", Inv.event("he_11", on: "1999-12-31", "buy", [("amount_minor", q("5000000"))]))
    try log.accepts("holding_event", Inv.event("he_12", on: "1904-02-29", "writeoff"))
    try log.accepts("holding_event", Inv.event("he_13", on: "2000-02-29", "writeoff"))
    #expect(log.state.holdingEvents["he_10"]?.on == "1900-01-01" && log.state.holdingEvents["he_11"]?.on == "1999-12-31")
    #expect(log.kinds.isEmpty)
  }

  @Test("each rule of the table refuses the op")
  func invalid() throws {
    var log = try Self.started()
    try log.accepts("holding_event", Inv.event("he_0", "buy", [("amount_minor", q("100"))]))
    let u = ("units_micro", q("1200000000")), a = ("amount_minor", q("1224000")), p = ("price_micro", q("13450000"))
    let v = ("value_minor", q("1000000"))
    let buy = Inv.event("he_1", "buy", [u, a])
    let cases: [(Fields, String)] = [
      (buy.with("id", nil), "id must be an Id"),
      (buy.with("id", q("he/1")), "id must be an Id"),
      (buy.with("holding", nil), "holding must be an Id"),
      (buy.with("holding", q("")), "holding must be an Id"),
      (buy.with("on", nil), "on must be a CivilDate"),
      (buy.with("on", q("2026-02-30")), "on must be a CivilDate"),
      (buy.with("on", q("2026-1-05")), "on must be a CivilDate"),
      (buy.with("on", q("2026-10-09T08:00:00.000Z")), "on must be a CivilDate"),
      (buy.with("on", q("1899-12-31")), "on must be a CivilDate from 1900-01-01 to 2099-12-31"),
      (buy.with("on", q("0999-12-31")), "on must be a CivilDate from 1900-01-01 to 2099-12-31"),
      (buy.with("on", q("1900-02-29")), "on must be a CivilDate from 1900-01-01 to 2099-12-31"),
      (buy.with("on", q("1900-00-10")), "on must be a CivilDate from 1900-01-01 to 2099-12-31"),
      (buy.with("on", q("2100-01-01")), "on must be a CivilDate from 1900-01-01 to 2099-12-31"),
      (buy.with("on", "20261009"), "on must be a CivilDate"),
      (buy.with("kind", nil), "kind must be one of buy|sell|mark|convert|payout|writeoff"),
      (buy.with("kind", q("Buy")), "kind must be one of"),
      (buy.with("kind", q("dividend")), "kind must be one of"),

      // units_micro: more than 0; optional on buy and sell, required on convert, absent otherwise.
      (buy.with("units_micro", q("0")), "units_micro must be positive"),
      (buy.with("units_micro", q("-5")), "units_micro is not a micro amount"),
      (buy.with("units_micro", q("1.5")), "units_micro is not a micro amount"),
      (buy.with("units_micro", q("01")), "units_micro is not a micro amount"),
      (buy.with("units_micro", q("9223372036854775808")), "units_micro: exceeds int64"),
      (buy.with("units_micro", "1200000000"), "units_micro must be a decimal string"),
      (Inv.event("he_1", "sell", [("units_micro", q("0")), a]), "units_micro must be positive"),
      (Inv.event("he_1", "convert"), "a convert needs units_micro"),
      (Inv.event("he_1", "convert", [("units_micro", "null")]), "a convert needs units_micro"),
      (Inv.event("he_1", "convert", [p]), "a convert needs units_micro"),
      (Inv.event("he_1", "convert", [("units_micro", q("0"))]), "units_micro must be positive"),
      (Inv.event("he_1", "mark", [u, p]), "units_micro is only for a buy, a sell or a convert"),
      (Inv.event("he_1", "payout", [u, a]), "units_micro is only for a buy, a sell or a convert"),
      (Inv.event("he_1", "writeoff", [u]), "units_micro is only for a buy, a sell or a convert"),

      // amount_minor: 0 or more; required on buy, sell and payout, absent otherwise.
      (Inv.event("he_1", "buy"), "amount_minor must be a decimal string"),
      (Inv.event("he_1", "buy", [u]), "amount_minor must be a decimal string"),
      (Inv.event("he_1", "buy", [("amount_minor", "null")]), "amount_minor must be a decimal string"),
      (Inv.event("he_1", "sell", [u]), "amount_minor must be a decimal string"),
      (Inv.event("he_1", "payout"), "amount_minor must be a decimal string"),
      (buy.with("amount_minor", q("-1")), "amount_minor is not a minor amount"),
      (buy.with("amount_minor", q("12.24")), "amount_minor is not a minor amount"),
      (buy.with("amount_minor", "1224000"), "amount_minor must be a decimal string"),
      (buy.with("amount_minor", q("9223372036854775808")), "amount_minor: exceeds int64"),
      (Inv.event("he_1", "mark", [a, p]), "amount_minor is only for a buy, a sell or a payout"),
      (Inv.event("he_1", "convert", [u, a]), "amount_minor is only for a buy, a sell or a payout"),
      (Inv.event("he_1", "writeoff", [a]), "amount_minor is only for a buy, a sell or a payout"),

      // price_micro: 0 or more; on a mark exactly one of price and value; optional on a convert; absent otherwise.
      (Inv.event("he_1", "buy", [a, p]), "price_micro is only for a mark or a convert"),
      (Inv.event("he_1", "sell", [a, p]), "price_micro is only for a mark or a convert"),
      (Inv.event("he_1", "payout", [a, p]), "price_micro is only for a mark or a convert"),
      (Inv.event("he_1", "writeoff", [p]), "price_micro is only for a mark or a convert"),
      (Inv.event("he_1", "mark", [("price_micro", q("-1"))]), "price_micro is not a micro amount"),
      (Inv.event("he_1", "mark", [("price_micro", "13450000")]), "price_micro must be a decimal string"),
      (Inv.event("he_1", "convert", [u, ("price_micro", q("13.45"))]), "price_micro is not a micro amount"),
      (Inv.event("he_1", "mark", [p, v]), "a mark carries exactly one of price_micro and value_minor"),
      (Inv.event("he_1", "mark"), "a mark carries exactly one of price_micro and value_minor"),
      (Inv.event("he_1", "mark", [("price_micro", "null"), ("value_minor", "null")]), "a mark carries exactly one of price_micro and value_minor"),

      // value_minor: 0 or more, on a mark only.
      (Inv.event("he_1", "buy", [a, v]), "value_minor is only for a mark"),
      (Inv.event("he_1", "sell", [a, v]), "value_minor is only for a mark"),
      (Inv.event("he_1", "convert", [u, v]), "value_minor is only for a mark"),
      (Inv.event("he_1", "payout", [a, v]), "value_minor is only for a mark"),
      (Inv.event("he_1", "writeoff", [v]), "value_minor is only for a mark"),
      (Inv.event("he_1", "mark", [("value_minor", q("-1"))]), "value_minor is not a minor amount"),
      (Inv.event("he_1", "mark", [("value_minor", "1000000")]), "value_minor must be a decimal string"),

      (buy.with("note", q("")), "note must be 1-280 bytes"),
      (buy.with("note", q(String(repeating: "n", count: 281))), "note must be 1-280 bytes"),
      (buy.with("note", q(#"a\u0000b"#)), "note is not a Note"),
      (buy.with("void", q("true")), "void must be a boolean"),
      (buy.with("void", "0"), "void must be a boolean"),
    ]
    for (payload, why) in cases { try log.refuses("holding_event", payload, why) }
    #expect(log.state.holdingEvents.count == 1)
  }

  @Test("the last holding_event for an id wins; a void is a second write; the event keeps the seq it first had")
  func lastWinsAndVoid() throws {
    var log = try Self.started()
    try log.accepts("holding_event", Inv.event("he_1", "buy", [("amount_minor", q("100"))]))
    try log.accepts("holding_event", Inv.event("he_2", "mark", [("price_micro", q("5"))]))
    // The same id again, from another writer with an older stamp: the later position wins, whole.
    try log.blob(
      op(
        "holding_event", Inv.event("he_1", on: "2026-10-08", "sell", [("units_micro", q("3")), ("amount_minor", q("250")), ("note", q("Sold a few"))]).json,
        id: 70, at: "2020-01-01T00:00:00.000Z"), as: Log.w2)
    #expect(
      log.state.holdingEvents["he_1"]
        == HoldingEvent(
          id: "he_1", holding: "hd_1", on: "2026-10-08", kind: "sell", unitsMicro: 3, amountMinor: 250, priceMicro: nil, valueMinor: nil,
          note: "Sold a few", void: false, firstSeq: 3))
    try log.accepts("holding_event", Inv.event("he_1", on: "2026-10-08", "sell", [("units_micro", q("3")), ("amount_minor", q("250")), ("void", "true")]))
    #expect(log.state.holdingEvents["he_1"]?.void == true && log.state.holdingEvents["he_1"]?.note == nil)
    #expect(log.state.holdingEvents["he_1"]?.firstSeq == 3)
    #expect(Array(log.state.holdingEvents.keys) == ["he_1", "he_2"])
    // Voiding is not final: a later write can bring the event back.
    try log.accepts("holding_event", Inv.event("he_1", on: "2026-10-08", "sell", [("amount_minor", q("250")), ("void", "false")]))
    #expect(log.state.holdingEvents["he_1"]?.void == false && log.state.holdingEvents["he_1"]?.unitsMicro == nil)
    #expect(log.state.holdingEvents["he_1"]?.firstSeq == 3 && log.kinds.isEmpty)
  }

  @Test("an event for a holding no holding_set introduced is unknown_entity and is ignored")
  func unknownHolding() throws {
    var log = try Self.started()
    let early = Inv.event("he_1", holding: "hd_late", "buy", [("amount_minor", q("100"))])
    let said = try log.one("holding_event", early)
    #expect(said == ["unknown_entity: op-3: records an event for holding hd_late, which no holding_set introduced"])
    #expect(log.state.anomalies.last?.atSeq == 3)
    #expect(log.state.holdingEvents.isEmpty)
    // The holding arriving later does not bring the ignored event back.
    try log.accepts("holding_set", Inv.plain.with("id", q("hd_late")))
    #expect(log.state.holdingEvents.isEmpty)
    // Its id was never taken, so it can be used, here or under another holding.
    try log.accepts("holding_event", Inv.event("he_1", holding: "hd_1", "buy", [("amount_minor", q("100"))]))
    #expect(log.state.holdingEvents["he_1"]?.holding == "hd_1" && log.state.holdingEvents["he_1"]?.firstSeq == 5)
    // A malformed event is an invalid payload first, whether or not its holding is known.
    try log.refuses("holding_event", Inv.event("he_2", holding: "hd_nowhere", "buy"), "amount_minor must be a decimal string")
    #expect(log.kinds == ["unknown_entity"])
  }

  @Test("an event id that comes back under another holding is a payload error, and the event stays where it was")
  func anotherHolding() throws {
    var log = try Self.started()
    try log.accepts("holding_event", Inv.event("he_1", holding: "hd_1", "buy", [("amount_minor", q("100"))]))
    let before = log.state.holdingEvents
    try log.refuses("holding_event", Inv.event("he_1", holding: "hd_2", "buy", [("amount_minor", q("999"))]), "event he_1 belongs to another holding")
    try log.refuses("holding_event", Inv.event("he_1", holding: "hd_2", "writeoff", [("void", "true")]), "event he_1 belongs to another holding")
    #expect(log.state.holdingEvents == before)
    // Under a holding nobody introduced it is unknown_entity: that check comes first, as for a check-in.
    let said = try log.one("holding_event", Inv.event("he_1", holding: "hd_none", "buy", [("amount_minor", q("999"))]))
    #expect(said.count == 1 && said[0].hasPrefix("unknown_entity: "))
    #expect(log.state.holdingEvents == before)
  }

  @Test("a holding taken out with active false keeps its events and still takes new ones")
  func inactiveHolding() throws {
    var log = try Self.started()
    try log.accepts("holding_event", Inv.event("he_1", "buy", [("amount_minor", q("100"))]))
    try log.accepts("holding_set", Inv.listed.with("active", "false"))
    #expect(log.state.holdings["hd_1"]?.active == false && log.state.holdingEvents["he_1"] != nil)
    try log.accepts("holding_event", Inv.event("he_2", "mark", [("value_minor", q("120"))]))
    try log.accepts("holding_event", Inv.event("he_1", "buy", [("amount_minor", q("100")), ("void", "true")]))
    #expect(log.state.holdingEvents.count == 2 && log.state.holdingEvents["he_1"]?.void == true && log.kinds.isEmpty)
  }
}

@Suite("CoreReplay investments: broker_statement")
struct BrokerStatementTests {
  @Test("a statement folds as written, rows in their order")
  func valid() throws {
    var log = Log()
    let short = Fields([("k", q("SMPL B.ARCA")), ("s", q("SMPL B")), ("n", q("Sample Fund")), ("a", q("fund")), ("c", q("EUR")), ("u", q("-9000000")), ("p", q("0")), ("b", q("-493200"))])
    try log.accepts(
      "broker_statement",
      Inv.statement(positions: [Inv.position, short], cash: [Inv.cash, Fields([("c", q("USD")), ("m", q("-2500"))])]))
    #expect(
      log.state.brokerStatements["bc_1"]
        == BrokerStatement(
          id: "bs_1", connection: "bc_1", broker: "ibkr", label: "Interactive Brokers", asOf: "2026-10-09", base: "USD",
          positions: [
            BrokerPosition(
              key: "100001", symbol: "EXMPL", name: "Example Holdings", market: "NASDAQ", asset: "stock", currency: "USD",
              unitsMicro: 45_000_000, priceMicro: 168_000_000, costMinor: 544_500),
            BrokerPosition(
              key: "SMPL B.ARCA", symbol: "SMPL B", name: "Sample Fund", market: nil, asset: "fund", currency: "EUR", unitsMicro: -9_000_000,
              priceMicro: 0, costMinor: -493_200),
          ],
          cash: [BrokerCash(currency: "AED", amountMinor: 108_664), BrokerCash(currency: "USD", amountMinor: -2500)], removed: false,
          atSeq: 1))
    #expect(log.kinds.isEmpty)
  }

  @Test("empty lists, a null market, every asset, 60 positions and 20 balances are accepted")
  func limits() throws {
    var log = Log()
    try log.accepts("broker_statement", Inv.statement(positions: [], cash: []))
    #expect(log.state.brokerStatements["bc_1"]?.positions.isEmpty == true && log.state.brokerStatements["bc_1"]?.cash.isEmpty == true)
    #expect(log.state.brokerStatements["bc_1"]?.removed == false)
    try log.accepts("broker_statement", Inv.statement(positions: [Inv.position.with("m", "null")]).with("removed", "null"))
    #expect(log.state.brokerStatements["bc_1"]?.positions.first?.market == nil && log.state.brokerStatements["bc_1"]?.removed == false)
    for asset in ["stock", "fund", "bond", "option", "future", "crypto", "other"] {
      try log.accepts("broker_statement", Inv.statement(positions: [Inv.position.with("a", q(asset))]))
      #expect(log.state.brokerStatements["bc_1"]?.positions.first?.asset == asset)
    }
    let sixty = (0..<60).map { Inv.position.with("k", q("k\($0)")) }
    let twenty = Inv.twentyCurrencies.map { Inv.cash.with("c", q($0)) }
    try log.accepts("broker_statement", Inv.statement(positions: sixty, cash: twenty))
    #expect(log.state.brokerStatements["bc_1"]?.positions.count == 60 && log.state.brokerStatements["bc_1"]?.cash.count == 20)
    #expect(log.state.brokerStatements["bc_1"]?.positions.map(\.key) == (0..<60).map { "k\($0)" })
    // The widest key and symbol, a symbol with a space, a market with one, and the int64 limits.
    let wide = Inv.position.with("k", q(String(repeating: "k", count: 40))).with("s", q("BRK B 2612C00250")).with("m", q("NASDAQ DUBAI"))
      .with("u", q("-9223372036854775808")).with("p", q("9223372036854775807")).with("b", q("-9223372036854775808"))
    try log.accepts("broker_statement", Inv.statement(positions: [wide], cash: [Inv.cash.with("m", q("9223372036854775807"))]))
    let row = log.state.brokerStatements["bc_1"]?.positions.first
    #expect(row?.key.utf8.count == 40 && row?.symbol == "BRK B 2612C00250" && row?.market == "NASDAQ DUBAI")
    #expect(row?.unitsMicro == Int64.min && row?.priceMicro == Int64.max && row?.costMinor == Int64.min)
    #expect(log.state.brokerStatements["bc_1"]?.cash.first?.amountMinor == Int64.max)
    // A key is any printable ASCII, spaces inside included: 0x20 to 0x7E, never a space at either end.
    let printable = String(decoding: (0x21...0x7e).map { UInt8($0) }, as: UTF8.self)
    for key in ["~", "A B", "SMPL B.ARCA", "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~", String(printable.prefix(40)), String(printable.suffix(40))] {
      try log.accepts("broker_statement", Inv.statement(positions: [Inv.position.with("k", JSONWriter().string(.string(key)))]))
      #expect(log.state.brokerStatements["bc_1"]?.positions.first?.key == key)
    }
    // A symbol may be any text without a forbidden scalar, with no space at either end.
    try log.accepts("broker_statement", Inv.statement(positions: [Inv.position.with("s", q(#"\u00c9TF A"#))]))
    #expect(log.state.brokerStatements["bc_1"]?.positions.first?.symbol == "\u{c9}TF A")
    #expect(log.kinds.isEmpty)
  }

  @Test("each rule of the table refuses the op and keeps the statement the connection had")
  func invalid() throws {
    var log = Log()
    try log.accepts("broker_statement", Inv.statement())
    let s = Inv.statement("bs_2", asOf: "2026-10-10")
    // The changed row has a key of its own, so a repeated key never hides the rule under test.
    func withPosition(_ key: String, _ raw: String?) -> Fields { s.with("positions", Inv.list([Inv.position, Inv.other.with(key, raw)])) }
    func withCash(_ key: String, _ raw: String?) -> Fields { s.with("cash", Inv.list([Inv.cash.with(key, raw)])) }
    let cases: [(Fields, String)] = [
      (s.with("id", nil), "id must be an Id"),
      (s.with("id", q("bs 2")), "id must be an Id"),
      (s.with("connection", nil), "connection must be an Id"),
      (s.with("connection", q("")), "connection must be an Id"),
      (s.with("broker", nil), "broker must be one of ibkr"),
      (s.with("broker", q("IBKR")), "broker must be one of ibkr"),
      (s.with("broker", q("other")), "broker must be one of ibkr"),
      (s.with("label", nil), "label must be a Label"),
      (s.with("label", q("")), "label is not a Label"),
      (s.with("label", q("Interactive Brokers ")), "label is not a Label"),
      (s.with("as_of", nil), "as_of must be a CivilDate"),
      (s.with("as_of", q("20261009")), "as_of must be a CivilDate"),
      (s.with("as_of", q("2026-13-01")), "as_of must be a CivilDate"),
      (s.with("base", nil), "base must be a three-letter currency code"),
      (s.with("base", q("usd")), "base must be a CurrencyCode"),

      (s.with("positions", nil), "positions must be an array of at most 60 positions"),
      (s.with("positions", "null"), "positions must be an array of at most 60 positions"),
      (s.with("positions", "{}"), "positions must be an array of at most 60 positions"),
      (s.with("positions", Inv.list((0..<61).map { Inv.position.with("k", q("k\($0)")) })), "positions must be an array of at most 60 positions"),
      (s.with("positions", "[7]"), "positions[0] must be an object"),
      (s.with("positions", "[\(Inv.position.json),null]"), "positions[1] must be an object"),
      (withPosition("k", nil), "positions[1].k must be 1-40 bytes"),
      (withPosition("k", q("")), "positions[1].k must be 1-40 bytes"),
      (withPosition("k", q(String(repeating: "k", count: 41))), "positions[1].k must be 1-40 bytes"),
      (withPosition("k", q(#"k\u0007"#)), "positions[1].k must be 1-40 bytes"),
      (withPosition("k", "100001"), "positions[1].k must be 1-40 bytes"),
      // Printable ASCII only, so two keys are the same exactly when their bytes are (CORE-4).
      (withPosition("k", q(" ")), "positions[1].k must be 1-40 bytes of printable ASCII with no space at either end"),
      (withPosition("k", q(" 100002")), "positions[1].k must be 1-40 bytes of printable ASCII with no space at either end"),
      (withPosition("k", q("100002 ")), "positions[1].k must be 1-40 bytes of printable ASCII with no space at either end"),
      (withPosition("k", q(#"CAF\u00c9"#)), "positions[1].k must be 1-40 bytes of printable ASCII"),
      (withPosition("k", q(#"CAFE\u0301"#)), "positions[1].k must be 1-40 bytes of printable ASCII"),
      (withPosition("k", q(#"k\u007f"#)), "positions[1].k must be 1-40 bytes of printable ASCII"),
      (withPosition("k", q(#"k\tk"#)), "positions[1].k must be 1-40 bytes of printable ASCII"),
      (withPosition("k", q(#"k\u00a0k"#)), "positions[1].k must be 1-40 bytes of printable ASCII"),
      (s.with("positions", Inv.list([Inv.position, Inv.position.with("s", q("SMPL"))])), "positions[1].k repeats positions[0].k"),
      (s.with("positions", Inv.list([Inv.position, Inv.other, Inv.other.with("u", q("1"))])), "positions[2].k repeats positions[1].k"),
      (s.with("positions", Inv.list([Inv.position.with("k", q("ab")), Inv.position.with("k", q("AB")), Inv.position.with("k", q("ab"))])),
        "positions[2].k repeats positions[0].k"),
      (withPosition("s", nil), "positions[1].s must be 1-16 bytes"),
      (withPosition("s", q("")), "positions[1].s must be 1-16 bytes"),
      (withPosition("s", q("ABCDEFGH.1234-567")), "positions[1].s must be 1-16 bytes"),
      (withPosition("s", q(#"EX\u202eMPL"#)), "positions[1].s must be 1-16 bytes"),
      (withPosition("s", q(" ")), "positions[1].s must be 1-16 bytes with no forbidden scalar and no space at either end"),
      (withPosition("s", q(" SMPL")), "positions[1].s must be 1-16 bytes with no forbidden scalar and no space at either end"),
      (withPosition("s", q("SMPL ")), "positions[1].s must be 1-16 bytes with no forbidden scalar and no space at either end"),
      (withPosition("n", nil), "positions[1].n must be a Label"),
      (withPosition("n", q("")), "positions[1].n is not a Label"),
      (withPosition("n", q(String(repeating: "n", count: 65))), "positions[1].n is not a Label"),
      (withPosition("m", q("nasdaq")), "positions[1].m must be 1-16 bytes"),
      (withPosition("m", q("")), "positions[1].m must be 1-16 bytes"),
      (withPosition("m", q("NASDAQ DUBAI 1234")), "positions[1].m must be 1-16 bytes"),
      (withPosition("m", q(" ")), "positions[1].m must be 1-16 bytes of A-Z, 0-9, dot, hyphen and space, with no space at either end"),
      (withPosition("m", q(" NASDAQ")), "with no space at either end"),
      (withPosition("m", q("NASDAQ ")), "with no space at either end"),
      (withPosition("a", nil), "positions[1].a must be one of stock|fund|bond|option|future|crypto|other"),
      (withPosition("a", q("STK")), "positions[1].a must be one of"),
      (withPosition("c", nil), "positions[1].c must be a three-letter currency code"),
      (withPosition("c", q("usd")), "positions[1].c must be a CurrencyCode"),
      (withPosition("u", nil), "positions[1].u must be a decimal string"),
      (withPosition("u", "45000000"), "positions[1].u must be a decimal string"),
      (withPosition("u", q("45.5")), "positions[1].u is not a micro amount"),
      (withPosition("u", q("-0")), "positions[1].u is not a micro amount"),
      (withPosition("u", q("9223372036854775808")), "positions[1].u: exceeds int64"),
      (withPosition("p", nil), "positions[1].p must be a decimal string"),
      (withPosition("p", q("-1")), "positions[1].p is not a micro amount"),
      (withPosition("p", q("168.00")), "positions[1].p is not a micro amount"),
      (withPosition("b", nil), "positions[1].b must be a decimal string"),
      (withPosition("b", q("5445.00")), "positions[1].b is not a minor amount"),
      (withPosition("b", "544500"), "positions[1].b must be a decimal string"),

      (s.with("cash", nil), "cash must be an array of at most 20 balances"),
      (s.with("cash", q("none")), "cash must be an array of at most 20 balances"),
      (s.with("cash", Inv.list((0..<21).map { _ in Inv.cash })), "cash must be an array of at most 20 balances"),
      (s.with("cash", "[[]]"), "cash[0] must be an object"),
      (withCash("c", nil), "cash[0].c must be a three-letter currency code"),
      (withCash("c", q("AE")), "cash[0].c must be a CurrencyCode"),
      (withCash("m", nil), "cash[0].m must be a decimal string"),
      (withCash("m", q("1086.64")), "cash[0].m is not a minor amount"),
      (withCash("m", "108664"), "cash[0].m must be a decimal string"),
      (s.with("cash", Inv.list([Inv.cash, Inv.cash.with("m", q("-1"))])), "cash[1].c repeats cash[0].c"),
      (s.with("cash", Inv.list([Inv.cash.with("c", q("USD")), Inv.cash, Inv.cash.with("c", q("USD"))])), "cash[2].c repeats cash[0].c"),

      (s.with("removed", q("true")), "removed must be a boolean"),
      (s.with("removed", "1"), "removed must be a boolean"),
      // A removal carries no positions and no cash.
      (s.with("removed", "true"), "a removed statement carries no positions and no cash"),
      (s.with("positions", "[]").with("removed", "true"), "a removed statement carries no positions and no cash"),
      (s.with("cash", "[]").with("removed", "true"), "a removed statement carries no positions and no cash"),
    ]
    for (payload, why) in cases { try log.refuses("broker_statement", payload, why) }
    #expect(log.state.brokerStatements["bc_1"]?.id == "bs_1")
  }

  @Test("a connection keeps the statement with the greatest as_of, then the later position")
  func newestWins() throws {
    var log = Log()
    try log.accepts("broker_statement", Inv.statement("bs_9", asOf: "2026-10-09"))
    // A newer day replaces it.
    try log.accepts("broker_statement", Inv.statement("bs_12", asOf: "2026-10-12", positions: []))
    #expect(log.state.brokerStatements["bc_1"]?.id == "bs_12" && log.state.brokerStatements["bc_1"]?.atSeq == 2)
    // An older day arriving later does not: no notice, nothing changes.
    let kept = log.state.brokerStatements
    try log.accepts("broker_statement", Inv.statement("bs_8", asOf: "2026-10-08"))
    try log.accepts("broker_statement", Inv.statement("bs_11", asOf: "2026-10-11"), as: Log.w2)
    #expect(log.state.brokerStatements == kept)
    // The same day again: the later position wins, whatever the stamp or the writer.
    try log.blob(op("broker_statement", Inv.statement("bs_12b", asOf: "2026-10-12").json, id: 80, at: "2020-01-01T00:00:00.000Z"), as: Log.w2)
    #expect(log.state.brokerStatements["bc_1"]?.id == "bs_12b" && log.state.brokerStatements["bc_1"]?.atSeq == 5)
    #expect(log.state.brokerStatements["bc_1"]?.positions.count == 1)
    // Dates compare as dates across a month and a year end.
    try log.accepts("broker_statement", Inv.statement("bs_nov", asOf: "2026-11-02"))
    try log.accepts("broker_statement", Inv.statement("bs_oct", asOf: "2026-10-30"))
    #expect(log.state.brokerStatements["bc_1"]?.id == "bs_nov")
    try log.accepts("broker_statement", Inv.statement("bs_jan", asOf: "2027-01-04"))
    try log.accepts("broker_statement", Inv.statement("bs_dec", asOf: "2026-12-31"))
    #expect(log.state.brokerStatements["bc_1"]?.id == "bs_jan" && log.state.brokerStatements["bc_1"]?.atSeq == 8)
    #expect(log.state.brokerStatements.count == 1 && log.kinds.isEmpty)
  }

  @Test("connections are apart: each keeps its own statement, in the order they first appeared")
  func connections() throws {
    var log = Log()
    try log.accepts("broker_statement", Inv.statement("bs_b", connection: "bc_b", asOf: "2026-10-09"))
    try log.accepts("broker_statement", Inv.statement("bs_a", connection: "bc_a", asOf: "2026-10-01"))
    try log.accepts("broker_statement", Inv.statement("bs_b0", connection: "bc_b", asOf: "2026-10-01"))
    try log.accepts("broker_statement", Inv.statement("bs_a2", connection: "bc_a", asOf: "2026-10-02"))
    #expect(Array(log.state.brokerStatements.keys) == ["bc_b", "bc_a"])
    #expect(log.state.brokerStatements["bc_b"]?.id == "bs_b" && log.state.brokerStatements["bc_a"]?.id == "bs_a2")
    // One statement id under two connections is two records: the id is not the key.
    try log.accepts("broker_statement", Inv.statement("bs_a2", connection: "bc_c", asOf: "2026-10-02"))
    #expect(log.state.brokerStatements.count == 3)
  }

  @Test("a removal is final: it replaces the kept statement whatever its as_of, and every later statement for the connection is ignored, silently")
  func removed() throws {
    var log = Log()
    try log.accepts("broker_statement", Inv.statement("bs_1", asOf: "2026-10-09"))
    // A removal dated before the kept statement still replaces it.
    try log.accepts("broker_statement", Inv.statement("bs_r0", asOf: "2026-10-08", positions: [], cash: []).with("removed", "true"))
    let gone = log.state.brokerStatements["bc_1"]
    #expect(gone?.removed == true && gone?.id == "bs_r0" && gone?.atSeq == 2 && gone?.asOf == "2026-10-08")
    #expect(gone?.positions.isEmpty == true && gone?.cash.isEmpty == true)
    // From then on every statement for the connection is ignored, with no notice: an older one, a newer one, one
    // from another writer with an older stamp, a second removal.
    try log.accepts("broker_statement", Inv.statement("bs_0", asOf: "2026-10-07"))
    try log.accepts("broker_statement", Inv.statement("bs_2", asOf: "2026-10-12"))
    try log.blob(op("broker_statement", Inv.statement("bs_3", asOf: "2026-10-13").json, id: 80, at: "2020-01-01T00:00:00.000Z"), as: Log.w2)
    try log.accepts("broker_statement", Inv.statement("bs_r1", asOf: "2026-10-13", positions: [], cash: []).with("removed", "true"))
    #expect(log.state.brokerStatements["bc_1"] == gone && log.state.cursors.hot == 6)
    // Reconnecting is a new connection id, and shows.
    try log.accepts("broker_statement", Inv.statement("bs_4", connection: "bc_2", asOf: "2026-10-13"))
    #expect(log.state.brokerStatements["bc_2"]?.removed == false && Array(log.state.brokerStatements.keys) == ["bc_1", "bc_2"])
    // removed:false is the same as leaving the key out; a removal for a connection with nothing kept is kept.
    try log.accepts("broker_statement", Inv.statement("bs_5", connection: "bc_3").with("removed", "false"))
    #expect(log.state.brokerStatements["bc_3"]?.removed == false)
    try log.accepts("broker_statement", Inv.statement("bs_6", connection: "bc_4", positions: [], cash: []).with("removed", "true"))
    #expect(log.state.brokerStatements["bc_4"]?.removed == true)
    // A removal that still carries rows is refused, and the connection keeps what it had.
    try log.refuses("broker_statement", Inv.statement("bs_7", connection: "bc_3").with("removed", "true"), "a removed statement carries no positions and no cash")
    // After a removal a bad statement is still a payload error: the rules of the op come before the rule of the connection.
    try log.refuses("broker_statement", Inv.statement("bs_8").with("base", q("usd")), "base must be a CurrencyCode")
    try log.refuses("broker_statement", Inv.statement("bs_8", positions: [Inv.position, Inv.position]), "positions[1].k repeats positions[0].k")
    #expect(log.kinds.isEmpty)
  }

  @Test("the order a removal and a live statement arrive in decides nothing but whether the live one was ever shown")
  func removalRace() throws {
    // Two phones: one removes the connection (as of the kept statement's day), the other refreshes it (a later day).
    let removal = Inv.statement("bs_r", asOf: "2026-10-09", positions: [], cash: []).with("removed", "true")
    let refresh = Inv.statement("bs_n", asOf: "2026-10-12")
    var first = Log(), second = Log()
    try first.accepts("broker_statement", Inv.statement("bs_1"))
    try first.accepts("broker_statement", removal)
    try first.accepts("broker_statement", refresh, as: Log.w2)
    try second.accepts("broker_statement", Inv.statement("bs_1"))
    try second.accepts("broker_statement", refresh, as: Log.w2)
    #expect(second.state.brokerStatements["bc_1"]?.id == "bs_n")
    try second.accepts("broker_statement", removal)
    // Either way the connection ends removed, by the same statement.
    for log in [first, second] {
      let kept = log.state.brokerStatements["bc_1"]
      #expect(kept?.removed == true && kept?.id == "bs_r" && kept?.asOf == "2026-10-09" && log.kinds.isEmpty)
    }
  }
}

@Suite("CoreReplay investments: witness, snapshot and older builds")
struct InvestmentWitnessTests {
  static func all() throws -> Log {
    var log = Log()
    try log.accepts("holding_set", Inv.listed)
    try log.accepts("holding_set", Inv.safe)
    try log.accepts("holding_event", Inv.event("he_2", "mark", [("price_micro", q("13450000")), ("note", q("Close"))]))
    try log.accepts("holding_event", Inv.event("he_1", "buy", [("units_micro", q("1200000000")), ("amount_minor", q("1224000"))]))
    try log.accepts("holding_event", Inv.event("he_3", holding: "hd_2", "mark", [("value_minor", q("1000000")), ("void", "true")]))
    try log.accepts("broker_statement", Inv.statement("bs_b", connection: "bc_b"))
    try log.accepts("broker_statement", Inv.statement("bs_a", connection: "bc_a", positions: [], cash: []).with("removed", "true"))
    return log
  }

  @Test("a log with none of these ops has no investment section in its witness")
  func absentWhenEmpty() throws {
    let empty = String(decoding: State().serialized(), as: UTF8.self)
    for section in ["holdings", "holding_events", "broker_statements"] { #expect(!empty.contains(section)) }
    var log = Log()
    try log.blob(op("category_defined", #"{"id":"zz","name":"Zed","kind":"spending","bucket":"want","active":true}"#, id: 1))
    try log.blob(op("holding_event", Inv.event("he_1", holding: "hd_none", "writeoff").json, id: 2))
    try log.refuses("holding_set", Inv.listed.with("active", nil), "active must be a boolean")
    try log.refuses("broker_statement", Inv.statement().with("broker", q("x")), "broker must be one of ibkr")
    let text = String(decoding: log.state.serialized(), as: UTF8.self)
    for section in ["\"holdings\"", "\"holding_events\"", "\"broker_statements\""] { #expect(!text.contains(section)) }
    // Each section appears alone, with the op that fills it.
    var one = Log()
    try one.accepts("holding_set", Inv.listed)
    var seen = String(decoding: one.state.serialized(), as: UTF8.self)
    #expect(seen.contains("\"holdings\"") && !seen.contains("\"holding_events\"") && !seen.contains("\"broker_statements\""))
    try one.accepts("holding_event", Inv.event("he_1", "writeoff"))
    seen = String(decoding: one.state.serialized(), as: UTF8.self)
    #expect(seen.contains("\"holding_events\"") && !seen.contains("\"broker_statements\""))
    var two = Log()
    try two.accepts("broker_statement", Inv.statement())
    seen = String(decoding: two.state.serialized(), as: UTF8.self)
    #expect(seen.contains("\"broker_statements\"") && !seen.contains("\"holdings\"") && !seen.contains("\"holding_events\""))
  }

  @Test("the witness carries every stored field, keys sorted, entries sorted by id")
  func witness() throws {
    let log = try Self.all()
    let doc = try JSONParser.parse(log.state.serialized())
    #expect(
      JSONWriter().string(try #require(doc["holdings"]))
        == #"[["hd_1",{"active":true,"cap_minor":null,"currency":"AED","discount_bp":null,"first_seq":"1","id":"hd_1","instrument":"shares","kind":"listed","market":"DFM","name":"Example Holdings","note":"Two lots","place":"Broker app","symbol":"EXMPL"}],["hd_2",{"active":true,"cap_minor":"800000000","currency":"USD","discount_bp":2000,"first_seq":"2","id":"hd_2","instrument":"safe","kind":"startup","market":null,"name":"Qamar Labs","note":null,"place":null,"symbol":null}]]"#
    )
    #expect(
      JSONWriter().string(try #require(doc["holding_events"]))
        == #"[["he_1",{"amount_minor":"1224000","first_seq":"4","holding":"hd_1","id":"he_1","kind":"buy","note":null,"on":"2026-10-09","price_micro":null,"units_micro":"1200000000","value_minor":null,"void":false}],["he_2",{"amount_minor":null,"first_seq":"3","holding":"hd_1","id":"he_2","kind":"mark","note":"Close","on":"2026-10-09","price_micro":"13450000","units_micro":null,"value_minor":null,"void":false}],["he_3",{"amount_minor":null,"first_seq":"5","holding":"hd_2","id":"he_3","kind":"mark","note":null,"on":"2026-10-09","price_micro":null,"units_micro":null,"value_minor":"1000000","void":true}]]"#
    )
    #expect(
      JSONWriter().string(try #require(doc["broker_statements"]))
        == #"[["bc_a",{"as_of":"2026-10-09","at_seq":"7","base":"USD","broker":"ibkr","cash":[],"connection":"bc_a","id":"bs_a","label":"Interactive Brokers","positions":[],"removed":true}],["bc_b",{"as_of":"2026-10-09","at_seq":"6","base":"USD","broker":"ibkr","cash":[{"amount_minor":"108664","currency":"AED"}],"connection":"bc_b","id":"bs_b","label":"Interactive Brokers","positions":[{"asset":"stock","cost_minor":"544500","currency":"USD","key":"100001","market":"NASDAQ","name":"Example Holdings","price_micro":"168000000","symbol":"EXMPL","units_micro":"45000000"}],"removed":false}]]"#
    )
    // The witness sorts by id; the state keeps first-appearance order, which the projection reads.
    #expect(Array(log.state.holdingEvents.keys) == ["he_2", "he_1", "he_3"])
    #expect(Array(log.state.brokerStatements.keys) == ["bc_b", "bc_a"])
  }

  @Test("every stored field moves the witness, so none can change without changing the fold print")
  func everyFieldIsWitnessed() throws {
    let base = try Self.all().state
    let was = base.serialized()
    let changes: [(String, (inout State) -> Void)] = [
      ("holding name", { $0.holdings["hd_1"]?.name = "x" }), ("holding kind", { $0.holdings["hd_1"]?.kind = "other" }),
      ("holding currency", { $0.holdings["hd_1"]?.currency = "USD" }), ("holding place", { $0.holdings["hd_1"]?.place = nil }),
      ("holding symbol", { $0.holdings["hd_1"]?.symbol = nil }), ("holding market", { $0.holdings["hd_1"]?.market = nil }),
      ("holding instrument", { $0.holdings["hd_1"]?.instrument = nil }), ("holding cap", { $0.holdings["hd_2"]?.capMinor = 1 }),
      ("holding discount", { $0.holdings["hd_2"]?.discountBp = 1 }), ("holding note", { $0.holdings["hd_1"]?.note = nil }),
      ("holding active", { $0.holdings["hd_1"]?.active = false }), ("holding first seq", { $0.holdings["hd_1"]?.firstSeq = 99 }),
      ("event holding", { $0.holdingEvents["he_1"]?.holding = "hd_2" }), ("event on", { $0.holdingEvents["he_1"]?.on = "2026-10-10" }),
      ("event kind", { $0.holdingEvents["he_1"]?.kind = "sell" }), ("event units", { $0.holdingEvents["he_1"]?.unitsMicro = nil }),
      ("event amount", { $0.holdingEvents["he_1"]?.amountMinor = 1 }), ("event price", { $0.holdingEvents["he_2"]?.priceMicro = 1 }),
      ("event value", { $0.holdingEvents["he_3"]?.valueMinor = 1 }), ("event note", { $0.holdingEvents["he_2"]?.note = nil }),
      ("event void", { $0.holdingEvents["he_1"]?.void = true }), ("event first seq", { $0.holdingEvents["he_1"]?.firstSeq = 99 }),
      ("statement id", { $0.brokerStatements["bc_b"]?.id = "x" }), ("statement broker", { $0.brokerStatements["bc_b"]?.broker = "x" }),
      ("statement label", { $0.brokerStatements["bc_b"]?.label = "x" }), ("statement as_of", { $0.brokerStatements["bc_b"]?.asOf = "2026-10-10" }),
      ("statement base", { $0.brokerStatements["bc_b"]?.base = "AED" }), ("statement removed", { $0.brokerStatements["bc_b"]?.removed = true }),
      ("statement at seq", { $0.brokerStatements["bc_b"]?.atSeq = 99 }),
      ("position key", { $0.brokerStatements["bc_b"]?.positions[0].key = "x" }),
      ("position symbol", { $0.brokerStatements["bc_b"]?.positions[0].symbol = "x" }),
      ("position name", { $0.brokerStatements["bc_b"]?.positions[0].name = "x" }),
      ("position market", { $0.brokerStatements["bc_b"]?.positions[0].market = nil }),
      ("position asset", { $0.brokerStatements["bc_b"]?.positions[0].asset = "fund" }),
      ("position currency", { $0.brokerStatements["bc_b"]?.positions[0].currency = "AED" }),
      ("position units", { $0.brokerStatements["bc_b"]?.positions[0].unitsMicro = 1 }),
      ("position price", { $0.brokerStatements["bc_b"]?.positions[0].priceMicro = 1 }),
      ("position cost", { $0.brokerStatements["bc_b"]?.positions[0].costMinor = 1 }),
      ("cash currency", { $0.brokerStatements["bc_b"]?.cash[0].currency = "USD" }),
      ("cash amount", { $0.brokerStatements["bc_b"]?.cash[0].amountMinor = 1 }),
      ("positions dropped", { $0.brokerStatements["bc_b"]?.positions.removeAll() }),
      ("cash dropped", { $0.brokerStatements["bc_b"]?.cash.removeAll() }),
      ("a holding dropped", { $0.holdings["hd_2"] = nil }), ("an event dropped", { $0.holdingEvents["he_3"] = nil }),
      ("a statement dropped", { $0.brokerStatements["bc_a"] = nil }),
    ]
    for (what, change) in changes {
      var s = base
      change(&s)
      #expect(s != base, "\(what) did not change the state")
      #expect(s.serialized() != was, "\(what) is not in the witness")
    }
    // Rows keep the order the statement gave them, and the witness tells two orders apart.
    let other = Inv.position.with("k", q("100002")).with("s", q("SMPL"))
    var ab = Log(), ba = Log()
    try ab.accepts("broker_statement", Inv.statement(positions: [Inv.position, other]))
    try ba.accepts("broker_statement", Inv.statement(positions: [other, Inv.position]))
    #expect(ab.state.brokerStatements["bc_1"]?.positions.map(\.key) == ["100001", "100002"])
    #expect(ba.state.brokerStatements["bc_1"]?.positions.map(\.key) == ["100002", "100001"])
    #expect(ab.state.serialized() != ba.state.serialized())
    // The witness lists rows in the statement's order too, positions and cash alike.
    func listed(_ log: Log, _ list: String, _ key: String) throws -> [String] {
      let doc = try JSONParser.parse(log.state.serialized())
      let rows = try #require(doc["broker_statements"]?.arrayValue?.first?.arrayValue?.last?[list]?.arrayValue)
      return rows.compactMap { $0[key]?.stringValue }
    }
    #expect(try listed(ab, "positions", "key") == ["100001", "100002"] && listed(ba, "positions", "key") == ["100002", "100001"])
    var cash = Log()
    try cash.accepts("broker_statement", Inv.statement(cash: [Inv.cash.with("c", q("USD")), Inv.cash, Inv.cash.with("c", q("EUR"))]))
    #expect(cash.state.brokerStatements["bc_1"]?.cash.map(\.currency) == ["USD", "AED", "EUR"])
    #expect(try listed(cash, "cash", "currency") == ["USD", "AED", "EUR"])
  }

  @Test("the fold print covers the three collections: the canary's state without any one of them prints differently")
  func foldPrintCovers() {
    let folded = FoldCanary.state()
    #expect(FoldCanary.fingerprint(schema: SchemaVersion.current, state: folded) == FoldCanary.foldPrint)
    let without: [(String, (inout State) -> Void)] = [
      ("holdings", { $0.holdings.removeAll() }), ("holding events", { $0.holdingEvents.removeAll() }),
      ("broker statements", { $0.brokerStatements.removeAll() }), ("one void", { $0.holdingEvents["he_5"]?.void = false }),
      ("one removal", { $0.brokerStatements["bc_2"]?.removed = false }),
    ]
    for (what, change) in without {
      var s = folded
      change(&s)
      #expect(s != folded, "\(what)")
      #expect(FoldCanary.fingerprint(schema: SchemaVersion.current, state: s) != FoldCanary.foldPrint, "\(what)")
    }
  }

  @Test("a snapshot round trip keeps the three collections, their order and the witness")
  func snapshot() throws {
    let log = try Self.all()
    let back = try SnapshotCodec.decode(try SnapshotCodec.encode(StateSnapshot(state: log.state))).state
    #expect(back == log.state)
    #expect(Array(back.holdings.keys) == ["hd_1", "hd_2"])
    #expect(Array(back.holdingEvents.keys) == ["he_2", "he_1", "he_3"])
    #expect(Array(back.brokerStatements.keys) == ["bc_b", "bc_a"])
    #expect(back.serialized() == log.state.serialized())
  }

  @Test(
    "a snapshot written before a collection existed lacks its key and does not decode, so the log is folded again",
    arguments: ["holdings", "holdingEvents", "brokerStatements"])
  func olderSnapshot(_ key: String) throws {
    func recoded(dropping drop: String?) throws -> Data {
      let data = try SnapshotCodec.encode(StateSnapshot(state: try Self.all().state))
      let json = try (data as NSData).decompressed(using: .lzfse) as Data
      var doc = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
      var state = try #require(doc["state"] as? [String: Any])
      if let drop { #expect(state.removeValue(forKey: drop) != nil) }
      doc["state"] = state
      return try (JSONSerialization.data(withJSONObject: doc) as NSData).compressed(using: .lzfse) as Data
    }
    // The control: the same bytes through the same rewrite, with every key kept, still decode.
    #expect(try SnapshotCodec.decode(try recoded(dropping: nil)).state == (try Self.all().state))
    #expect(throws: SnapshotError.undecodable) { try SnapshotCodec.decode(try recoded(dropping: key)) }
  }

  @Test(
    "a build from before a kind existed sets aside only the blob holding it, and the rest of the log folds",
    arguments: ["holding_set", "holding_event", "broker_statement"])
  func olderBuild(_ type: String) throws {
    let payloads = [
      "holding_set": Inv.listed.json, "holding_event": Inv.event("he_1", "writeoff").json, "broker_statement": Inv.statement().json,
    ]
    let new = op(type, try #require(payloads[type]), id: 3)
    let note = op("txn_annotated", #"{"txn_id":"\#(Ids.t1)","set":{"note":"x"}}"#, id: 4)
    var now = Log()
    try now.blob(ingest(1, id: Ids.t1))
    try now.blob(op("holding_set", Inv.listed.json, id: 2))
    try now.blob(new)
    try now.blob(note)
    #expect(now.state.unreadable.isEmpty && now.kinds.isEmpty)
    var old = Log()
    try old.blob(ingest(1, id: Ids.t1))
    try old.blob(op("category_defined", #"{"id":"zz","name":"Zed","kind":"spending","bucket":"want","active":true}"#, id: 2))
    let middle = try old.blob(new.replacingOccurrences(of: #""type":"\#(type)""#, with: #""type":"\#(type)_unknown""#))
    try old.blob(note)
    #expect(old.state.unreadable.map(\.seq) == [middle])
    #expect(old.state.txns[Ids.t1]?.annotations["note"]?.opID == "op-4")
    #expect(old.state.categories["zz"] != nil && old.kinds.isEmpty && old.state.cursors.hot == 4)
  }

  // Every key of every kind, one at a time, dropped or given a value of each JSON type.
  @Test("one key dropped or retyped: the op folds with no notice or is refused whole, and the fold never stops")
  func oneKeyAtATime() throws {
    let strange: [String?] = [nil, "null", "true", "0", "-1", "1.5", q(""), q("x"), q(" "), "[]", "{}", "[null]", #"{"k":"x"}"#]
    var base = Log()
    try base.accepts("holding_set", Inv.listed)
    try base.accepts("holding_set", Inv.safe)
    let buy = Inv.event("he_1", "buy", [("units_micro", q("1200000000")), ("amount_minor", q("1224000")), ("note", q("Lot")), ("void", "false")])
    try base.accepts("holding_event", buy)
    try base.accepts("broker_statement", Inv.statement())
    var taken = 0
    var refused = 0
    func tried(_ type: String, _ payload: Fields) throws {
      var probe = base
      let said = try probe.one(type, payload)
      #expect(probe.state.unreadable.isEmpty && probe.state.cursors.hot == base.state.cursors.hot + 1, "\(payload.json)")
      guard !said.isEmpty else {
        taken += 1
        return
      }
      refused += 1
      #expect(said.count == 1, "\(said) for \(payload.json)")
      #expect(said[0].hasPrefix("invalid_payload: \(type) ") || said[0].hasPrefix("unknown_entity: "), "\(said) for \(payload.json)")
      #expect(
        probe.state.holdings == base.state.holdings && probe.state.holdingEvents == base.state.holdingEvents
          && probe.state.brokerStatements == base.state.brokerStatements, "a refused op changed the state: \(payload.json)")
    }
    let payloads: [(String, Fields)] = [
      ("holding_set", Inv.listed), ("holding_set", Inv.safe), ("holding_event", buy),
      ("holding_event", Inv.event("he_2", "mark", [("price_micro", q("13450000"))])),
      ("holding_event", Inv.event("he_3", "mark", [("value_minor", q("1000000"))])),
      ("holding_event", Inv.event("he_4", "convert", [("units_micro", q("5000000000")), ("price_micro", q("2000000"))])),
      ("holding_event", Inv.event("he_5", "payout", [("amount_minor", q("1500000"))])),
      ("holding_event", Inv.event("he_6", "writeoff")),
      ("broker_statement", Inv.statement("bs_2").with("removed", "false")),
    ]
    for (type, payload) in payloads {
      try tried(type, payload)
      for (key, _) in payload.pairs {
        for value in strange { try tried(type, payload.with(key, value)) }
      }
    }
    // The changed row keeps a key and a currency of its own, so only the key or value under test can refuse it.
    for (key, _) in Inv.position.pairs {
      for value in strange { try tried("broker_statement", Inv.statement("bs_2", positions: [Inv.position, Inv.other.with(key, value)])) }
    }
    for (key, _) in Inv.cash.pairs {
      for value in strange { try tried("broker_statement", Inv.statement("bs_2", cash: [Inv.cash.with(key, value), Inv.cash.with("c", q("USD"))])) }
    }
    // Taken: the nine payloads as written, an optional key dropped or null, and the few values that are valid where
    // they stand ("x" as an id, a name, a note or a key; 0 as a discount; an empty list of rows; true as a bool, but
    // not as `removed` on a statement with rows). A space alone is never a key, a symbol or a market.
    #expect(taken == 62 && refused == 870, "taken \(taken), refused \(refused)")
  }

  @Test("the author's payload check reads the same rules; an event before its holding is not a payload problem")
  func payloadProblem() throws {
    func decoded(_ type: String, _ payload: Fields) throws -> Op {
      try OpCodec.decodeBlobOps(Array(#"{"v":4,"kind":"ops","ops":[\#(op(type, payload.json, id: 1))]}"#.utf8))[0]
    }
    #expect(Replay.payloadProblem(try decoded("holding_set", Inv.listed)) == nil)
    #expect(Replay.payloadProblem(try decoded("holding_set", Inv.safe.with("instrument", nil)))?.contains("cap_minor is only for a safe or a note") == true)
    #expect(Replay.payloadProblem(try decoded("holding_event", Inv.event("he_1", "buy", [("amount_minor", q("1"))]))) == nil)
    #expect(Replay.payloadProblem(try decoded("holding_event", Inv.event("he_1", "mark")))?.contains("exactly one of") == true)
    #expect(Replay.payloadProblem(try decoded("broker_statement", Inv.statement())) == nil)
    #expect(Replay.payloadProblem(try decoded("broker_statement", Inv.statement().with("cash", nil)))?.contains("cash must be an array") == true)
  }
}
