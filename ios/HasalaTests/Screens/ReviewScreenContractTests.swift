import HasalaModels
import SwiftUI
import Testing

@testable import Hasala

/// The Review tab's deck and its done screen, on the mock ledgers: what each card asks, what each
/// answer does to the deck, and what the done screen says. Gestures are ReviewDeckGestureTests'
/// business; the deck model's own rules are DeckSpec's.
@MainActor
@Suite("Review · the deck and its done screen", .serialized)
struct ReviewScreenContractTests {
  /// The deck alone, with its model in reach, as the Review tab shows it.
  static func deck(_ scenario: String, start: String) throws -> (HostedApp, ReviewViewModel) {
    var model: ReviewViewModel?
    let app = try HostedApp(scenario: scenario) { graph in
      let deck = ReviewViewModel(app: graph.app, start: start)
      model = deck
      return AnyView(ReviewDeckView(app: graph.app, model: deck))
    }
    return (app, try #require(model))
  }

  // MARK: Questions a card asks before it is sorted

  /// A probable copy asks merge or keep both, and offers no bucket until it is answered.
  @Test func aCopyAsksMergeOrKeepBothBeforeAnyBucket() async throws {
    let (app, deck) = try Self.deck("mayaCopy", start: "starbucks-copy")
    defer { app.close() }
    #expect(await app.wait(label: "review.copy",
                           "Same amount at Starbucks DIFC, 4 minutes apart, in your other inbox. Merge counts it once."))
    #expect(app.seen("review.reason.probable_copy"))
    #expect(app.element("review.merge")?.enabled == true && app.element("review.keepBoth")?.enabled == true)
    for pill in ["need", "want", "save", "transfer"] { #expect(!app.exists("review.pill.\(pill)"), "the \(pill) pill shows") }
    // A drag that asks for the list from a copy card says sorting keeps both, and can merge instead.
    let top = try #require(deck.cards.first)
    deck.picking = ReviewPick(card: top, choice: .transfer)
    #expect(await app.wait(label: "pick.keepsBoth", "Sorting keeps both transactions."))
    #expect(await app.tap("pick.mergeInstead"))
    #expect(await app.waitGone("pick.close"))
    #expect(await app.waitGone("review.copy"), "the copy stayed on the deck")
  }

  /// Sorting a copy card keeps both, and the toast says so.
  @Test func sortingACopySaysItKeptBoth() async throws {
    let (app, deck) = try Self.deck("mayaCopy", start: "starbucks-copy")
    defer { app.close() }
    let top = try #require(deck.cards.first)
    deck.picking = ReviewPick(card: top, choice: .transfer)
    #expect(await app.press("pick.transfer"))
    #expect(await app.until { app.toast == "Kept both, sorted into Transfer" }, "\(app.toast ?? "no toast")")
  }

  /// A possible repeat purchase asks whether it is the same one; Same answers it.
  @Test func aSamePurchaseAsksAndSameAnswersIt() async throws {
    let (app, _) = try Self.deck("mayaSamePurchase", start: "amazon-aed")
    defer { app.close() }
    #expect(await app.wait(label: "review.copy", "Same purchase as USD 25.00 (about AED 91.81) at Amazon on Wed 7 Oct?"))
    #expect(app.seen("review.reason.same_purchase"))
    #expect(app.exists("review.same") && app.exists("review.keepBoth"))
    #expect(!app.exists("review.pill.want"))
    #expect(await app.tap("review.same"))
    #expect(await app.waitGone("review.copy"), "the card stayed on the deck")
  }

  /// An unverified sender is not called out: no warning on the card, the row or the transaction.
  @Test func anUnverifiedSenderShowsNoWarning() async throws {
    let app = try HostedApp(arguments: ["-HasalaReviewStart", "steam"])
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.merchant", containing: "Steam"))
    #expect(app.label("review.merchant")?.localizedCaseInsensitiveContains("verify") == false)
    #expect(!app.seen("review.reason.sender_unverified") && !app.exists("review.reasonStrip.sender_unverified"))
    await app.show(.activity)
    #expect(await app.tap("activity.chip.toReview", opening: "txn.steam"))
    let row = try #require(app.element("txn.steam"))
    #expect(row.label.contains("To sort") && !row.label.localizedCaseInsensitiveContains("verify"), "\(row.label)")
    #expect(await app.tap("txn.steam", opening: "txn.source"))
    #expect(!app.exists("txn.reviewReason.sender_unverified") && !app.exists("txn.senderCheck"))
  }

  // MARK: Sorting through the deck

  /// One-tap sorts move the deck on, Undo puts the card back, Skip and Use move on, and the done
  /// screen counts what was sorted and skipped, opens a sorted row, and can undo the last sort.
  @Test func theDeckSortsUndoesSkipsAndCatchesUp() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 6"))
    #expect(await app.tap("review.pill.transfer", opening: "pick.close"))
    #expect(app.saysExactly("Transfer · which one?"))
    #expect(await app.press("pick.transfer"))
    #expect(await app.waitGone("pick.close"))
    #expect(app.toast == "Sorted into Transfer")
    #expect(await app.wait(label: "review.position", "2 of 6"))
    app.app.toastAction()
    #expect(await app.wait(label: "review.position", "1 of 6"), "Undo did not put the card back")

    #expect(await app.tap("review.pill.transfer", opening: "pick.close"))
    #expect(await app.press("pick.transfer"))
    #expect(await app.wait(label: "review.position", "2 of 6"))
    #expect(await app.waitGone("pick.close"))
    #expect(await app.tap("review.skip"))
    #expect(await app.wait(label: "review.merchant", containing: "Apple.com"))
    for _ in 0..<3 { #expect(await app.tap("review.use")) }
    #expect(await app.wait(label: "review.merchant", containing: "Steam"))
    #expect(app.exists("review.use"))
    #expect(await app.tap("review.pill.want", opening: "pick.close"))
    #expect(app.element("pick.alwaysUse")?.isSelected == false)
    #expect(await app.press("pick.entertainment"))

    #expect(await app.wait(label: "review.done", "Done for now"))
    #expect(app.label("review.done.tally") == "5 sorted")
    #expect(app.label("review.done.skipped") == "1 skipped, back tomorrow")
    let row = try #require(app.elements(prefix: "review.done.row.").first)
    #expect(await app.tap(row.id, opening: "txn.close"))
    #expect(await app.tap("txn.close"))
    #expect(await app.waitGone("txn.close"))
    #expect(await app.tap("review.undoLast"))
    #expect(await app.wait(label: "review.merchant", containing: "Steam"), "Undo last did not bring Steam back")
    #expect(await app.tap("review.pill.want", opening: "pick.close"))
    #expect(await app.press("pick.entertainment"))
    #expect(await app.wait("review.done") != nil)
    #expect(await app.tap("review.seeActivity", opening: "activity.count"))
    #expect(app.router.tab == .activity)
    #expect(app.label("activity.chip.toReview")?.contains("1") == true)
    #expect(!app.saysExactly("1 to sort"))
  }

  /// Always use makes a rule; once the deck is done the tally counts it, and a fresh visit to the
  /// tab deals nothing because nothing waits.
  @Test func aRuleIsCountedAndAFreshVisitFindsNothingWaiting() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 6"))
    #expect(await app.tap("review.pill.need", opening: "pick.alwaysUse"))
    #expect(await app.tap("pick.alwaysUse"))
    #expect(await app.press("pick.rent"))
    #expect(await app.wait(label: "review.position", "2 of 6"))
    #expect(await app.waitGone("pick.close"))
    #expect(await app.tap("review.pill.transfer", opening: "pick.salary"))
    #expect(await app.press("pick.salary"))
    #expect(await app.waitGone("pick.close"))
    for _ in 0..<3 { #expect(await app.tap("review.use")) }
    #expect(await app.tap("review.pill.want", opening: "pick.entertainment"))
    #expect(await app.press("pick.entertainment"))
    #expect(await app.wait(label: "review.done.tally", "6 sorted · 1 new rule"))
    await app.show(.activity)
    await app.show(.review)
    #expect(await app.wait(label: "review.done.tally", "Nothing waiting to sort."))
    #expect(!app.exists("review.position"))
  }

  /// A deck started at a card opens on it, shows where its suggestion came from, and Use moves on.
  @Test func aDeckStartedAtACardOpensThere() async throws {
    let app = try HostedApp(arguments: ["-HasalaReviewStart", "lulu"])
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.merchant", containing: "Lulu Hypermarket"))
    #expect(app.label("review.position") == "1 of 6")
    #expect(app.label("review.merchant")?.contains("Looks like Groceries. Suggested by Cloudflare AI.") == true)
    #expect(await app.tap("review.use"))
    #expect(await app.wait(label: "review.merchant", containing: "Dubai Taxi"))
    #expect(app.label("review.position") == "2 of 6")
    await app.show(.activity)
    #expect(await app.wait(label: "activity.chip.toReview", containing: "5"))
  }

  /// With nothing waiting, Review says all caught up and Activity has no To review chip.
  @Test func caughtUpHasNothingToReview() async throws {
    let app = try HostedApp(scenario: "mayaCaughtUp")
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.done", "All caught up"))
    #expect(app.label("review.done.tally") == "Nothing waiting to sort.")
    #expect(!app.exists("review.card") && !app.exists("review.position"))
    await app.show(.activity)
    #expect(await app.wait("activity.count") != nil)
    #expect(!app.saysExactly("To review"))
  }

  /// A transaction archived from the done screen offers its undo while the done screen stays.
  @Test func archivingFromTheDoneScreenOffersUndoThere() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.review)
    #expect(await app.tap("review.pill.transfer", opening: "pick.transfer"))
    #expect(await app.press("pick.transfer"))
    #expect(await app.waitGone("pick.close"))
    while app.exists("review.skip") { #expect(await app.tap("review.skip")) }
    #expect(await app.wait("review.done") != nil)
    app.app.dismissToast()
    let row = try #require(app.elements(prefix: "review.done.row.").first)
    #expect(await app.tap(row.id, opening: "txn.archive"))
    #expect(await app.tap("txn.archive"))
    #expect(await app.waitGone("txn.close"))
    #expect(app.app.toast?.undo != nil, "no undo after archiving")
    #expect(app.exists("review.seeActivity"), "the done screen went away")
    app.app.toastAction()
    #expect(await app.until { app.app.toast == nil })
  }

  // MARK: The order

  /// A new order keeps the card on top; the next visit deals from the top of the new order.
  @Test func aNewOrderKeepsTheTopCardAndTheNextVisitDealsByIt() async throws {
    let app = try HostedApp(reviewOrder: nil)
    defer { app.close() }
    func startsAt(_ merchant: String, _ comment: Comment) async {
      #expect(await app.wait(label: "review.merchant", containing: merchant), comment)
      #expect(app.label("review.position") == "1 of 6", comment)
    }
    await app.show(.review)
    await startsAt("Steam", "newest first by default")
    app.app.reviewOrder = .oldestFirst
    await startsAt("Steam", "the top card stays when the order changes")
    await app.show(.home)
    await app.show(.review)
    await startsAt("ADCB ATM withdrawal", "the next visit deals oldest first")
    app.app.reviewOrder = .newestFirst
    await startsAt("ADCB ATM withdrawal", "the top card stays again")
    await app.show(.home)
    await app.show(.review)
    await startsAt("Steam", "back to newest first")
  }

  // MARK: One card per payment

  static let qasrLine = "Groceries for all 6 Qasr Corner Store payments"

  /// The backlog deals one card per payment, with no batch controls.
  @Test func theBacklogDealsOneCardPerPayment() async throws {
    let app = try HostedApp(scenario: "mayaBacklog")
    defer { app.close() }
    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 30"))
    #expect(app.exists("review.card"))
    #expect(!app.exists("review.sortEach") && !app.exists("review.strip.notThis") && !app.exists("review.result"))
  }

  /// Always use on one card files the merchant's other cards too, with one undo for all of them;
  /// the next visit deals only what still waits.
  @Test func alwaysUseFilesTheMerchantsOtherCardsAndUndoBringsThemBack() async throws {
    let app = try HostedApp(scenario: "mayaBacklog", arguments: ["-HasalaReviewStart", "bl-qasr-4"])
    defer { app.close() }
    func alwaysUseGroceries() async {
      #expect(await app.tap("review.pill.need", opening: "pick.alwaysUse"))
      #expect(await app.tap("pick.alwaysUse"))
      #expect(await app.press("pick.groceries"))
      #expect(await app.waitGone("pick.close"))
    }
    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 30"))
    await alwaysUseGroceries()
    #expect(app.toast == Self.qasrLine, "\(app.toast ?? "no toast")")
    #expect(app.app.toast?.undo?.batch == true)
    #expect(await app.wait(label: "review.position", "2 of 30"))
    app.app.toastAction()
    #expect(await app.wait(label: "review.position", "1 of 30"))
    #expect(await app.wait(label: "review.merchant", containing: "Qasr Corner Store"))
    await alwaysUseGroceries()
    #expect(app.toast == Self.qasrLine)
    #expect(await app.wait(label: "review.position", "2 of 30"))
    await app.show(.home)
    await app.show(.review)
    #expect(await app.wait(label: "review.position", "1 of 27"))
    #expect(app.label("review.merchant")?.contains("Qasr Corner Store") == false)
  }

  /// Home's Sorted for you lists the batch a rule filed, and Undo all puts every payment back.
  @Test func sortedForYouListsTheBatchAndUndoAllPutsItBack() async throws {
    let app = try HostedApp(scenario: "mayaBacklog", arguments: ["-HasalaReviewStart", "bl-qasr-4"])
    defer { app.close() }
    await app.show(.review)
    #expect(await app.tap("review.pill.need", opening: "pick.alwaysUse"))
    #expect(await app.tap("pick.alwaysUse"))
    #expect(await app.press("pick.groceries"))
    #expect(await app.waitGone("pick.close"))
    await app.show(.home)
    #expect(await app.wait(label: "home.sortedForYou", "5 payments sorted for you this week. Look."))
    #expect(await app.press("home.sortedForYou"))
    let undoAll = try #require(await app.until { !app.elements(prefix: "sortedForYou.undoAll.").isEmpty }
      ? app.elements(prefix: "sortedForYou.undoAll.").first : nil)
    #expect(undoAll.label == "Undo all 5")
    #expect(!app.elements(prefix: "sortedForYou.stopRule.").isEmpty)
    #expect(await app.tap(undoAll.id, opening: "sortedForYou.empty"))
  }
}
