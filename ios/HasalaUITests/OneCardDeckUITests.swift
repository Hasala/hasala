import XCTest

final class OneCardDeckUITests: XCTestCase {
  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
  static let qasrLine = "Groceries for all 6 Qasr Corner Store payments"

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func openReview(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 30), file: file, line: line)
    openReviewTab(app, file: file, line: line)
    XCTAssertTrue(el(app, "review.position").waitForLabel("1 of 30"), "the deck did not deal 30 cards", file: file, line: line)
  }

  /// Launches the backlog with the Review tab's first deck starting at one card.
  @MainActor
  func launchDeck(at id: String, arguments: [String] = []) -> XCUIApplication {
    let app = launch(scenario: "mayaBacklog", arguments: arguments + reviewStart(id))
    openReview(app)
    return app
  }

  @MainActor
  func alwaysUseGroceries(_ app: XCUIApplication) {
    tap(app, "review.pill.need", opening: "pick.close")
    tap(app, "pick.alwaysUse")
    tap(app, "pick.groceries")
    XCTAssertTrue(el(app, "pick.close").waitForNonExistence(timeout: uiWait))
  }

  @MainActor
  func testTheUndoLineAndSortedForYouReadAtTheLargestTextSizes() throws {
    let app = launchDeck(at: "bl-qasr-4", arguments: Self.largeText)
    alwaysUseGroceries(app)
    XCTAssertTrue(el(app, "toast").waitForExistence(timeout: uiWait))
    attach(app, "Review · Deck · undo line · accessibility3")
    try audit(app, atLargeText: true)

    app.tabBars.firstMatch.buttons["Home"].tap()
    let look = el(app, "home.sortedForYou")
    XCTAssertTrue(look.waitForExistence(timeout: uiWait))
    XCTAssertTrue(scroll(app, toShow: look))
    attach(app, "Home · sorted for you row · accessibility3")
    try audit(app, atLargeText: true)
    look.tap()
    let undoAll = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'sortedForYou.undoAll.'")).firstMatch
    XCTAssertTrue(undoAll.waitForExistence(timeout: uiWait))
    attach(app, "Home · Sorted for you · accessibility3")
    try audit(app, atLargeText: true)
  }
}
