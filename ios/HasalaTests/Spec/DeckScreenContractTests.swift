import HasalaDesign
import HasalaMocks
import HasalaModels
import SwiftUI
import Testing

@testable import Hasala

/// The deck screen against the deck model: what the model offers is on screen under the
/// model's words, and each control calls the model. Flows are not walked here; the model's
/// behaviour is `DeckRefinementTests`' business.
@MainActor
@Suite("Review deck · the screen shows its model", .serialized)
struct DeckScreenContractTests {
  static func hosted(
    _ ledger: LedgerState = DeckRefinementTests.ledger
  ) -> (app: AppModel, deck: ReviewViewModel, screen: HostedScreen) {
    let app = AppModel(store: InMemoryLedger(state: ledger))
    let deck = ReviewViewModel(app: app)
    let screen = HostedScreen(ReviewDeckView(app: app, model: deck).hMotionPolicy(settled: true, forceReduceMotion: true))
    return (app, deck, screen)
  }

  @Test func theTopCardAndEveryWayToSortItAreOnScreen() throws {
    let (_, deck, screen) = Self.hosted()
    defer { screen.close() }
    let ids = Set(screen.elements.map(\.id))
    let top = try #require(deck.cards.first)
    for choice in ReviewChoice.allCases {
      #expect(ids.contains("review.pill.\(choice.rawValue)"), "no pill for \(choice)")
      #expect(screen.element("review.pill.\(choice.rawValue)")?.label == "Sort as \(choice.label(isIncome: top.isIncome))")
    }
    #expect(ids.contains("review.skip"))
    #expect(screen.element("review.position")?.label == "\(deck.position) of \(deck.total)")
    #expect(screen.element("review.merchant")?.label.hasPrefix(top.merchant) == true)
    #expect(screen.element("review.use")?.label == top.suggestion.map { "Use \($0.name)" })
  }

  @Test func useAndSkipCallTheModel() throws {
    let (app, deck, screen) = Self.hosted()
    defer { screen.close() }
    let first = try #require(deck.cards.first)
    #expect(screen.activate("review.use"))
    #expect(app.store.state.txn(first.id)?.categoryID == first.suggestion?.id)
    let second = try #require(deck.cards.first)
    #expect(second.id != first.id)
    #expect(screen.element("review.merchant")?.label.hasPrefix(second.merchant) == true)
    #expect(screen.activate("review.skip"))
    #expect(app.store.state.skippedReview.contains(second.id))
  }

  @Test func aPillAsksTheModelForThatBucket() throws {
    let (_, deck, screen) = Self.hosted()
    defer { screen.close() }
    let top = try #require(deck.cards.first)
    #expect(screen.activate("review.pill.want"))
    #expect(deck.picking == ReviewPick(card: top, choice: .want))
  }

  @Test func theProjectPillAppliesToItsOwnCardOnly() throws {
    var ledger = DeckRefinementTests.ledger
    for i in ledger.projects.indices {
      ledger.projects[i].starts = nil
      ledger.projects[i].ends = nil
    }
    let (app, deck, screen) = Self.hosted(ledger)
    defer { screen.close() }
    let top = try #require(deck.cards.first)
    let project = try #require(deck.projects(for: top.id).first)
    #expect(screen.element("review.project")?.label == "Project: \(project.name)")
    #expect(screen.activate("review.project"))
    #expect(screen.activate("review.use"))
    #expect(app.store.state.txn(top.id)?.projectID == project.id)
    // The choice was for that card only: the next one starts with no project.
    let next = try #require(deck.cards.first)
    #expect(next.id != top.id)
    #expect(deck.projects(for: next.id).contains { $0.id == project.id && $0.suggested })
    #expect(screen.activate("review.use"))
    #expect(app.store.state.txn(next.id)?.projectID == nil)
  }

  @Test func withNothingWaitingTheScreenSaysSo() {
    let (app, deck, screen) = Self.hosted()
    defer { screen.close() }
    for card in deck.cards { deck.skip(card.id) }
    app.dismissToast()
    screen.settle(0.3)
    let ids = Set(screen.elements.map(\.id))
    #expect(ids.contains("review.done"))
    #expect(!ids.contains("review.card") && !ids.contains("review.pill.need"))
    #expect(ids.contains("review.seeActivity"))
  }
}
