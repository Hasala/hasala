import HasalaModels
import HasalaSpec

/// A generator of whole, made-up ledgers for the specs in this folder.
///
/// Every name and figure here is synthetic. The ledger mixes in the cases the money rules
/// have to get right: splits, refunds pointing at purchases, transfers, archived rows,
/// held copies and repeats, rows in review, rows with no home amount, payments kept out
/// of the plan by a project, money in with no category, categories that are archived,
/// savings, income and excluded kinds, and ids that point at nothing.
enum Synthetic {
  /// Today, for every spec that needs one. A mid-month day, past the pace check's first week.
  static let now = LocalDateTime(2026, 10, 15, 12, 0)
  static var thisMonth: YearMonth { now.date.yearMonth }
  /// The months rows fall in: two before this one, this one, and one in the future.
  static let months = [YearMonth(2026, 8), YearMonth(2026, 9), YearMonth(2026, 10), YearMonth(2026, 11)]

  static let categories: [HasalaModels.Category] = [
    Category(id: "home", name: "Home", bucket: .needs, glyph: .rent, role: .bill, builtin: true),
    Category(id: "food", name: "Food", bucket: .needs, glyph: .groceries, builtin: true),
    Category(id: "eat-out", name: "Eating out", bucket: .wants, glyph: .dining, builtin: true),
    Category(id: "hobby", name: "Hobby", bucket: .wants, glyph: .entertainment, role: .none),
    Category(id: "old", name: "Old", bucket: .wants, glyph: .shopping, archived: true),
    Category(id: "jar", name: "Jar", bucket: .wants, glyph: .savingsJar, role: .saving),
    Category(id: "save", name: "Save", bucket: .savings, glyph: .savingsJar, role: .saving, builtin: true),
    Category(id: "pay", name: "Pay", kind: .income, bucket: .income, glyph: .salary, role: .none, builtin: true),
    Category(id: "transfer", name: "Transfer", kind: .excluded, bucket: .other, glyph: .transfer, role: .none, builtin: true),
    Category(id: Spending.refundsID, name: "Refunds", kind: .excluded, bucket: .other, glyph: .refunds, role: .none, builtin: true),
  ]

  /// Category ids a row may carry, including one no category has.
  static let categoryIDs = categories.map(\.id) + ["ghost"]
  static let spendingIDs = categories.filter { $0.kind == .spending }.map(\.id)

  static let projects: [Project] = [
    Project(id: "p-out", name: "Trip", glyph: .travel, budget: .aed(2_000_00), starts: LocalDate(2026, 9, 1),
            ends: LocalDate(2026, 10, 31), countInPlan: false),
    Project(id: "p-in", name: "Party", glyph: .flag, budget: nil, starts: nil, ends: nil, countInPlan: true),
  ]

  static let accounts: [Account] = [
    Account(id: "a1", name: "Everyday account", shortName: "Everyday", last4: "0000", kind: .current, balance: .aed(5_000_00)),
    Account(id: "a2", name: "Card", shortName: "Card", kind: .credit, balance: .aed(-300_00)),
  ]

  static func id(_ i: Int) -> TxnID { "t\(i)" }

  static var day: Gen<LocalDate> { Gen { d in
    let m = months[Int(d.draw(UInt64(months.count - 1)))]
    return LocalDate(m.year, m.month, 1 + Int(d.draw(UInt64(m.days - 1))))
  } }

  /// One row; `count` is how many rows the ledger has, so links can point at real rows.
  static func txn(_ i: Int, of count: Int) -> Gen<Txn> {
    Gen { d in
      func one(in n: UInt64) -> Bool { d.draw(n - 1) == 0 }
      func other() -> TxnID { id(Int(d.draw(UInt64(max(0, count))))) }  // may be one past the end
      let minor = Gen<Int64>.int(0...2_000_00).run(&d)
      let currency = ["AED", "AED", "AED", "USD", "EUR"][Int(d.draw(4))]
      var home: Int64?? = nil
      var source: HomeSource?? = nil
      var rate: Int64? = nil
      switch currency {
      case "USD":
        switch d.draw(2) {
        case 0:
          home = .some(ExchangeRates.convert(minor, 3_672_500))
          source = .some(.rate)
          rate = 3_672_500
        case 1:
          home = .some(Gen<Int64>.int(0...8_000_00).run(&d))
          source = .some(.stated)
        default: home = .some(nil)
        }
      case "EUR":
        if one(in: 3) {
          home = .some(Gen<Int64>.int(0...8_000_00).run(&d))
          source = .some(.stated)
        } else {
          home = .some(nil)
        }
      default: break
      }
      let date = day.run(&d)
      let at = LocalDateTime(date: date, hour: Int(d.draw(23)), minute: Int(d.draw(59)))
      let category: CategoryID? = d.draw(5) == 0 ? nil : categoryIDs[Int(d.draw(UInt64(categoryIDs.count - 1)))]
      var t = Txn(
        id: id(i), merchant: "Shop \(d.draw(5))", amount: Money(minor: minor, currency: currency), homeMinor: home,
        homeSource: source, homeRateMicro: rate, direction: one(in: 3) ? .in : .out, postedAt: at,
        postedTimeKnown: !one(in: 6), accountID: one(in: 4) ? nil : accounts[Int(d.draw(1))].id,
        categoryID: category)
      if one(in: 5) {
        // Two lines that add up to the amount, carrying their share of the home amount.
        let first = minor == 0 ? 0 : Int64(d.draw(UInt64(minor)))
        let a = categoryIDs[Int(d.draw(UInt64(categoryIDs.count - 1)))]
        let b = categoryIDs[Int(d.draw(UInt64(categoryIDs.count - 1)))]
        t.splits = t.apportioned([
          SplitLine(id: 1, categoryID: a, amount: Money(minor: first, currency: currency)),
          SplitLine(id: 2, categoryID: b, amount: Money(minor: minor - first, currency: currency)),
        ])
        t.categoryID = a
      }
      t.needsReview = one(in: 4)
      t.archived = one(in: 8)
      if one(in: 8) {
        t.isTransfer = true
        if one(in: 2) { t.categoryID = "transfer" }
      }
      t.isMatchedTransfer = t.isTransfer && one(in: 3)
      t.isRefund = t.direction == .in && one(in: 3)
      if one(in: 5) { t.refundOf = other() }
      if one(in: 10) { t.heldCopy = HeldCopy(of: other(), fromOtherInbox: one(in: 2)) }
      if one(in: 10) { t.samePurchase = SamePurchaseMatch(of: other()) }
      if one(in: 10) { t.mayRepeat = MayRepeat(of: other(), line: "maybe") }
      t.projectID = [nil, nil, nil, "p-out", "p-in", "p-gone"][Int(d.draw(5))]
      if one(in: 6) { t.billID = "b1" }
      switch d.draw(7) {
      case 0: t.categorySource = .model(tag: one(in: 2) ? "cf-clef/1" : nil)
      case 1: t.categorySource = .rule(pattern: t.merchant.lowercased())
      case 2: t.categorySource = .user
      default: break
      }
      if t.categorySource != nil { t.categorizedAt = LocalDateTime(date: date, hour: 23, minute: 0) }
      if one(in: 10) { t.combinedCopy = other() }
      t.merchantKey = t.merchant.lowercased()
      return t
    }
  }

  static func plan() -> Gen<PlanState> {
    Gen { d in
      var budgets: [String: Money] = [:]
      for c in spendingIDs + ["ghost"] {
        for m in months where d.draw(2) != 0 {
          budgets[PlanState.key(c, m)] = .aed(Int64(d.draw(4)) * 250_00 + Int64(d.draw(99)))
        }
      }
      var p = PlanState(
        income: .aed(d.draw(3) == 0 ? 0 : Gen<Int64>.int(0...30_000_00).run(&d)), payday: 1 + Int(d.draw(30)),
        startingSplit: [50, 30, 20], budgets: budgets)
      for m in months where d.draw(4) == 0 { p.incomeByMonth[m] = .aed(Gen<Int64>.int(0...30_000_00).run(&d)) }
      for m in months where d.draw(5) == 0 { p.incomeReceivedByMonth[m] = .aed(Gen<Int64>.int(0...30_000_00).run(&d)) }
      for m in months where d.draw(5) == 0 { p.incomeExpectedByMonth[m] = .aed(Gen<Int64>.int(0...30_000_00).run(&d)) }
      return p
    }
  }

  static func bill(_ i: Int) -> Gen<Bill> {
    Gen { d in
      let due = day.run(&d)
      let category = ["home", "eat-out", "food", "save"][Int(d.draw(3))]
      let currency = d.draw(4) == 0 ? "EUR" : "AED"
      return Bill(
        id: "b\(i)", name: "Bill \(i)", kind: "Bill", categoryID: category,
        amount: Money(minor: Gen<Int64>.int(1...900_00).run(&d), currency: currency), approximate: d.draw(3) == 0,
        isIncome: d.draw(6) == 0, usualDay: due.day, nextDue: due,
        state: [Bill.State.tracked, .tracked, .paused, .ended][Int(d.draw(3))],
        source: d.draw(1) == 0 ? .manual : .detected, trackingSince: LocalDate(2026, 6, 1))
    }
  }

  /// A whole ledger of up to `maxRows` rows.
  static func ledger(maxRows: Int = 14) -> Gen<LedgerState> {
    Gen { d in
      let count = Int(d.draw(UInt64(maxRows)))
      let txns = (0..<count).map { txn($0, of: count).run(&d) }
      let bills = (0..<Int(d.draw(3))).map { bill($0 + 1).run(&d) }
      var skipped = Set<TxnID>()
      for t in txns where d.draw(7) == 0 { skipped.insert(t.id) }
      return LedgerState(
        categories: categories, accounts: accounts, txns: txns, plan: plan().run(&d), bills: bills,
        projects: projects.map { var p = $0; p.complete = d.draw(5) == 0; return p },
        profile: ProfileInfo(displayName: "Sam", email: "sam@example.com"),
        mailbox: MailboxHealth(status: .working, lastEmail: "now", banks: "Test Bank"), skippedReview: skipped)
    }
  }
}

/// A ledger printed short, so a shrunk failure is readable.
struct Shown<T>: CustomStringConvertible {
  var value: T
  var describe: (T) -> String
  var description: String { describe(value) }
}

extension LedgerState {
  /// One line per row with the fields the money rules read.
  var brief: String {
    txns.map { t in
      var f = ["\(t.id) \(t.direction == .out ? "-" : "+")\(t.amount.minor) \(t.amount.currency)"]
      if t.amount.currency != Money.home { f.append("home \(t.homeMinor.map(String.init) ?? "none")") }
      f.append("\(t.postedAt.date.yearMonth) cat \(t.categoryID ?? "none")")
      if !t.splits.isEmpty { f.append("splits \(t.splits.map { "\($0.categoryID):\($0.homeMinor.map(String.init) ?? "none")" })") }
      for (on, name) in [(t.archived, "archived"), (t.isTransfer, "transfer"), (t.isRefund, "refund"),
                         (t.needsReview, "review"), (t.isMatchedTransfer, "matched")] where on { f.append(name) }
      if let r = t.refundOf { f.append("refundOf \(r)") }
      if t.heldCopy != nil { f.append("heldCopy") }
      if t.samePurchase != nil { f.append("samePurchase") }
      if t.mayRepeat != nil { f.append("mayRepeat") }
      if let p = t.projectID { f.append("project \(p)") }
      return f.joined(separator: " ")
    }.joined(separator: "; ") + " | projects in plan: \(projects.filter(\.countInPlan).map(\.id))"
  }
}

extension Gen where T == LedgerState {
  /// The ledger, printed by `brief` when a rule fails.
  var shown: Gen<Shown<LedgerState>> { map { Shown(value: $0, describe: \.brief) } }
}

func zip<A, B, C, D>(_ a: Gen<A>, _ b: Gen<B>, _ c: Gen<C>, _ d: Gen<D>) -> Gen<(A, B, C, D)> {
  Gen { r in (a.run(&r), b.run(&r), c.run(&r), d.run(&r)) }
}

/// A rule that failed, in words, so a shrunk failure says which part broke.
struct Broken: Error, CustomStringConvertible {
  var description: String
  init(_ d: String) { description = d }
}

/// Fails with `what` unless `a == b`.
func same<V: Equatable>(_ a: V, _ b: V, _ what: @autoclosure () -> String) throws {
  if a != b { throw Broken("\(what()): \(a) ≠ \(b)") }
}
