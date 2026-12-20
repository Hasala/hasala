import Foundation
import HasalaMocks
import HasalaModels
import HasalaSpec

/// An edit to the ledger, chosen by position rather than by id so it can be generated
/// before the ledger exists and still land on something real: `txn(3)` is the fourth
/// transaction of whatever ledger it is applied to.
enum LedgerMove: Hashable, CustomStringConvertible {
  case categorize(txn: Int, category: Int, learnRule: Bool, project: Int?)
  case markTransfer(txn: Int)
  case markRefund(txn: Int)
  case setNote(txn: Int, String)
  case renameMerchant(txn: Int, String)
  case split(txn: Int, category: Int, other: Int)
  case archive(txn: Int, Bool)
  case skipReview(txn: Int)
  case returnToReview(txn: Int)
  case stopRule(rule: Int)
  case setRuleEnabled(rule: Int, Bool)
  case assignProject(txn: Int, project: Int?)
  case completeProject(project: Int, Bool)
  case countProjectInPlan(project: Int, Bool)
  case setBudget(category: Int, fils: Int64)
  case moveMoney(from: Int?, to: Int, fils: Int64)
  case addCategory(name: String)
  case archiveCategory(category: Int, moveTo: Int?)
  case restoreCategory(category: Int)
  case renameCategory(category: Int, String)
  case setRate(rateMicro: Int64)
  case unsetRate
  /// Currency by index into USD, AED, EUR, so a choice not on offer is tried too.
  case changeCurrency(txn: Int, currency: Int)
  case fileRefund(txn: Int, category: Int, of: Int?)
  case addCategoryAndSort(name: String, parent: Int, txn: Int, alwaysUse: Bool, project: Int?)
  case saveProject(project: Int?, name: String, fils: Int64?)
  case removeProject(project: Int)
  // Bills. `step` moves a date by about a month either way of the bill's next due.
  case markBillPaid(bill: Int)
  case acceptBillAmount(bill: Int)
  case stopTrackingBill(bill: Int)
  case addBill(name: String, fils: Int64, cadence: Int, inDays: Int, category: Int, link: Int?)
  case editBillAmount(bill: Int, fils: Int64, approximate: Bool, step: Int)
  case pauseBill(bill: Int, forDays: Int?)
  case resumeBill(bill: Int)
  case endBill(bill: Int, daysAgo: Int)
  case reactivateBill(bill: Int)
  case deleteBill(bill: Int)
  case linkBillPayment(bill: Int, txn: Int)
  case reapplyBill(bill: Int)
  case dismissBillNotice(bill: Int)
  case editIncome(fils: Int64, payday: Int, lastWorkingDay: Bool, active: Bool)
  /// Undo the k-th most recent edit that offered an undo.
  case undo(Int)

  var description: String {
    switch self {
    case .categorize(let t, let c, let rule, let p): "categorize(t\(t), c\(c)\(rule ? ", rule" : "")\(p.map { ", p\($0)" } ?? ""))"
    case .markTransfer(let t): "transfer(t\(t))"
    case .markRefund(let t): "refund(t\(t))"
    case .setNote(let t, let n): "note(t\(t), \(n.debugDescription))"
    case .renameMerchant(let t, let n): "rename(t\(t), \(n.debugDescription))"
    case .split(let t, let a, let b): "split(t\(t), c\(a)+c\(b))"
    case .archive(let t, let on): "\(on ? "archive" : "unarchive")(t\(t))"
    case .skipReview(let t): "skip(t\(t))"
    case .returnToReview(let t): "backToReview(t\(t))"
    case .stopRule(let r): "stopRule(r\(r))"
    case .setRuleEnabled(let r, let on): "\(on ? "enable" : "disable")Rule(r\(r))"
    case .assignProject(let t, let p): "assign(t\(t), \(p.map { "p\($0)" } ?? "none"))"
    case .completeProject(let p, let on): "\(on ? "complete" : "reopen")(p\(p))"
    case .countProjectInPlan(let p, let on): "countInPlan(p\(p), \(on))"
    case .setBudget(let c, let f): "budget(c\(c), \(f))"
    case .moveMoney(let a, let b, let f): "move(\(a.map { "c\($0)" } ?? "ready") → c\(b), \(f))"
    case .addCategory(let n): "addCategory(\(n.debugDescription))"
    case .archiveCategory(let c, let to): "archiveCategory(c\(c)\(to.map { " → c\($0)" } ?? ""))"
    case .restoreCategory(let c): "restoreCategory(c\(c))"
    case .renameCategory(let c, let n): "renameCategory(c\(c), \(n.debugDescription))"
    case .setRate(let r): "setRate(EUR, \(r))"
    case .unsetRate: "unsetRate(EUR)"
    case .changeCurrency(let t, let c): "currency(t\(t), \(Self.currencies[abs(c) % Self.currencies.count]))"
    case .fileRefund(let t, let c, let of): "fileRefund(t\(t), c\(c)\(of.map { ", of t\($0)" } ?? ""))"
    case .addCategoryAndSort(let n, let parent, let t, let always, let p):
      "addAndSort(\(n.debugDescription) under c\(parent), t\(t)\(always ? ", always" : "")\(p.map { ", p\($0)" } ?? ""))"
    case .saveProject(let p, let n, let f): "saveProject(\(p.map { "p\($0)" } ?? "new"), \(n.debugDescription), \(f.map(String.init) ?? "no budget"))"
    case .removeProject(let p): "removeProject(p\(p))"
    case .markBillPaid(let b): "paid(b\(b))"
    case .acceptBillAmount(let b): "acceptAmount(b\(b))"
    case .stopTrackingBill(let b): "stopTracking(b\(b))"
    case .addBill(let n, let f, let c, let d, let cat, let l):
      "addBill(\(n.debugDescription), \(f), cadence \(c), in \(d)d, c\(cat)\(l.map { ", link t\($0)" } ?? ""))"
    case .editBillAmount(let b, let f, let a, let step): "billAmount(b\(b), \(f)\(a ? " approx" : ""), step \(step))"
    case .pauseBill(let b, let d): "pause(b\(b)\(d.map { ", \($0)d" } ?? ""))"
    case .resumeBill(let b): "resume(b\(b))"
    case .endBill(let b, let d): "end(b\(b), \(d)d ago)"
    case .reactivateBill(let b): "reactivate(b\(b))"
    case .deleteBill(let b): "deleteBill(b\(b))"
    case .linkBillPayment(let b, let t): "link(b\(b), t\(t))"
    case .reapplyBill(let b): "reapply(b\(b))"
    case .dismissBillNotice(let b): "dismissNotice(b\(b))"
    case .editIncome(let f, let d, let lwd, let on): "income(\(f), day \(d)\(lwd ? " lwd" : "")\(on ? "" : " off"))"
    case .undo(let k): "undo(\(k))"
    }
  }

  static let currencies = ["USD", "AED", "EUR"]

  /// A fixed id from a name, so both stores make the same thing.
  static func slug(_ prefix: String, _ n: String) -> String {
    prefix + String(n.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init)).lowercased()
  }

  /// The real edit this move means on `s`, or nil when there is nothing for it to act on.
  func edit(on s: LedgerState, month: YearMonth, today: LocalDate = MayaLedger.now.date) -> LedgerEdit? {
    func pick<T>(_ xs: [T], _ i: Int) -> T? { xs.isEmpty ? nil : xs[abs(i) % xs.count] }
    func txn(_ i: Int) -> Txn? { pick(s.txns, i) }
    func category(_ i: Int) -> HasalaModels.Category? { pick(s.categories, i) }
    func rule(_ i: Int) -> Rule? { pick(s.rules, i) }
    func project(_ i: Int) -> Project? { pick(s.projects, i) }
    func bill(_ i: Int) -> Bill? { pick(s.bills, i) }
    switch self {
    case .categorize(let t, let c, let rule, let p):
      guard let t = txn(t), let c = category(c) else { return nil }
      return .categorize(t.id, c.id, learnRule: rule, project: p.flatMap { project($0) }?.id)
    case .markTransfer(let t): return txn(t).map { .markTransfer($0.id) }
    case .markRefund(let t): return txn(t).map { .markRefund($0.id) }
    case .setNote(let t, let n): return txn(t).map { .setNote($0.id, n) }
    case .renameMerchant(let t, let n): return txn(t).map { .renameMerchant($0.id, n) }
    case .split(let t, let a, let b):
      guard let t = txn(t), let a = category(a), let b = category(b) else { return nil }
      let half = Money(minor: t.amount.minor / 2, currency: t.amount.currency)
      let rest = Money(minor: t.amount.minor - half.minor, currency: t.amount.currency)
      return .split(t.id, [SplitLine(id: 1, categoryID: a.id, amount: half), SplitLine(id: 2, categoryID: b.id, amount: rest)])
    case .archive(let t, let on): return txn(t).map { .archive($0.id, on) }
    case .skipReview(let t): return txn(t).map { .skipReview($0.id) }
    case .returnToReview(let t): return txn(t).map { .returnToReview([$0.id]) }
    case .stopRule(let r): return rule(r).map { .stopRule($0.id) }
    case .setRuleEnabled(let r, let on): return rule(r).map { .setRuleEnabled($0.id, on) }
    case .assignProject(let t, let p):
      guard let t = txn(t) else { return nil }
      return .assignProject([t.id], p.flatMap { project($0) }?.id)
    case .completeProject(let p, let on): return project(p).map { .completeProject($0.id, on) }
    case .countProjectInPlan(let p, let on): return project(p).map { .setProjectCountInPlan($0.id, on) }
    case .setBudget(let c, let f): return category(c).map { LedgerEdit.setBudget($0.id, month, .aed(f)) }
    case .moveMoney(let a, let b, let f):
      guard let to = category(b) else { return nil }
      return .moveMoney(from: a.flatMap { category($0) }?.id, to: to.id, month, .aed(f))
    case .addCategory(let n):
      // A fixed id from the name, so both stores make the same category.
      return .addCategory(CategoryDraft(id: Self.slug("c-spec-", n), name: n))
    case .archiveCategory(let c, let to):
      guard let c = category(c) else { return nil }
      return .archiveCategory(c.id, moveTo: to.flatMap { category($0) }?.id)
    case .restoreCategory(let c): return category(c).map { .restoreCategory($0.id) }
    case .renameCategory(let c, let n):
      guard let c = category(c) else { return nil }
      return .editCategory(c.id, CategoryDraft(id: c.id, name: n, glyph: c.glyph, parent: c.parent))
    case .setRate(let r): return .setRate(currency: "EUR", rateMicro: r)
    case .unsetRate: return .unsetRate(currency: "EUR")
    case .changeCurrency(let t, let c): return txn(t).map { .changeCurrency($0.id, to: Self.currencies[abs(c) % Self.currencies.count]) }
    case .fileRefund(let t, let c, let of):
      guard let t = txn(t), let c = category(c) else { return nil }
      return .fileRefund(t.id, into: c.id, of: of.flatMap { txn($0) }?.id)
    case .addCategoryAndSort(let n, let parent, let t, let always, let p):
      guard let parent = category(parent), let t = txn(t) else { return nil }
      return .addCategoryAndSort(
        CategoryDraft(id: Self.slug("c-spec-", n), name: n, parent: parent.id), t.id, alwaysUse: always,
        project: p.flatMap { project($0) }?.id)
    case .saveProject(let p, let n, let f):
      let id = p.flatMap { project($0) }?.id ?? Self.slug("p-spec-", n)
      return .saveProject(id, ProjectDraft(name: n, budget: f.map { .aed($0) }))
    case .removeProject(let p): return project(p).map { .removeProject($0.id) }
    case .markBillPaid(let b): return bill(b).map { .markBillPaid($0.id) }
    case .acceptBillAmount(let b): return bill(b).map { .acceptBillAmount($0.id) }
    case .stopTrackingBill(let b): return bill(b).map { .stopTrackingBill($0.id) }
    case .addBill(let n, let f, let c, let d, let cat, let l):
      guard let cat = category(cat) else { return nil }
      let cadences: [BillCadence] = [.monthly, .weekly, .yearly]
      return .addBill(BillDraft(
        name: n, amount: .aed(f), cadence: cadences[abs(c) % cadences.count], firstDue: today.adding(days: d),
        categoryID: cat.id, linkTxns: l.flatMap { txn($0) }.map { [$0.id] } ?? []))
    case .editBillAmount(let b, let f, let a, let step):
      guard let b = bill(b) else { return nil }
      let from = BillDueDates.nearest(b, to: b.nextDue.adding(days: 31 * step))
      return .editBillAmount(b.id, .aed(f), approximate: a, from: from)
    case .pauseBill(let b, let d): return bill(b).map { .pauseBill($0.id, until: d.map { today.adding(days: $0) }) }
    case .resumeBill(let b): return bill(b).map { .resumeBill($0.id) }
    case .endBill(let b, let d): return bill(b).map { .endBill($0.id, lastPayment: today.adding(days: -d)) }
    case .reactivateBill(let b): return bill(b).map { .reactivateBill($0.id) }
    case .deleteBill(let b): return bill(b).map { .deleteBill($0.id) }
    case .linkBillPayment(let b, let t):
      guard let b = bill(b), let t = txn(t) else { return nil }
      return .linkBillPayments(b.id, [t.id])
    case .reapplyBill(let b): return bill(b).map { .reapplyBill($0.id) }
    case .dismissBillNotice(let b):
      guard let b = bill(b) else { return nil }
      return .dismissBillNotice(b.id, noticeID: b.notices.first?.id ?? "no-such-notice")
    case .editIncome(let f, let d, let lwd, let on):
      let id = s.bills.first { $0.isIncome }?.id ?? "income.salary"
      return .editIncome(id: id, amount: .aed(f), payday: d, lastWorkingDay: lwd, active: on)
    case .undo: return nil
    }
  }
}

extension LedgerMove {
  static func gen(undo: Bool) -> Gen<LedgerMove> {
    let i = Gen<Int>.int(0...80)
    let name = Gen<String>.element(of: ["", " ", "Coffee", "Ünïcode café", "A very long merchant name that goes on", "  Trim me  "])
    let fils = Gen<Int64>.int(-5_000_00...50_000_00)
    var moves: [Gen<LedgerMove>] = [
      zip(i, i, Gen<Bool>.bool, i.optional()).map { .categorize(txn: $0.0, category: $0.1, learnRule: $0.2, project: $0.3) },
      i.map { .markTransfer(txn: $0) },
      i.map { .markRefund(txn: $0) },
      zip(i, name).map { .setNote(txn: $0.0, $0.1) },
      zip(i, name).map { .renameMerchant(txn: $0.0, $0.1) },
      zip(i, i, i).map { .split(txn: $0.0, category: $0.1, other: $0.2) },
      zip(i, Gen<Bool>.bool).map { .archive(txn: $0.0, $0.1) },
      i.map { .skipReview(txn: $0) },
      i.map { .returnToReview(txn: $0) },
      i.map { .stopRule(rule: $0) },
      zip(i, Gen<Bool>.bool).map { .setRuleEnabled(rule: $0.0, $0.1) },
      zip(i, i.optional()).map { .assignProject(txn: $0.0, project: $0.1) },
      zip(i, Gen<Bool>.bool).map { .completeProject(project: $0.0, $0.1) },
      zip(i, Gen<Bool>.bool).map { .countProjectInPlan(project: $0.0, $0.1) },
      zip(i, fils).map { .setBudget(category: $0.0, fils: $0.1) },
      zip(i.optional(), i, fils).map { .moveMoney(from: $0.0, to: $0.1, fils: $0.2) },
      name.map { .addCategory(name: $0) },
      zip(i, i.optional()).map { .archiveCategory(category: $0.0, moveTo: $0.1) },
      i.map { .restoreCategory(category: $0) },
      zip(i, name).map { .renameCategory(category: $0.0, $0.1) },
      Gen<Int64>.int(-1...9_000_000).map { .setRate(rateMicro: $0) },
      .always(.unsetRate),
      zip(i, Gen<Int>.int(0...2)).map { .changeCurrency(txn: $0.0, currency: $0.1) },
      zip(i, i, i.optional()).map { .fileRefund(txn: $0.0, category: $0.1, of: $0.2) },
      zip(zip(name, i), i, Gen<Bool>.bool, i.optional()).map {
        .addCategoryAndSort(name: $0.0.0, parent: $0.0.1, txn: $0.1, alwaysUse: $0.2, project: $0.3)
      },
      zip(i.optional(), name, fils.optional()).map { .saveProject(project: $0.0, name: $0.1, fils: $0.2) },
      i.map { .removeProject(project: $0) },
      i.map { .markBillPaid(bill: $0) },
      i.map { .acceptBillAmount(bill: $0) },
      i.map { .stopTrackingBill(bill: $0) },
      zip(zip(name, fils), zip(Gen<Int>.int(0...2), Gen<Int>.int(-40...40)), i, i.optional()).map {
        .addBill(name: $0.0.0, fils: $0.0.1, cadence: $0.1.0, inDays: $0.1.1, category: $0.2, link: $0.3)
      },
      zip(zip(i, fils), Gen<Bool>.bool, Gen<Int>.int(-1...2)).map {
        .editBillAmount(bill: $0.0.0, fils: $0.0.1, approximate: $0.1, step: $0.2)
      },
      zip(i, Gen<Int>.int(-5...90).optional()).map { .pauseBill(bill: $0.0, forDays: $0.1) },
      i.map { .resumeBill(bill: $0) },
      zip(i, Gen<Int>.int(-10...60)).map { .endBill(bill: $0.0, daysAgo: $0.1) },
      i.map { .reactivateBill(bill: $0) },
      i.map { .deleteBill(bill: $0) },
      zip(i, i).map { .linkBillPayment(bill: $0.0, txn: $0.1) },
      i.map { .reapplyBill(bill: $0) },
      i.map { .dismissBillNotice(bill: $0) },
      zip(fils, Gen<Int>.int(0...32), Gen<Bool>.bool, Gen<Bool>.bool).map {
        .editIncome(fils: $0.0, payday: $0.1, lastWorkingDay: $0.2, active: $0.3)
      },
    ]
    if undo { moves.append(Gen<Int>.int(0...2).map { .undo($0) }) }
    return .oneOf(moves)
  }
}

func zip<A, B, C, D>(_ a: Gen<A>, _ b: Gen<B>, _ c: Gen<C>, _ d: Gen<D>) -> Gen<(A, B, C, D)> {
  Gen { r in (a.run(&r), b.run(&r), c.run(&r), d.run(&r)) }
}

/// Every field where two values differ, as `path: a ≠ b`, found by walking them.
/// Dictionaries and sets are compared by key, and lists of things with an `id` by id,
/// so ordering that means nothing never shows up as a difference. Paths in `ignoring`
/// (matched as suffixes) are skipped.
func fieldDifferences(_ a: Any, _ b: Any, path: String = "", ignoring: [String] = [], limit: Int = 6) -> [String] {
  var out: [String] = []
  func idOf(_ x: Any) -> String? {
    Mirror(reflecting: x).children.first { $0.label == "id" }.map { String(describing: $0.value) }
  }
  func keyed(_ m: Mirror) -> [String: Any] {
    var d: [String: Any] = [:]
    for c in m.children {
      let pair = Mirror(reflecting: c.value).children.map(\.value)
      if pair.count == 2 { d[String(describing: pair[0])] = pair[1] }
    }
    return d
  }
  func walk(_ a: Any, _ b: Any, _ path: String) {
    guard out.count < limit, !ignoring.contains(where: { path.hasSuffix($0) }) else { return }
    let ma = Mirror(reflecting: a), mb = Mirror(reflecting: b)
    switch (ma.displayStyle, mb.displayStyle) {
    case (.dictionary?, .dictionary?):
      let da = keyed(ma), db = keyed(mb)
      for k in Set(da.keys).union(db.keys).sorted() {
        switch (da[k], db[k]) {
        case (let x?, let y?): walk(x, y, "\(path)[\(k)]")
        case (_?, nil): out.append("\(path)[\(k)]: only in the first")
        case (nil, _?): out.append("\(path)[\(k)]: only in the second")
        default: break
        }
      }
      return
    case (.set?, .set?):
      let sa = Set(ma.children.map { String(describing: $0.value) })
      let sb = Set(mb.children.map { String(describing: $0.value) })
      if sa != sb {
        out.append("\(path): \(sa.subtracting(sb).sorted().prefix(3)) only in the first, \(sb.subtracting(sa).sorted().prefix(3)) only in the second")
      }
      return
    case (.collection?, .collection?):
      let xs = ma.children.map(\.value), ys = mb.children.map(\.value)
      let xi = xs.compactMap(idOf), yi = ys.compactMap(idOf)
      if xi.count == xs.count, yi.count == ys.count, Set(xi).count == xi.count, Set(yi).count == yi.count {
        let dy = Dictionary(uniqueKeysWithValues: zip(yi, ys))
        for (id, x) in zip(xi, xs) {
          if let y = dy[id] { walk(x, y, "\(path)[\(id)]") } else { out.append("\(path)[\(id)]: only in the first") }
        }
        for id in Set(yi).subtracting(xi).sorted() { out.append("\(path)[\(id)]: only in the second") }
        return
      }
      if xs.count != ys.count {
        out.append("\(path): \(xs.count) items ≠ \(ys.count)")
        return
      }
      for (i, (x, y)) in zip(xs, ys).enumerated() { walk(x, y, "\(path)[\(i)]") }
      return
    default:
      break
    }
    if ma.children.isEmpty || mb.children.isEmpty || ma.displayStyle == .enum || ma.children.count != mb.children.count {
      let sa = String(describing: a), sb = String(describing: b)
      if sa != sb { out.append("\(path): \(sa.prefix(120)) ≠ \(sb.prefix(120))") }
      return
    }
    for (ca, cb) in zip(ma.children, mb.children) {
      let key = ca.label ?? "?"
      walk(ca.value, cb.value, path.isEmpty ? key : "\(path).\(key)")
    }
  }
  walk(a, b, path)
  return out
}
