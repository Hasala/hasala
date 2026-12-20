import CoreTime
import HasalaSpec
import Testing

@testable import CoreDomain

/// The rules of recurring-payment detection (`BillDetector.run`):
///
/// - Only eligible debits of a positive amount, dated on or before today, with a merchant key that no
///   bill covers, count. Each merchant key and currency is its own group.
/// - A group of at least 3 charges a month (gaps of 26–35 days), a week (6–8) or a year (350–380)
///   apart, the last within one and a half cycles of today, is one candidate: its cadence, every 1,
///   anchored on the last charge, starting on the due nearest the first charge.
/// - One charge per cycle: a stray charge in a cycle is left out in favour of the one nearest the
///   series' usual amount.
/// - Amounts within 20% of the median are a fixed bill at the latest amount; otherwise the bill is
///   variable at the median.
/// - The name is the most frequent one, the latest on a tie; the category likewise over charges that
///   have one.
/// - The result does not depend on the input order, and is sorted by last charge (newest first), then id.
@Suite("Spec: bill detection")
struct BillDetectorSpec {
  static let base = CivilDate(year: 2024, month: 1, day: 1)!

  struct Series: CustomStringConvertible {
    var unit: String
    var key: String
    var currency: String
    var rows: [DetectRow]
    var strays: [DetectRow]
    var amounts: [Int64]
    var variable: Bool
    var todayOffset: Int
    var description: String {
      "\(unit) \(key)/\(currency) \(rows.map { "\($0.day.wire):\($0.amountMinor):\($0.merchantName):\($0.category ?? "-")" }) strays \(strays.map { "\($0.day.wire):\($0.amountMinor)" }) today +\(todayOffset)"
    }
    var last: CivilDate { rows.last!.day }
    var today: CivilDate { last.adding(days: todayOffset)! }
    var limit: Int { ["week": 10, "month": 45, "year": 547][unit]! }
  }

  static func clamp(_ y: Int, _ m: Int, _ d: Int) -> CivilDate {
    CivilDate(year: y, month: m, day: min(d, Civil.daysInMonth(year: Int64(y), month: m)))!
  }

  static func nominal(_ unit: String, _ first: CivilDate, day: Int, _ i: Int) -> CivilDate {
    switch unit {
    case "week": return first.adding(days: 7 * i)!
    case "year": return clamp(first.year + i, first.month, day)
    default:
      let index = first.year * 12 + first.month - 1 + i
      return clamp(index / 12, index % 12 + 1, day)
    }
  }

  /// A clean series with a day of jitter, its names and categories mixed, sometimes a stray charge
  /// in a monthly cycle, today anywhere in the window the series is still live.
  static func series(key: String, currency: String) -> Gen<Series> {
    Gen.element(of: ["week", "month", "year"]).flatMap { unit in
      let shape = zip(Gen.int(3...8), Gen.int(0...600).map { base.adding(days: $0)! }, Gen.element(of: [1, 7, 15, 28, 29, 30, 31]))
      let money = zip(Gen.int(Int64(100)...1_000_000), Gen.bool, Gen.int(0...2))
      return zip(shape, money, Gen.int(0...1_000).array(max: 32)).map { s, m, noise in
        let (n, first, day) = s
        let (usual, variable, strays) = m
        var draws = noise.makeIterator()
        func next(_ bound: Int) -> Int { (draws.next() ?? 0) % bound }
        var rows: [DetectRow] = []
        var amounts: [Int64] = []
        for i in 0..<n {
          // Within 5% of the usual amount keeps a fixed bill; a variable one has one charge at double.
          let wiggle = usual / 20 == 0 ? 0 : Int64(next(Int(usual / 10) + 1)) - usual / 20
          let amount = variable && i == n / 2 ? usual * 2 : usual + wiggle
          amounts.append(amount)
          let d = nominal(unit, first, day: unit == "month" ? day : first.day, i).adding(days: next(2))!
          rows.append(
            DetectRow(
              txnID: "t\(key)\(currency)\(i)", merchantKey: key, merchantName: ["Name A", "Name B"][next(2)], direction: "debit",
              amountMinor: amount, currency: currency, day: d, category: [nil, "subscriptions", "utilities"][next(3)], eligible: true))
        }
        var extra: [DetectRow] = []
        if unit == "month" {
          for j in 0..<strays {
            let near = rows[next(n - 1)].day.adding(days: 5 + next(5))!
            extra.append(
              DetectRow(
                txnID: "s\(key)\(currency)\(j)", merchantKey: key, merchantName: "Name A", direction: "debit", amountMinor: max(1, usual / 3),
                currency: currency, day: near, category: nil, eligible: true))
          }
        }
        let limit = ["week": 10, "month": 45, "year": 547][unit]!
        return Series(
          unit: unit, key: key, currency: currency, rows: rows, strays: extra, amounts: amounts, variable: variable,
          todayOffset: next(limit + 1))
      }
    }
  }

  /// Rows the detector must ignore: credits, ineligible, zero or negative, after today, no key. Each
  /// kind is also a whole monthly series of its own key, which would be a candidate if it counted.
  static func ignored(_ s: Series, today: CivilDate) -> [DetectRow] {
    let kinds: [(String, (inout DetectRow) -> Void)] = [
      ("credit", { $0.direction = "credit" }), ("ineligible", { $0.eligible = false }), ("zero", { $0.amountMinor = 0 }),
      ("refund", { $0.amountMinor = -$0.amountMinor }), ("future", { $0.day = $0.day.adding(days: 400)! }), ("nokey", { $0.merchantKey = "" }),
    ]
    var out: [DetectRow] = []
    for (kind, change) in kinds {
      for i in 0..<3 {
        var c = s.rows[0]
        c.txnID = "\(kind)\(i)"
        c.merchantKey = "ghost-\(kind)"
        c.day = today.adding(days: -60 + 30 * i)!
        change(&c)
        out.append(c)
      }
    }
    return out
  }

  static func mostFrequent(_ values: [String]) -> String? {
    var counts: [String: Int] = [:]
    for v in values { counts[v, default: 0] += 1 }
    guard let top = counts.values.max() else { return nil }
    return values.last { counts[$0] == top }
  }

  static func median(_ values: [Int64]) -> Int64 {
    let s = values.sorted()
    return s.count % 2 == 1 ? s[s.count / 2] : s[s.count / 2 - 1] + (s[s.count / 2] - s[s.count / 2 - 1]) / 2
  }

  /// The due nearest the first charge, stepping back from the anchor; the earlier one on a tie.
  static func start(_ s: Series) -> CivilDate {
    let anchor = s.last
    let steps = s.rows.count - 1
    var best: (CivilDate, Int64)?
    for k in [-steps - 1, -steps, -steps + 1] {
      let d: CivilDate
      switch s.unit {
      case "week": d = anchor.adding(days: 7 * k)!
      case "year": d = clamp(anchor.year + k, anchor.month, anchor.day)
      default:
        let index = anchor.year * 12 + anchor.month - 1 + k
        d = clamp(index / 12, index % 12 + 1, anchor.day)
      }
      let gap = abs(d.daysSinceEpoch - s.rows[0].day.daysSinceEpoch)
      if best == nil || gap < best!.1 { best = (d, gap) }
    }
    return best!.0
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  static func check(_ c: BillCandidateCore?, _ s: Series) throws {
    guard let c else { throw Wrong(description: "no candidate") }
    let med = median(s.amounts)
    let want = BillCandidateCore(
      id: OpAuthor.detectedBillID(key: s.key, direction: "debit", currency: s.currency), key: s.key,
      name: mostFrequent(s.rows.map(\.merchantName))!, currency: s.currency, unit: s.unit, every: 1, anchor: s.last, start: start(s),
      variable: s.variable, amountMinor: s.variable ? med : s.amounts.last!, seen: s.rows.count, last: s.last,
      category: mostFrequent(s.rows.compactMap(\.category)))
    guard c == want else { throw Wrong(description: "got \(c)\nwant \(want)") }
  }

  @Test("a live series is one candidate with its cadence, start, amount, name and category, in any order")
  func detects() throws {
    // The second series is another merchant, or the same merchant in another currency.
    let other = Gen.element(of: ["gym", "netflix"]).flatMap { Self.series(key: $0, currency: "USD") }
    let gen = zip(Self.series(key: "netflix", currency: "AED"), other, Gen.int(0...1_000_000))
    try forAll(gen, count: 300) { a, b, seed in
      // Both series go in when both are still live on the later of their two todays; else only a.
      let later = max(a.today, b.today)
      let both = [a, b].allSatisfy { $0.last.daysSinceEpoch + Int64($0.limit) >= later.daysSinceEpoch }
      let day = both ? later : a.today
      let rows = a.rows + a.strays + Self.ignored(a, today: day) + (both ? b.rows + b.strays : [])
      var rng = SplitMix64(seed: UInt64(seed))
      let out = BillDetector.run(rows: rows.shuffled(using: &rng), coveredKeys: [], today: day)
      guard !out.contains(where: { $0.key.hasPrefix("ghost") || $0.key.isEmpty }) else { throw Wrong(description: "an ignored row counted") }
      try Self.check(out.first { $0.key == a.key && $0.currency == a.currency }, a)
      if both { try Self.check(out.first { $0.key == b.key && $0.currency == b.currency }, b) }
      guard out == BillDetector.run(rows: rows, coveredKeys: [], today: day) else { throw Wrong(description: "order changed the result") }
      let sorted = out.sorted { $0.last != $1.last ? $0.last > $1.last : $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }
      guard out == sorted else { throw Wrong(description: "not sorted by last, then id") }
      return true
    }
  }

  @Test("no candidate: a covered key, fewer than three charges, or a last charge past one and a half cycles")
  func refuses() throws {
    try forAll(zip(Self.series(key: "netflix", currency: "AED"), Gen.int(1...400)), count: 200) { s, late in
      guard BillDetector.run(rows: s.rows, coveredKeys: ["netflix"], today: s.today).isEmpty else { throw Wrong(description: "covered") }
      guard BillDetector.run(rows: Array(s.rows.suffix(2)), coveredKeys: [], today: s.today).isEmpty else { throw Wrong(description: "two") }
      let stale = s.last.adding(days: s.limit + late)!
      guard BillDetector.run(rows: s.rows, coveredKeys: [], today: stale).isEmpty else { throw Wrong(description: "stale on \(stale.wire)") }
      return true
    }
  }

  @Test("irregular gaps give no candidate")
  func irregular() {
    let days = ["2026-01-02", "2026-01-12", "2026-03-03", "2026-03-06", "2026-06-04"]
    let rows = days.map {
      DetectRow(
        txnID: $0, merchantKey: "noon", merchantName: "Noon", direction: "debit", amountMinor: 4_000, currency: "AED",
        day: CivilDate(wire: $0)!, category: nil, eligible: true)
    }
    #expect(BillDetector.run(rows: rows, coveredKeys: [], today: CivilDate(wire: "2026-06-10")!).isEmpty)
  }
}
