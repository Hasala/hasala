import XCTest

/// Recurring's Manage menu and its sheets at the largest text size need the real app. What
/// Recurring and a bill's page say and do is in HasalaTests/Screens/RecurringScreenContractTests.
final class RecurringManageUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  private func launchRecurring(arguments: [String] = []) -> XCUIApplication {
    let app = launch(scenario: "maya", screen: "bills", arguments: arguments)
    XCTAssertTrue(el(app, "bills.next14").waitForExistence(timeout: 15), "Recurring did not appear")
    return app
  }

  @MainActor
  private func open(_ app: XCUIApplication, _ bill: String) {
    let row = el(app, "bill.\(bill)")
    XCTAssertTrue(row.waitForExistence(timeout: uiWait), "bill.\(bill) is missing")
    XCTAssertTrue(reveal(app, row), "could not reach bill.\(bill)")
    row.tap()
    XCTAssertTrue(el(app, "bills.detail.\(bill)").waitForExistence(timeout: uiWait), "\(bill) did not open")
  }

  @MainActor
  private func manage(_ app: XCUIApplication, _ id: String, _ label: String, file: StaticString = #filePath,
                      line: UInt = #line) {
    tap(app, "bills.detail.manage", file: file, line: line)
    let byID = app.buttons[id].firstMatch
    let byLabel = app.buttons[label].firstMatch
    XCTAssertTrue(byID.waitForExistence(timeout: uiWait) || byLabel.exists, "\(label) is not in Manage",
                  file: file, line: line)
    (byID.exists ? byID : byLabel).tap()
  }

  /// The Manage menu is a system menu only XCUITest can open; its other items are checked in
  /// HasalaTests/Screens/RecurringScreenContractTests by presenting the sheet each one sets.
  @MainActor
  func testManageMenuAsksBeforeNotABill() throws {
    let app = launchRecurring()
    open(app, "dewa")
    manage(app, "bills.manage.delete", "Not a bill")
    let alert = app.alerts["DEWA is not a bill?"]
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    alert.buttons["Not a bill"].tap()
    XCTAssertTrue(el(app, "bills.next14").waitForExistence(timeout: uiWait), "the page did not go back to Recurring")
    XCTAssertTrue(app.staticTexts["DEWA is not a bill"].waitForExistence(timeout: uiWait))
  }

  @MainActor
  func testRecurringSheetsAtLargeTextSizes() throws {
    let app = launchRecurring(arguments: ["-UIPreferredContentSizeCategoryName",
                                          "UICTContentSizeCategoryAccessibilityXL"])
    let details = el(app, "bills.details.du")
    XCTAssertTrue(details.waitForExistence(timeout: uiWait))
    XCTAssertTrue(reveal(app, details))
    details.tap()
    XCTAssertTrue(el(app, "bills.detail.du").waitForExistence(timeout: uiWait))
    XCTAssertTrue(scroll(app, toShow: el(app, "bills.detail.accept")))
    try audit(app, atLargeText: true)
    attach(app, "AX3 · du · Price change")
    tap(app, "bills.detail.end", opening: "bills.end.save")
    try audit(app, atLargeText: true, overSheet: true)
    attach(app, "AX3 · End du")
    tap(app, "bills.end.close")
    back(app)
    tap(app, "bills.add", opening: "bills.add.fromPayment")
    try audit(app, atLargeText: true, overSheet: true)
    attach(app, "AX3 · Add recurring")
  }
}
