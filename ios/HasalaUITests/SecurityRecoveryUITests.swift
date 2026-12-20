import XCTest

/// What the frozen screens need real frames for. Their content is SecurityScreenContractTests' business.
final class SecurityRecoveryUITests: XCTestCase {
  static let ax3 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
  static let ax5 = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

  override func setUp() {
    continueAfterFailure = false
  }

  /// Unfreeze fits the screen at AX3 and AX5, and its divider label is one line at the default size.
  @MainActor
  func testUnfreezeFitsAtEverySize() throws {
    let plain = launch(scenario: "frozen")
    tap(plain, "frozen.unfreeze", timeout: 15)
    let divider = el(plain, "orDivider.label")
    XCTAssertTrue(divider.waitForExistence(timeout: uiWait))
    XCTAssertLessThan(divider.frame.height, 24)
    plain.terminate()

    for size in [Self.ax3, Self.ax5] {
      let app = launch(scenario: "frozen", arguments: size)
      let title = app.staticTexts["Your account is frozen"]
      XCTAssertTrue(title.waitForExistence(timeout: 15))
      let unfreeze = el(app, "frozen.unfreeze")
      for _ in 0..<6 where !unfreeze.isHittable { app.swipeUp() }
      XCTAssertTrue(unfreeze.isHittable, "\(size)")
      unfreeze.tap()
      let passkey = el(app, "unfreeze.passkey")
      XCTAssertTrue(passkey.waitForExistence(timeout: uiWait))
      let window = app.windows.firstMatch.frame
      XCTAssertGreaterThanOrEqual(passkey.frame.minX, window.minX - 0.5, "\(size)")
      XCTAssertLessThanOrEqual(passkey.frame.maxX, window.maxX + 0.5, "\(size)")
      let label = el(app, "orDivider.label")
      XCTAssertTrue(label.exists)
      XCTAssertGreaterThanOrEqual(label.frame.minX, window.minX - 0.5, "\(size)")
      XCTAssertLessThanOrEqual(label.frame.maxX, window.maxX + 0.5, "\(size)")
      let show = app.buttons["Show password"].firstMatch
      _ = dragUntilHittable(app, show)
      XCTAssertTrue(show.isHittable, "\(size)")
      XCTAssertLessThanOrEqual(show.frame.maxX, window.maxX + 0.5, "\(size)")
      app.terminate()
    }
  }
}
