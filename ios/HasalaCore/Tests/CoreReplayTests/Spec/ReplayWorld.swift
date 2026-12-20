import CoreJSON
import CoreTime
import CoreWire
import Foundation
import HasalaSpec

@testable import CoreReplay

/// Generated ledgers for the replay specs: bank-mail rows from two mailboxes and a legacy
/// grant, read in close succession so copies, transfer notices and their alerts, shared
/// Message-IDs and re-reads all meet; then a person's copy decisions, filings, mailbox
/// removals and manual rows. Every value is synthetic.
///
/// A step is abstract (it picks "the k-th held copy", not an id), so a failing log shrinks
/// to a short one and the same step makes sense whatever came before it.
enum World {
  static let w1 = "ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  static let w2 = "ios-1b2c3d4e-5f60-4b7c-8d9e-0f1a2b3c4d5e"
  static let grants = ["u1/mbx-0000000000000000000000000000000a", "u1/mbx-0000000000000000000000000000000b", "u1"]
  static let mids = ["0123456789abcdef0123456789abcdef", "fedcba9876543210fedcba9876543210"]
  static let categories = ["dining", "groceries", "transport"]

  /// How the alert was read: which template (or `none` with a gates.kind marker).
  enum Shape: String, CaseIterable, CustomStringConvertible {
    case card, noticeArabic, noticeEnglish, accountAlert, markerNotice, markerAlert, markerOther, plain, cardMarkedAlert
    var description: String { rawValue }
    var template: String? {
      switch self {
      case .card, .cardMarkedAlert: return "dib.card.v1@2"
      case .noticeArabic: return "dib.transfer.v1@1"
      case .noticeEnglish: return "dib.money-transfer.v1@1"
      case .accountAlert: return "dib.account.v1@3"
      case .markerNotice, .markerAlert, .markerOther: return "none"
      case .plain: return nil
      }
    }
    var marker: String? {
      switch self {
      case .markerNotice: return "transfer_notice"
      case .markerAlert, .cardMarkedAlert: return "account_debit_alert"
      case .markerOther: return "card_purchase"
      default: return nil
      }
    }
  }

  struct Row: CustomStringConvertible {
    var shape: Shape
    var verified: Bool
    var bank: String
    var amount: Int64
    var merchant: String
    var last4: String
    var offset: Int64  // seconds after 2026-10-03T10:00:00Z
    var dayPrecision: Bool
    var credit: Bool
    var grant: Int
    var outlook: Bool
    var mid: Int?
    var manual: Bool

    var description: String {
      var s = "\(manual ? "manual" : shape.rawValue) \(verified ? "v" : "u") \(bank) \(amount) '\(merchant)' \(last4) +\(offset)s"
      if dayPrecision { s += " day" }
      if credit { s += " credit" }
      if !manual { s += " g\(grant)\(outlook ? "/outlook" : "")" }
      if let mid { s += " mid\(mid)" }
      return s
    }

    var postedMs: Int64 { 1_791_021_600_000 + offset * 1000 }
    var postedAt: String { Instant.iso(postedMs)! }
    var provider: String { outlook ? "outlook" : "gmail" }
  }

  enum Step: CustomStringConvertible {
    case ingest(Row)
    /// The same alert read again: a new row id for the ingest id of the k-th row.
    case reread(Int)
    /// A read of the k-th row again, changed as the echo says.
    case echo(Int, Echo)
    /// A decision on the k-th row that names a copy; `wrong` names some other row.
    case resolve(Int, String?, wrong: Bool)
    case categorize(Int, stale: Bool)
    /// One of `World.miscOps`: rates, money edits, notes, plan and naming ops, on the k-th row.
    case misc(Int, Int)
    case retire(grant: Int, outlook: Bool, legacy: Bool)

    var description: String {
      switch self {
      case .ingest(let r): return "ingest(\(r))"
      case .reread(let k): return "reread(#\(k))"
      case .echo(let k, let e): return "echo(#\(k), \(e))"
      case .resolve(let k, let d, let wrong): return "resolve(#\(k), \(d ?? "null")\(wrong ? ", wrong other" : ""))"
      case .categorize(let k, let stale): return "categorize(#\(k)\(stale ? ", stale" : ""))"
      case .misc(let m, let k): return "misc(\(World.miscOps[m % World.miscOps.count].name), #\(k))"
      case .retire(let g, let o, let l): return "retire(g\(g)\(o ? "/outlook" : "")\(l ? ", legacy" : ""))"
      }
    }
  }

  // MARK: Generators

  /// Seconds after the first alert, biased to the edges of the ten- and thirty-minute windows.
  static let offsets: [Int64] = [0, 60, 240, 599, 600, 601, 1200, 1799, 1800, 1801, 3600, 86_400]
  static let merchants = [
    "MB FUND TRANSFER DEBIT", "STARBUCKS DIFC", "starbucks  difc", "CREDIT CARD PAYMENT", "تحويل أموال", "OUTWARD FUNDS TRANS",
    "TRANSPORT FARE", "$null",
  ]

  static var row: Gen<Row> {
    Gen { d in
    func pick<T>(_ a: [T]) -> T { a[Int(d.draw(UInt64(a.count - 1)))] }
    let shape = pick(Shape.allCases)
    return Row(
      shape: shape, verified: d.draw(3) != 0, bank: d.draw(5) == 0 ? "enbd" : "dib", amount: pick([314_159, 2700, 314_158]),
      merchant: pick(merchants), last4: pick(["0606", "4412"]), offset: pick(offsets), dayPrecision: d.draw(9) == 0,
      credit: d.draw(9) == 0, grant: Int(d.draw(2)), outlook: d.draw(7) == 0, mid: d.draw(2) == 0 ? Int(d.draw(1)) : nil,
      manual: d.draw(11) == 0)
    }
  }

  /// A later read of an earlier row: the same alert from another mailbox, its transfer
  /// counterpart, or a near miss that differs in one field.
  struct Echo: CustomStringConvertible {
    enum Kind: String { case again, counterpart, nearMiss }
    var kind: Kind
    var delta: Int64
    var grant: Int
    var verified: Bool
    var mid: Int?
    var field: Int
    var description: String { "\(kind.rawValue) +\(delta)s g\(grant) \(verified ? "v" : "u")\(mid.map { " mid\($0)" } ?? "") f\(field)" }

    func apply(to base: Row) -> Row {
      var r = base
      r.offset = base.offset + delta
      r.grant = grant
      r.verified = verified
      r.mid = mid
      switch kind {
      case .again: break
      case .counterpart:
        switch base.shape {
        case .noticeArabic, .noticeEnglish, .markerNotice:
          r.shape = field % 2 == 0 ? .accountAlert : .markerAlert
          r.merchant = World.merchants[[0, 3, 4, 5, 6][field % 5]]
          r.last4 = "0606"
        default:
          r.shape = [.noticeArabic, .noticeEnglish, .markerNotice][field % 3]
          r.merchant = "SAMPLE PAYEE"
          r.last4 = "0909"
        }
      case .nearMiss:
        switch field % 6 {
        case 0: r.amount += 1
        case 1: r.credit.toggle()
        case 2: r.dayPrecision.toggle()
        case 3: r.last4 = r.last4 == "0606" ? "4412" : "0606"
        case 4: r.merchant = r.merchant.lowercased()
        default: r.bank = r.bank == "dib" ? "enbd" : "dib"
        }
      }
      return r
    }
  }

  static var echo: Gen<Echo> {
    Gen { d in
      Echo(
        kind: [.again, .counterpart, .nearMiss][Int(d.draw(2))], delta: [0, 60, 300, 599, 600, 601, 1500, 1800, 1801][Int(d.draw(8))],
        grant: Int(d.draw(2)), verified: d.draw(3) != 0, mid: d.draw(2) == 0 ? Int(d.draw(1)) : nil, field: Int(d.draw(29)))
    }
  }

  static var step: Gen<Step> {
    Gen { d in
      switch d.draw(27) {
      case 0...5: return .ingest(row.run(&d))
      case 6...11: return .echo(Int(d.draw(15)), echo.run(&d))
      case 12: return .reread(Int(d.draw(15)))
      case 13...17:
        let decision = [nil, "merge", "keep_both"][Int(d.draw(2))]
        return .resolve(Int(d.draw(15)), decision, wrong: d.draw(9) == 0)
      case 18...20: return .categorize(Int(d.draw(15)), stale: d.draw(5) == 0)
      case 21...25: return .misc(Int(d.draw(UInt64(miscOps.count - 1))), Int(d.draw(15)))
      default: return .retire(grant: Int(d.draw(2)), outlook: d.draw(5) == 0, legacy: d.draw(2) == 0)
      }
    }
  }

  /// About a dozen steps, up to `max`; a failure shrinks to fewer.
  static func steps(max: Int = 30) -> Gen<[Step]> {
    Gen { d in
      var out: [Step] = []
      while out.count < max, d.draw(11) != 0 { out.append(step.run(&d)) }
      return out
    }
  }

  /// Ops beyond copies, so the fold specs see every corner of the state: rates and the home
  /// currency, foreign and huge amounts, money edits, notes that read "$null", splits, plan
  /// writes and merchant names.
  struct Misc {
    var name: String
    var make: (inout Run, String) -> [String]
  }

  static var miscOps: [Misc] {
    [
    Misc(name: "home AED") { r, _ in [op("home_currency_set", #"{"currency":"AED"}"#, id: r.nextOp())] },
    Misc(name: "rate USD") { r, _ in [op("rate_set", #"{"currency":"USD","rate_micro":"3672500"}"#, id: r.nextOp())] },
    Misc(name: "rate EUR") { r, _ in [op("rate_set", #"{"currency":"EUR","rate_micro":"4000000"}"#, id: r.nextOp())] },
    Misc(name: "unset USD") { r, _ in [op("rate_unset", #"{"currency":"USD"}"#, id: r.nextOp())] },
    Misc(name: "manual USD") { r, _ in
      let n = r.order.count + 1
      let id = ulid(n)
      r.order.append(id)
      r.ingestOf[id] = n
      r.rows[id] = Row(
        shape: .plain, verified: false, bank: "dib", amount: 2500, merchant: "AMAZON US", last4: "4412", offset: 0, dayPrecision: false,
        credit: false, grant: 0, outlook: false, mid: nil, manual: true)
      return [
        op(
          "txn_ingested",
          #"{"amount_minor":"\#([2500, Int64.max, 1 << 62][n % 3])","currency":"\#(n % 2 == 0 ? "USD" : "EUR")","direction":"debit","posted_at":"2026-10-04T08:00:00.000Z","merchant_raw":"AMAZON US","last4":"4412","needs_review":true,"entry_method":"manual"}"#,
          id: r.nextOp(), entity: id, ingest: ingestID(n))
      ]
    },
    Misc(name: "text row") { r, _ in
      let n = r.order.count + 1
      let id = ulid(n)
      r.order.append(id)
      r.ingestOf[id] = n
      r.rows[id] = Row(
        shape: .plain, verified: false, bank: "dib", amount: 12345, merchant: "TEXT SHOP", last4: "1234", offset: 0, dayPrecision: false,
        credit: false, grant: 0, outlook: false, mid: nil, manual: true)
      let body =
        n % 2 == 0
        ? #""amount_minor":"12345","currency":"AED","direction":"debit","posted_at":"2026-10-04T06:11:00.000Z","posted_precision":"time","merchant_raw":"TEXT SHOP","last4":"1234","needs_review":false,"tier":"template","entry_method":"mailbox","bank":"dib","gates":{"sender":"trusted","template":"dib.sms.purchase.v1@1","card":"known","forwarded":false}"#
        : #""posted_at":"2026-10-04T06:11:00.000Z","unparsed":true,"tier":"none","needs_review":true"#
      let channel = n % 3 == 0 ? #""channel":"fax","received_at":"not a time""# : #""channel":"sms","received_at":"2026-10-04T08:00:00.000Z""#
      return [op("txn_ingested", "{\(body),\(channel)}", id: r.nextOp(), entity: id, ingest: ingestID(n))]
    },
    Misc(name: "note $null") { r, id in [op("txn_annotated", #"{"txn_id":"\#(id)","set":{"note":"$null"}}"#, id: r.nextOp())] },
    Misc(name: "archive") { r, id in [op("txn_annotated", #"{"txn_id":"\#(id)","set":{"archived":"user"}}"#, id: r.nextOp())] },
    Misc(name: "home amount") { r, id in
      [op("txn_edited", #"{"amount_home_minor":"9250"}"#, id: r.nextOp(), entity: id, parent: version(r.state, id))]
    },
    Misc(name: "to JPY") { r, id in [op("txn_edited", #"{"currency":"JPY"}"#, id: r.nextOp(), entity: id, parent: version(r.state, id))] },
    Misc(name: "split") { r, id in
      let a = r.state.txns[id]?.amountMinor ?? 2
      return [
        op(
          "txn_split", #"{"parts":[{"category":"dining","amount_minor":"1"},{"category":"groceries","amount_minor":"\#(max(1, a - 1))"}]}"#,
          id: r.nextOp(), entity: id, parent: version(r.state, id))
      ]
    },
    Misc(name: "category") { r, _ in
      [op("category_defined", #"{"id":"dining","name":"Dining","kind":"spending","bucket":"want","active":true}"#, id: r.nextOp())]
    },
    Misc(name: "budget") { r, _ in
      [op("budget_set", #"{"category_id":"dining","month":"2026-10","amount_minor":"160000","scope":"onward"}"#, id: r.nextOp())]
    },
    Misc(name: "merchant name") { r, _ in
      [op("merchant_named", #"{"merchant_key":"starbucks difc","display_name":"Starbucks"}"#, id: r.nextOp())]
    },
    ]
  }

  // MARK: Running a log

  /// The log as the driver built it, with the abstract row behind every txn id.
  struct Run {
    var state = State()
    var seq: Int64 = 0
    var blobs: [PositionedBlob] = []
    var rows: [String: Row] = [:]
    /// Row ids in import order, refused re-reads included.
    var order: [String] = []
    var ingestOf: [String: Int] = [:]
    var opCounter = 0
    /// Rows that lost a Message-ID merge the moment they arrived (see CopyRulesSpec).
    var mergedOnArrival: Set<String> = []

    mutating func nextOp() -> String {
      opCounter += 1
      return "op-\(opCounter)"
    }

    /// Folds one blob and keeps it, so the whole log can be folded again.
    mutating func fold(_ ops: [String], writer: String = World.w1) throws {
      seq += 1
      let body = Array(#"{"v":4,"kind":"ops","ops":[\#(ops.joined(separator: ","))]}"#.utf8)
      let blob = PositionedBlob(writerID: writer, writerCounter: seq, seq: seq, body: body)
      try Replay.foldBlob(blob, into: &state)
      blobs.append(blob)
    }
  }

  static func ulid(_ n: Int) -> String { "01JC" + String(repeating: "0", count: 22 - String(n).count) + String(n) }
  static func ingestID(_ n: Int) -> String { String(repeating: "0", count: 64 - String(n).count) + String(n) }

  static func op(
    _ type: String, _ payload: String, id: String, entity: String? = nil, parent: Int64? = nil, ingest: String? = nil,
    at: String = "2026-10-05T08:00:00.000Z"
  ) -> String {
    var s = #"{"v":4,"type":"\#(type)","op_id":"\#(id)","authored_at":"\#(at)""#
    if let e = entity { s += #","entity":{"kind":"txn","id":"\#(e)"}"# }
    s += #","parent_version":\#(parent.map(String.init) ?? "null")"#
    if let i = ingest { s += #","ingest_id":"\#(i)""# }
    return s + #","payload":\#(payload)}"#
  }

  static func ingestPayload(_ r: Row, message: Int) -> String {
    let money =
      #""amount_minor":"\#(r.amount)","currency":"AED","direction":"\#(r.credit ? "credit" : "debit")","posted_at":"\#(r.postedAt)","merchant_raw":"\#(r.merchant)","last4":"\#(r.last4)","needs_review":true"#
    if r.manual { return #"{\#(money),"entry_method":"manual"}"# }
    var gates = r.verified ? #""ar":"pass","sender":"trusted""# : #""ar":"fail","sender":"untrusted""#
    if let t = r.shape.template { gates += #","template":"\#(t)""# }
    gates += #","card":"unknown","forwarded":false"#
    if let k = r.shape.marker { gates += #","kind":"\#(k)""# }
    let dedupe = r.mid.map { #","dedupe":{"message_id":"\#(mids[$0])"}"# } ?? ""
    return
      #"{\#(money),"posted_precision":"\#(r.dayPrecision ? "day" : "time")","category":null,"tier":"template","entry_method":"mailbox","bank":"\#(r.bank)","provenance":{"provider":"\#(r.provider)","grant_id":"\#(grants[r.grant])","message_id":"m\#(message)"},"gates":{\#(gates)}\#(dedupe)}"#
  }

  static func version(_ s: State, _ id: String) -> Int64 { s.heads[State.entityKey("txn", id)]?.version ?? 0 }

  /// What one step authored, for the oracle to judge.
  enum Done {
    case ingest(id: String, row: Row, ingest: String)
    case resolve(id: String, other: String, decision: String?)
    case retire(grant: String, provider: String, legacy: Bool, op: String)
    case other
  }

  /// Turns a step into ops against the run so far and folds them. Nil when the step has
  /// nothing to act on (no row to resolve yet, say).
  static func perform(_ step: Step, on run: inout Run) throws -> Done? {
    switch step {
    case .ingest(let r):
      let n = run.order.count + 1
      let id = ulid(n)
      let ing = ingestID(n)
      run.rows[id] = r
      run.order.append(id)
      run.ingestOf[id] = n
      try run.fold([op("txn_ingested", ingestPayload(r, message: n), id: run.nextOp(), entity: id, ingest: ing)])
      if run.state.txns[id]?.mergeKind == "certain" { run.mergedOnArrival.insert(id) }
      return .ingest(id: id, row: r, ingest: ing)
    case .echo(let k, let e):
      guard !run.order.isEmpty else { return nil }
      return try perform(.ingest(e.apply(to: run.rows[run.order[k % run.order.count]]!)), on: &run)
    case .reread(let k):
      guard !run.order.isEmpty else { return nil }
      let source = run.order[k % run.order.count]
      let r = run.rows[source]!
      let n = run.ingestOf[source]!
      let id = ulid(run.order.count + 1)
      run.rows[id] = r
      run.order.append(id)
      run.ingestOf[id] = n
      try run.fold([op("txn_ingested", ingestPayload(r, message: n), id: run.nextOp(), entity: id, ingest: ingestID(n))])
      return .ingest(id: id, row: r, ingest: ingestID(n))
    case .resolve(let k, let decision, let wrong):
      let named = run.order.filter { run.state.txns[$0]?.copyOf != nil }
      guard !named.isEmpty else { return nil }
      let id = named[k % named.count]
      let t = run.state.txns[id]!
      let other = wrong ? run.order.first { $0 != id && $0 != t.copyOf } ?? t.copyOf! : t.copyOf!
      let d = decision.map { "\"\($0)\"" } ?? "null"
      try run.fold(
        [op("txn_copy_resolved", #"{"other_txn_id":"\#(other)","decision":\#(d)}"#, id: run.nextOp(), entity: id, parent: version(run.state, id))],
        writer: w2)
      return .resolve(id: id, other: other, decision: decision)
    case .categorize(let k, let stale):
      let present = run.order.filter { run.state.txns[$0] != nil }
      guard !present.isEmpty else { return nil }
      let id = present[k % present.count]
      let c = categories[k % categories.count]
      let v = version(run.state, id)
      try run.fold(
        [
          op(
            "txn_categorized", #"{"category":"\#(c)","needs_review":false,"source":{"kind":"user"}}"#, id: run.nextOp(), entity: id,
            parent: stale && v > 1 ? v - 1 : v, at: "2026-10-0\(1 + k % 9)T09:00:00.000Z")
        ], writer: stale ? w2 : w1)
      return .other
    case .misc(let m, let k):
      let id = run.order.isEmpty ? ulid(1) : run.order[k % run.order.count]
      let made = World.miscOps[m % World.miscOps.count].make(&run, id)
      try run.fold(made)
      return .other
    case .retire(let g, let outlook, let legacy):
      let grant = grants[min(g, 1)]
      let provider = outlook ? "outlook" : "gmail"
      let id = run.nextOp()
      try run.fold([op("mailbox_retired", #"{"grant_id":"\#(grant)","provider":"\#(provider)","legacy":\#(legacy)}"#, id: id)])
      return .retire(grant: grant, provider: provider, legacy: legacy, op: id)
    }
  }

  static func run(_ steps: [Step]) throws -> Run {
    var r = Run()
    for s in steps { _ = try perform(s, on: &r) }
    return r
  }
}

/// A rule broken by a generated log, in words.
struct Broken: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}

func require(_ ok: Bool, _ what: @autoclosure () -> String) throws {
  if !ok { throw Broken(what()) }
}
