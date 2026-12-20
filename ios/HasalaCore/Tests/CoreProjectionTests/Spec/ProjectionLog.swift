import CoreReplay
import CoreWire
import Foundation
import HasalaSpec

/// Generated ledgers for the projection specs, folded as they are drawn so every op names a
/// real row and version: purchases from two mailboxes with their copies, manual and unparsed
/// rows, filings by a person, a rule or a model, notes, archives, refund and project links,
/// copy decisions and duplicate answers, rates, budgets and moves with undo, splits, mailbox
/// removals, custom categories, projects, renames and income sources. Amounts reach the
/// int64 edge. Every value is synthetic.
enum ProjectionLog {
  typealias Blob = (seq: Int64, writerID: String, ops: [Op])

  static let writers = ["ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", "ios-1b2c3d4e-5f60-4b7c-8d9e-0f1a2b3c4d5e"]
  static let grants = ["u1/mbx-0000000000000000000000000000000a", "u1/mbx-0000000000000000000000000000000b"]
  static let merchants = ["CARREFOUR MOE", "Carrefour  MOE", "STARBUCKS DIFC", "ENOC 1043", "AMAZON", "TAILSCALE INC", "PAYPAL *NETFLIX", "", "---"]
  static let categories = ["groceries", "dining", "shopping", "salary", "transfer", "c_01jc0000000000000000000001"]
  static let custom = "c_01jc0000000000000000000001"
  static let project = "01JC0000000000000000000P01"
  static let extremes: [Int64] = [.max, .max - 1, (1 << 53) + 1, 1 << 62]

  static func ulid(_ n: Int) -> String { "01JC" + String(repeating: "0", count: 22 - String(n).count) + String(n) }
  static func ingestID(_ n: Int) -> String { String(repeating: "0", count: 64 - String(n).count) + String(n) }
  static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

  static func op(_ type: String, _ payload: String, id: Int, entity: String? = nil, parent: Int64? = nil, ingest: Int? = nil, kind: String = "txn") -> String {
    var s = #"{"v":4,"type":"\#(type)","op_id":"p-\#(id)","authored_at":"2026-10-\#(two(1 + id % 28))T08:00:00.000Z""#
    if let e = entity { s += #","entity":{"kind":"\#(kind)","id":"\#(e)"}"# }
    s += #","parent_version":\#(parent.map(String.init) ?? "null")"#
    if let i = ingest { s += #","ingest_id":"\#(ingestID(i))""# }
    return s + #","payload":\#(payload)}"#
  }

  struct Purchase {
    var amount: Int64
    var currency: String
    var merchant: String
    var last4: String
    var day: Int
    var minute: Int
    var grant: Int
    var credit: Bool
  }

  static func source(_ d: inout Draws, _ category: String) -> String {
    switch d.draw(5) {
    case 0: return #"{"kind":"rule","rule_id":"01JC0000000000000000000R10"}"#
    case 1: return #"{"kind":"model","model":"apple-fm/26.1"}"#
    case 2: return #"{"kind":"model","model":"cf-clef/1"}"#
    default: return #"{"kind":"user"}"#
    }
  }

  static func ingest(_ n: Int, _ p: Purchase, category: String?, source: String, review: Bool, id: Int) -> String {
    let cat = category.map { #""\#($0)","category_source":\#(source)"# } ?? "null"
    let payload =
      #"{"amount_minor":"\#(p.amount)","currency":"\#(p.currency)","direction":"\#(p.credit ? "credit" : "debit")","posted_at":"2026-10-\#(two(p.day))T09:\#(two(p.minute)):00.000Z","posted_precision":"time","merchant_raw":"\#(p.merchant)","last4":"\#(p.last4)","needs_review":\#(category == nil || review),"tier":"template","category":\#(cat),"entry_method":"mailbox","bank":"enbd","provenance":{"provider":"gmail","grant_id":"\#(grants[p.grant])","message_id":"m\#(n)"}}"#
    return op("txn_ingested", payload, id: id, entity: ulid(n), ingest: n)
  }

  /// A log of up to `blobs` blobs; a failure shrinks to fewer.
  static func gen(blobs: Int = 40) -> Gen<[Blob]> {
    Gen { d in
      var s = State()
      var out: [Blob] = []
      var purchases: [Purchase] = []
      var moves: [(id: Int, from: String?, to: String, amount: Int64)] = []
      var ids = 0
      var n = 0
      func next() -> Int {
        ids += 1
        return ids
      }
      func pick<T>(_ a: [T]) -> T { a[Int(d.draw(UInt64(a.count - 1)))] }
      func below(_ k: Int) -> Int { Int(d.draw(UInt64(k - 1))) }
      while out.count < blobs, d.draw(15) != 0 {
        let seq = Int64(out.count + 1)
        var ops: [String] = []
        if seq == 1 {
          ops.append(
            op(
              "project_defined",
              #"{"name":"Trip","starts_on":"2026-10-01","ends_on":"2026-10-28","budget_minor":"1200000","count_in_plan":\#(d.draw(2) == 0),"status":"active","icon":"plane"}"#,
              id: next(), entity: project, kind: "project"))
        }
        let present = s.txns.values.filter { $0.mergedInto == nil && $0.retiredBy == nil }.map(\.id)
        let live = s.txns.values.filter(\.isLive).map(\.id)
        for _ in 0..<(1 + below(3)) {
          let k = below(100)
          switch k {
          case 0..<4 where s.homeCurrency == nil:
            ops.append(op("home_currency_set", #"{"currency":"AED"}"#, id: next()))
          case 0..<24:
            n += 1
            let amount = d.draw(5) == 0 ? pick(extremes) : Int64(100 + below(500_000))
            let p = Purchase(
              amount: amount, currency: pick(["AED", "AED", "AED", "USD", "EUR"]), merchant: pick(merchants), last4: pick(["4412", "0606"]),
              day: 1 + below(28), minute: below(50), grant: below(2), credit: d.draw(7) == 0)
            purchases.append(p)
            let category: String? = d.draw(3) == 0 ? nil : (p.credit ? "salary" : pick(categories))
            ops.append(ingest(n, p, category: category, source: source(&d, category ?? ""), review: d.draw(5) == 0, id: next()))
          case 24..<32 where !purchases.isEmpty:
            n += 1
            var p = pick(purchases)
            p.grant = 1 - p.grant
            p.minute += below(5)
            ops.append(ingest(n, p, category: nil, source: "", review: true, id: next()))
          case 32..<36 where !purchases.isEmpty && d.draw(1) == 0:
            // The same purchase typed by hand: a possible duplicate, not a copy.
            n += 1
            let p = pick(purchases)
            let twin =
              #"{"amount_minor":"\#(p.amount)","currency":"\#(p.currency)","direction":"\#(p.credit ? "credit" : "debit")","posted_at":"2026-10-\#(two(p.day))T20:00:00.000Z","merchant_raw":"\#(p.merchant)","last4":"\#(p.last4)","needs_review":false,"category":"dining","entry_method":"manual"}"#
            ops.append(op("txn_ingested", twin, id: next(), entity: ulid(n), ingest: n))
          case 32..<36:
            n += 1
            let manual =
              d.draw(1) == 0
              ? #"{"posted_at":"2026-10-\#(two(1 + below(28)))T08:00:00.000Z","unparsed":true,"tier":"none","needs_review":true}"#
              : #"{"amount_minor":"\#(100 + below(90_000))","currency":"AED","direction":"debit","posted_at":"2026-10-\#(two(1 + below(28)))T08:00:00.000Z","merchant_raw":"CASH","last4":"","needs_review":false,"category":"dining","entry_method":"manual"}"#
            ops.append(op("txn_ingested", manual, id: next(), entity: ulid(n), ingest: n))
          case 36..<44 where !live.isEmpty:
            let t = s.txns[pick(live)]!
            let category = d.draw(6) == 0 ? "null" : "\"\(pick(categories))\""
            let src = category == "null" ? #"{"kind":"none"}"# : source(&d, category)
            ops.append(
              op(
                "txn_categorized", #"{"category":\#(category),"needs_review":\#(d.draw(5) == 0),"source":\#(src)}"#, id: next(), entity: t.id,
                parent: t.version))
          case 44..<53 where !present.isEmpty:
            let target = pick(present)
            let set: String
            switch below(10) {
            case 0: set = #"{"archived":"user"}"#
            case 1: set = #"{"archived":null}"#
            case 2: set = #"{"note":"$null"}"#
            case 3: set = #"{"refund_of":"\#(d.draw(1) == 0 ? pick(present) : ulid(999))"}"#
            case 4, 7, 8, 9: set = #"{"project_id":"\#(project)"}"#
            case 5: set = #"{"transfer_peer":"\#(pick(present))"}"#
            default: set = #"{"account_id":"ac_cash"}"#
            }
            ops.append(op("txn_annotated", #"{"txn_id":"\#(target)","set":\#(set)}"#, id: next()))
          case 53..<58:
            let held = s.txns.values.filter { $0.copyOf != nil && $0.retiredBy == nil }
            guard !held.isEmpty else { continue }
            let t = pick(held)
            let decision = pick([#""keep_both""#, #""merge""#, "null"])
            ops.append(op("txn_copy_resolved", #"{"other_txn_id":"\#(t.copyOf!)","decision":\#(decision)}"#, id: next(), entity: t.id, parent: t.version))
          case 58..<61:
            let noticed = s.txns.values.filter { $0.isLive && $0.possibleDuplicateOf != nil }
            guard !noticed.isEmpty else { continue }
            let t = pick(noticed)
            ops.append(
              op(
                "txn_duplicate_disposition", #"{"other_txn_id":"\#(t.possibleDuplicateOf!)","disposition":"\#(pick(["same", "different"]))"}"#,
                id: next(), entity: t.id, parent: t.version))
          case 61..<67:
            let micro = pick(["3672500", "4000000", "1000000", "2000000"])
            ops.append(op("rate_set", #"{"currency":"\#(pick(["USD", "EUR"]))","rate_micro":"\#(micro)"}"#, id: next()))
          case 67..<69:
            ops.append(op("rate_unset", #"{"currency":"\#(pick(["USD", "EUR"]))"}"#, id: next()))
          case 69..<72:
            ops.append(
              op(
                "budget_set", #"{"category_id":"\#(pick(Array(categories.prefix(3))))","month":"2026-10","amount_minor":"\#(below(2_000_000))","scope":"onward"}"#,
                id: next()))
          case 72..<76:
            let from: String? = d.draw(2) == 0 ? nil : pick(Array(categories.prefix(3)))
            let to = pick(categories.prefix(3).filter { $0 != from })
            let a = Int64(1 + below(100_000))
            let id = next()
            moves.append((id, from, to, a))
            ops.append(
              op(
                "budget_moved",
                #"{"month":"2026-10","from_category_id":\#(from.map { "\"\($0)\"" } ?? "null"),"to_category_id":"\#(to)","amount_minor":"\#(a)","reason":"move","batch_id":null,"undoes":null}"#,
                id: id))
          case 76..<79 where !moves.isEmpty:
            let m = pick(moves)
            ops.append(
              op(
                "budget_moved",
                #"{"month":"2026-10","from_category_id":"\#(m.to)","to_category_id":\#(m.from.map { "\"\($0)\"" } ?? "null"),"amount_minor":"\#(m.amount)","reason":"undo","batch_id":null,"undoes":"p-\#(m.id)"}"#,
                id: next()))
          case 79..<83 where !live.isEmpty:
            let t = s.txns[pick(live)]!
            guard !t.unparsed, t.amountMinor >= 2 else { continue }
            let first = Int64(1 + below(Int(min(t.amountMinor - 1, 1_000_000))))
            ops.append(
              op(
                "txn_split",
                #"{"parts":[{"category":"groceries","amount_minor":"\#(first)"},{"category":"\#(pick(categories))","amount_minor":"\#(t.amountMinor - first)","note":"part"}]}"#,
                id: next(), entity: t.id, parent: t.version))
          case 83..<85:
            ops.append(op("mailbox_retired", #"{"grant_id":"\#(pick(grants))","provider":"gmail","legacy":false}"#, id: next()))
          case 85..<88:
            ops.append(
              op(
                "category_defined",
                #"{"id":"\#(custom)","name":"Emergency fund","kind":"spending","bucket":"saving","icon":"jar","parent":"savings","active":\#(d.draw(3) != 0)}"#,
                id: next()))
          case 88..<91:
            ops.append(
              op(
                "project_defined",
                #"{"name":"Trip","starts_on":"2026-10-01","ends_on":"2026-10-28","budget_minor":"1200000","count_in_plan":\#(d.draw(1) == 0),"status":"\#(pick(["active", "removed"]))","icon":"plane"}"#,
                id: next(), entity: project, parent: s.heads[State.entityKey("project", project)]?.version, kind: "project"))
          case 91..<94:
            ops.append(
              op(
                "merchant_named", #"{"merchant_key":"\#(pick(["carrefour moe", "starbucks difc"]))","display_name":\#(pick([#""Carrefour""#, "null"]))}"#,
                id: next()))
          case 94..<96:
            ops.append(
              op(
                "income_source_set",
                #"{"id":"5b0f6c1e-4f8e-4a53-9a3e-2f6b8d1c7e10","name":"Salary","category_id":"salary","amount_minor":"2500000","payday":\#(1 + below(28)),"active":\#(d.draw(3) != 0)}"#,
                id: next()))
          case 96..<100 where !live.isEmpty:
            let t = s.txns[pick(live)]!
            let edit = pick([
              #"{"currency":"USD"}"#, #"{"currency":"AED"}"#, #"{"amount_home_minor":"9250"}"#, #"{"amount_home_minor":null}"#,
              #"{"amount_minor":"2500"}"#, #"{"merchant_raw":"STARBUCKS DIFC"}"#, #"{"direction":"credit"}"#,
            ])
            ops.append(op("txn_edited", edit, id: next(), entity: t.id, parent: t.version))
          default:
            continue
          }
        }
        let body = Array(#"{"v":4,"kind":"ops","ops":[\#(ops.joined(separator: ","))]}"#.utf8)
        let decoded = try! OpCodec.decodeBlobOps(body)
        let writer = pick(writers)
        try! Replay.foldOps(decoded, seq: seq, writerID: writer, into: &s)
        out.append((seq, writer, decoded))
      }
      return out
    }
  }

  static func fold(_ blobs: some Sequence<Blob>, onto state: State = State()) throws -> State {
    var s = state
    for b in blobs { try Replay.foldOps(b.ops, seq: b.seq, writerID: b.writerID, into: &s) }
    return s
  }
}
