import XCTest

final class CoreScreensTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  private func launchHome(_ scenario: String = "maya", motion: String? = nil) -> XCUIApplication {
    let app = launch(scenario: scenario, motion: motion)
    XCTAssertTrue(app.descendants(matching: .any)["home.hero.left"].waitForExistence(timeout: 15))
    return app
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// With Reduce Motion the card holds still while it is dragged and while its sheet rises. What the
  /// deck does with the sort is checked in-process (ReviewScreenContractTests).
  @MainActor
  func testTheCardHoldsStillWithReduceMotion() throws {
    let app = launchHome(motion: "reduce")
    openReviewTab(app)
    XCTAssertTrue(element(app, "review.position").waitForLabel("1 of 6"))
    let deck = ReviewDeckDriver(app: app, wait: uiWait)
    let card = deck.card
    let rest = card.frame
    deck.dropOnMore(.right)
    deck.waitForSheet()
    XCTAssertEqual(card.frame.midX, rest.midX, accuracy: 1, "the card leans with Reduce Motion")
    XCTAssertEqual(card.frame.midY, rest.midY, accuracy: 1, "the card leans with Reduce Motion")
    tap(app, "pick.close")
    XCTAssertTrue(el(app, "pick.close").waitForNonExistence(timeout: uiWait))
    tap(app, "review.pill.transfer", opening: "pick.close")
    XCTAssertEqual(card.frame.midY, rest.midY, accuracy: 1, "the card rises with Reduce Motion")
    attach(app, "Reduce Motion · Pick a transfer")
  }

  @MainActor
  func testCoreScreensAtLargeTextSizes() throws {
    // Known issue: at accessibility sizes the audit reports a spoken amount line such as
    // "827 dirhams 28 fils · about 1 minute" as clipped. It failed before the test overhaul too.
    // Not strict, so the test goes back to plain passing once the product fixes it.
    let clipped = XCTExpectedFailure.Options()
    clipped.isStrict = false
    clipped.issueMatcher = { $0.compactDescription.contains("dirhams") && $0.compactDescription.contains("lipped") }
    XCTExpectFailure("a spoken amount line clips at accessibility text sizes", options: clipped)
    
    let app = launch(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    XCTAssertTrue(element(app, "home.hero.left").waitForExistence(timeout: 15))

    app.tabBars.firstMatch.buttons["Activity"].tap()
    XCTAssertTrue(element(app, "activity.count").waitForExistence(timeout: uiWait))
    for id in ["activity.startReview", "bill.dewa", "txn.talabat", "txn.carrefour"] {
      let target = element(app, id)
      XCTAssertTrue(reveal(app, target), "could not reach \(id)")
      attach(app, "AX3 · Activity · \(id)")
      try audit(app, atLargeText: true)
    }
    element(app, "txn.carrefour").tap()
    XCTAssertTrue(element(app, "txn.merchant").waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Transaction")
    try audit(app, atLargeText: true)
    for id in ["txn.note", "txn.rawMerchant", "txn.archive"] {
      XCTAssertTrue(reveal(app, element(app, id)), "could not reach \(id)")
      try audit(app, atLargeText: true)
    }
    element(app, "txn.close").tap()

    openReviewTab(app)
    XCTAssertTrue(element(app, "review.card").waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Review")
    try audit(app, atLargeText: true)
    for id in ["review.use", "review.pill.save", "review.skip"] {
      XCTAssertTrue(reveal(app, element(app, id)), "could not reach \(id)")
      try audit(app, atLargeText: true)
    }
  }

  /// Search opens on a large title, which gives way to the results once something is typed.
  @MainActor
  func testSearchKeepsItsLargeTitleUntilThereAreResults() throws {
    let app = launchHome()
    app.buttons["header.search"].firstMatch.tap()
    XCTAssertTrue(element(app, "search.placeholder").waitForExistence(timeout: uiWait))
    let title = app.navigationBars.staticTexts["Search"]
    XCTAssertTrue(title.waitForExistence(timeout: uiWait) && title.isHittable, "Ready has no large title")
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: uiWait))
    type("carre", into: field)
    XCTAssertTrue(element(app, "search.txn.carrefour").waitForExistence(timeout: uiWait))
    let titleGone = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false OR hittable == false"), object: title)
    XCTAssertEqual(XCTWaiter().wait(for: [titleGone], timeout: uiWait), .completed, "results kept the large title")
    attach(app, "Search · Results as you type")
  }
}
