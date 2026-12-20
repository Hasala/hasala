import XCTest

/// Setup's accessibility at large text. The screens' content is SetupScreenContractTests' business.
final class SetupUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  /// The bank step, Finish setting up, the income keypad and the starting plan pass the audit at AX3.
  @MainActor
  func testSetupAtLargeTextSizes() throws {
    let app = launch(scenario: "setupBank", arguments: Self.largeText)
    XCTAssertTrue(el(app, "bank.summary").waitForExistence(timeout: 15))
    try audit(app, atLargeText: true)
    tap(app, "mail.connect.gmail")
    answerPastEmail(app)
    XCTAssertTrue(el(app, "home.finish.plan").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    tap(app, "home.finish.plan")
    XCTAssertTrue(el(app, "keypad.2").waitForExistence(timeout: uiWait))
    typeOnKeypad(app, "25000")
    try audit(app, atLargeText: true, overSheet: true)
    tap(app, "income.continue")
    XCTAssertTrue(el(app, "plan.split.handle.0").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true, overSheet: true)
  }
}
