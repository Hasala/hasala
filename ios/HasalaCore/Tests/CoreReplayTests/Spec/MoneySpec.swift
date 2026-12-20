import CoreWire
import Foundation
import HasalaSpec
import Testing

@testable import CoreReplay

/// What a row is worth at home, as plain state.
///
/// - The home currency is set once; a second setting is refused. It counts at 1.000000.
/// - A row is frozen when it arrives or its money changes: at home it is its amount times the
///   rate its currency has then, in fils, rounded half up; "identity" in the home currency,
///   "rate" (with the rate kept) otherwise. With no rate, or an amount that would not fit,
///   it waits for one (and an overflow is noted).
/// - Setting a rate fills the rows waiting in that currency, and only those: a frozen row keeps
///   the rate it was frozen at. Unsetting a rate changes no row.
/// - A home amount the person types is "stated" and kept until a money edit refreezes the
///   row; clearing it leaves the row waiting.
/// - A split row keeps its parts, so it refuses an amount edit but takes a currency edit.
/// - Only a row the person entered takes money edits: an unparsed row, or one the old ingest
///   writer made, refuses them (and an unparsed row refuses a home amount too).
/// Every edit moves the row's version by one, a refused one too (its refusal is a notice).
struct MoneyModel: Spec {
  static let home = "AED"
  static let identity: Int64 = 1_000_000

  struct Row: Hashable {
    var amount: Int64
    var currency: String
    var home: Int64?
    var source: Txn.HomeSource?
    var rate: Int64?
    var waiting: Bool
    var parts: [Int64] = []
    var version: Int64 = 1
    var by: By = .person
  }

  enum By: Hashable { case person, oldWriter, unparsed }

  var homeSet = false
  var rates: [String: Int64?] = [:]
  var rows: [Row] = []
  var overflows = 0
  var refusals = 0

  enum Action: Hashable, CustomStringConvertible {
    case setHome
    case setRate(String, Int64)
    case unsetRate(String)
    case ingest(String, Int64)
    case ingestOld
    case ingestUnparsed
    case editCurrency(Int, String)
    case editAmount(Int, Int64)
    case editHome(Int, Int64?)
    case split(Int)

    var description: String {
      switch self {
      case .setHome: return "home AED"
      case .setRate(let c, let r): return "rate \(c) \(r)"
      case .unsetRate(let c): return "unset \(c)"
      case .ingest(let c, let a): return "ingest \(a) \(c)"
      case .ingestOld: return "ingest by the old writer"
      case .ingestUnparsed: return "ingest unparsed"
      case .editCurrency(let i, let c): return "#\(i) to \(c)"
      case .editAmount(let i, let a): return "#\(i) amount \(a)"
      case .editHome(let i, let h): return "#\(i) home \(h.map(String.init) ?? "cleared")"
      case .split(let i): return "#\(i) split"
      }
    }
  }

  static let amounts: [Int64] = [150_000, .max]
  static let currencies = ["AED", "USD", "JPY"]

  var actions: [Action] {
    var out: [Action] = [.setHome, .setRate("USD", 3_672_500), .setRate("JPY", 24_500), .setRate("JPY", .max), .unsetRate("USD")]
    if rows.count < 2 { out += Self.currencies.flatMap { c in Self.amounts.map { .ingest(c, $0) } } + [.ingestOld, .ingestUnparsed] }
    for i in rows.indices {
      out += Self.currencies.map { .editCurrency(i, $0) }
      out += [.editAmount(i, 2500), .editHome(i, 9250), .editHome(i, nil)]
      if rows[i].by != .unparsed { out.append(.split(i)) }
    }
    return out
  }

  func rate(_ ccy: String) -> Int64? { rates[ccy] ?? nil }

  /// Amount times rate, in fils, half up; nil when it does not fit.
  static func convert(_ amount: Int64, _ micro: Int64) -> Int64? {
    let (q, r) = (Int128(amount) * Int128(micro)).quotientAndRemainder(dividingBy: 1_000_000)
    return Int64(exactly: r >= 500_000 ? q + 1 : q)
  }

  mutating func freeze(_ i: Int) {
    rows[i].home = nil
    rows[i].source = nil
    rows[i].rate = nil
    rows[i].waiting = true
    guard let r = rate(rows[i].currency) else { return }
    guard let home = Self.convert(rows[i].amount, r) else {
      overflows += 1
      return
    }
    settle(i, home, r)
  }

  mutating func settle(_ i: Int, _ home: Int64, _ r: Int64) {
    rows[i].home = home
    rows[i].waiting = false
    let atHome = homeSet && rows[i].currency == Self.home
    rows[i].source = atHome ? .identity : .rate
    rows[i].rate = atHome ? nil : r
  }

  mutating func fill(_ ccy: String, _ r: Int64) {
    for i in rows.indices where rows[i].waiting && rows[i].currency == ccy {
      if let home = Self.convert(rows[i].amount, r) { settle(i, home, r) } else { overflows += 1 }
    }
  }

  mutating func apply(_ action: Action) -> Bool {
    switch action {
    case .editCurrency(let i, _), .editAmount(let i, _), .editHome(let i, _), .split(let i):
      // A step that names a row a shrunk sequence no longer has.
      if i >= rows.count { return false }
    default: break
    }
    switch action {
    case .setHome:
      if homeSet {
        refusals += 1
        return true
      }
      homeSet = true
      rates[Self.home] = .some(Self.identity)
      fill(Self.home, Self.identity)
    case .setRate(let c, let r):
      rates[c] = .some(r)
      fill(c, r)
    case .unsetRate(let c):
      rates[c] = .some(nil)
    case .ingest(let c, let a):
      rows.append(Row(amount: a, currency: c, home: nil, source: nil, rate: nil, waiting: true))
      freeze(rows.count - 1)
    case .ingestOld:
      rows.append(Row(amount: 150_000, currency: "AED", home: nil, source: nil, rate: nil, waiting: true, by: .oldWriter))
      freeze(rows.count - 1)
    case .ingestUnparsed:
      rows.append(Row(amount: 0, currency: "", home: nil, source: nil, rate: nil, waiting: false, by: .unparsed))
    case .editCurrency(let i, let c):
      rows[i].version += 1
      if rows[i].by != .person {
        refusals += 1
        return true
      }
      rows[i].currency = c
      freeze(i)
    case .editAmount(let i, let a):
      rows[i].version += 1
      if !rows[i].parts.isEmpty || rows[i].by != .person {
        refusals += 1
        return true
      }
      rows[i].amount = a
      freeze(i)
    case .editHome(let i, _) where rows[i].by == .unparsed:
      rows[i].version += 1
      refusals += 1
    case .editHome(let i, let h):
      rows[i].home = h
      rows[i].source = h == nil ? nil : .stated
      rows[i].rate = nil
      rows[i].waiting = h == nil
      rows[i].version += 1
    case .split(let i):
      rows[i].parts = [1, rows[i].amount - 1]
      rows[i].version += 1
    }
    return true
  }
}

@Suite("replay: home amounts against a model")
struct MoneySpec {
  struct Real {
    var state = State()
    var seq: Int64 = 0
    var ops = 0
    var surprises: [String] = []
  }

  static let refusals: Set<String> = ["unsupported_edit_field", "home_currency_reset"]

  static func id(_ i: Int) -> String { World.ulid(i + 1) }

  static func op(_ action: MoneyModel.Action, _ r: inout Real) -> String {
    r.ops += 1
    let opID = "m-\(r.ops)"
    func edit(_ i: Int, _ payload: String, type: String = "txn_edited") -> String {
      World.op(type, payload, id: opID, entity: id(i), parent: World.version(r.state, id(i)))
    }
    switch action {
    case .setHome: return World.op("home_currency_set", #"{"currency":"AED"}"#, id: opID)
    case .setRate(let c, let micro): return World.op("rate_set", #"{"currency":"\#(c)","rate_micro":"\#(micro)"}"#, id: opID)
    case .unsetRate(let c): return World.op("rate_unset", #"{"currency":"\#(c)"}"#, id: opID)
    case .ingestOld:
      return op(.ingest("AED", 150_000), &r)
    case .ingestUnparsed:
      let n = r.state.txns.count
      return World.op(
        "txn_ingested", #"{"posted_at":"2026-10-03T08:00:00.000Z","unparsed":true,"tier":"none","needs_review":true}"#, id: opID,
        entity: id(n), ingest: World.ingestID(n + 1))
    case .ingest(let c, let a):
      let n = r.state.txns.count
      return World.op(
        "txn_ingested",
        #"{"amount_minor":"\#(a)","currency":"\#(c)","direction":"debit","posted_at":"2026-10-03T08:00:00.000Z","merchant_raw":"AMAZON \#(n)","last4":"4412","needs_review":true}"#,
        id: opID, entity: id(n), ingest: World.ingestID(n + 1))
    case .editCurrency(let i, let c): return edit(i, #"{"currency":"\#(c)"}"#)
    case .editAmount(let i, let a): return edit(i, #"{"amount_minor":"\#(a)"}"#)
    case .editHome(let i, let h): return edit(i, #"{"amount_home_minor":\#(h.map { "\"\($0)\"" } ?? "null")}"#)
    case .split(let i):
      let a = r.state.txns[id(i)]!.amountMinor
      return edit(i, #"{"parts":[{"category":"dining","amount_minor":"1"},{"category":"groceries","amount_minor":"\#(a - 1)"}]}"#, type: "txn_split")
    }
  }

  static var twin: Twin<MoneyModel, Real> {
    Twin<MoneyModel, Real>(
    make: { Real() },
    apply: { r, action in
      switch action {
      case .editCurrency(let i, _), .editAmount(let i, _), .editHome(let i, _), .split(let i):
        if r.state.txns[id(i)] == nil { return false }
      default: break
      }
      let body = Array(#"{"v":4,"kind":"ops","ops":[\#(op(action, &r))]}"#.utf8)
      r.seq += 1
      let before = r.state.anomalies.count
      do {
        let writer = action == .ingestOld ? ingestWriterID : World.w1
        try Replay.foldBlob(PositionedBlob(writerID: writer, writerCounter: r.seq, seq: r.seq, body: body), into: &r.state)
      } catch {
        return false
      }
      // Any other notice is a surprise the differences report.
      r.surprises += r.state.anomalies.dropFirst(before).filter { !refusals.contains($0.kind) && $0.kind != "money_overflow" }.map(\.kind)
      return true
    },
    differences: { r, m in
      var out: [String] = []
      let s = r.state
      if (s.homeCurrency != nil) != m.homeSet { out.append("home currency is \(s.homeCurrency ?? "unset")") }
      let overflows = s.anomalies.filter { $0.kind == "money_overflow" }.count
      if !r.surprises.isEmpty { out.append("unexpected notices \(r.surprises)") }
      let refused = s.anomalies.filter { refusals.contains($0.kind) }.count
      if refused != m.refusals { out.append("\(refused) refusals, the model has \(m.refusals)") }
      if overflows != m.overflows { out.append("\(overflows) overflow notices, the model has \(m.overflows)") }
      for (i, want) in m.rows.enumerated() {
        guard let t = s.txns[id(i)] else {
          out.append("#\(i) is missing")
          continue
        }
        let waiting = s.pendingByCurrency[t.currency]?.contains(t.id) == true
        let got = MoneyModel.Row(
          amount: t.amountMinor, currency: t.currency, home: t.amountHomeMinor, source: t.homeSource, rate: t.homeRateMicro,
          waiting: waiting, parts: t.splits.map(\.amountMinor), version: World.version(s, t.id), by: want.by)
        if got != want { out.append("#\(i) is \(got), the model has \(want)") }
      }
      return out
    })
  }

  @Test("every sequence of three rate, home and money steps agrees with the model")
  func exhaustive() throws {
    try explore(from: MoneyModel(), Self.twin, depth: 3)
  }

  @Test("long random sequences agree with the model")
  func walks() throws {
    try walk(from: MoneyModel(), Self.twin, walks: 150, steps: 30)
  }

  @Test("conversion is amount times rate in fils, half up, and nothing when it does not fit or is negative")
  func conversion() throws {
    let edges: [Int64] = [0, 1, 2500, 150_000, 499_999, 500_000, 999_999, 1_000_000, 3_672_500, .max, -1]
    let value = Gen<Int64>.oneOf([.element(of: edges), .int(-10...Int64.max)])
    try forAll(zip(value, value), count: 500) { amount, micro in
      let want = amount < 0 || micro < 0 ? nil : MoneyModel.convert(amount, micro)
      return FX.convert(amount, micro) == want
    }
  }
}
