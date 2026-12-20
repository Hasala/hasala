import XCTest

/// Your profile, Recurring and Accounts at the largest text size: the accessibility audit needs
/// the real app. What the profile's rows and pages say and do is in
/// HasalaTests/Screens/ProfileScreenContractTests.
final class ProfileUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  private func launchHome(_ scenario: String = "maya", arguments: [String] = []) -> XCUIApplication {
    let app = launch(scenario: scenario, arguments: arguments)
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15))
    return app
  }

  @MainActor
  private func openProfile(_ app: XCUIApplication) {
    app.buttons["header.profile"].firstMatch.tap()
    XCTAssertTrue(el(app, "profile.name").waitForExistence(timeout: uiWait))
  }

  @MainActor
  private func bringUp(_ app: XCUIApplication, _ element: XCUIElement) -> Bool {
    let height = app.frame.height
    for _ in 0..<16 {
      guard element.exists else { return false }
      let frame = element.frame
      if frame.minY >= 140, frame.maxY <= height - 160 { return true }
      let up = frame.maxY > height - 160
      let distance = min(0.35, (up ? frame.maxY - (height - 200) : 180 - frame.minY) / height)
      let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.3))
      let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 - distance : 0.3 + distance))
      from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.3)
    }
    return element.isHittable
  }

  @MainActor
  func testProfileAtLargeTextSizes() throws {
    let app = launchHome(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])

    openProfile(app)
    try audit(app, atLargeText: true)
    for id in ["profile.rules", "profile.security", "profile.gravatar", "profile.signOut"] {
      XCTAssertTrue(bringUp(app, el(app, id)), "could not reach \(id)")
      attach(app, "AX3 · Profile · \(id)")
      try audit(app, atLargeText: true)
    }

    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
      .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
    tap(app, "profile.bills")
    XCTAssertTrue(el(app, "bills.next14").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    for id in ["bills.paid.axa", "bills.track.apple-bill", "bill.dewa"] {
      XCTAssertTrue(bringUp(app, el(app, id)), "could not reach \(id)")
      attach(app, "AX3 · Recurring · \(id)")
      try audit(app, atLargeText: true)
    }
    tap(app, "bill.dewa")
    XCTAssertTrue(el(app, "bills.detail.dewa").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    attach(app, "AX3 · DEWA")
    back(app)
    back(app)

    tap(app, "profile.accounts")
    XCTAssertTrue(el(app, "accounts.netWorth").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    XCTAssertTrue(bringUp(app, el(app, "accounts.row.cash")))
    attach(app, "AX3 · Accounts")
    try audit(app, atLargeText: true)

    back(app)
    let toggle = merchantSuggestionsSwitch(app)
    attach(app, "AX3 · Profile · Cloud suggestions")
    try audit(app, atLargeText: true)
    flip(app, toggle)
    let sheet = el(app, "merchantSuggestions.sheet")
    XCTAssertTrue(sheet.waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Merchant suggestions · consent")
    try audit(app, atLargeText: true, overSheet: true)
    tap(app, "merchantSuggestions.notNow")
    XCTAssertTrue(sheet.waitForNonExistence(timeout: uiWait))
    XCTAssertEqual(toggle.value as? String, "0")
  }

  @MainActor
  private func flip(_ app: XCUIApplication, _ toggle: XCUIElement) {
    let knob = toggle.switches.firstMatch
    if knob.exists { knob.tap() } else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
  }

  @MainActor
  private func merchantSuggestionsSwitch(_ app: XCUIApplication) -> XCUIElement {
    let toggle = app.switches["profile.merchantSuggestions"].firstMatch
    XCTAssertTrue(toggle.waitForExistence(timeout: uiWait), "Cloud suggestions is missing")
    XCTAssertTrue(app.staticTexts["Cloud suggestions"].exists)
    XCTAssertTrue(bringUp(app, toggle), "could not reach Merchant suggestions")
    if toggle.value as? String == "1" {
      flip(app, toggle)
      XCTAssertTrue(toggle.waitForValue("0"))
    }
    return toggle
  }
}
