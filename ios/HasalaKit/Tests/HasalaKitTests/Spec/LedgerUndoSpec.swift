import HasalaMocks
import HasalaModels
import HasalaSpec
import Testing

/// An edit picked by position, so it can be generated before the ledger exists and still
/// land on something real: row 3 is the fourth row of whatever ledger it meets.
struct Move: CustomStringConvertible {
  var kind: Int
  var a: Int, b: Int, c: Int
  var flag: Bool
  var fils: Int64
  /// Undo this edit straight after it, when it offers an undo.
  var undoNow: Bool

  var description: String { "move\(kind)(\(a),\(b),\(c),\(flag),\(fils))\(undoNow ? "+undo" : "")" }

  static let kinds = 40

  static var gen: Gen<Move> {
    Gen { d in
      Move(kind: Int(d.draw(UInt64(kinds - 1))), a: Int(d.draw(40)), b: Int(d.draw(40)), c: Int(d.draw(40)),
           flag: d.draw(1) == 1, fils: Gen<Int64>.int(-500_00...30_000_00).run(&d), undoNow: d.draw(2) != 0)
    }
  }

  func edit(on s: LedgerState, month: YearMonth) -> LedgerEdit? {
    func pick<T>(_ xs: [T], _ i: Int) -> T? { xs.isEmpty ? nil : xs[i % xs.count] }
    // A row with the feature the edit needs, when the ledger has one, so the edit is often taken.
    func row(_ i: Int, _ wanted: (Txn) -> Bool) -> TxnID {
      let fit = s.txns.filter(wanted)
      return (fit.isEmpty || i % 4 == 0 ? pick(s.txns, i) : pick(fit, i))?.id ?? "missing"
    }
    let t = pick(s.txns, a)?.id ?? "missing"
    let t2 = pick(s.txns, b)?.id ?? "missing"
    let cats = s.categories.map(\.id) + ["ghost"]
    let c1 = pick(cats, b)!, c2 = pick(cats, c)!
    let project = pick(s.projects.map(\.id) + ["p-gone"], c)
    let bill = pick(s.bills.map(\.id) + ["b-gone"], b)!
    let m = Synthetic.months[c % Synthetic.months.count]
    let money = Money.aed(fils)
    let day = LocalDate(month.year, month.month, 1).adding(days: c - 20)
    switch kind {
    case 0: return .categorize(t, c1, learnRule: flag, project: flag ? project : nil)
    case 1: return .markTransfer(t)
    case 2: return .markRefund(row(a) { $0.direction == .in })
    case 3: return .fileRefund(row(a) { $0.direction == .in }, into: c1, of: flag ? row(b) { $0.direction == .out } : nil)
    case 4: return .setNote(t, flag ? "  a note " : "")
    case 5: return .renameMerchant(t, flag ? "New name" : " ")
    case 6: return .changeCurrency(t, to: ["AED", "USD", "EUR"][b % 3])
    case 7:
      guard let row = s.txn(t) else { return .split(t, []) }
      let half = flag ? row.amount.minor / 2 : row.amount.minor / 3
      let rest = row.amount.minor - half + (c == 0 ? 1 : 0)  // sometimes off by a fil
      return .split(t, b == 0 ? [] : [
        SplitLine(id: 1, categoryID: c1, amount: Money(minor: half, currency: row.amount.currency)),
        SplitLine(id: 2, categoryID: c2, amount: Money(minor: rest, currency: row.amount.currency)),
      ])
    case 8: return .archive(t, flag)
    case 9: return .resolveCopy(row(a, \.isHeldCopy), merge: flag)
    case 10: return .keepCombinedApart(row(a) { $0.combinedCopy != nil })
    case 11: return .resolveSamePurchase(row(a) { $0.samePurchase != nil }, same: flag)
    case 12: return .skipReview(t)
    case 13: return .returnToReview([row(a, \.sortedForYou)])
    case 14: return .assignProject(flag ? [t] : [t, t2], project)
    case 15: return project.map { .setProjectCountInPlan($0, flag) }
    case 16: return project.map { .completeProject($0, flag) }
    case 17: return project.map { .removeProject($0) }
    case 18: return .saveProject(project ?? "p-new", ProjectDraft(name: flag ? "Trip two" : " ", budget: fils > 0 ? money : nil))
    case 19: return .setBudget(c1, m, money)
    case 20: return .moveMoney(from: flag ? c2 : nil, to: c1, month, money)
    case 21: return .markBillPaid(bill)
    case 22: return .stopTrackingBill(bill)
    case 23: return .addBill(BillDraft(name: flag ? "Gym" : "", amount: money, cadence: [.weekly, .monthly, .yearly][c % 3],
                                       every: 1 + c % 3, firstDue: day, categoryID: c1, linkTxns: flag ? [t] : []))
    case 24: return .editBillAmount(bill, money, approximate: flag, from: pick(s.bills, b)?.nextDue ?? day)
    case 25: return .pauseBill(bill, until: flag ? day : nil)
    case 26: return .resumeBill(bill)
    case 27: return .endBill(bill, lastPayment: day)
    case 28: return .reactivateBill(bill)
    case 29: return .deleteBill(bill)
    case 30:
      let payment: (Txn) -> Bool = { $0.direction == .out && !$0.archived && !$0.isTransfer && !$0.isHeldCopy }
      return .linkBillPayments(bill, flag ? [row(a, payment)] : [row(a, payment), row(b, payment)])
    case 31: return .addCategory(CategoryDraft(id: "c-new\(b % 3)", name: flag ? "Pets \(b % 3)" : "Food", parent: flag ? c2 : nil))
    case 32: return .editCategory(c1, CategoryDraft(id: c1, name: flag ? "Renamed \(c)" : "", parent: nil))
    case 33: return .archiveCategory(c1, moveTo: flag ? c2 : nil)
    case 34: return .restoreCategory(c1)
    case 35: return .setRate(currency: ["EUR", "USD", "AED"][b % 3], rateMicro: fils)
    case 36: return .unsetRate(currency: ["EUR", "USD"][b % 2])
    case 37: return .addTransaction(ManualEntryDraft(amount: money, direction: flag ? .out : .in, merchant: flag ? "Cafe" : "",
                                                     categoryID: flag ? c1 : nil, postedAt: Synthetic.now))
    case 38: return .trackCandidate(pick(s.billCandidates.map(\.id) + ["cand-gone"], b)!)
    default: return .dismissCandidate(pick(s.billCandidates.map(\.id) + ["cand-gone"], b)!)
    }
  }
}

/// Where two ledger states part ways, in words: the first rows and fields that differ.
func ledgerDifferences(_ a: LedgerState, _ b: LedgerState) -> [String] {
  guard a != b else { return [] }
  var out: [String] = []
  func fields(_ x: Any) -> [(String, String)] {
    Mirror(reflecting: x).children.map { ($0.label ?? "?", String(describing: $0.value)) }
  }
  if a.txns.map(\.id) != b.txns.map(\.id) { out.append("rows \(a.txns.map(\.id)) ≠ \(b.txns.map(\.id))") }
  for (x, y) in zip(a.txns, b.txns) where x != y {
    for ((label, u), (_, v)) in zip(fields(x), fields(y)) where u != v { out.append("\(x.id).\(label): \(u) ≠ \(v)") }
  }
  for ((label, u), (_, v)) in zip(fields(a), fields(b)) where label != "txns" && u != v {
    out.append("\(label): \(u.prefix(300)) ≠ \(v.prefix(300))")
  }
  return out
}

/// Undoing an edit is meant to give back every field but these, which an undo leaves as
/// they are on purpose.
enum UndoByDesign {
  /// Undoing a split forgets the filing a rule replaced, so a later "back to review"
  /// cannot bring back a filing from before the split.
  static func allowed(_ edit: LedgerEdit, _ difference: String) -> Bool {
    if case .split = edit, difference.contains(".priorFiling:") { return true }
    return false
  }
}

@MainActor
@Suite("Spec · in-memory ledger edits and undo")
struct LedgerUndoSpec {
  /// Any edit, in any order, on a made-up ledger:
  /// - a refused edit changes nothing, not even the revision;
  /// - a taken edit moves the revision by one, and keeps every row id unique;
  /// - moving money between budgets keeps their sum, and from Ready to assign adds just that;
  /// - undoing a taken edit straight away gives back the ledger as it was before it.
  @Test func everyEditIsRefusedWhole_orUndoneWhole() throws {
    let moves = Gen<[Move]> { d in (0..<Int(d.draw(12))).map { _ in Move.gen.run(&d) } }
    let gen = zip(Synthetic.ledgerWithCandidates().shown, moves)
    try forAll(gen, count: 400) { shown, moves in
      let store = InMemoryLedger(state: shown.value, now: Synthetic.now)
      var trail: [String] = []
      for move in moves {
        let before = store.state, revision = store.revision
        guard let edit = move.edit(on: before, month: Synthetic.thisMonth) else { continue }
        trail.append("\(edit)")
        let token: UndoToken?
        do {
          token = try store.apply(edit)
        } catch {
          if let d = ledgerDifferences(before, store.state).first { throw Broken("after \(trail): refused \(error) but changed \(d)") }
          try same(store.revision, revision, "after \(trail): a refusal moved the revision")
          continue
        }
        try same(store.revision, revision + 1, "after \(trail): the revision")
        try same(Set(store.state.txns.map(\.id)).count, store.state.txns.count, "after \(trail): row ids are unique")
        if case .moveMoney(let from, let to, let m, let amount) = edit {
          let sum = { (s: LedgerState) in Set(s.categories.map(\.id) + [to]).reduce(Int64(0)) { $0 + s.plan.budget($1, m).minor } }
          try same(sum(store.state) - sum(before), from == nil ? amount.minor : 0, "after \(trail): what a move adds to the month's budgets")
        }
        guard let token, move.undoNow else { continue }
        store.undo(token)
        trail.append("undo")
        let left = ledgerDifferences(before, store.state).filter { !UndoByDesign.allowed(edit, $0) }
        if let d = left.first { throw Broken("after \(trail): the undo left \(d)") }
        try same(store.revision, revision + 2, "after \(trail): an undo moves the revision")
      }
      return true
    }
  }
}

extension Synthetic {
  /// A ledger that also has bills Hasala found but nobody tracks yet.
  static func ledgerWithCandidates() -> Gen<LedgerState> {
    ledger().flatMap { s in
      Gen { d in
        var s = s
        s.billCandidates = (0..<Int(d.draw(2))).map { i in
          BillCandidate(id: "cand\(i)", name: "Found \(i)", categoryID: ["home", "eat-out", "ghost"][Int(d.draw(2))],
                        amount: .aed(Gen<Int64>.int(1...500_00).run(&d)), seenCount: 3,
                        everyDays: [7, 30, 365][Int(d.draw(2))], last: day.run(&d))
        }
        return s
      }
    }
  }
}
