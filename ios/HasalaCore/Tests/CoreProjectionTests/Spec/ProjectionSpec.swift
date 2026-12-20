import CoreCategorize
import CoreDomain
import CoreInvariants
import CoreReplay
import CoreTime
import CoreWire
import Foundation
import GRDB
import HasalaSpec
import Testing

@testable import CoreProjection

/// The projection is the folded state, read back, over generated ledgers:
/// - its rows are the rows a person can see or undo: none merged into another row, and none a
///   mailbox removal retired (with the rows it superseded);
/// - each row carries the state's values as they are: money, category and where it came from,
///   review answers, notes and links, copy fields, mailbox, version, and a home source only
///   with a home amount; it is filed (`categorizedMs`) only with a category and no split;
/// - its review lane: none once superseded or archived; else unreadable, a held copy, an open
///   duplicate notice (not on a copy), a review flag, no category, or a model's filing that
///   may not file itself — in that order;
/// - every spelling of one merchant shares its group, a merchant with no letters or digits has
///   none, and the group reads back newest first;
///   exactly one live parsed row per merchant key is new: its first by time, then log order;
/// - its money lines are its visible, parsed, unarchived, unheld rows (a split row by part,
///   with home amounts summing to the row's), signed by flow; confirmed only when nobody
///   needs to look again; out of the plan only for a counting-out project; the plan engine's
///   spending is their exact sum;
/// - projecting again into the same database gives what a fresh projection gives;
/// - ops still in the outbox show as pending on the rows they touch and otherwise project as
///   if folded;
/// - a mailbox's import counts are its live rows and the ones a person touched.
@Suite("projection over generated ledgers")
struct ProjectionSpec {
  typealias L = ProjectionLog
  static let dictionary = try! MerchantDictionary.bundled().get()
  static let writer = L.writers[0]

  static func project(_ s: State, pending: [[Op]] = [], into db: DatabaseQueue? = nil) throws -> (DatabaseQueue, LedgerReader) {
    let db = try db ?? Projector.open(path: nil)
    try Projector.project(s, pending: pending, writerID: writer, dictionary: dictionary, projectedAtMs: 0, into: db)
    return (db, LedgerReader(db))
  }

  static func rows(_ db: DatabaseQueue) throws -> [TxnRow] {
    try db.read { db in try Row.fetchAll(db, sql: "SELECT * FROM txn ORDER BY ord").map(TxnRow.init) }
  }

  /// The rows a person can see or undo.
  static func visible(_ s: State) -> [Txn] {
    let retired = Set(s.txns.values.filter { $0.retiredBy != nil }.map(\.ingestID))
    return s.txns.values.filter { $0.mergedInto == nil && ($0.isLive || !retired.contains($0.ingestID)) }
  }

  enum Lane: String { case unreadable, copy, duplicate, needsReview = "needs_review", uncategorized }

  static func lane(_ t: Txn) -> Lane? {
    if t.supersededBy != nil || t.annotation("archived") != nil { return nil }
    if t.unparsed { return .unreadable }
    if t.isHeldCopy { return .copy }
    if t.possibleDuplicateOf != nil, t.duplicateDisposition == nil, t.copyOf == nil { return .duplicate }
    if t.needsReview { return .needsReview }
    if t.category == nil, t.splits.isEmpty { return .uncategorized }
    if t.categorySource?.kind == .model, !(t.categorySource?.model ?? "").hasPrefix("cf-clef/") { return .uncategorized }
    return nil
  }

  @Test("the generated ledgers reach every lane, copy, split, archive, project and removal")
  func reach() throws {
    var seen: [String: Int] = [:]
    var draws = Draws(seed: 3)
    for _ in 0..<40 {
      let s = try L.fold(L.gen().run(&draws))
      let (db, r) = try Self.project(s)
      for row in try Self.rows(db) {
        seen["lane \(row.reviewLane ?? "none")", default: 0] += 1
        if row.split { seen["split", default: 0] += 1 }
        if row.archived != nil { seen["archived", default: 0] += 1 }
        if row.supersededBy != nil { seen["superseded", default: 0] += 1 }
        if row.amountHomeMinor == nil, !row.unparsed { seen["unconverted", default: 0] += 1 }
        if row.categorySource == "model" { seen["model", default: 0] += 1 }
        if row.refundOf != nil { seen["refund", default: 0] += 1 }
      }
      let lines = try r.moneyLines(from: CivilDate(wire: "2026-01-01")!, to: CivilDate(wire: "2026-12-31")!)
      for l in lines {
        if !l.inPlan { seen["out of plan", default: 0] += 1 }
        if l.confirmed { seen["confirmed", default: 0] += 1 }
        seen["flow \(l.flow.rawValue)", default: 0] += 1
      }
      if !s.mailboxRetirements.isEmpty { seen["retired", default: 0] += 1 }
      for a in s.anomalies { seen["anomaly \(a.kind) \(a.detail.prefix(60))", default: 0] += 1 }
    }
    for k in [
      "lane copy", "lane duplicate", "lane needs_review", "lane uncategorized", "lane unreadable", "lane none", "split", "archived",
      "unconverted", "model", "refund", "out of plan", "confirmed", "flow spend", "flow income", "flow excluded", "retired",
    ] {
      #expect(seen[k, default: 0] > 2, "\(k): \(seen)")
    }
  }

  @Test("each visible row is projected as the state has it, in the right review lane")
  func rowsAreTheState() throws {
    try forAll(L.gen(), count: 40) { log in
      let s = try L.fold(log)
      let (db, r) = try Self.project(s)
      let projected = try Self.rows(db)
      let want = Self.visible(s)
      try require(Set(projected.map(\.id)) == Set(want.map(\.id)), "rows \(projected.map(\.id).sorted()) but visible \(want.map(\.id).sorted())")
      for row in projected {
        let t = s.txns[row.id]!
        func check(_ ok: Bool, _ what: String) throws { try require(ok, "\(row.id): \(what)") }
        try check(row.amountMinor == t.amountMinor && row.currency == t.currency && row.direction == t.direction, "money")
        try check(row.category == t.category && row.needsReview == t.needsReview && row.unparsed == t.unparsed, "category")
        try check(row.categorySource == (t.categorySource ?? (t.category == nil ? .none : .user)).kind.rawValue, "category source")
        try check(row.amountHomeMinor == t.amountHomeMinor, "home amount")
        try check(row.homeSource == (t.amountHomeMinor == nil ? nil : t.homeSource), "home source \(String(describing: row.homeSource))")
        try check(row.split == !t.splits.isEmpty && row.supersededBy == t.supersededBy, "split or supersede")
        try check(row.possibleDuplicateOf == t.possibleDuplicateOf && row.duplicateDisposition == t.duplicateDisposition, "duplicate notice")
        try check(row.note == t.annotation("note") && row.archived == t.annotation("archived") && row.projectID == t.annotation("project_id"), "notes")
        try check(row.refundOf == t.annotation("refund_of"), "refund link")
        try check(row.copyOf == t.copyOf && row.copyDecision == t.copyDecision && row.heldCopy == t.isHeldCopy, "copy fields")
        try check(row.sourceMailbox == t.sourceMailbox && row.version == t.version && row.mailboxMessageID == t.mailboxMessageID, "mailbox")
        try check(!row.pending, "pending with an empty outbox")
        let filed = t.category != nil && t.splits.isEmpty ? s.heads[State.entityKey("txn", t.id)]?.categorizedAtMs : nil
        try check(row.categorizedMs == filed, "filed at \(String(describing: row.categorizedMs)), want \(String(describing: filed))")
        try check(row.reviewLane == Self.lane(t)?.rawValue, "lane \(row.reviewLane ?? "nil"), want \(Self.lane(t)?.rawValue ?? "nil")")
        if !t.splits.isEmpty, let home = t.amountHomeMinor {
          let parts = try r.parts(t.id)
          try check(parts.compactMap(\.amountHomeMinor).reduce(Int128(0)) { $0 + Int128($1) } == Int128(home), "split home amounts do not sum")
          try check(parts.map(\.amountMinor) == t.splits.map(\.amountMinor), "split parts")
        }
      }
      let review = try r.review(lanes: ReviewLane.allCases, limit: 10_000)
      try require(Set(review.map(\.id)) == Set(projected.filter { $0.reviewLane != nil }.map(\.id)), "the review list is not the rows with a lane")
      try require(review.map(\.postedMs) == review.map(\.postedMs).sorted(by: >), "review is not newest first")
      let counts = try r.reviewCounts()
      try require(counts.values.reduce(0, +) == review.count, "review counts \(counts) do not add up to \(review.count)")
      let hard = Invariants.check(s).filter { $0.severity == .hardStop }
      try require(hard.isEmpty, "the folded state breaks \(hard)")
      return true
    }
  }

  @Test("spellings of one merchant share a group that reads back whole, and each merchant has one new row")
  func groupsAndNewMerchants() throws {
    let groups = MerchantGroup(dictionary: Self.dictionary)
    try forAll(L.gen(), count: 40) { log in
      let s = try L.fold(log)
      let (db, r) = try Self.project(s)
      let projected = try Self.rows(db)
      for row in projected {
        let key = groups.key(raw: row.merchantRaw)
        try require(row.merchantGroup == (key.isEmpty ? nil : key), "\(row.id) '\(row.merchantRaw)' is in group \(row.merchantGroup ?? "nil")")
        try require(row.merchantKey == Canon.merchantKey(row.merchantRaw), "\(row.id) has key \(row.merchantKey)")
        if !row.merchantRaw.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) {
          try require(row.merchantGroup == nil, "\(row.id) '\(row.merchantRaw)' has no letters but is in group \(row.merchantGroup ?? "nil")")
        }
      }
      for (key, same) in Dictionary(grouping: projected.filter { !$0.merchantKey.isEmpty }, by: \.merchantKey) {
        try require(Set(same.map(\.merchantGroup)).count == 1, "spellings of '\(key)' are in groups \(Set(same.map(\.merchantGroup)))")
      }
      for g in Set(projected.compactMap(\.merchantGroup)) {
        let read = try r.group(g)
        let want = projected.filter { $0.merchantGroup == g }.sorted { ($0.postedMs, $0.id) > ($1.postedMs, $1.id) }
        try require(read.map(\.id) == want.map(\.id), "group \(g) reads \(read.map(\.id)), want \(want.map(\.id))")
      }
      let counted = projected.filter { s.txns[$0.id]!.isLive && !$0.unparsed }
      for key in Set(counted.map(\.merchantKey)) {
        let first = counted.filter { $0.merchantKey == key }.min { ($0.postedMs, $0.ord) < ($1.postedMs, $1.ord) }!
        let new = projected.filter { $0.merchantKey == key && $0.isNewMerchant }.map(\.id)
        try require(new == [first.id], "merchant '\(key)' marks \(new) new, want \(first.id)")
      }
      return true
    }
  }

  @Test("money lines are the visible counted rows, signed by flow, and the plan engine spends their exact sum")
  func moneyLines() throws {
    try forAll(L.gen(), count: 40) { log in
      let s = try L.fold(log)
      let (_, r) = try Self.project(s)
      let kinds = Dictionary(TaxonomyView(state: s).ordered.map { ($0.id, $0.kind.rawValue) }, uniquingKeysWith: { a, _ in a })
      let liveProject = s.projects[L.project].flatMap { $0.status == "removed" ? nil : $0 }
      var want: [String: (category: String?, signed: Int64?, confirmed: Bool, inPlan: Bool)] = [:]
      for t in Self.visible(s) where t.supersededBy == nil && !t.unparsed && t.annotation("archived") == nil && !t.isHeldCopy {
        let open = t.possibleDuplicateOf != nil && t.duplicateDisposition != "different"
        let inPlan = !(t.annotation("project_id") == L.project && liveProject?.countInPlan == false)
        func signed(_ category: String?, _ home: Int64?) -> Int64? {
          guard let home else { return nil }
          switch category.flatMap({ kinds[$0] }) {
          case "excluded": return 0
          case "income": return t.direction == "credit" ? home : -home
          default: return t.direction == "debit" ? home : -home
          }
        }
        if t.splits.isEmpty {
          let model = t.categorySource?.kind == .model && !(t.categorySource?.ref ?? "").hasPrefix("cf-clef/")
          want["\(t.id)/-1"] = (t.category, signed(t.category, t.amountHomeMinor), !t.needsReview && !model && !open, inPlan)
        } else {
          let parts = try r.parts(t.id)
          for (i, p) in t.splits.enumerated() {
            want["\(t.id)/\(i)"] = (p.category, signed(p.category, parts[i].amountHomeMinor), !t.needsReview && !open, inPlan)
          }
        }
      }
      let lines = try r.moneyLines(from: CivilDate(wire: "2026-01-01")!, to: CivilDate(wire: "2026-12-31")!)
      try require(Set(lines.map { "\($0.txnID)/\($0.partIdx)" }) == Set(want.keys), "lines \(lines.map(\.txnID).sorted()) but want \(want.keys.sorted())")
      for l in lines {
        let w = want["\(l.txnID)/\(l.partIdx)"]!
        try require(
          l.category == w.category && l.signedHome == w.signed && l.confirmed == w.confirmed && l.inPlan == w.inPlan,
          "line \(l.txnID)/\(l.partIdx) is \(l), want \(w)")
      }
      let month = CivilMonth(wire: "2026-10")!
      let engine = try r.planEngine(month: month, today: CivilDate(wire: "2026-10-31")!, bills: [])
      for c in Set(lines.compactMap(\.category)) {
        let exact = lines.filter { $0.category == c && $0.localMonth == month && $0.countsInPlan }.reduce(Int128(0)) { $0 + Int128($1.signedHome ?? 0) }
        try require(engine.spent(month, c) == Int64(clamping: exact), "spent in \(c)")
      }
      return true
    }
  }

  @Test("projecting again replaces the last projection, and outbox ops show as pending on the rows they touch")
  func reprojectAndPending() throws {
    try forAll(zip(L.gen(), Gen.int(0...40)), count: 30) { log, cut in
      let at = cut % (log.count + 1)
      let confirmed = try L.fold(log.prefix(at))
      let full = try L.fold(log)
      let (db, _) = try Self.project(full)
      _ = try Self.project(confirmed, into: db)
      let (fresh, _) = try Self.project(confirmed)
      try require(try Self.rows(db) == Self.rows(fresh), "projecting again over an older projection differs from a fresh one")

      // The tail of the log, still in the outbox.
      let pending = log.dropFirst(at).map(\.ops)
      let (overlaid, _) = try Self.project(confirmed, pending: pending)
      let (overlay, touched) = Projector.overlay(confirmed, pending: pending, writerID: Self.writer)
      let (folded, _) = try Self.project(overlay)
      let a = try Self.rows(overlaid)
      let b = try Self.rows(folded)
      try require(a.map(\.id) == b.map(\.id), "pending rows differ from the overlay's")
      for (x, y) in zip(a, b) {
        var x2 = x
        x2.pending = false
        try require(x2 == y, "\(x.id) differs from its overlaid fold beyond the pending mark")
        try require(x.pending == touched.contains(x.id), "\(x.id) pending \(x.pending)")
      }
      return true
    }
  }

  @Test("a mailbox's import counts are its live rows and the ones a person touched")
  func mailboxCounts() throws {
    try forAll(L.gen(), count: 40) { log in
      let s = try L.fold(log)
      let (_, r) = try Self.project(s)
      for g in L.grants {
        let rows = Self.visible(s).filter { $0.isLive && $0.sourceMailbox == g }
        let counts = try r.mailboxImports(grantID: g, provider: "gmail", legacy: false)
        let touched = rows.filter { !$0.annotations.isEmpty || !$0.splits.isEmpty || ($0.version > 1 && $0.categorySource?.kind == .user) }
        try require(counts.total == rows.count && counts.edited == touched.count, "\(g): \(counts), want \(rows.count) and \(touched.count)")
      }
      return true
    }
  }
}

struct Broken: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}

func require(_ ok: Bool, _ what: @autoclosure () -> String) throws {
  if !ok { throw Broken(what()) }
}
