import Foundation
import HasalaMocks
import HasalaModels
import Testing

@testable import Hasala

/// The real deck (view model, engines and ledger) against `DeckSpec`, on every sequence of
/// actions up to a bound. Bounded, so not a proof; exhaustive within the bound, so not a sample.
@MainActor
@Suite("Review deck · refines its spec")
struct DeckRefinementTests {
  /// Four waiting cards, two of them one merchant, so "the same merchant comes next" is in play.
  static var ledger: LedgerState {
    var s = MayaLedger.state
    s.txns.removeAll { ["atm", "transfer-in"].contains($0.id) }
    var again = s.txns.first { $0.id == "lulu" }!
    again.id = "lulu-2"
    again.amount = .aed(86_10)
    again.postedAt = LocalDateTime(2026, 10, 7, 20, 15)
    s.txns.append(again)
    s.txns.removeAll { $0.id == "apple" }
    return MockReach.refreshed(s)
  }

  static let alphabet: [DeckSpec.Action] = [.sort("groceries"), .sort("shopping"), .use, .skip, .archive, .undo]

  /// The real thing, driven by the spec's actions.
  struct Real {
    let app: AppModel
    let deck: ReviewViewModel
    let before: LedgerState
    let deal: Set<TxnID>

    init() {
      app = AppModel(store: InMemoryLedger(state: DeckRefinementTests.ledger))
      deck = ReviewViewModel(app: app)
      before = app.store.state
      deal = Set(deck.cards.map(\.id))
    }

    var spec: DeckSpec {
      let s = app.store.state
      return DeckSpec(deal: deck.cards.map { c in
        let t = s.txn(c.id)!
        return DeckSpec.Card(id: c.id, group: t.merchantGroup ?? c.id, suggestion: ReviewEngine.suggestion(t, s)?.id)
      })
    }

    func apply(_ action: DeckSpec.Action) -> Bool {
      if case .undo = action {
        guard deck.canUndoLast else { return false }
        deck.undoLast()
        return true
      }
      guard let top = deck.cards.first?.id else { return false }
      switch action {
      case .sort(let category): return deck.sort(top, into: category, alwaysUse: false, project: nil)
      case .use: return deck.useSuggestion(top)
      case .skip:
        deck.skip(top)
        return true
      case .archive: return deck.archive(top)
      case .undo: return false
      }
    }

    func fate(_ id: TxnID) -> DeckSpec.Fate? {
      let s = app.store.state
      guard let t = s.txn(id) else { return nil }
      if t.archived { return .archived }
      if t.inReview { return s.skippedReview.contains(id) ? .skipped : .waiting }
      return t.categoryID.map { .filed($0) }
    }
  }

  /// Every way the real deck can differ from the spec after the same actions, in words.
  static func differences(_ real: Real, _ spec: DeckSpec) -> [String] {
    var out: [String] = []
    if real.deck.cards.map(\.id) != spec.remaining { out.append("cards \(real.deck.cards.map(\.id)) ≠ \(spec.remaining)") }
    if real.deck.total != spec.total { out.append("total \(real.deck.total) ≠ \(spec.total)") }
    if real.deck.position != spec.position { out.append("position \(real.deck.position) ≠ \(spec.position)") }
    if real.deck.sorted.map(\.id) != spec.filed { out.append("done list \(real.deck.sorted.map(\.id)) ≠ \(spec.filed)") }
    if real.deck.canUndoLast != spec.canUndo { out.append("can undo \(real.deck.canUndoLast) ≠ \(spec.canUndo)") }
    for id in spec.order where real.fate(id) != spec.fate[id] {
      out.append("\(id) is \(String(describing: real.fate(id))), spec says \(String(describing: spec.fate[id]))")
    }
    return out
  }

  /// What must hold in every state, whatever the spec says: nothing is lost and no money moves.
  static func broken(_ real: Real) -> [String] {
    let (was, now) = (real.before, real.app.store.state)
    var out: [String] = []
    if now.txns.map(\.id) != was.txns.map(\.id) { out.append("a transaction came or went") }
    if now.txns.map(\.amount) != was.txns.map(\.amount) { out.append("an amount changed") }
    for (a, b) in zip(was.txns, now.txns) where !real.deal.contains(a.id) && a != b {
      // Cards outside the deal may only gain a last-pick hint from a filing next door.
      var b = b
      b.lastPick = a.lastPick
      if a != b { out.append("\(a.id), not in the deck, changed") }
    }
    return out
  }

  static func run(_ actions: [DeckSpec.Action]) -> (failure: String?, took: [Bool]) {
    let real = Real()
    var spec = real.spec
    var took: [Bool] = []
    for (i, action) in actions.enumerated() {
      let wanted = spec.apply(action)
      let did = real.apply(action)
      took.append(wanted)
      let trail = actions[...i].map(\.description).joined(separator: ", ")
      if wanted != did { return ("after [\(trail)]: the spec \(wanted ? "takes" : "refuses") \(action), the deck \(did ? "takes" : "refuses") it", took) }
      let wrong = differences(real, spec) + broken(real)
      if let first = wrong.first { return ("after [\(trail)]: \(first)" + (wrong.count > 1 ? " (+\(wrong.count - 1) more)" : ""), took) }
    }
    return (nil, took)
  }

  @Test func theDealMatchesBeforeAnythingHappens() {
    let real = Real()
    #expect(real.spec.remaining == ["steam", "dubai-taxi", "lulu", "lulu-2"])
    #expect(Self.differences(real, real.spec).isEmpty)
  }

  /// Every sequence of up to `depth` actions. A sequence is cut short at the first action the
  /// spec refuses (after checking the deck refuses it too), so no time goes on dead branches.
  /// Depth 5 runs in a few seconds; set HASALA_SPEC_DEPTH=6 (about 20,000 sequences, over a minute) for the deep run.
  @Test(arguments: [Int(ProcessInfo.processInfo.environment["HASALA_SPEC_DEPTH"] ?? "") ?? 5])
  func everyShortSequenceAgrees(depth: Int) {
    var failures: [String] = []
    var checked = 0
    var frontier: [[DeckSpec.Action]] = [[]]
    for _ in 0..<depth {
      var next: [[DeckSpec.Action]] = []
      for prefix in frontier {
        for action in Self.alphabet {
          let sequence = prefix + [action]
          let (failure, took) = Self.run(sequence)
          checked += 1
          if let failure {
            if failures.count < 5 { failures.append(failure) }
            continue
          }
          if took.last == true { next.append(sequence) }
        }
      }
      frontier = next
      if !failures.isEmpty { break }
    }
    #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    print("deck refinement: \(checked) sequences checked to depth \(depth)")
  }

  /// The deck always ends: with no undo, every action passes exactly one card.
  @Test func withoutUndoEveryActionPassesOneCard() {
    let real = Real()
    var left = real.deck.cards.count
    for action in [DeckSpec.Action.skip, .use, .sort("shopping"), .archive] {
      #expect(real.apply(action))
      left -= 1
      #expect(real.deck.cards.count == left)
    }
    #expect(real.deck.cards.isEmpty)
  }
}
