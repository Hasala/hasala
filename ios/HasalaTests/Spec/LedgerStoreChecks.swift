import CoreDomain
import Foundation
import HasalaMocks
import HasalaModels
import HasalaSpec
import Testing

@testable import Hasala

/// The two ledger stores, the in-memory mock every screen test uses and the live store
/// the app runs on, must agree on every edit. Edits are generated, so this covers
/// sequences nobody wrote down.
///
/// Rules checked on every sequence:
/// - Both stores take or refuse each edit alike, and offer an undo alike.
/// - After each edit their states are the same (`comparable` lists what is left out).
/// - No edit adds or loses a transaction, or changes an amount.
/// - Undoing an edit straight away puts the mock back exactly as it was.
/// - Live: once its writes land and it reloads from the projection, the live store
///   holds what the mock holds after the same edits, undos included.
@MainActor
@Suite("Ledger stores · mock and live agree", .serialized)
struct LedgerStoreChecks {
  typealias Mapper = LiveLedgerMapperTests

  /// A live store over the sample ledger. With an author its edits are written and
  /// reprojected; without, it only patches its state, as the app does before a write lands.
  static func live(writing: Bool) async throws -> (LiveLedgerStore, DevicePrefsStore, String) {
    let a = try Mapper.account()
    for b in try await Mapper.seed(a) { try await a.outbox.enqueue(b.ops) }
    if let more = try a.observer.stamps.build(try await a.observer.authorContext(), { o throws(AuthorError) in
      for (n, row) in Self.extraRows.enumerated() {
        let hex = String(n + 1, radix: 16)
        _ = try o.ingest(payload: LiveSortingTests.payload(row, n: 1000 + n), ingestID: String(repeating: "5", count: 64 - hex.count) + hex)
      }
    }) { try await a.outbox.enqueue(more.ops) }
    try await a.observer.reproject()
    let suite = "spec.\(UUID().uuidString)"
    let prefs = DevicePrefsStore(defaults: UserDefaults(suiteName: suite)!)
    let store = LiveLedgerStore(
      reader: a.projection.reader, author: writing ? LedgerEditAuthor(observer: a.observer, outbox: a.outbox) : nil,
      profile: Mapper.context().profile, prefs: prefs, clock: { MayaLedger.now })
    await store.reload()
    return (store, prefs, suite)
  }

  /// Bank mail added to the sample so edits meet what it lacks: one merchant under several
  /// spellings and a payment app, money back from it, a sender that failed its checks, a
  /// merchant whose name starts another's (Talabat, Talabat Mart), more spellings than a
  /// rule holds, and a foreign-currency payment.
  static let extraRows: [LiveSortingTests.Row] = LiveSortingTests.tailscale.map(\.1) + [
    .init(raw: "TALABAT DUBAI", minor: 64_50, currency: "AED", day: 1),
    .init(raw: "TALABAT DUBAI", minor: 58_25, currency: "AED", month: 8, day: 3),
    .init(raw: "TALABAT MART DUBAI", minor: 120_00, currency: "AED", day: 2),
    .init(raw: "TALABAT MART", minor: 88_00, currency: "AED", month: 9, day: 4),
  ] + (1...9).map { .init(raw: "SOME SHOP*REF \($0)", minor: Int64(1_000 + $0 * 10), currency: "AED", day: $0) }

  /// What both stores must agree on: the money data. Device and session state (the
  /// clock, mailbox health, reading progress) and the revision counter are left out.
  /// Rules are compared by id: the live store reads them back in its own order.
  static func comparable(_ s: LedgerState) -> KeyValuePairs<String, AnyHashable> {
    [
      "txns": s.txns, "categories": s.categories, "projects": s.projects, "rules": s.rules.sorted { $0.id < $1.id },
      "plan": s.plan, "bills": s.bills, "billCandidates": s.billCandidates, "skippedReview": s.skippedReview.sorted(), "rates": s.rates,
    ]
  }

  /// Fields that are not money data or that only one store keeps: when a rate was
  /// set (the live store stamps the wall clock).
  static let ignored = [".updatedAt"]

  /// The same ledger written the same way, whatever ids or order a store chose: rules
  /// are named by what they match, split lines by category and amount, rates by currency.
  static func canonical(_ s: LedgerState) -> LedgerState {
    var s = s
    let name = Dictionary(
      s.rules.map { ($0.id, "rule \($0.patterns.joined(separator: "|")) → \($0.categoryID)") }, uniquingKeysWith: { a, _ in a })
    for i in s.rules.indices { s.rules[i].id = name[s.rules[i].id] ?? s.rules[i].id }
    for i in s.txns.indices {
      if let r = s.txns[i].ruleID { s.txns[i].ruleID = name[r] ?? "a rule that is gone" }
      if !s.txns[i].splits.isEmpty {
        s.txns[i].splits = s.txns[i].splits
          .map { var l = $0; l.id = 0; return l }
          .sorted { ($0.categoryID, $0.amount.minor) < ($1.categoryID, $1.amount.minor) }
      }
    }
    s.rates.sort { $0.currency < $1.currency }
    // A bill added by hand gets an id of the store's own making.
    var billName: [BillID: BillID] = [:]
    for i in s.bills.indices where s.bills[i].source == .manual {
      billName[s.bills[i].id] = "bill added by hand, \(s.bills[i].name)"
      s.bills[i].id = billName[s.bills[i].id]!
    }
    for i in s.txns.indices { if let b = s.txns[i].billID, let named = billName[b] { s.txns[i].billID = named } }
    return s
  }

  static func differences(_ mock: LedgerState, _ live: LedgerState, ignoring extra: [String] = []) -> [String] {
    let a = comparable(canonical(mock)), b = comparable(canonical(live))
    var out: [String] = []
    for (x, y) in zip(a, b) {
      out += fieldDifferences(x.value, y.value, path: x.key, ignoring: ignored + extra).map { "mock vs live, \($0)" }
    }
    return out
  }

  static func outcome(_ run: () throws(ActionError) -> UndoToken?) -> Result<UndoToken?, ActionError> {
    do { return .success(try run()) } catch { return .failure(error) }
  }

  /// What holds after any edit. Only a currency change may change a currency, and nothing
  /// changes how many fils a payment is.
  static func laws(before: LedgerState, after: LedgerState, edit: LedgerEdit? = nil) -> [String] {
    var out: [String] = []
    if Set(after.txns.map(\.id)) != Set(before.txns.map(\.id)) { out.append("a transaction came or went") }
    let was = Dictionary(before.txns.map { ($0.id, $0.amount) }, uniquingKeysWith: { a, _ in a })
    var mayChangeCurrency: TxnID?
    if case .changeCurrency(let id, _)? = edit { mayChangeCurrency = id }
    for t in after.txns where was[t.id]?.minor != t.amount.minor { out.append("\(t.id)'s amount changed") }
    for t in after.txns where was[t.id]?.currency != t.amount.currency && t.id != mayChangeCurrency {
      out.append("\(t.id)'s currency changed")
    }
    for r in after.rules where r.patterns.count > GroupRule.maxPatterns { out.append("rule \(r.id) has \(r.patterns.count) patterns") }
    return out
  }

  /// Fields the live store works out only when it reloads after a write: whether a
  /// payment can be reached by rules, which rule filed it, and rules learned from a
  /// sort. Skipped while the live store only patches; the written check covers them.
  static let workedOutOnReload = [".ruled", ".reachable", ".ruleID", ".categorySource.some", "rules.value"]

  /// Many sequences, the live store patching its state only, as the app does before a
  /// write lands. Fast, so it runs wide.
  @Test func everyEditAgreesBeforeItIsWritten() async throws {
    try await forAll(LedgerMove.gen(undo: false).array(max: 12), count: 80, seed: 0x5041_5443) { moves in
      let (live, _, suite) = try await Self.live(writing: false)
      defer { UserDefaults().removePersistentDomain(forName: suite) }
      let mock = InMemoryLedger(state: live.state, now: live.now)
      for (n, move) in moves.enumerated() {
        guard let edit = move.edit(on: mock.state, month: mock.now.date.yearMonth) else { continue }
        let trail = moves[...n].map(\.description).joined(separator: ", ")
        let before = mock.state
        let m = Self.outcome { () throws(ActionError) in try mock.apply(edit) }
        let l = Self.outcome { () throws(ActionError) in try live.apply(edit) }
        var found: [String] = []
        switch (m, l) {
        case (.success(let a), .success(let b)) where (a == nil) != (b == nil):
          found.append("undo offered by \(a == nil ? "live" : "the mock") only")
        case (.failure(let a), .failure(let b)) where a != b: found.append("refusals differ: mock \(a), live \(b)")
        case (.success, .failure(let e)): found.append("only live refuses: \(e)")
        case (.failure(let e), .success): found.append("only the mock refuses: \(e)")
        default: break
        }
        found += Self.differences(mock.state, live.state, ignoring: Self.workedOutOnReload)
        let kind = KnownDifference.kind(edit)
        let wrong = found.filter { KnownDifference.matching(kind, $0) == nil } + Self.laws(before: before, after: mock.state, edit: edit)
        // A known difference leaves the two stores apart for the rest of the sequence,
        // so stop comparing this one there.
        if wrong.isEmpty, found.count > 0 { break }
        if let first = wrong.first { throw SpecIssue("after [\(trail)]: \(edit): \(first)") }
        // Undo at once must restore the mock exactly; then redo so the sequence goes on.
        if case .success(let token?) = m {
          mock.undo(token)
          if let undone = Self.differences(before, mock.state).first {
            throw SpecIssue("after [\(trail)]: undoing \(edit) at once left the mock with \(undone.replacingOccurrences(of: "mock vs live", with: "before vs after"))")
          }
          _ = try? mock.apply(edit)
        }
      }
      return true
    }
  }

  /// Each edit on its own, the live store writing for real: once its write lands and it
  /// reloads, it must hold what the mock holds. Then the edit is undone on both, and the
  /// live store must be back where it started.
  @Test func eachWrittenEditAndItsUndoReadBack() async throws {
    var seen = Set<String>()
    try await forAll(LedgerMove.gen(undo: false), count: 600, seed: 0x4C45_4447) { move in
      let (live, _, suite) = try await Self.live(writing: true)
      defer { UserDefaults().removePersistentDomain(forName: suite) }
      let start = live.state
      let mock = InMemoryLedger(state: start, now: live.now)
      guard let edit = move.edit(on: mock.state, month: mock.now.date.yearMonth) else { return true }
      let m = try? mock.apply(edit)
      let l = try? live.apply(edit)
      await live.writesFinished()
      await live.reload()
      let kind = KnownDifference.kind(edit)
      let wrong = Self.differences(mock.state, live.state).filter { d in
        guard let k = KnownDifference.matching(kind, d) else { return true }
        seen.insert(k.id)
        return false
      }
      if let first = wrong.first { throw SpecIssue("\(edit), written and reloaded: \(first)") }
      if let m, let l {
        mock.undo(m)
        live.undo(l)
        await live.writesFinished()
        await live.reload()
        let back = Self.differences(start, live.state).map { $0.replacingOccurrences(of: "mock vs live", with: "start vs undone") }
          .filter { d in
            guard let k = KnownDifference.matching("undo " + kind, d) else { return true }
            seen.insert(k.id)
            return false
          }
        if let first = back.first { throw SpecIssue("\(edit), then undone: \(first)") }
      }
      return true
    }
    // The list must stay true: a difference that no longer shows up is struck off it. A
    // difference that needs a rarer draw than this run makes is marked `rare` and only
    // checked by the survey.
    for k in KnownDifference.all where !seen.contains(k.id) && k.layer == .written && !k.rare {
      Issue.record("Known difference no longer seen, remove it from KnownDifference.all: \(k.id)")
    }
  }
}

/// Where the mock and the live store are known to part ways, with what each does. Each
/// is a product question, not settled here; the checks skip exactly these and fail on
/// anything else. Strike one off when the stores are made to agree.
struct KnownDifference {
  enum Layer { case written, patched }
  let edit: String
  let field: String
  let note: String
  var layer: Layer = .written
  /// Shows only on a narrow draw (a merchant with several payments, a past due date).
  var rare = false
  var id: String { "\(edit) → \(field)" }

  static func kind(_ e: LedgerEdit) -> String { String(String(describing: e).prefix { $0 != "(" }) }

  static func matching(_ edit: String, _ difference: String) -> KnownDifference? {
    let path = String(difference.prefix { $0 != ":" })
      .replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
    return all.first { ($0.edit == edit || $0.edit == "*") && path.hasSuffix($0.field) }
  }

  // Notes say "live bug" where the live app looks wrong, "mock lags" where the mock is
  // behind the live app, and "decide" where it is a product choice.
  static let all: [KnownDifference] = [
    .init(edit: "*", field: ".categorizedAt",
          note: "decide: when a payment's filing time is set, kept or cleared differs on many edits (live stamps a refile now, clears it on review, keeps it on undo)"),
    // Undo
    .init(edit: "undo archive", field: ".archived",
          note: "live bug: undoing a restore (archive false) leaves the payment restored"),
    .init(edit: "undo archive", field: ".ruled", note: "follows from undo archive → archived"),
    .init(edit: "undo archive", field: ".reachable", note: "follows from undo archive → archived"),
    .init(edit: "undo archive", field: "bills.value.amount.minor", note: "follows from undo archive → archived (the payment still counts for its bill)", rare: true),
    .init(edit: "undo archive", field: "bills.value.notices", note: "follows from undo archive → archived", rare: true),
    .init(edit: "undo archive", field: "bills.value.priceChangeFrom", note: "follows from undo archive → archived", rare: true),
    .init(edit: "undo markTransfer", field: ".categorySource.some",
          note: "live bug: undoing a transfer brings the payment back as filed by you, not by its rule"),
    .init(edit: "undo markTransfer", field: ".ruleID", note: "follows from undo markTransfer → categorySource", rare: true),
    .init(edit: "undo markTransfer", field: ".ruled", note: "follows from undo markTransfer → categorySource"),
    // Rules
    .init(edit: "stopRule", field: ".categorySource.some",
          note: "live bug: payments the stopped rule filed say they were filed by a rule with a blank pattern"),
    .init(edit: "setRuleEnabled", field: ".needsReview",
          note: "decide: turning a rule off sends its payments back to review on live, the mock leaves them filed"),
    .init(edit: "setRuleEnabled", field: ".categorySource.some", note: "follows from setRuleEnabled → needsReview (live says filed by you)"),
    .init(edit: "setRuleEnabled", field: ".ruleID", note: "follows from setRuleEnabled → needsReview"),
    .init(edit: "setRuleEnabled", field: ".ruled", note: "follows from setRuleEnabled → needsReview"),
    // Splits
    .init(edit: "split", field: ".needsReview", note: "decide: a split payment goes back to review on live, not on the mock"),
    .init(edit: "split", field: ".categoryID", note: "live keeps no single category on a split payment; the mock keeps the first line's"),
    .init(edit: "split", field: ".categoryID.some", note: "as split → categoryID"),
    .init(edit: "*", field: "plan.value.incomeReceivedByMonth.minor",
          note: "live bug?: money out filed as salary (whole or split) counts as negative income received on live; the mock ignores it", rare: true),
    // Merchants and categories
    .init(edit: "renameMerchant", field: ".merchant",
          note: "decide: the mock renames every payment of the merchant, live renames the one", rare: true),
    .init(edit: "editCategory", field: "only the mock refuses",
          note: "live bug?: live lets you rename a category to another category's name, the mock refuses", layer: .patched),
    .init(edit: "editCategory", field: ".name", note: "follows from editCategory → only the mock refuses", layer: .patched),
    .init(edit: "editCategory", field: "bills.value.kind",
          note: "mock lags: renaming the salary category renames the income bill on live only"),
    .init(edit: "archiveCategory", field: ".ruleID",
          note: "decide: moving a category's payments drops their rule on live, keeps it on the mock"),
    .init(edit: "archiveCategory", field: ".merchant",
          note: "live bug?: a payment moved off a bill's category shows its raw bank name (Spotify P2F3A1)"),
    // Plan
    .init(edit: "undo setBudget", field: "plan.value.zeroSet",
          note: "live bug: undoing a budget of 0 leaves the category marked as deliberately zero"),
    .init(edit: "setBudget", field: "plan.value.budgets.minor",
          note: "decide: live carries a new budget into later months, the mock sets that month only"),
    .init(edit: "setBudget", field: "plan.value.budgets",
          note: "decide: a budget of 0 is stored on the mock and removed on live"),
    .init(edit: "archiveCategory", field: "plan.value.incomeByMonth.minor",
          note: "live bug?: moving spending into the salary category counts it as negative income on live", rare: true),
    .init(edit: "split", field: "plan.value.incomeByMonth.minor",
          note: "live bug?: a split line of money out filed as salary counts as negative income on live", rare: true),
    // Currency
    .init(edit: "changeCurrency", field: "bills.value.amount.minor",
          note: "mock lags: a bill's payment changed to another currency moves the bill to its home amount on live"),
    .init(edit: "changeCurrency", field: "bills.value.payments.amount.some.minor", note: "follows from changeCurrency → bill amount"),
    .init(edit: "changeCurrency", field: "bills.value.priceChangeFrom", note: "follows from changeCurrency → bill amount (live notices a price change)"),
    .init(edit: "changeCurrency", field: "bills.value.notices", note: "follows from changeCurrency → bill amount (live notices a price change)"),
    // Projects
    .init(edit: "removeProject", field: ".projectID",
          note: "live bug?: payments keep the id of a removed project once reloaded; the mock clears it"),
    // Bills. The mock's bill lifecycle is simpler than the live one's in many places.
    .init(edit: "addBill", field: "bills.value.nextDue.month",
          note: "decide: a bill added with a first due in the past keeps that due on the mock, live moves it to the next one", rare: true),
    .init(edit: "addBill", field: "bills.value.nextDue.day", note: "as addBill → nextDue.month", rare: true),
    .init(edit: "addBill", field: "bills.value.nextDue.year", note: "as addBill → nextDue.month", rare: true),
    .init(edit: "addBill", field: "bills.value.trackingSince.some.month", note: "as addBill → nextDue.month", rare: true),
    .init(edit: "addBill", field: "bills.value.trackingSince.some.day", note: "as addBill → nextDue.month", rare: true),
    .init(edit: "addBill", field: "bills.value.history", note: "as addBill → nextDue.month", rare: true),
    .init(edit: "addBill", field: "bills.value.payments", note: "as addBill → nextDue.month", rare: true),
    .init(edit: "addBill", field: ".detailOverride",
          note: "mock lags: a payment linked to a new bill reads \"monthly bill\" on live", rare: true),
    .init(edit: "addBill", field: "bills.value.payments.amount.some.minor",
          note: "mock lags: a foreign payment linked to a new bill counts in home money on live, at its own amount on the mock", rare: true),
    .init(edit: "addBill", field: "bills.value.payments.amount.some.currency", note: "as addBill → payments amount", rare: true),
    .init(edit: "addBill", field: "bills.value.amount.minor", note: "as addBill → payments amount (live notices a price change)", rare: true),
    .init(edit: "addBill", field: "bills.value.notices", note: "as addBill → payments amount", rare: true),
    .init(edit: "addBill", field: "bills.value.priceChangeFrom", note: "as addBill → payments amount", rare: true),
    .init(edit: "undo addBill", field: "bills.value",
          note: "decide: undoing an added bill leaves it on live as a dismissed bill; the mock removes it"),
    .init(edit: "deleteBill", field: "bills.value.amount.minor",
          note: "decide: deleting a bill on live unlinks its payments and drops its notices; the mock keeps them"),
    .init(edit: "deleteBill", field: "bills.value.notices", note: "as deleteBill → amount"),
    .init(edit: "deleteBill", field: "bills.value.priceChangeFrom", note: "as deleteBill → amount"),
    .init(edit: "deleteBill", field: ".billID", note: "as deleteBill → amount"),
    .init(edit: "deleteBill", field: ".detailOverride", note: "as deleteBill → amount"),
    .init(edit: "editBillAmount", field: "bills.value.nextAmount",
          note: "decide: live schedules an amount change from a later due where the mock changes it at once"),
    .init(edit: "editBillAmount", field: "bills.value.nextAmountFrom", note: "as editBillAmount → nextAmount"),
    .init(edit: "editBillAmount", field: "bills.value.amount.minor", note: "as editBillAmount → nextAmount"),
    .init(edit: "editBillAmount", field: "bills.value.priceChangeFrom", note: "as editBillAmount → nextAmount"),
    .init(edit: "editBillAmount", field: "bills.value.notices", note: "as editBillAmount → nextAmount"),
    .init(edit: "editIncome", field: "bills.value.endedOn",
          note: "decide: turning income off ends the income bill on the mock; live keeps it and stops expecting it"),
    .init(edit: "editIncome", field: "plan.value.incomeByMonth", note: "as editIncome → endedOn"),
    .init(edit: "editIncome", field: "plan.value.incomeExpectedByMonth", note: "as editIncome → endedOn"),
    .init(edit: "editIncome", field: "plan.value.incomeExpectedByMonth.minor", note: "as editIncome → endedOn"),
    .init(edit: "editIncome", field: "plan.value.payday",
          note: "decide: income turned off keeps its payday on live; the mock takes the new one"),
    .init(edit: "editIncome", field: "plan.value.paydayLastWorkingDay", note: "as editIncome → payday"),
    .init(edit: "endBill", field: "bills.value.nextDue.month",
          note: "decide: ending a bill moves its next due on past the last payment on the mock, live leaves it"),
    .init(edit: "stopTrackingBill", field: "bills.value.nextDue.month", note: "as endBill → nextDue"),
    .init(edit: "linkBillPayments", field: "bills.value.amount.minor",
          note: "mock lags: linking a payment of another amount notices a price change on live", rare: true),
    .init(edit: "linkBillPayments", field: "bills.value.priceChangeFrom", note: "as linkBillPayments → amount", rare: true),
    .init(edit: "linkBillPayments", field: "bills.value.notices", note: "as linkBillPayments → amount", rare: true),
    .init(edit: "linkBillPayments", field: "bills.value.history",
          note: "decide: the mock adds a linked payment's day to the bill's history twice in some cases; live once", rare: true),
    .init(edit: "linkBillPayments", field: "bills.value.trackingSince.some.month",
          note: "decide: linking an older payment moves the bill's tracking start back on live, not on the mock", rare: true),
    .init(edit: "linkBillPayments", field: ".detailOverride",
          note: "mock lags: a payment linked to a bill reads \"monthly bill\" on live"),
    .init(edit: "markBillPaid", field: "bills.value.payments.amount",
          note: "decide: a bill marked paid by hand records no amount on live; the mock records the bill's"),
    .init(edit: "markBillPaid", field: "bills.value.amount.minor",
          note: "decide: marking paid clears a pending price change on live, the mock keeps it"),
    .init(edit: "markBillPaid", field: "bills.value.priceChangeFrom", note: "as markBillPaid → amount"),
    .init(edit: "pauseBill", field: "bills.value.nextDue.month",
          note: "decide: pausing moves the next due past the pause on live; the mock leaves it"),
    .init(edit: "pauseBill", field: "bills.value.nextDue.year", note: "as pauseBill → nextDue"),
    .init(edit: "pauseBill", field: "bills.value.nextDue.day", note: "as pauseBill → nextDue", rare: true),
  ]
}

struct SpecIssue: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}

extension Result {
  var isSuccess: Bool { if case .success = self { true } else { false } }
}
