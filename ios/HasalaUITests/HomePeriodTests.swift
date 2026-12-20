import XCTest

/// The period pill's rules are checked in-process (HasalaTests/Screens/HomePeriodScreenContractTests).
/// What stays here needs the real app: the not-counted line at a large text size, reached by a real
/// tap (its button can't be activated in-process), and the audits of Home and Review at that size.
final class HomePeriodTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testNotCountedAtLargeTextSizes() throws {
    let app = launch(
      scenario: "maya", motion: "off",
      arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15))
    tap(app, "home.period", opening: "period.sheet")
    tap(app, "period.preset.lastMonth")
    tap(app, "period.show")
    let line = app.buttons["home.hero.notCounted"]
    XCTAssertTrue(line.waitForExistence(timeout: uiWait))
    XCTAssertTrue(reveal(app, line))
    XCTAssertEqual(line.label, "Not counted: 4,860 dirhams on Japan trip")
    attach(app, "AX3 · Home · Not counted")
    try audit(app, atLargeText: true)
    line.tap()
    XCTAssertTrue(el(app, "project.hero").waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.tabBars.firstMatch.buttons["Projects"].isSelected)

    // Review's pill is the app's period, and reads at this size.
    app.tabBars.firstMatch.buttons["Review"].tap()
    let pill = app.buttons["review.period"]
    XCTAssertTrue(pill.waitForExistence(timeout: uiWait))
    XCTAssertTrue(pill.waitForLabel("Period, September 2026"), pill.label)
    attach(app, "AX3 · Review · September")
    try audit(app, atLargeText: true)
  }
}
