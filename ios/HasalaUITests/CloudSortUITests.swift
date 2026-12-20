import XCTest

/// Review's Cloudflare AI ask and import row at large text. Their content is
/// CloudSortScreenContractTests' business.
final class CloudSortUITests: XCTestCase {
  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  override func setUp() {
    continueAfterFailure = false
  }

  /// At AX3 the ask and its sheet, the import row and the unread row (reachable to a finger) pass the audit.
  @MainActor
  func testCloudSortRowsAtLargeTextSizes() throws {
    let ask = launch(scenario: nil, screen: "review.cloudSort", arguments: Self.largeText)
    XCTAssertTrue(el(ask, "review.cloudSort").waitForExistence(timeout: 30))
    try audit(ask, atLargeText: true)
    tap(ask, "review.cloudSort", opening: "sort.turnOn")
    XCTAssertTrue(el(ask, "sort.notNow").exists)
    ask.terminate()

    let importing = launch(scenario: nil, screen: "review.importing", arguments: Self.largeText)
    XCTAssertTrue(el(importing, "review.slot.importing").waitForExistence(timeout: 30))
    try audit(importing, atLargeText: true)
    importing.terminate()

    for (screen, phase, slot) in [("review.unread", "running", "review.card"), ("review.unread.empty", nil, "review.done")] {
      var arguments = Self.largeText
      if let phase { arguments += ["-HasalaCloudSortPhase", phase] }
      let app = launch(scenario: nil, screen: screen, arguments: arguments)
      XCTAssertTrue(el(app, slot).waitForExistence(timeout: 30), screen)
      let row = el(app, "review.tab.unreadable")
      XCTAssertTrue(row.exists, screen)
      XCTAssertTrue(row.isHittable, screen)
      try audit(app, atLargeText: true)
      app.terminate()
    }
  }
}
