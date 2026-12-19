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

  @MainActor
  func choose(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
    tap(app, "review.more", file: file, line: line)
    let item = app.buttons[title]
    // The order's choices sit under the Order row unless the menu lists them in line.
    if !item.waitForExistence(timeout: 2) { orderRow(app, file: file, line: line).tap() }
    XCTAssertTrue(item.waitForExistence(timeout: uiWait), "the menu has no \(title)", file: file, line: line)
    item.tap()
    XCTAssertTrue(item.waitForNonExistence(timeout: uiWait), "the menu stayed open", file: file, line: line)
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
  func testTheDeckFollowsTheChosenOrder() throws {
    let app = launch(motion: "off", reviewOrder: nil)
    openReview(app)
    startsAt(app, "Steam")
    attach(app, "Review · Deck · Newest first")
    try audit(app)

    choose(app, "Oldest first")
    startsAt(app, "Steam")
    dealsFrom(app, "ADCB ATM withdrawal")
    attach(app, "Review · Deck · Oldest first")
    try audit(app)

    choose(app, "Newest first")
    startsAt(app, "ADCB ATM withdrawal")
    dealsFrom(app, "Steam")
  }

  @MainActor
  func testTheOrderControlWorksOnTheReleaseSurface() throws {
    let app = launch(release: true, motion: "off", reviewOrder: nil)
    openReview(app)
    startsAt(app, "Steam")
    choose(app, "Oldest first")
    dealsFrom(app, "ADCB ATM withdrawal")
  }

  @MainActor
  func testTheOrderControlReadsAtTheLargestTextSizes() throws {
    let app = launch(
      reviewOrder: nil, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    openReview(app)
    try audit(app, atLargeText: true)
    tap(app, "review.more")
    orderRow(app).tap()
    for title in ["Newest first", "Oldest first"] {
      XCTAssertTrue(app.buttons[title].waitForExistence(timeout: uiWait), "the menu has no \(title)")
    }
    attach(app, "AX3 · Review · order")
  }
}
