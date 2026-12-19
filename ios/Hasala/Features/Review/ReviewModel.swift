import HasalaDesign
import HasalaModels
import Observation
import SwiftUI

struct ReviewPick: Identifiable, Hashable {
  let card: ReviewCardModel
  let choice: ReviewChoice
  var id: String { card.id + "." + choice.rawValue }
}

@MainActor
protocol ReviewDeckModel: AnyObject, Observable {
  var cards: [ReviewCardModel] { get }
  var position: Int { get }
  var total: Int { get }
  var sorted: [SortedLine] { get }
  var hidden: Bool { get }
  var needOnRight: Bool { get }
  var picking: ReviewPick? { get set }
  var holding: TxnID? { get set }
  var celebrated: Bool { get set }
  var periodTitle: String { get }
  var isThisMonth: Bool { get }
  var elsewhere: ReviewElsewhere? { get }
  var repeatAnswers: ReviewRepeatAnswers { get }
  func keepText(_ card: TxnID)
  func periodChanged()
  func showElsewhere()
  func options(for choice: ReviewChoice, card: TxnID) -> [CategoryOption]
  /// The same options, most used first, with the card's suggestion ahead of them when it is one of them.
  func ranked(for choice: ReviewChoice, card: TxnID) -> [CategoryOption]
  func projects(for card: TxnID) -> [ProjectChoice]
  func pick(_ card: TxnID, _ choice: ReviewChoice)
  @discardableResult func sort(_ card: TxnID, into category: CategoryID, alwaysUse: Bool, project: ProjectID?) -> Bool
  func newCategory(for choice: ReviewChoice, card: TxnID) -> CountsAsOption?
  func newCategoryRefusal(_ card: TxnID, _ choice: ReviewChoice, name: String, glyph: Glyph) -> String?
  @discardableResult func createAndSort(
    _ card: TxnID, _ choice: ReviewChoice, name: String, glyph: Glyph, alwaysUse: Bool, project: ProjectID?
  ) -> Bool
  @discardableResult func useSuggestion(_ card: TxnID, shown: CategoryID?, project: ProjectID?) -> Bool
  func skip(_ card: TxnID)
  @discardableResult func resolveCopy(_ card: TxnID, merge: Bool) -> Bool
  @discardableResult func resolveSamePurchase(_ card: TxnID, same: Bool) -> Bool
  @discardableResult func archive(_ card: TxnID) -> Bool
  func seeActivity()
  /// Cards that wait in the period and are not in this deck: they arrived after it was dealt.
  var waiting: Int { get }
  func dealAgain()
  var skipped: Int { get }
  var reached: Int { get }
  func reach(_ card: TxnID) -> Int
  var canUndoLast: Bool { get }
  func undoLast()
}

@MainActor
@Observable
final class ReviewViewModel: ReviewDeckModel {
  private let app: AppModel
  private var sortedIDs: [TxnID] = []
  private var learned: Set<TxnID> = []
  private var ruleOffered: Set<MerchantGroupRef> = []
  private var reachTally = ReviewReachTally()
  private var lastUndo: (card: TxnID, tokens: [UndoToken])?
  private var order: [TxnID]
  private(set) var total: Int
  private var window: ReviewWindow
  var picking: ReviewPick?
  var holding: TxnID?
  var celebrated = false
  @ObservationIgnored private var shown: TxnID?
  @ObservationIgnored private var memo = Memo<CardsKey, [ReviewCardModel]>()

  private struct CardsKey: Equatable {
    let revision: Int
    let window: ReviewWindow
    let held: TxnID?
    let today: LocalDate
  }

  init(app: AppModel, start: TxnID? = nil) {
    self.app = app
    let window = app.reviewWindow
    self.window = window
    let queue = ReviewEngine.queue(app.store.state, in: window, order: app.reviewOrder).map(\.id)
    total = queue.count
    order = ReviewEngine.order(queue, startingAt: start)
  }

  var cards: [ReviewCardModel] {
    let held = picking?.card.id ?? holding
    return memo.value(for: CardsKey(revision: app.store.revision, window: window, held: held, today: app.store.now.date)) {
      let s = app.store.state
      let out = Self.steady(order, waiting: ReviewEngine.queue(s, in: window), held: held, shown: shown, s, today: app.store.now.date)
      if let top = out.first?.id { shown = top }
      return out
    }
  }

  nonisolated static func steady(
    _ order: [TxnID], waiting: [Txn], held: TxnID?, shown: TxnID?, _ s: LedgerState, today: LocalDate? = nil
  ) -> [ReviewCardModel] {
    let open = Dictionary(waiting.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var out = order.compactMap { id in (open[id] ?? (id == shown ? s.txn(id) : nil)).map { ReviewEngine.card($0, s, today: today) } }
    guard let held, order.contains(held), let t = s.txn(held) else { return out }
    out.removeAll { $0.id == held }
    out.insert(ReviewEngine.card(t, s, today: today), at: 0)
    return out
  }

  var position: Int {
    guard let top = cards.first, let i = order.firstIndex(of: top.id) else { return total }
    return i + 1
  }

  var periodTitle: String { app.period.title }
  var isThisMonth: Bool { app.period == .month(app.store.now.date.yearMonth) }
  var elsewhere: ReviewElsewhere? { app.reviewElsewhere }
  var repeatAnswers: ReviewRepeatAnswers { app.repeatAnswers }

  func keepText(_ card: TxnID) { app.repeatAnswers.keep(card) }

  func periodChanged() {
    restart()
  }

  func showElsewhere() {
    guard let elsewhere else { return }
    app.period = elsewhere.widened
    restart()
  }

  private func restart() {
    let top = cards.first?.id
    window = app.reviewWindow
    let queue = ReviewEngine.queue(app.store.state, in: window, order: app.reviewOrder).map(\.id)
    total = queue.count
    order = ReviewEngine.order(queue, startingAt: top)
    shown = nil
    memo = Memo()
  }

  var hidden: Bool { app.amountsHidden }
  var needOnRight: Bool { app.store.state.prefs.swipeNeedOnRight }

  func projects(for card: TxnID) -> [ProjectChoice] {
    let s = app.store.state
    guard let date = s.txn(card)?.postedAt.date else { return [] }
    return ReviewEngine.projectChoices(s, on: date)
  }

  var sorted: [SortedLine] {
    let s = app.store.state
    return sortedIDs.compactMap { id in
      guard let t = s.txn(id), !t.inReview, let c = s.category(t.categoryID) else { return nil }
      return ReviewEngine.sortedLine(t, into: c, learnedRule: learned.contains(id))
    }
  }

  func options(for choice: ReviewChoice, card: TxnID) -> [CategoryOption] {
    let s = app.store.state
    return ReviewEngine.options(for: choice, s, txn: s.txn(card))
  }

  func ranked(for choice: ReviewChoice, card: TxnID) -> [CategoryOption] {
    let s = app.store.state
    let t = s.txn(card)
    return ReviewEngine.ranked(ReviewEngine.options(for: choice, s, txn: t), s, first: t.flatMap { ReviewEngine.suggestion($0, s)?.id })
  }

  func pick(_ card: TxnID, _ choice: ReviewChoice) {
    guard let c = cards.first(where: { $0.id == card }) ?? app.store.state.txn(card).map({ ReviewEngine.card($0, app.store.state, today: app.store.now.date) })
    else { return }
    picking = ReviewPick(card: c, choice: choice)
  }

  @discardableResult
  func sort(_ card: TxnID, into category: CategoryID, alwaysUse: Bool, project: ProjectID?) -> Bool {
    let settle = settling(card)
    let name = app.store.state.category(category)?.name
    let others = alwaysUse ? reachable(card, outside: category) : []
    guard app.perform(settle + [.categorize(card, category, learnRule: alwaysUse, project: project)],
                      title: Self.keptBothTitle(keptBoth: keepsBoth(card, settle), category: name, alwaysUse: alwaysUse))
    else {
      return false
    }
    let s = app.store.state
    reachTally.record(card, into: category, others: others.filter { s.txn($0)?.categoryID == category })
    filed(card, learnedRule: alwaysUse)
    return true
  }

  nonisolated static func keptBothTitle(keptBoth: Bool, category: String?, alwaysUse: Bool) -> String? {
    guard keptBoth, !alwaysUse, let category else { return nil }
    return "Kept both, sorted into \(category)"
  }

  func reach(_ card: TxnID) -> Int {
    let s = app.store.state
    guard let ref = s.txn(card)?.groupRef else { return 0 }
    return s.txns.filter { $0.ruled && $0.groupRef == ref && $0.id != card }.count
  }

  private func reachable(_ card: TxnID, outside category: CategoryID?) -> [TxnID] {
    let s = app.store.state
    guard let ref = s.txn(card)?.groupRef else { return [] }
    return s.txns.filter { $0.ruled && $0.groupRef == ref && $0.id != card && $0.categoryID != category }.map(\.id)
  }

  var reached: Int { reachTally.count(app.store.state) }

  var skipped: Int {
    let s = app.store.state
    return s.txns.filter { $0.inReview && window.contains($0.postedAt.date) && s.skippedReview.contains($0.id) }.count
  }

  var canUndoLast: Bool {
    guard let last = lastUndo, app.store.state.txn(last.card)?.inReview == false else { return false }
    let check = app.store as? UndoAvailability
    return last.tokens.allSatisfy { check?.canUndo($0) != false }
  }

  func undoLast() {
    guard canUndoLast, let last = lastUndo else { return }
    lastUndo = nil
    if app.toast?.undo == last.tokens.first { app.dismissToast() }
    for token in last.tokens { app.store.undo(token) }
    sortedIDs.removeAll { $0 == last.card }
    shown = nil
    memo = Memo()
  }

  private func remember(_ card: TxnID) {
    guard let toast = app.toast, let undo = toast.undo else {
      lastUndo = nil
      return
    }
    lastUndo = (card, [undo] + toast.earlier)
  }

  func newCategory(for choice: ReviewChoice, card: TxnID) -> CountsAsOption? {
    let s = app.store.state
    guard CategoriesEngine.activeCustomCount(s) < CategoryLimits.maxActiveCustom else { return nil }
    return Self.parentOffer(for: choice, card: card, s)
  }

  private static func parentOffer(for choice: ReviewChoice, card: TxnID, _ s: LedgerState) -> CountsAsOption? {
    guard let bucket = choice.bucket, s.txn(card)?.direction == .out else { return nil }
    return CategoriesEngine.countsAsOptions(s, keeping: []).first { $0.bucket == bucket }
  }

  func newCategoryRefusal(_ card: TxnID, _ choice: ReviewChoice, name: String, glyph: Glyph) -> String? {
    guard case .failure(let error) = newCategoryEdit(card, choice, name: name, glyph: glyph, alwaysUse: false, project: nil)
    else { return nil }
    return AppModel.message(for: error)
  }

  @discardableResult
  func createAndSort(
    _ card: TxnID, _ choice: ReviewChoice, name: String, glyph: Glyph, alwaysUse: Bool, project: ProjectID?
  ) -> Bool {
    switch newCategoryEdit(card, choice, name: name, glyph: glyph, alwaysUse: alwaysUse, project: project) {
    case .failure(let error):
      app.say(AppModel.message(for: error), icon: .info)
      return false
    case .success(let edit):
      let settle = settling(card)
      guard app.perform(settle + [edit], title: Self.keptBothTitle(keptBoth: keepsBoth(card, settle), category: name, alwaysUse: alwaysUse))
      else { return false }
      filed(card, learnedRule: alwaysUse)
      return true
    }
  }

  private func newCategoryEdit(
    _ card: TxnID, _ choice: ReviewChoice, name: String, glyph: Glyph, alwaysUse: Bool, project: ProjectID?
  ) -> Result<LedgerEdit, ActionError> {
    let s = app.store.state
    guard s.txn(card) != nil else { return .failure(.notFound) }
    guard let parent = Self.parentOffer(for: choice, card: card, s)?.parent else {
      return .failure(.refused(CategoryLimits.cannotAdd))
    }
    let edit = LedgerEdit.addCategoryAndSort(
      CategoryDraft(name: name, glyph: glyph, parent: parent), card, alwaysUse: alwaysUse, project: project)
    do {
      if let why = try app.store.categoryRefusal(edit) { return .failure(.refused(why)) }
    } catch {
      return .failure(error)
    }
    return .success(edit)
  }

  private func settling(_ card: TxnID) -> [LedgerEdit] {
    let t = app.store.state.txn(card)
    var edits: [LedgerEdit] = []
    if t?.isHeldCopy == true { edits.append(.resolveCopy(card, merge: false)) }
    if t?.samePurchase != nil { edits.append(.resolveSamePurchase(card, same: false)) }
    return edits
  }

  private func keepsBoth(_ card: TxnID, _ settling: [LedgerEdit]) -> Bool {
    !settling.isEmpty || app.store.state.txn(card)?.activeReviewReason == .mayRepeat
  }

  private func filed(_ card: TxnID, learnedRule: Bool) {
    remember(card)
    follow(card)
    passed(card)
    record(card, learnedRule: learnedRule)
    if !learnedRule { offerRule(after: card) }
  }

  /// Filing a merchant into the category an earlier payment of theirs went to, by hand both
  /// times, offers the rule once. The offer takes the toast's place; nothing is learned unasked.
  private func offerRule(after card: TxnID) {
    let s = app.store.state
    guard let t = s.txn(card), t.canAlwaysUse, !t.ruled, let ref = t.groupRef, let category = t.categoryID,
          !ruleOffered.contains(ref), let name = s.category(category)?.name,
          Self.filedBefore(t, s)
    else { return }
    ruleOffered.insert(ref)
    app.ask("Always use \(name) for \(Bidi.isolate(t.title))?", action: "Always") { [weak self] in
      self?.learnRule(card, category)
    }
  }

  nonisolated static func filedBefore(_ t: Txn, _ s: LedgerState) -> Bool {
    guard let ref = t.groupRef, let category = t.categoryID else { return false }
    return s.txns.contains { $0.id != t.id && $0.groupRef == ref && !$0.inReview && !$0.ruled && $0.categoryID == category }
  }

  private func learnRule(_ card: TxnID, _ category: CategoryID) {
    let s = app.store.state
    guard let t = s.txn(card), !t.inReview, t.categoryID == category else { return }
    let others = reachable(card, outside: category)
    guard app.perform([.categorize(card, category, learnRule: true, project: t.projectID)], title: "Rule saved for \(Bidi.isolate(t.title))")
    else { return }
    let now = app.store.state
    reachTally.record(card, into: category, others: others.filter { now.txn($0)?.categoryID == category })
    remember(card)
    if sortedIDs.contains(card) { learned.insert(card) }
  }

  @discardableResult
  func useSuggestion(_ card: TxnID, shown: CategoryID?, project: ProjectID?) -> Bool {
    let s = app.store.state
    guard let t = s.txn(card), let c = ReviewEngine.suggestion(t, s)?.id, shown == nil || shown == c else { return false }
    guard app.perform(.categorize(card, c, learnRule: false, project: project)) else { return false }
    filed(card, learnedRule: false)
    return true
  }

  private func follow(_ card: TxnID) {
    let s = app.store.state
    guard let ref = s.txn(card)?.groupRef else { return }
    let next = Self.following(order, after: card, ref: ref, waiting: ReviewEngine.queue(s, in: window))
    guard next != order else { return }
    order = next
    memo = Memo()
  }

  nonisolated static func following(_ order: [TxnID], after card: TxnID, ref: MerchantGroupRef, waiting: [Txn]) -> [TxnID] {
    guard let i = order.firstIndex(of: card) else { return order }
    let same = Set(waiting.filter { $0.groupRef == ref && $0.id != card }.map(\.id))
    let rest = order[(i + 1)...]
    let next = rest.filter { same.contains($0) }
    guard !next.isEmpty else { return order }
    return Array(order[...i]) + next + rest.filter { !same.contains($0) }
  }

  func skip(_ card: TxnID) { passed(card, app.perform(.skipReview(card))) }

  @discardableResult
  func resolveCopy(_ card: TxnID, merge: Bool) -> Bool { passed(card, app.perform(.resolveCopy(card, merge: merge))) }

  @discardableResult
  func resolveSamePurchase(_ card: TxnID, same: Bool) -> Bool {
    passed(card, app.perform(.resolveSamePurchase(card, same: same)))
  }

  @discardableResult
  func archive(_ card: TxnID) -> Bool { passed(card, app.perform(.archive(card, true))) }

  func seeActivity() { app.tab = .activity }

  var waiting: Int {
    let dealt = Set(order)
    return ReviewEngine.queue(app.store.state, in: window).filter { !dealt.contains($0.id) }.count
  }

  func dealAgain() { restart() }

  /// An empty deck that sorted nothing takes the cards that arrived since, so the empty
  /// state never sits over a waiting queue. A deck in use keeps the cards it opened with.
  func refill() {
    guard cards.isEmpty, sortedIDs.isEmpty, picking == nil, waiting > 0 else { return }
    restart()
  }

  @discardableResult
  private func passed(_ card: TxnID, _ done: Bool = true) -> Bool {
    if done, shown == card {
      shown = nil
      memo = Memo()
    }
    return done
  }

  private func record(_ id: TxnID, learnedRule: Bool) {
    sortedIDs.removeAll { $0 == id }
    sortedIDs.append(id)
    if learnedRule { learned.insert(id) } else { learned.remove(id) }
  }
}

extension ReviewDeckModel {
  @discardableResult func useSuggestion(_ card: TxnID) -> Bool { useSuggestion(card, shown: nil, project: nil) }
  @discardableResult func useSuggestion(_ card: TxnID, shown: CategoryID?) -> Bool {
    useSuggestion(card, shown: shown, project: nil)
  }

  func filedAnnouncement(_ filedAs: String) -> String {
    let next = cards.isEmpty ? "All caught up." : "\(position) of \(total)."
    return "Filed as \(filedAs). \(next)"
  }
}

extension ReviewRequest {
  @MainActor
  func session(for app: AppModel) -> ReviewViewModel {
    switch self {
    case .review(let start):
      return ReviewViewModel(app: app, start: start)
    #if HASALA_MOCKS
      case .scriptedReview(let start, let script):
        let deck = ReviewViewModel(app: app, start: start)
        script.run(on: deck)
        return deck
    #endif
    }
  }
}

#if HASALA_MOCKS
  final class ReviewScript: Hashable {
    private var steps: (@MainActor (ReviewViewModel) -> Void)?

    init(_ steps: @escaping @MainActor (ReviewViewModel) -> Void) { self.steps = steps }

    @MainActor
    func run(on deck: ReviewViewModel) {
      let steps = steps
      self.steps = nil
      steps?(deck)
    }

    static func == (a: ReviewScript, b: ReviewScript) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
  }
#endif

extension ReviewChoice {
  func label(isIncome: Bool) -> String {
    isIncome && self == .transfer ? "Income or transfer" : label
  }

  func sheetTitle(isIncome: Bool) -> String {
    isIncome && self == .transfer ? "Money in · which one?" : "\(label) · which one?"
  }
}

enum SuggestionSource {
  static func spoken(_ name: String, _ suggestedBy: String?) -> String {
    let source = chip(suggestedBy)
    return source == "Suggested" ? "\(name), suggested" : "\(name), suggested, \(source)"
  }

  static func chip(_ suggestedBy: String?) -> String {
    guard let by = suggestedBy else { return "Suggested" }
    if by == CategorySource.lastPickLabel { return "Your last pick" }
    if by.contains("Cloudflare") { return "Cloudflare AI" }
    if by.contains("this iPhone") { return "On this iPhone" }
    return "Suggested"
  }
}

enum ReviewDone {
  static func title(skipped: Int) -> String { skipped > 0 ? "Done for now" : "All caught up" }

  static func skippedLine(_ n: Int) -> String? {
    n > 0 ? "\(MoneyFormat.count(n)) skipped, back tomorrow" : nil
  }

  static func reachLine(_ n: Int) -> String? {
    guard n > 0 else { return nil }
    return "New rules also sorted \(MoneyFormat.count(n)) other transaction\(n == 1 ? "" : "s")."
  }

  static func reachNote(_ n: Int) -> String? {
    guard n > 0 else { return nil }
    return "Also applies to \(MoneyFormat.count(n)) other transaction\(n == 1 ? "" : "s"), in every month."
  }
}
