import XCTest

final class ReviewOrderUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func openReview(_ app: XCUIApplication) {
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 30))
    openReviewTab(app)
  }

  /// The Order row of the deck's More menu, once the menu is open.
  @MainActor
  func orderRow(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
    let byID = el(app, "review.sort")
    if byID.waitForExistence(timeout: 3) { return byID }
    // A menu may not pass the identifier on; the row's title is "Order".
    let byTitle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Order'")).firstMatch
    XCTAssertTrue(byTitle.waitForExistence(timeout: uiWait), "More has no Order row", file: file, line: line)
    return byTitle
  }

  /// A new order keeps the top card on top; the next visit deals from the top of the queue.
  @MainActor
  func dealsFrom(_ app: XCUIApplication, _ merchant: String, file: StaticString = #filePath, line: UInt = #line) {
    app.tabBars.firstMatch.buttons["Home"].tap()
    openReviewTab(app, file: file, line: line)
    startsAt(app, merchant, file: file, line: line)
  }

  @MainActor
  func startsAt(_ app: XCUIApplication, _ merchant: String, file: StaticString = #filePath, line: UInt = #line) {
    let shown = el(app, "review.merchant")
    XCTAssertTrue(shown.waitForLabel(containing: merchant), shown.debugDescription, file: file, line: line)
    XCTAssertEqual(el(app, "review.position").label, "1 of 6", file: file, line: line)
  }

  @MainActor
  func testTheOrderControlWorksOnTheReleaseSurface() throws {
    let app = launch(release: true, motion: "off", reviewOrder: nil)
    openReview(app)
    startsAt(app, "Steam")
    // The More menu only opens under XCUITest, so the release audit can't see what it lists.
    tap(app, "review.more")
    XCTAssertTrue(app.buttons["Skip for now"].waitForExistence(timeout: uiWait))
    XCTAssertFalse(app.buttons["View bank email"].exists, "More offers the bank email")
    let oldest = app.buttons["Oldest first"]
    if !oldest.waitForExistence(timeout: 2) { orderRow(app).tap() }
    XCTAssertTrue(oldest.waitForExistence(timeout: uiWait), "the menu has no Oldest first")
    oldest.tap()
    XCTAssertTrue(oldest.waitForNonExistence(timeout: uiWait), "the menu stayed open")
    dealsFrom(app, "ADCB ATM withdrawal")
  }

}
