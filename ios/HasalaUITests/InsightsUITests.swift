import XCTest

/// Insights' figures and drill-downs are checked in-process (HasalaTests/Screens/InsightsScreenContractTests).
/// What stays needs the real app: the layout reflowing at a large text size, and the audit.
final class InsightsUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testLargeTextReflowsRowsAndTiles() throws {
    let app = launch(scenario: "maya", arguments: ["-UIPreferredContentSizeCategoryName",
                                                   "UICTContentSizeCategoryAccessibilityL"])
    tap(app, "home.insights", opening: "insights.screen")
    XCTAssertTrue(el(app, "insights.figure").waitForValue("AED 11,115.62"))
    attach(app, "Insights · Large text")
    try audit(app, atLargeText: true)
    let tile = el(app, "insights.report.netWorth")
    XCTAssertTrue(scroll(app, toShow: tile))
    let other = el(app, "insights.report.inVsSpent")
    XCTAssertTrue(other.exists)
    XCTAssertGreaterThan(other.frame.minY, tile.frame.maxY - 1, "report tiles are not one column")
    attach(app, "Insights · Large text · Reports")
  }
}
