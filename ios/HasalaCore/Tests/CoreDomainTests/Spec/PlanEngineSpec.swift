import CoreCategorize
import CoreReplay
import CoreTime
import HasalaSpec
import Testing

@testable import CoreDomain

/// The plan's arithmetic never traps and is exact up to the bounds (`PlanEngine`), on figures drawn
/// near Int64.min and Int64.max as well as ordinary ones:
///
/// - Every screen figure is computed without a trap.
/// - spent is the exact sum of the month's lines for the category, clamped once at the end; assigned
///   is the set value plus its moves, clamped; planned is the clamped sum of assigned; ready to assign
///   is income less planned, clamped.
/// - Auto-assign gives only positive amounts, each category once, and hands out exactly what is ready
///   to assign in a month that is not past (nothing when there is nothing to give).
/// - Pace: left is budget less spent, clamped; used percent is max(spent, 0)·100/budget, clamped.
/// - Goal percent stays within 0…100.
/// - Largest remainder splits a total by shares exactly, each part within one of its exact share, the
///   extra going to the largest remainders first; a seed's buckets sum to the income, and each
///   bucket's categories to the bucket.
@Suite("Spec: plan arithmetic at the bounds")
struct PlanEngineSpec {
  static let month = CivilMonth(year: 2026, month: 10)!
  static let today = CivilDate(year: 2026, month: 10, day: 15)!
  static let write = PlanWrite(opID: "", writerID: "", atMs: 0)
  static let spending = TaxonomyV1.builtins.filter { $0.kind == .spending }.map(\.id)

  /// Mostly extremes, sometimes ordinary sums.
  nonisolated(unsafe) static let money: Gen<Int64> = Gen.oneOf([
    Gen.element(of: [Int64.max, .max - 1, .min, .min + 1, 0, 1, -1, Int64.max / 2, Int64.min / 2, Int64.max / 3]),
    Gen.int(Int64(-1_000_000)...1_000_000),
  ])

  struct World: CustomStringConvertible {
    var income: [Int64]
    var cells: [(String, Int64, Int64)]
    var lines: [(String, Int64)]
    var bills: [(String, Int64)]
    var goal: (target: Int64, start: Int64)?
    var description: String { "income \(income) cells \(cells) lines \(lines) bills \(bills) goal \(String(describing: goal))" }
  }

  nonisolated(unsafe) static let world: Gen<World> = zip(
    zip(money.array(max: 2), zip(Gen.element(of: spending), money, money).array(max: 5)),
    zip(zip(Gen.element(of: spending), money).array(max: 6), zip(Gen.element(of: ["rent", "utilities", "insurance", "groceries"]), money).array(max: 3)),
    zip(money, money).optional()
  ).map { a, b, g in World(income: a.0, cells: a.1, lines: b.0, bills: b.1, goal: g.map { (target: $0, start: $1) }) }

  static func clamp(_ v: Int128) -> Int64 { Int64(clamping: v) }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("no figure traps; spent, assigned, planned and ready to assign are exact then clamped; auto-assign hands out exactly what is ready")
  func engine() throws {
    try forAll(Self.world, count: 400) { w in
      var plan = PlanState()
      for (i, v) in w.income.enumerated() {
        plan.incomeSources["s\(i)"] = IncomeSource(id: "s\(i)", name: "Salary", categoryID: "salary", amountMinor: v, payday: 1, active: true, write: Self.write)
      }
      var cells: [String: (Int64, Int64)] = [:]
      for (c, set, moves) in w.cells {
        plan.cells[c, default: [:]][Self.month.wire] = PlanCell(latestSet: set, movesAll: moves, movesSinceSet: moves)
        cells[c] = (set, moves)
      }
      let lines = w.lines.enumerated().map { i, l in
        MoneyLine(
          txnID: "t\(i)", category: l.0, direction: l.1 >= 0 ? "debit" : "credit", localDate: CivilDate(year: 2026, month: 10, day: 1 + i)!,
          signedHome: l.1, flow: l.1 >= 0 ? .spend : .refund, confirmed: true)
      }
      let bills = w.bills.enumerated().map { i, b in
        BillExpectation(
          billID: "b\(i)", categoryID: b.0, payee: "b\(i)", expectedDay: CivilDate(year: 2026, month: 10, day: 20)!, amount: b.1, isEstimate: false,
          status: .upcoming)
      }
      let goals: [(id: String, goal: Goal)] = w.goal.map { g in
        [("g", Goal(
          name: "Car", targetMinor: g.target, targetMonth: "2026-12", source: GoalSource(kind: "category", categoryID: "savings", since: "2026-01-01"),
          startingMinor: g.start, status: "active", createdAt: "2026-01-01", version: 1))]
      } ?? []
      let e = PlanEngine(plan: plan, taxonomy: TaxonomyView(TaxonomyV1.builtins), lines: lines, bills: bills, goals: goals, today: Self.today)
      let m = Self.month

      // Every screen figure, for the month and the ones around it.
      for mm in [m, m.adding(months: -1)!, m.adding(months: 1)!] {
        _ = e.hero(mm)
        _ = e.categoryRows(mm).map { ($0.assigned, $0.pace) }
        _ = e.buckets(mm).map(\.left)
        _ = e.splitShares(mm)
        _ = e.income(mm)
        _ = e.savingsDone(mm)
        _ = e.autoAssign(mm)
      }
      for g in goals {
        let p = e.goalProgress(id: g.id, g.goal, month: m)
        guard (0...100).contains(p.percent) else { throw Wrong(description: "goal percent \(p.percent)") }
        // Three months to go (October to December), and every line falls in October, so what is needed
        // each month is the rest of the target over the start, rounded up.
        let saved = Self.clamp(w.lines.filter { $0.0 == "savings" }.reduce(Int128(0)) { $0 + Int128($1.1) })
        guard p.progress == Self.clamp(Int128(g.goal.startingMinor) + Int128(saved)) else { throw Wrong(description: "goal progress \(p.progress)") }
        let rest = max(0, Self.clamp(Int128(g.goal.targetMinor) - Int128(g.goal.startingMinor)))
        guard p.required == Self.clamp((Int128(rest) + 2) / 3) else { throw Wrong(description: "goal required \(String(describing: p.required))") }
      }

      var planned: Int128 = 0
      for c in Self.spending {
        let want = Self.clamp(w.lines.filter { $0.0 == c }.reduce(Int128(0)) { $0 + Int128($1.1) })
        guard e.spent(m, c) == want else { throw Wrong(description: "spent \(c) \(e.spent(m, c)) want \(want)") }
        let a = cells[c].map { Self.clamp(Int128($0.0) + Int128($0.1)) } ?? 0
        guard e.assigned(m, c) == a else { throw Wrong(description: "assigned \(c) \(e.assigned(m, c)) want \(a)") }
        planned += Int128(a)
        let p = e.pace(budget: a, spent: want, phase: .current(day: 15, days: 31), kind: .everyday)
        guard p.left == Self.clamp(Int128(a) - Int128(want)) else { throw Wrong(description: "pace left \(p.left)") }
        guard a <= 0 || p.usedPercent == Self.clamp(Int128(max(want, 0)) * 100 / Int128(a)) else { throw Wrong(description: "used \(p.usedPercent)") }
      }
      for b in e.buckets(m) {
        let ids = TaxonomyV1.builtins.filter { $0.kind == .spending && $0.bucket == b.bucket }.map(\.id)
        let a = Self.clamp(ids.reduce(Int128(0)) { $0 + Int128(e.assigned(m, $1)) })
        let sp = Self.clamp(ids.reduce(Int128(0)) { $0 + Int128(e.spent(m, $1)) })
        guard b.assigned == a, b.spent == sp else { throw Wrong(description: "bucket \(b.bucket) \(b.assigned)/\(b.spent) want \(a)/\(sp)") }
      }
      if let shares = e.splitShares(m), shares.values.reduce(0, +) != 100 { throw Wrong(description: "shares \(shares)") }
      let toCome = Self.clamp(w.bills.filter { ["rent", "utilities", "insurance"].contains($0.0) }.reduce(Int128(0)) { $0 + Int128($1.1) })
      guard e.hero(m).billsToCome == (w.bills.isEmpty ? nil : toCome) else { throw Wrong(description: "bills to come \(String(describing: e.hero(m).billsToCome))") }
      guard e.planned(m) == Self.clamp(planned) else { throw Wrong(description: "planned \(e.planned(m)) want \(Self.clamp(planned))") }
      let ready = e.readyToAssign(m)
      guard ready == Self.clamp(Int128(e.income(m).total) - Int128(e.planned(m))) else { throw Wrong(description: "ready \(ready)") }

      let auto = e.autoAssign(m)
      guard auto.allSatisfy({ $0.amount > 0 }), Set(auto.map(\.category)).count == auto.count else { throw Wrong(description: "auto \(auto)") }
      let given = auto.reduce(Int128(0)) { $0 + Int128($1.amount) }
      guard given == Int128(max(ready, 0)) else { throw Wrong(description: "auto gave \(given) of \(ready): \(auto)") }
      // Bills first: each bills category, in order (those with a bill due first, then by sort key; all bills
      // are due the same day here), gets what its unpaid bills and its spending need beyond what is
      // assigned, while anything is left; nothing later gives a bills category more.
      var left = Int128(max(ready, 0))
      let billed = Set(w.bills.map(\.0))
      for info in e.billsCategories().sorted(by: { (billed.contains($0.id) ? 0 : 1, $0.sortKey) < (billed.contains($1.id) ? 0 : 1, $1.sortKey) }) {
        let claim = Self.clamp(w.bills.filter { $0.0 == info.id }.reduce(Int128(0)) { $0 + Int128($1.1) })
        let short = max(0, Self.clamp(Int128(e.spent(m, info.id)) + Int128(claim) - Int128(e.assigned(m, info.id))))
        let g = left > 0 ? min(left, Int128(short)) : 0
        left -= g
        let got = auto.first { $0.category == info.id }?.amount ?? 0
        guard Int128(got) == g else { throw Wrong(description: "bills \(info.id) got \(got) want \(g): \(auto)") }
      }
      return true
    }
  }

  @Test("largest remainder splits exactly, each part within one of its share, extras to the largest remainders")
  func largestRemainder() throws {
    let gen = zip(Gen.oneOf([Gen.element(of: [Int64.max, .max - 1, 0, 1, 100]), Gen.int(Int64(0)...1_000_000)]), Gen.int(Int64(0)...100).array(max: 5))
    try forAll(gen, count: 500) { total, rawShares in
      let shares = rawShares.isEmpty ? [1] : rawShares
      let divisor = shares.reduce(Int128(0)) { $0 + Int128($1) }
      guard divisor > 0 else { return true }
      let weights = shares.map { Int128(total) * Int128($0) }
      let parts = PlanEngine.largestRemainder(total: total, weights: weights, divisor: divisor)
      guard parts.reduce(Int128(0), { $0 + Int128($1) }) == Int128(total) else { throw Wrong(description: "sum of \(parts) is not \(total)") }
      for (i, p) in parts.enumerated() {
        let floor = weights[i] / divisor
        guard Int128(p) == floor || Int128(p) == floor + 1 else { throw Wrong(description: "part \(i) \(p) vs share \(floor)") }
      }
      for i in parts.indices {
        for j in parts.indices where weights[i] % divisor > weights[j] % divisor || (weights[i] % divisor == weights[j] % divisor && i < j) {
          let gotI = Int128(parts[i]) - weights[i] / divisor, gotJ = Int128(parts[j]) - weights[j] / divisor
          guard gotI >= gotJ else { throw Wrong(description: "part \(j) got an extra before \(i): \(parts)") }
        }
      }
      return true
    }
  }

  @Test("a seed's buckets sum to the income, and each bucket's categories to the bucket")
  func seed() throws {
    let split = zip(Gen.int(Int64(0)...100), Gen.int(Int64(0)...100)).filter { $0 + $1 <= 100 }.map { BudgetSplit(need: $0, want: $1, saving: 100 - $0 - $1) }
    try forAll(zip(Self.money, split.optional()), count: 300) { income, split in
      let s = PlanEngine.seed(income: income, split: split)
      guard income >= 0 else { return true }  // a negative income only has to not trap
      guard s.buckets.values.reduce(Int128(0), { $0 + Int128($1) }) == Int128(income) else { throw Wrong(description: "buckets \(s.buckets)") }
      for (b, weights) in PlanEngine.seedWeights where weights.allSatisfy({ $0.1 > 0 }) {
        let names = Set(weights.map(\.0))
        let sum = s.categories.filter { names.contains($0.0) }.reduce(Int128(0)) { $0 + Int128($1.1) }
        guard sum == Int128(s.buckets[b]!) else { throw Wrong(description: "\(b): categories \(sum) of \(s.buckets[b]!)") }
      }
      return true
    }
  }

  @Test("an overflowing intermediate with an in-range total keeps the exact total")
  func exactTotals() {
    var plan = PlanState()
    plan.cells["groceries", default: [:]][Self.month.wire] = PlanCell(latestSet: 10, movesAll: 0, movesSinceSet: 0)
    let lines = [Int64.max, .max, .min, .min].enumerated().map { i, v in
      MoneyLine(
        txnID: "t\(i)", category: "groceries", direction: v >= 0 ? "debit" : "credit", localDate: CivilDate(year: 2026, month: 10, day: 5 + i)!,
        signedHome: v, flow: v >= 0 ? .spend : .refund, confirmed: true)
    }
    let e = PlanEngine(plan: plan, taxonomy: TaxonomyView(TaxonomyV1.builtins), lines: lines, bills: [], goals: [], today: Self.today)
    #expect(e.spent(Self.month, "groceries") == -2)
  }
}
