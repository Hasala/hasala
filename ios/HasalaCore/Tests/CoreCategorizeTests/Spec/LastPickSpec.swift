import HasalaSpec
import Testing

@testable import CoreCategorize

/// The person's last pick for a merchant (`LastPick`):
///
/// - Only the person's own sorts count: a row the person filed (source user), with a category, not
///   split, not still waiting in review, in a merchant group (non-empty).
/// - Each merchant group and direction has its own pick: the category of the newest counting row, by
///   the time it was sorted (its posted time when it has none), then its posted time, then its id.
/// - The input order never matters.
@Suite("Spec: last pick")
struct LastPickSpec {
  struct Rows: CustomStringConvertible {
    var rows: [LastPick.Row]
    var seed: UInt64
    var description: String {
      rows.map { "\($0.id) \($0.group ?? "nil")/\($0.direction) \($0.category ?? "-") \($0.sourceKind) at \($0.categorizedMs.map(String.init) ?? "-") posted \($0.postedMs)\($0.split ? " split" : "")\($0.needsReview ? " review" : "")" }
        .joined(separator: "\n")
    }
  }

  nonisolated(unsafe) static let row: Gen<LastPick.Row> = zip(
    zip(Gen.int(0...9), Gen.element(of: ["n:qasr corner store", "n:qasr corner store", "n:qasr corner store", "d:talabat", "", nil]), Gen.element(of: ["debit", "debit", "credit"])),
    zip(Gen.element(of: ["groceries", "shopping", "dining", "dining", nil]), Gen.element(of: [SweepRow.SourceKind.user, .user, .user, .user, .user, .held, .rule, .model, .dictionary, .none])),
    zip(Gen.int(0...7), Gen.int(0...7), zip(Gen.int(Int64(1)...4).optional(), Gen.int(Int64(1)...4)))
  ).map { a, b, c in
    LastPick.Row(
      id: "r\(a.0)", group: a.1, direction: a.2, category: b.0, sourceKind: b.1, split: c.0 == 0, needsReview: c.1 == 0,
      categorizedMs: c.2.0.map { $0 * 1_000 }, postedMs: c.2.1 * 1_000)
  }

  /// Ids are unique, as transaction ids are; their order is random.
  nonisolated(unsafe) static let rows: Gen<Rows> = zip(row.array(max: 10), Gen.int(UInt64(0)...UInt64.max)).map { rows, seed in
    Rows(
      rows: rows.enumerated().map { i, r in
        LastPick.Row(
          id: "r\((i * 7) % 11)", group: r.group, direction: r.direction, category: r.category, sourceKind: r.sourceKind, split: r.split,
          needsReview: r.needsReview, categorizedMs: r.categorizedMs, postedMs: r.postedMs)
      }, seed: seed)
  }

  static func counts(_ r: LastPick.Row) -> Bool {
    (r.group.map { !$0.isEmpty } ?? false) && r.category != nil && !r.split && !r.needsReview && r.sourceKind == .user
  }

  @Test("the newest of the person's own sorts per group and direction wins, in any order")
  func picks() throws {
    try forAll(Self.rows, count: 500) { w in
      // Newer: sorted later (posted time when never sorted), then posted later, then the larger id.
      func newer(_ a: LastPick.Row, _ b: LastPick.Row) -> Bool {
        let x = (a.categorizedMs ?? a.postedMs, a.postedMs), y = (b.categorizedMs ?? b.postedMs, b.postedMs)
        return x != y ? x > y : Array(b.id.utf8).lexicographicallyPrecedes(Array(a.id.utf8))
      }
      var want: [LastPick.Key: LastPick.Row] = [:]
      for r in w.rows where Self.counts(r) {
        let k = LastPick.Key(group: r.group!, direction: r.direction)
        if let n = want[k], !newer(r, n) { continue }
        want[k] = r
      }
      for r in w.rows where LastPick.counts(r) != Self.counts(r) { throw Wrong(description: "counts(\(r.id))") }
      var rng = SplitMix64(seed: w.seed)
      let got = LastPick.picks(w.rows)
      guard got == want.compactMapValues(\.category) else { throw Wrong(description: "picks \(got) want \(want.compactMapValues(\.category))") }
      guard LastPick.picks(w.rows.shuffled(using: &rng)) == got else { throw Wrong(description: "order changed the picks") }
      return true
    }
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }
}
