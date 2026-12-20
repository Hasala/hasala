import Foundation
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
    case .undo(let k): "undo(\(k))"
    }
  }

  /// The real edit this move means on `s`, or nil when there is nothing for it to act on.
  func edit(on s: LedgerState, month: YearMonth) -> LedgerEdit? {
    func pick<T>(_ xs: [T], _ i: Int) -> T? { xs.isEmpty ? nil : xs[abs(i) % xs.count] }
    func txn(_ i: Int) -> Txn? { pick(s.txns, i) }
    func category(_ i: Int) -> HasalaModels.Category? { pick(s.categories, i) }
    func rule(_ i: Int) -> Rule? { pick(s.rules, i) }
    func project(_ i: Int) -> Project? { pick(s.projects, i) }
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
      let id = "c-spec-" + String(n.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init)).lowercased()
      return .addCategory(CategoryDraft(id: id, name: n))
    case .archiveCategory(let c, let to):
      guard let c = category(c) else { return nil }
      return .archiveCategory(c.id, moveTo: to.flatMap { category($0) }?.id)
    case .restoreCategory(let c): return category(c).map { .restoreCategory($0.id) }
    case .renameCategory(let c, let n):
      guard let c = category(c) else { return nil }
      return .editCategory(c.id, CategoryDraft(id: c.id, name: n, glyph: c.glyph, parent: c.parent))
    case .setRate(let r): return .setRate(currency: "EUR", rateMicro: r)
    case .unsetRate: return .unsetRate(currency: "EUR")
    case .undo: return nil
    }
  }
}

extension LedgerMove {
  static func gen(undo: Bool) -> Gen<LedgerMove> {
    let i = Gen<Int>.int(0...40)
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
