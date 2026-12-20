import XCTest

/// Bank texts at the largest text size: the accessibility audit needs the real app. What the
/// set-up, Bank alerts and paste screens say and do is in
/// HasalaTests/Screens/BankTextsScreenContractTests.
final class BankTextsUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  @MainActor
  func testTextsSetUpAndPasteAtLargeText() throws {
    var app = launch(scenario: "setupTexts", arguments: Self.largeText + ["-HasalaAutomationLink", ""])
    XCTAssertTrue(el(app, "source.texts").waitForExistence(timeout: 15))
    attach(app, "Choice · AX")
    try audit(app, atLargeText: true)
    el(app, "source.texts").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
    XCTAssertTrue(el(app, "texts.steps").waitForExistence(timeout: uiWait), "the texts card did not go on")
    attach(app, "Make the automation · AX")
    try audit(app, atLargeText: true)
    tap(app, "texts.toTest", opening: "textsTest.phrase")
    XCTAssertTrue(el(app, "textsTest.received").waitForExistence(timeout: uiWait))
    attach(app, "It works · AX")
    try audit(app, atLargeText: true)

    app = launch(scenario: nil, screen: "review.pasteText", arguments: Self.largeText)
    XCTAssertTrue(el(app, "pasteText.read").waitForExistence(timeout: 30))
    attach(app, "Paste a bank text · AX")
    try audit(app, atLargeText: true, overSheet: true)
  }
}
