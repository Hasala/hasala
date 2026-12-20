@testable import HasalaModels
import HasalaSpec
import Testing

/// What one row adds to spending, written from the rules rather than from the engines.
///
/// - Archived rows, transfers, held copies, a same-purchase question and an unanswered
///   possible repeat add nothing.
/// - A row in a project kept out of the plan adds nothing to the plan; it is "not counted".
/// - Only the home amount counts; a row with none adds nothing.
/// - Spending is money out (+) and money back (−) in spending categories: not savings,
///   not income, not excluded kinds. Split lines count one by one.
/// - A credit filed under Refunds nets against the category of the purchase it points at;
///   when that link leads nowhere it is unsorted spending. A row with no category, or one
///   that names no category, is unsorted spending when it is money out or a refund.
enum SpendingModel {
  static func countsAsSpending(_ c: HasalaModels.Category?) -> Bool {
    guard let c else { return false }
    return c.kind == .spending && c.bucket != .savings && c.role != .saving
  }

  static func heldBack(_ t: Txn) -> Bool {
    t.archived || t.isTransfer || t.heldCopy != nil || t.samePurchase != nil || (t.mayRepeat != nil && t.needsReview)
  }

  static func keptOutByProject(_ t: Txn, _ s: LedgerState) -> Project? {
    s.projects.first { $0.id == t.projectID && !$0.countInPlan }
  }

  static func signed(_ t: Txn, _ minor: Int64) -> Int64 { t.direction == .out ? minor : -minor }

  /// The spending lines of a row, ignoring projects: (category, or nil for unsorted; fils).
  static func lines(_ t: Txn, _ s: LedgerState) -> [(category: CategoryID?, minor: Int64)] {
    if heldBack(t) { return [] }
    if !t.splits.isEmpty {
      return t.splits.compactMap { line in
        guard let home = line.homeMinor, countsAsSpending(s.category(line.categoryID)) else { return nil }
        return (line.categoryID, signed(t, home))
      }
    }
    guard let home = t.homeMinor else { return [] }
    if t.categoryID == Spending.refundsID {
      let purchase = t.refundOf.flatMap { s.txn($0) }
      if let p = purchase, p.categoryID != Spending.refundsID, let c = s.category(p.categoryID), countsAsSpending(c) {
        return [(c.id, signed(t, home))]
      }
      return [(nil, signed(t, home))]
    }
    guard let c = s.category(t.categoryID) else {
      return t.direction == .out || t.isRefund ? [(nil, signed(t, home))] : []
    }
    return countsAsSpending(c) ? [(c.id, signed(t, home))] : []
  }

  static func rows(_ s: LedgerState, in m: YearMonth) -> [Txn] { s.txns.filter { $0.postedAt.date.yearMonth == m } }

  static func total(_ s: LedgerState, in m: YearMonth) -> Int64 {
    rows(s, in: m).filter { keptOutByProject($0, s) == nil }.flatMap { lines($0, s) }.reduce(0) { $0 + $1.minor }
  }

  static func unsorted(_ s: LedgerState, in m: YearMonth) -> Int64 {
    rows(s, in: m).filter { keptOutByProject($0, s) == nil }.flatMap { lines($0, s) }
      .filter { $0.category == nil }.reduce(0) { $0 + $1.minor }
  }

  static func spent(_ s: LedgerState, _ c: CategoryID, in m: YearMonth) -> Int64 {
    rows(s, in: m).filter { keptOutByProject($0, s) == nil }.flatMap { lines($0, s) }
      .filter { $0.category == c }.reduce(0) { $0 + $1.minor }
  }

  static func notCounted(_ s: LedgerState, in m: YearMonth) -> [ProjectID: Int64] {
    var out: [ProjectID: Int64] = [:]
    for t in rows(s, in: m) {
      guard let p = keptOutByProject(t, s) else { continue }
      out[p.id, default: 0] += lines(t, s).reduce(0) { $0 + $1.minor }
    }
    return out.filter { $0.value != 0 }
  }
}

@Suite("Spec · money totals")
struct MoneyTotalsSpec {
  let ledgers = Synthetic.ledger().shown

  /// Total spent, each spending category, unsorted spending and what projects keep out of
  /// the plan all follow the rules above, in every month.
  @Test func spendingFollowsTheRules() throws {
    try forAll(ledgers, count: 400) { shown in
      let s = shown.value
      for m in Synthetic.months {
        try same(Spending.total(s, in: m), SpendingModel.total(s, in: m), "total spent in \(m)")
        for c in Synthetic.categories where SpendingModel.countsAsSpending(c) {
          try same(Spending.spent(s, category: c.id, in: m), SpendingModel.spent(s, c.id, in: m), "\(c.id) in \(m)")
        }
        let notCounted = Dictionary(Spending.notCounted(s, in: .month(m)).map { ($0.project.id, $0.minor) }) { a, _ in a }
        try same(notCounted, SpendingModel.notCounted(s, in: m), "not counted in \(m)")
        let hero = HomeEngine.notCounted(s, in: .month(m))?.amount.minor ?? 0
        let positive = max(0, SpendingModel.notCounted(s, in: m).values.reduce(0, +))
        try same(hero, positive, "the hero's not-counted line in \(m)")
      }
      return true
    }
  }

  /// Every screen that shows spending agrees on it: the plan's rows and sections, the Home
  /// hero and its tiles, the widget, Insights, a range of months and all time.
  @Test func everyScreenAgreesOnSpending() throws {
    try forAll(ledgers, count: 250) { shown in
      let s = shown.value
      let now = Synthetic.now
      for m in Synthetic.months {
        let total = Spending.total(s, in: m)

        // Insights for the whole month adds up to the same total, bucket by bucket.
        let insights = InsightsEngine.Totals(InsightsEngine.lines(s, in: InsightsEngine.wholeMonth(m)))
        try same(insights.spent, total, "Insights spent in \(m)")
        try same(insights.unsorted, SpendingModel.unsorted(s, in: m), "Insights unsorted in \(m)")
        for b in [Bucket.needs, .wants] {
          let byCategory = Synthetic.categories.filter { $0.bucket == b && SpendingModel.countsAsSpending($0) }
            .reduce(Int64(0)) { $0 + Spending.spent(s, category: $1.id, in: m) }
          try same(insights.bucket(b), byCategory, "Insights \(b) in \(m)")
        }

        // The plan: a row is the category's spending against its budget, a section adds up its rows.
        let plan = PlanEngine.snapshot(s, now: now, month: m)
        var planned: Int64 = 0
        for section in plan.sections {
          let cats = s.categories(in: section.bucket)
          try same(section.rows.map(\.id), cats.map(\.id), "plan rows of \(section.bucket)")
          var budget: Int64 = 0, spent: Int64 = 0
          for row in section.rows {
            try same(row.spent.minor, Spending.spent(s, category: row.id, in: m), "plan row \(row.id) spent in \(m)")
            try same(row.budget.minor, s.plan.budget(row.id, m).minor, "plan row \(row.id) budget in \(m)")
            if case .left(let left) = row.trailing { try same(left.minor, row.budget.minor - row.spent.minor, "\(row.id) left") }
            budget += row.budget.minor
            spent += row.spent.minor
          }
          try same(section.budget.minor, budget, "\(section.bucket) budget in \(m)")
          try same(section.left.minor, budget - spent, "\(section.bucket) left in \(m)")
          planned += budget
        }
        try same(plan.planned.minor, planned, "planned in \(m)")
        let income = PlanEngine.incomeState(s, month: m, today: now.date).1.minor
        try same(plan.readyToAssign.minor, s.plan.incomeKnown(in: m) ? income - planned : 0, "ready to assign in \(m)")
      }

      // Home for this month: the hero is the month's total, its tiles the buckets'.
      let month = Synthetic.thisMonth
      let plan = PlanEngine.snapshot(s, now: now)
      let hero = HomeEngine.hero(s, now: now, plan: plan)
      try same(hero.spent.minor, Spending.total(s, in: month), "hero spent")
      let needsAndWants = plan.sections.filter { $0.bucket != .savings }.reduce(Int64(0)) { $0 + $1.budget.minor }
      try same(hero.plan.minor, needsAndWants, "hero plan")
      for (label, bucket) in [("Needs", Bucket.needs), ("Wants", .wants), ("Savings", .savings)] {
        let sum = s.categories(in: bucket).reduce(Int64(0)) { $0 + Spending.spent(s, category: $1.id, in: month) }
        try same(hero.tiles.first { $0.label == label }?.value.minor, sum, "hero \(label) tile")
      }
      if needsAndWants > 0 {
        try same(hero.verdict == .overBudget, hero.spent.minor > needsAndWants, "over budget means spent past the plan")
      }

      // The widget shows the hero and each watched category's money left.
      let home = HomeEngine.snapshot(s, now: now)
      let glance = GlanceEngine.snapshot(s, now: now, home: home, amountsHidden: false)
      if !s.txns.isEmpty {
        try same(glance.spentSoFar?.spent.minor, home.hero.spent.minor, "widget spent so far")
        for w in glance.categories {
          let budget = s.plan.budget(w.id, month).minor
          try same(w.left.minor, budget - Spending.spent(s, category: w.id, in: month), "widget \(w.id) left")
        }
      }

      // A range is the sum of its months; all time is the sum of every month up to today.
      let past = Array(Synthetic.months.prefix(3))
      let range = HomeEngine.snapshot(s, now: now, period: Period(past[0], past[2])).hero
      try same(range.spent.minor, past.reduce(0) { $0 + Spending.total(s, in: $1) }, "range spent")
      try same(range.bars.map(\.spent.minor), past.map { Spending.total(s, in: $0) }, "range bars")
      let allTime = HomeEngine.allTimeHero(s, period: .allTime(since: past[0], today: month), now: now)
      try same(allTime.spent.minor, past.reduce(0) { $0 + Spending.total(s, in: $1) }, "all-time spent")
      return true
    }
  }

  /// Spending is a sum of independent rows: adding a row changes every total by what that
  /// row adds, and by nothing when the rules say it adds nothing.
  @Test func aRowAddsExactlyItsOwnLines() throws {
    let gen = Synthetic.ledger(maxRows: 8).flatMap { s in
      Synthetic.txn(99, of: s.txns.count).map { (Shown(value: s, describe: \.brief), $0) }
    }
    try forAll(gen, count: 300) { shown, t in
      let s = shown.value
      var with = s
      with.txns.append(t)
      let m = t.postedAt.date.yearMonth
      let added = SpendingModel.keptOutByProject(t, with) == nil ? SpendingModel.lines(t, with).reduce(0) { $0 + $1.minor } : 0
      try same(Spending.total(with, in: m) - Spending.total(s, in: m), added, "what \(t.id) adds to \(m)")
      return true
    }
  }
}
