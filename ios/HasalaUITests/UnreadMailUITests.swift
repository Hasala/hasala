import XCTest

/// Unread mail and texts at the largest text size: the accessibility audit needs the real app.
/// What the unread lists and the may-repeat card say and do is in
/// HasalaTests/Screens/UnreadScreenContractTests.
final class UnreadMailUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testUnreadMailAndTextsAtLargeTextSizes() throws {
    let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
    let tab = launch(scenario: "mayaUnreadMail", screen: "review.unread", arguments: large)
    XCTAssertTrue(el(tab, "review.tab.unreadable").waitForExistence(timeout: 15))
    attach(tab, "AX3 · Unread mail · Review tab")
    try audit(tab, atLargeText: true)
    tab.terminate()

    let list = launch(scenario: "mayaUnreadMail", screen: "review.unread.list", arguments: large)
    XCTAssertTrue(el(list, "unread.row.unread-gmail").waitForExistence(timeout: 15))
    attach(list, "AX3 · Unread mail · List")
    try audit(list, atLargeText: true)
    let outlook = el(list, "unread.add.unread-outlook")
    XCTAssertTrue(scroll(list, toShow: outlook))
    attach(list, "AX3 · Unread mail · List end")
    try audit(list, atLargeText: true)
    list.terminate()

    let texts = launch(scenario: "mayaTexts", arguments: large)
    openReviewTab(texts)
    tap(texts, "review.tab.unreadTexts", opening: "unreadTexts.row.unread-text-dib")
    attach(texts, "AX3 · Unread texts")
    try audit(texts, atLargeText: true)
  }
}
