import HasalaModels
import Testing

@testable import Hasala

/// Activity, search and the transaction sheet, as the screens offer them: the month's count, the
/// filters, search's results and its way into a filtered Activity, and what the sheet's rows do.
@MainActor
@Suite("Activity · list, search and the transaction sheet", .serialized)
struct ActivityScreenContractTests {
  /// The month's count and what waits to be sorted head the list; To review shows only those.
  @Test func theListCountsTheMonthAndToReviewFilters() async throws {
    let app = try HostedApp()
    defer { app.close() }
    await app.show(.activity)
    #expect(await app.wait(label: "activity.count", "26 transactions this month"))
    #expect(app.label("activity.startReview")?.contains("6 to sort") == true)
    #expect(app.saysExactly("Coming up"))
    #expect(await app.tap("activity.chip.toReview", opening: "txn.lulu"))
    #expect(!app.exists("txn.carrefour"))
    #expect(await app.tap("activity.chip.all", opening: "txn.carrefour"))
  }

  /// A row says which rule sorted it, in the row's own words.
  @Test func aRowSaysWhichRuleSortedIt() async throws {
    let app = try HostedApp(scenario: "mayaBacklog")
    defer { app.close() }
    await app.show(.activity)
    let found = await app.until { app.elements(prefix: "txn.").contains { $0.label.contains(", sorted by your rule") } }
    #expect(found, "no Activity row says it was sorted by your rule")
    let row = try #require(app.elements(prefix: "txn.").first { $0.label.contains(", sorted by your rule") })
    #expect(!row.label.contains("Your rule") && row.label.contains(" · "), "\(row.label)")
  }

  /// Search shows suggestions until something is typed, then results as you type; a result opens
  /// its transaction, and closing it keeps the results.
  @Test func searchShowsResultsAndKeepsThemAfterATransaction() async throws {
    let ready = try HostedApp()
    defer { ready.close() }
    ready.router.open(.search)
    #expect(await ready.wait("search.placeholder") != nil)
    ready.close()

    SearchHistory.launchQuery = "carre"
    let app = try HostedApp()
    defer { app.close() }
    app.router.open(.search)
    #expect(await app.wait("search.txn.carrefour") != nil, "carre found no Carrefour")
    #expect(app.exists("search.top") && !app.exists("search.placeholder"))
    #expect(await app.tap("search.txn.carrefour"))
    #expect(await app.wait(label: "txn.merchant", "Carrefour"))
    #expect(await app.tap("txn.close"))
    #expect(await app.waitGone("txn.merchant"))
    #expect(await app.wait("search.txn.carrefour") != nil, "closing the transaction lost the results")
    #expect(app.exists("search.top"))
  }

  /// See all turns a search into a filtered Activity that lists only the matches.
  @Test func seeAllFiltersActivityToTheSearch() async throws {
    SearchHistory.launchQuery = "carrefour"
    let app = try HostedApp()
    defer { app.close() }
    app.router.open(.search)
    #expect(await app.tap("search.seeAll", opening: "activity.query"))
    #expect(app.router.tab == .activity && app.router.sheet == nil)
    #expect(await app.wait("txn.carrefour") != nil)
    #expect(!app.exists("txn.talabat"))
  }

  /// The sheet shows the payment, its category's month and the raw merchant; the category picker
  /// marks the current one with Always use off; a note is saved onto the row.
  @Test func theTransactionSheetShowsThePaymentAndSavesANote() async throws {
    let app = try HostedApp()
    defer { app.close() }
    app.router.open(.transaction("carrefour"))
    #expect(await app.wait(label: "txn.merchant", "Carrefour"))
    #expect(app.label("txn.amount") == "AED 342.15")
    #expect(app.shows("Groceries this month"))
    #expect(app.exists("txn.rawMerchant"))
    #expect(await app.press("txn.category", opening: "picker.save"))
    #expect(app.value("picker.alwaysUse") == "0")
    #expect(app.element("picker.groceries")?.isSelected == true)
    await app.back()
    #expect(await app.wait("txn.note") != nil)
    #expect(await app.press("txn.note", opening: "note.field"))
    #expect(await app.type("note.field", "Weekly shop"))
    #expect(await app.tap("note.save"))
    #expect(await app.wait(label: "txn.note", containing: "Weekly shop"))
  }

  /// A split says what it still needs (amounts, then categories) until the lines add up exactly,
  /// fills the first line with what is left, and saves as a split.
  @Test func aSplitSaysWhatItNeedsUntilItAddsUp() async throws {
    let app = try HostedApp()
    defer { app.close() }
    app.router.open(.transaction("carrefour"))
    #expect(await app.tap("txn.split", opening: "split.verdict"))
    #expect(await app.wait(label: "split.verdict", "Every line needs an amount"))
    #expect(app.element("split.save")?.enabled == false)
    #expect(await app.tap("split.amount.2", opening: "keypad.4"))
    for key in ["4", "5", "decimal", "1", "5"] { #expect(await app.tap("keypad.\(key)")) }
    #expect(app.value("split.amount.2") == "45.15")
    #expect(app.value("split.amount.1") == "297.00")
    #expect(await app.wait(label: "split.verdict", "Choose a category for each line"))
    #expect(app.element("split.save")?.enabled == false)
    #expect(await app.tap("split.done"))
    #expect(await app.waitGone("keypad.4"))
    // Each line's category is a SwiftUI menu, which only XCUITest can open; the verdict once the
    // lines add up and have categories is SplitEditorView.status's, checked in ActivityReviewModelTests.
    #expect(app.label("split.category.2") == "Category, not chosen")
  }
}

/// The header every tab shares, the profile's build line, and the sync halt wall.
@MainActor
@Suite("Shell · every tab's header and the walls", .serialized)
struct HeaderScreenContractTests {
  /// Every tab has the profile, search and the bell, and the bell counts what needs a look.
  @Test func everyTabHasTheHeaderAndTheBellCounts() async throws {
    let app = try HostedApp()
    defer { app.close() }
    for (tab, anchor) in [(AppTab.home, "home.hero.left"), (.projects, "projects.new"), (.review, "review.period"),
                          (.activity, "activity.count")] {
      await app.show(tab)
      #expect(await app.wait(anchor) != nil, "\(tab)")
      #expect(app.exists("header.profile") && app.exists("header.search"), "\(tab) is missing the profile or search")
      #expect(app.label("header.notifications") == "Notifications, 3 need a look", "\(tab)")
    }
  }

  /// The mark is a picture, not a button: activating it opens nothing.
  @Test func theMarkOpensNothing() async throws {
    let app = try HostedApp()
    defer { app.close() }
    let mark = try #require(await app.wait("header.mark"))
    #expect(!mark.isButton)
    for _ in 0..<5 { app.screen.activate("header.mark") }
    await app.pause(0.5)
    #expect(app.router.sheet == nil && !app.exists("bell.sheet"))
    #expect(app.exists("home.hero.left"))
  }

  /// The profile ends with the build's name and version.
  @Test func theProfileNamesTheBuild() async throws {
    let app = try HostedApp()
    defer { app.close() }
    #expect(await app.tap("header.profile", opening: "profile.name"))
    let footer = try #require(await app.wait("profile.buildFooter"))
    #expect(footer.label.prefixMatch(of: /Hasala QA · \d+\.\d+\.\d+ \(/) != nil, "\(footer.label)")
  }

  /// A cursor past the server stops sync behind a wall that keeps the data, names the problem,
  /// offers help and never offers to erase; Try again lets a good run through.
  @Test func aHaltedSyncShowsTheWallUntilARunGetsThrough() async throws {
    let app = try HostedApp(arguments: ["-HasalaSyncHalt", "tampered.chainBreak"])
    defer { app.close() }
    #expect(await app.wait("wall.syncHalted") != nil, "no halt wall")
    #expect(app.saysExactly("Hasala stopped syncing"))
    #expect(app.words.contains { $0.localizedCaseInsensitiveContains("is kept") }, "the wall does not say the data stays")
    #expect(app.label("wall.syncHalted.code")?.contains("tampered.chainBreak") == true)
    #expect(app.exists("wall.support") && app.exists("wall.support.web"))
    #expect(!app.exists("wall.erase"), "the halt wall offers to remove data")
    #expect(await app.tap("wall.tryAgain"))
    #expect(await app.waitGone("wall.syncHalted"), "the wall stayed after a run got through")
    #expect(await app.wait("home.hero.left") != nil)
  }

  /// A server restored from an older copy says so, and still offers no erase.
  @Test func aRestoredServerSaysSo() async throws {
    let app = try HostedApp(arguments: ["-HasalaSyncHalt", "serverRestored"])
    defer { app.close() }
    #expect(await app.wait("wall.syncHalted") != nil)
    #expect(app.words.contains { $0.localizedCaseInsensitiveContains("restored from an older copy") })
    #expect(app.label("wall.syncHalted.code")?.contains("serverRestored") == true)
    #expect(!app.exists("wall.erase"))
  }
}
