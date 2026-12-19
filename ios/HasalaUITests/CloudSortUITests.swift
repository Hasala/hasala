import XCTest

final class CloudSortUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testTheImportingCardShowsWhileMailIsRead() throws {
    let app = launch(scenario: nil, screen: "review.importing")
    let card = el(app, "review.slot.importing")
    XCTAssertTrue(card.waitForExistence(timeout: 30))
    XCTAssertTrue(card.label.hasPrefix("Reading your mail, 312 so far. Start sorting."), card.label)
    XCTAssertTrue(el(app, "review.card").exists, "the import hid the queue")
    XCTAssertFalse(el(app, "review.sort.card").exists)
    XCTAssertFalse(el(app, "review.cloudSort").exists)
    attach(app, "Review · Reading your mail")
    try audit(app)
  }

  @MainActor
  func testTheImportOverAnEmptyQueueDoesNotInviteAStart() throws {
    let app = launch(scenario: nil, screen: "review.empty.importing")
    let card = el(app, "review.slot.importing")
    XCTAssertTrue(card.waitForExistence(timeout: 30))
    XCTAssertEqual(card.label, "Reading your mail, 312 so far. Transactions to sort show up here.")
    XCTAssertTrue(el(app, "review.done").exists)
    XCTAssertFalse(el(app, "review.card").exists)
    attach(app, "Review · Reading your mail, nothing to sort")
    try audit(app)
  }

  @MainActor
  func testUnreadMailIsReachableWhateverShowsAboveTheStack() throws {
    // Only one row shows above the stack. Under the ask or the import, unread mail is in the More menu.
    let cases: [(screen: String, phase: String?, slot: String, asRow: Bool)] = [
      ("review.unread.ask", nil, "review.cloudSort", false),
      ("review.unread.importing", nil, "review.slot.importing", false),
      ("review.unread", "running", "review.card", true),
      ("review.unread.empty", nil, "review.done", true),
    ]
    for c in cases {
      let name = "\(c.screen) \(c.phase ?? "")"
      let app = launch(scenario: nil, screen: c.screen, arguments: c.phase.map { ["-HasalaCloudSortPhase", $0] } ?? [])
      XCTAssertTrue(el(app, c.slot).waitForExistence(timeout: 30), name)
      let row = el(app, "review.tab.unreadable")
      if c.asRow {
        XCTAssertTrue(row.exists, name)
        XCTAssertTrue(row.label.contains("bank emails we couldn't read"), "\(name): \(row.label)")
      } else {
        XCTAssertFalse(row.exists, "\(name): two rows above the stack")
        tap(app, "review.more")
        // Menu items don't carry identifiers; find it by its words.
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "bank emails we")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: uiWait), name)
        XCTAssertTrue(item.label.contains("bank emails we couldn't read"), "\(name): \(item.label)")
      }
      app.terminate()
    }
  }

  @MainActor
  func testTheUnreadRowAtTheLargestSizes() throws {
    let cases: [(screen: String, phase: String?, slot: String)] = [
      ("review.unread", "running", "review.card"),
      ("review.unread.empty", nil, "review.done"),
    ]
    for c in cases {
      let name = "\(c.screen) \(c.phase ?? "")"
      var arguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
      if let phase = c.phase { arguments += ["-HasalaCloudSortPhase", phase] }
      let app = launch(scenario: nil, screen: c.screen, arguments: arguments)
      XCTAssertTrue(el(app, c.slot).waitForExistence(timeout: 30), name)
      let row = el(app, "review.tab.unreadable")
      XCTAssertTrue(row.exists, name)
      XCTAssertTrue(row.isHittable, name)
      XCTAssertTrue(row.label.contains("bank emails we couldn't read"), "\(name): \(row.label)")
      attach(app, "AX3 · Review · Unread mail under \(name)")
      try audit(app, atLargeText: true)
      app.terminate()
    }
  }

  @MainActor
  func testNoSortingCardShowsWhateverTheBackgroundStageIsDoing() throws {
    for phase in ["off", "running", "busy", "done"] {
      let app = launch(scenario: "maya", arguments: ["-HasalaCloudSortPhase", phase])
      XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 30), phase)
      openReviewTab(app)
      XCTAssertTrue(el(app, "review.card").waitForExistence(timeout: uiWait), phase)
      XCTAssertFalse(el(app, "review.sort.card").exists, phase)
      XCTAssertFalse(el(app, "review.cloudSort").exists, phase)
      XCTAssertFalse(app.staticTexts["Sorting with Cloudflare AI"].exists, phase)
      XCTAssertFalse(app.staticTexts["Sort with Cloudflare AI"].exists, phase)
      XCTAssertFalse(app.buttons["Check suggestions"].exists, phase)
      app.terminate()
    }
  }

  @MainActor
  func testTheDeckHoldsNoCardBackWhileCloudflareSorts() throws {
    let app = launch(scenario: "maya", arguments: ["-HasalaCloudSortPhase", "running"])
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 30))
    openReviewTab(app)
    XCTAssertTrue(el(app, "review.card").waitForExistence(timeout: uiWait))
    let position = el(app, "review.position")
    let card = el(app, "review.merchant")
    var merchants: Set<String> = []
    for i in 0..<6 {
      XCTAssertTrue(position.waitForLabel("\(i + 1) of 6"), position.label)
      let merchant = card.label.components(separatedBy: ", ")[0]
      XCTAssertTrue(merchants.insert(merchant).inserted, "card \(i + 1) shows \(merchant) again")
      if i == 0 {
        XCTAssertFalse(el(app, "review.waitingForCloud").exists)
        attach(app, "Review deck · while Cloudflare AI sorts")
        try audit(app)
      }
      tap(app, "review.skip")
    }
    XCTAssertTrue(el(app, "review.done").waitForExistence(timeout: uiWait))
  }

  @MainActor
  func testTheImportAtTheLargestSizes() throws {
    let app = launch(
      scenario: nil, screen: "review.importing",
      arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    XCTAssertTrue(el(app, "review.slot.importing").waitForExistence(timeout: 30))
    attach(app, "AX3 · Review · Reading your mail")
    try audit(app, atLargeText: true)
  }

  @MainActor
  func testProfileSendsCloudflaresSortingBack() throws {
    let app = launch(scenario: nil, screen: "profile.cloudSort")
    let row = el(app, "profile.cloudSendBack")
    XCTAssertTrue(row.waitForExistence(timeout: 30))
    XCTAssertTrue(bringUp(app, row), "could not reach Send back")
    XCTAssertFalse(el(app, "profile.cloudLastSort").exists)
    attach(app, "Profile · Cloud suggestions · Send back")
    try audit(app)

    row.tap()
    let alert = app.alerts["Send 104 payments back to Review?"]
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    alert.buttons["Send back"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["Sent 104 payments back to Review"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(row.waitForNonExistence(timeout: uiWait))
  }

  @MainActor
  func testTurningSuggestionsOnOffersNothingMore() throws {
    let app = launch(scenario: nil, screen: "profile.cloudSort", arguments: ["-HasalaCloudSortPhase", "idle"])
    let toggle = app.switches["profile.merchantSuggestions"].firstMatch
    XCTAssertTrue(toggle.waitForExistence(timeout: 30))
    XCTAssertTrue(bringUp(app, toggle))
    if toggle.value as? String == "1" {
      flip(toggle)
      XCTAssertTrue(toggle.waitForValue("0"))
    }
    flip(toggle)
    tap(app, "merchantSuggestions.turnOn")
    XCTAssertTrue(el(app, "merchantSuggestions.sheet").waitForNonExistence(timeout: uiWait))
    XCTAssertTrue(toggle.waitForValue("1"))
    XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "turning on offered a sort")
    attach(app, "Profile · Merchant suggestions on")

    el(app, "profile.close").tap()
    openReviewTab(app)
    XCTAssertTrue(el(app, "review.card").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "review.sort.card").exists)

    el(app, "header.profile").tap()
    let again = app.switches["profile.merchantSuggestions"].firstMatch
    XCTAssertTrue(again.waitForExistence(timeout: uiWait))
    XCTAssertTrue(bringUp(app, again))
    flip(again)
    XCTAssertTrue(again.waitForValue("0"))
  }

  @MainActor
  private func flip(_ toggle: XCUIElement) {
    let knob = toggle.switches.firstMatch
    if knob.exists { knob.tap() } else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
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
}
