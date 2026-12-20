import CoreInvariants
import CoreReplay
import CoreWire
import Foundation
import HasalaSpec
import Testing

/// The invariant check over generated ledgers:
/// - a folded ledger breaks no hard stop (the projection spec checks this on every run);
/// - breaking one rule of a folded ledger is the hard stop named for that rule, and a page
///   folded onto it halts naming it;
/// - folding a ledger as pulled pages, split anywhere, is its whole fold; a page behind the fold
///   halts; a set-aside row takes its seq and is listed as unreadable.
@Suite("invariants over generated ledgers")
struct InvariantsSpec {
  typealias L = ProjectionLog

  /// Ways to break a folded ledger, each with the hard stop it must raise; nil when this ledger
  /// has nothing to break that way.
  static var breaks: [(String, (inout State) -> Bool)] { [
    ("I7_one_live_per_ingest", { s in
      guard let t = s.txns.values.first(where: \.isLive) else { return false }
      s.liveByIngestID[t.ingestID] = "01JC00000000000000000000ZZ"
      return true
    }),
    ("I8_split_sum", { s in
      guard let id = s.txns.values.first(where: { !$0.splits.isEmpty })?.id else { return false }
      s.txns[id]!.splits[0].amountMinor += 1
      return true
    }),
    ("I12_money_shape", { s in
      guard let id = s.txns.values.first(where: { !$0.unparsed })?.id else { return false }
      s.txns[id]!.direction = "sideways"
      return true
    }),
    ("I12_money_shape", { s in
      guard let id = s.txns.values.first(where: \.unparsed)?.id else { return false }
      s.txns[id]!.needsReview = false
      return true
    }),
    ("I18_category_source_shape", { s in
      guard let id = s.txns.values.first(where: { $0.isLive && $0.category != nil })?.id else { return false }
      s.txns[id]!.categorySource = CategorySource(kind: .none)
      return true
    }),
    ("I19_unparsed_links_empty", { s in
      guard let id = s.txns.values.first(where: \.unparsed)?.id else { return false }
      s.txns[id]!.annotations["refund_of"] = Keyed("01JC0000000000000000000001", opID: "x")
      return true
    }),
    ("I10_fx_pending_index", { s in
      guard let t = s.txns.values.first(where: { $0.isLive && !$0.unparsed && $0.amountHomeMinor != nil }) else { return false }
      s.pendingByCurrency[t.currency, default: []].append(t.id)
      return true
    }),
    ("I9_fingerprint_index", { s in
      guard let id = s.txns.values.first(where: \.isLive)?.id else { return false }
      s.byFingerprint["made-up", default: []].append(id)
      return true
    }),
    ("I9_fingerprint_index", { s in
      guard let id = s.txns.values.first(where: { !$0.isLive })?.id else { return false }
      s.byFingerprint["made-up", default: []].append(id)
      return true
    }),
    ("I21_successor_chain_acyclic", { s in
      guard let id = s.txns.values.first(where: \.isLive)?.id else { return false }
      s.txns[id]!.successorID = id
      return true
    }),
    ("I14_forks_surfaced", { s in
      s.anomalies.append(Anomaly(kind: "made_up", detail: "", atSeq: 1))
      return true
    }),
  ] }

  @Test("breaking one rule of a folded ledger is the hard stop named for it")
  func breaking() throws {
    let breaks = Self.breaks
    var hit = Array(repeating: 0, count: breaks.count)
    try forAll(L.gen(), count: 60) { log in
      let s = try L.fold(log)
      for (i, (id, damage)) in breaks.enumerated() {
        var broken = s
        guard damage(&broken) else { continue }
        hit[i] += 1
        let v = Invariants.check(broken)
        try require(v.contains { $0.id == id && $0.severity == .hardStop }, "break \(i) did not raise \(id): \(v.map(\.id))")
        do {
          _ = try LedgerFold.page([], onto: broken)
          throw Broken("break \(i) (\(id)) folded as a page")
        } catch FoldHalt.inconsistent(let found) {
          try require(found.contains { $0.id == id }, "break \(i) halted with \(found.map(\.id)), not \(id)")
        }
      }
      return true
    }
    #expect(hit.allSatisfy { $0 > 5 }, "\(hit)")
  }

  @Test("pages split anywhere fold to the whole; a page behind the fold halts; a set-aside row takes its seq")
  func pages() throws {
    try forAll(zip(L.gen(), Gen.int(1...6).array(max: 12)), count: 60) { log, sizes in
      let whole = try L.fold(log)
      var rows = log.map { FoldRow(seq: $0.seq, writerID: $0.writerID, counter: $0.seq, outcome: .opened(plaintext: Data(), ops: $0.ops)) }
      var s = State()
      var at = 0
      for n in sizes where at < rows.count {
        let page = Array(rows[at..<min(rows.count, at + n)])
        s = try LedgerFold.page(page, onto: s)
        at += page.count
      }
      if at < rows.count { s = try LedgerFold.page(Array(rows[at...]), onto: s) }
      try require(s == whole, "folding in pages of \(sizes) is not the whole fold")
      if let last = rows.last {
        do {
          _ = try LedgerFold.page([last], onto: s)
          throw Broken("a page behind the fold was folded")
        } catch is FoldHalt {}
        let next = last.seq + 1
        rows = [FoldRow(seq: next, writerID: last.writerID, counter: next, outcome: .setAside(.aeadFailed, alarm: true))]
        let aside = try LedgerFold.page(rows, onto: s)
        try require(aside.cursors.hot == next && aside.unreadable.map(\.reason) == ["aeadFailed"], "a set-aside row did not take its seq")
      }
      return true
    }
  }
}
