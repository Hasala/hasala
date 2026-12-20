import Foundation
import HasalaMocks
import HasalaModels
import HasalaSpec
import Testing

@testable import Hasala

/// The real deck (view model, engines and ledger) against `DeckSpec`.
@MainActor
@Suite("Review deck · refines its spec")
struct DeckRefinementTests {
  /// Four waiting cards, two of them one merchant, so "the same merchant comes next" is in play.
  static var ledger: LedgerState {
    var s = MayaLedger.state
    s.txns.removeAll { ["atm", "transfer-in", "apple"].contains($0.id) }
    var again = s.txns.first { $0.id == "lulu" }!
    again.id = "lulu-2"
    again.amount = .aed(86_10)
    again.postedAt = LocalDateTime(2026, 10, 7, 20, 15)
    s.txns.append(again)
    return MockReach.refreshed(s)
  }

  /// The real thing, driven by the spec's actions.
  final class Real {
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

    /// Every way the deck differs from the spec, plus what must hold whatever the spec
    /// says: nothing is lost, no amount moves, nothing outside the deal changes.
    func differences(from spec: DeckSpec) -> [String] {
      var out: [String] = []
      if deck.cards.map(\.id) != spec.remaining { out.append("cards \(deck.cards.map(\.id)) ≠ \(spec.remaining)") }
      if deck.total != spec.total { out.append("total \(deck.total) ≠ \(spec.total)") }
      if deck.position != spec.position { out.append("position \(deck.position) ≠ \(spec.position)") }
      if deck.sorted.map(\.id) != spec.filed { out.append("done list \(deck.sorted.map(\.id)) ≠ \(spec.filed)") }
      if deck.canUndoLast != spec.canUndo { out.append("can undo \(deck.canUndoLast) ≠ \(spec.canUndo)") }
      for id in spec.order where fate(id) != spec.fate[id] {
        out.append("\(id) is \(String(describing: fate(id))), spec says \(String(describing: spec.fate[id]))")
      }
      let now = app.store.state
      if now.txns.map(\.id) != before.txns.map(\.id) { out.append("a transaction came or went") }
      if now.txns.map(\.amount) != before.txns.map(\.amount) { out.append("an amount changed") }
      for (a, b) in zip(before.txns, now.txns) where !deal.contains(a.id) && a != b {
        // Cards outside the deal may only gain a last-pick hint from a filing next door.
        var b = b
        b.lastPick = a.lastPick
        if a != b { out.append("\(a.id), not in the deck, changed") }
      }
      return out
    }
  }

  static let twin = Twin<DeckSpec, Real>(
    make: { Real() },
    apply: { real, action in real.apply(action) },
    differences: { real, spec in real.differences(from: spec) })

  @Test func theDealMatchesBeforeAnythingHappens() {
    let real = Real()
    #expect(real.spec.remaining == ["steam", "dubai-taxi", "lulu", "lulu-2"])
    #expect(real.differences(from: real.spec).isEmpty)
  }

  /// Every sequence until no new spec state appears, which for four cards is every
  /// state the deck can reach.
  @Test func everyReachableStateAgrees() throws {
    let coverage = try explore(from: Real().spec, Self.twin, depth: 30)
    print("deck: \(coverage)")
  }

  /// The deck may keep state the spec does not, so also every sequence of four
  /// steps with no shortcut, and long random walks.
  @Test func everyShortSequenceAndLongWalksAgree() throws {
    try explore(from: Real().spec, Self.twin, depth: 4, remember: false)
    try walk(from: Real().spec, Self.twin, walks: 100, steps: 30)
  }
}
