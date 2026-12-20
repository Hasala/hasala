import HasalaModels
import HasalaSpec

/// What the Review deck is supposed to do, written as a few lines of plain state.
///
/// This is the specification: it knows nothing of the ledger, the engines or the view model.
/// `DeckRefinementTests` runs every short sequence of actions on this and on the real deck and
/// requires that they agree, so a rule that lives only in the app (or only here) fails there.
struct DeckSpec: Spec {
  struct Card: Hashable {
    let id: TxnID
    /// Payments to one merchant share a group; filing one brings the others up next.
    let group: String
    var suggestion: CategoryID?
  }

  enum Fate: Hashable {
    case waiting
    case skipped
    case archived
    case filed(CategoryID)
  }

  enum Action: Hashable, CustomStringConvertible {
    /// Swipe or drop: the top card goes into this category.
    case sort(CategoryID)
    /// The Use button: the top card goes into its suggestion.
    case use
    case skip
    case archive
    /// Take back the last card filed in this deck.
    case undo

    var description: String {
      switch self {
      case .sort(let c): "sort(\(c))"
      case .use: "use"
      case .skip: "skip"
      case .archive: "archive"
      case .undo: "undo"
      }
    }
  }

  /// The categories a sort may pick in a check. Two are enough to tell filings apart.
  let categories: [CategoryID]
  private(set) var cards: [TxnID: Card]
  /// The deal. Cards never leave it; a card that is no longer waiting is simply passed over.
  private(set) var order: [TxnID]
  private(set) var fate: [TxnID: Fate]
  /// Cards filed by hand in this deck, oldest first: the done screen's list.
  private(set) var filed: [TxnID] = []
  private(set) var lastFiled: TxnID?
  /// What the merchant's cards suggested before the last filing, for undo to put back.
  private var suggestionsBefore: [TxnID: CategoryID?] = [:]

  init(deal: [Card], categories: [CategoryID] = ["groceries", "shopping"]) {
    self.categories = categories
    cards = Dictionary(uniqueKeysWithValues: deal.map { ($0.id, $0) })
    order = deal.map(\.id)
    fate = Dictionary(uniqueKeysWithValues: deal.map { ($0.id, .waiting) })
  }

  var actions: [Action] { categories.map { .sort($0) } + [.use, .skip, .archive, .undo] }

  var remaining: [TxnID] { order.filter { fate[$0] == .waiting } }
  var top: TxnID? { remaining.first }
  var total: Int { order.count }
  /// One-based place of the top card in the deal; past the end when nothing waits.
  var position: Int { top.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? total }
  var canUndo: Bool {
    guard let lastFiled, case .filed = fate[lastFiled] else { return false }
    return true
  }

  /// Applies the action. Returns false, changing nothing, when the action is not on offer.
  @discardableResult
  mutating func apply(_ action: Action) -> Bool {
    switch action {
    case .undo:
      guard canUndo, let card = lastFiled else { return false }
      fate[card] = .waiting
      filed.removeAll { $0 == card }
      lastFiled = nil
      for (id, suggestion) in suggestionsBefore { cards[id]?.suggestion = suggestion }
      suggestionsBefore = [:]
      return true
    case .sort(let category):
      guard let card = top else { return false }
      file(card, into: category)
      return true
    case .use:
      guard let card = top, let suggestion = cards[card]?.suggestion else { return false }
      file(card, into: suggestion)
      return true
    case .skip:
      guard let card = top else { return false }
      fate[card] = .skipped
      return true
    case .archive:
      guard let card = top else { return false }
      fate[card] = .archived
      return true
    }
  }

  private mutating func file(_ card: TxnID, into category: CategoryID) {
    fate[card] = .filed(category)
    filed.removeAll { $0 == card }
    filed.append(card)
    lastFiled = card
    rememberThePick(of: card, category)
    bringUpTheSameMerchant(after: card)
  }

  /// "Your last pick": the merchant's other waiting cards now suggest what this one was filed as.
  private mutating func rememberThePick(of card: TxnID, _ category: CategoryID) {
    suggestionsBefore = [:]
    guard let group = cards[card]?.group else { return }
    for id in order where id != card && cards[id]?.group == group && fate[id] == .waiting {
      suggestionsBefore[id] = cards[id]?.suggestion
      cards[id]?.suggestion = category
    }
  }

  /// The merchant's other waiting cards come next, in the order they already had.
  private mutating func bringUpTheSameMerchant(after card: TxnID) {
    guard let i = order.firstIndex(of: card), let group = cards[card]?.group else { return }
    let rest = order[(i + 1)...]
    let same = rest.filter { cards[$0]?.group == group && fate[$0] == .waiting }
    guard !same.isEmpty else { return }
    order = Array(order[...i]) + same + rest.filter { !same.contains($0) }
  }
}
