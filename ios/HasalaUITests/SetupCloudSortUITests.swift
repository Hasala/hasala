import XCTest

final class SetupCloudSortUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testReviewAsksOnceAndTurnOnSorts() throws {
    let app = launch(scenario: nil, screen: "review.cloudSort")
    let card = el(app, "review.cloudSort")
    XCTAssertTrue(card.waitForExistence(timeout: 30))
    XCTAssertTrue(card.label.contains("Sort the rest with Cloudflare AI?"), card.label)
    XCTAssertTrue(el(app, "review.card").exists, "the ask hid the queue")
    attach(app, "Review · Sort the rest with Cloudflare AI?")
    try audit(app)
    tap(app, "review.cloudSort", opening: "sort.turnOn")
    XCTAssertTrue(app.staticTexts["Only the merchant name"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.staticTexts["What's not sent"].exists)
    attach(app, "Review · What Cloudflare sees")
    try audit(app, overSheet: true)
    tap(app, "sort.turnOn")
    XCTAssertTrue(card.waitForNonExistence(timeout: uiWait), "the ask stayed after Turn on")
    XCTAssertTrue(el(app, "review.card").exists)
  }

  @MainActor
  func testNotNowLeavesItOff() throws {
    let app = launch(scenario: nil, screen: "review.cloudSort")
    tap(app, "review.cloudSort", timeout: 30)
    tap(app, "sort.notNow")
    XCTAssertTrue(el(app, "review.cloudSort").waitForNonExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "review.card").exists)
    XCTAssertFalse(el(app, "review.sort.card").exists, "Not now offered a run")
    app.tabBars.firstMatch.buttons["Home"].tap()
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: uiWait))
    openReviewTab(app)
    XCTAssertTrue(el(app, "review.card").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "review.cloudSort").exists, "asked again after Not now")
  }

  @MainActor
  func testTheAskComesBeforeTheImport() throws {
    let app = launch(scenario: nil, screen: "review.cloudSort.importing")
    XCTAssertTrue(el(app, "review.cloudSort").waitForExistence(timeout: 30))
    XCTAssertFalse(el(app, "review.slot.importing").exists, "two rows above the stack")
    tap(app, "review.cloudSort")
    tap(app, "sort.notNow")
    XCTAssertTrue(el(app, "review.slot.importing").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "review.cloudSort").exists)
  }

  @MainActor
  func testNotAskedWhenTheBuildDoesNotOfferIt() throws {
    let app = launch(scenario: "maya")
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15))
    openReviewTab(app)
    XCTAssertTrue(el(app, "review.card").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "review.cloudSort").exists)
  }

  @MainActor
  func testTheAskAtLargeTextSizes() throws {
    let app = launch(
      scenario: nil, screen: "review.cloudSort",
      arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    XCTAssertTrue(el(app, "review.cloudSort").waitForExistence(timeout: 30))
    attach(app, "AX3 · Review · Sort the rest")
    try audit(app, atLargeText: true)
    tap(app, "review.cloudSort", opening: "sort.turnOn")
    XCTAssertTrue(el(app, "sort.notNow").exists)
  }
}
