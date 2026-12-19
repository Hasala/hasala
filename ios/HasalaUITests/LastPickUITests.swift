import XCTest

final class LastPickUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func openDeck(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 30), file: file, line: line)
    openReviewTab(app, file: file, line: line)
    XCTAssertTrue(el(app, "review.position").waitForLabel("1 of 30"), "the deck did not deal 30 cards", file: file, line: line)
  }

  @MainActor
  func testSortingAMerchantMakesItsNextPaymentSuggestYourLastPickAndUseFilesIt() throws {
    let app = launch(scenario: "mayaBacklog", arguments: reviewStart("bl-alnoor-t-2"))
    openDeck(app)
    let merchant = el(app, "review.merchant")
    XCTAssertTrue(merchant.label.hasPrefix("Al Noor Trading"), merchant.label)
    XCTAssertFalse(el(app, "review.use").exists)

    tap(app, "review.pill.need", opening: "pick.close")
    el(app, "pick.groceries").tap()
    XCTAssertTrue(el(app, "pick.close").waitForNonExistence(timeout: uiWait))
    XCTAssertTrue(app.staticTexts["Sorted into Groceries"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "review.position").waitForLabel("2 of 30"))
    XCTAssertTrue(merchant.waitForLabel(containing: "Al Noor Trading"), merchant.label)
    XCTAssertTrue(merchant.label.contains("Looks like Groceries. Your last pick."), merchant.label)
    let by = el(app, "review.suggestedBy")
    XCTAssertTrue(by.waitForExistence(timeout: uiWait))
    XCTAssertEqual(by.label, "Looks like Groceries, Your last pick")
    let use = el(app, "review.use")
    XCTAssertEqual(use.label, "Use Groceries")
    attach(app, "Review · Deck · your last pick")
    try audit(app)

    tap(app, "review.pill.need", opening: "pick.close")
    let suggested = el(app, "pick.groceries")
    XCTAssertEqual(suggested.label, "Groceries, suggested, Your last pick")
    XCTAssertGreaterThan(suggested.frame.minY, el(app, "pick.utilities").frame.minY)
    XCTAssertGreaterThan(el(app, "pick.utilities").frame.minY, el(app, "pick.rent").frame.minY)
    tap(app, "pick.close")
    XCTAssertTrue(el(app, "pick.close").waitForNonExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "toast").waitForNonExistence(timeout: 12))

    use.tap()
    XCTAssertTrue(app.staticTexts["Sorted into Groceries"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "review.position").waitForLabel("3 of 30"))
    XCTAssertFalse(merchant.label.hasPrefix("Al Noor Trading"), merchant.label)

    // The next visit deals what still waits: both Al Noor payments are gone.
    app.tabBars.firstMatch.buttons["Home"].tap()
    openReviewTab(app)
    let position = el(app, "review.position")
    XCTAssertTrue(position.waitForLabel("1 of 28"), position.label)
  }
}
