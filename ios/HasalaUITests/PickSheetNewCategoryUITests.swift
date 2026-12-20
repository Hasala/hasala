import XCTest

/// The New category form's rules are checked in-process (HasalaTests/Screens/NewCategoryScreenContractTests).
/// What stays needs the real app: the keyboard over the deck, and the form at the largest text sizes.
final class PickSheetNewCategoryUITests: XCTestCase {
  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  static let alNoor = "bl-alnoor-t-2"

  /// Launches the backlog with the Review tab's first deck starting at one card, and shows it.
  @MainActor
  func launchDeck(
    at id: String = PickSheetNewCategoryUITests.alNoor, arguments: [String] = [], file: StaticString = #filePath, line: UInt = #line
  ) -> XCUIApplication {
    let app = launch(scenario: "mayaBacklog", arguments: arguments + reviewStart(id))
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 30), file: file, line: line)
    openReviewTab(app, file: file, line: line)
    XCTAssertTrue(el(app, "review.position").waitForLabel("1 of 30"), "the deck did not open at \(id)", file: file, line: line)
    return app
  }

  /// Opens Need's pick sheet from its pill. (Dragging the card now files it on a category; the
  /// drag is ReviewDeckGestureTests'.)
  @MainActor
  func openNeed(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    tap(app, "review.pill.need", opening: "pick.close", file: file, line: line)
    XCTAssertTrue(app.staticTexts["Need · which one?"].exists, file: file, line: line)
  }

  @MainActor
  func toTheEnd(_ app: XCUIApplication, up: Bool = true) {
    for _ in 0..<2 {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.6 : 0.3))
        .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.3 : 0.6)),
               withVelocity: .default, thenHoldForDuration: 0.3)
    }
    waitForStill(app)
  }

  @MainActor
  func deckFrames(
    _ app: XCUIApplication, _ ids: [String] = ["review.position", "review.more", "review.period"],
    file: StaticString = #filePath, line: UInt = #line
  ) -> [String: CGRect] {
    var frames: [String: CGRect] = [:]
    for id in ids {
      let e = el(app, id)
      XCTAssertTrue(e.waitForExistence(timeout: uiWait), "\(id) is missing", file: file, line: line)
      frames[id] = e.frame
    }
    return frames
  }

  @MainActor
  func testTheDeckStaysPutWhenTheNameFieldHasTheKeyboard() throws {
    let app = launchDeck()
    waitForStill(app)
    let atRest = deckFrames(app)
    openNeed(app)
    tap(app, "pick.newCategory", opening: "pick.newCategory.name")
    let name = el(app, "pick.newCategory.name")
    XCTAssertTrue(name.waitForKeyboardFocus())
    name.typeText("Coffee\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiWait))
    waitForStill(app)
    XCTAssertEqual(deckFrames(app), atRest, "the deck moved under the sheet")
    let card = deckFrames(app, ["review.card"])

    type(" beans", into: name)
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: uiWait))
    waitForStill(app)
    attach(app, "Review · New category · keyboard over the deck")
    XCTAssertEqual(deckFrames(app), atRest, "the deck moved with the keyboard")
    XCTAssertEqual(deckFrames(app, ["review.card"]), card, "the card moved with the keyboard")
    XCTAssertTrue(name.isHittable)
    XCTAssertLessThanOrEqual(name.frame.maxY, keyboard.frame.minY, "the name field is under the keyboard")
  }

  @MainActor
  func testTheFormReadsAtTheLargestTextSizes() throws {
    let app = launchDeck(arguments: Self.largeText)
    tap(app, "review.pill.need", opening: "pick.close")
    let row = el(app, "pick.newCategory")
    XCTAssertTrue(row.waitForExistence(timeout: uiWait))
    toTheEnd(app)
    XCTAssertTrue(row.isHittable)
    XCTAssertGreaterThanOrEqual(row.frame.height, 44)
    attach(app, "Review · Pick a need · New category row · accessibility3")
    try audit(app, atLargeText: true, overSheet: true)
    row.tap()
    XCTAssertTrue(el(app, "pick.newCategory.name").waitForExistence(timeout: uiWait))

    // A taken name: the refusal sits between the field and the icons, whole, at this size.
    type(app, "pick.newCategory.name", "Groceries\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiWait))
    tap(app, "pick.newCategory.save")
    let refusal = el(app, "pick.newCategory.refusal")
    XCTAssertTrue(refusal.waitForLabel("You already have a category named Groceries."), refusal.label)
    let name = el(app, "pick.newCategory.name")
    XCTAssertGreaterThanOrEqual(refusal.frame.minY, name.frame.maxY)
    XCTAssertLessThanOrEqual(refusal.frame.maxY, el(app, "pick.newCategory.icon.tag").frame.minY)
    XCTAssertGreaterThan(refusal.frame.height, name.frame.height)
    XCTAssertTrue(app.windows.firstMatch.frame.contains(refusal.frame))
    attach(app, "Review · New category · name taken · accessibility3")
    // The audit reports the wrapped refusal as clipped; its frame checks above say it is whole.
    try audit(app, overSheet: true)
    try app.performAccessibilityAudit(for: .textClipped) { issue in
      issue.element?.identifier == "pick.newCategory.refusal"
    }

    name.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiWait))
    name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Groceries".count + 2) + "Coffee beans\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiWait))
    let back = el(app, "pick.newCategory.back")
    XCTAssertTrue(back.isHittable)
    XCTAssertGreaterThanOrEqual(back.frame.width, 44)
    XCTAssertGreaterThanOrEqual(back.frame.height, 44)
    XCTAssertEqual(el(app, "pick.newCategory.title").label, "Need · new category")
    attach(app, "Review · New category · form · accessibility3")
    try audit(app, atLargeText: true, overSheet: true)
    let icon = el(app, "pick.newCategory.icon.flag")
    toTheEnd(app)
    XCTAssertTrue(icon.isHittable)
    XCTAssertGreaterThanOrEqual(icon.frame.height, 44)
    attach(app, "Review · New category · icons · accessibility3")
    try audit(app, atLargeText: true, overSheet: true)
    XCTAssertTrue(el(app, "pick.newCategory.icon.dining").isSelected)
    let save = el(app, "pick.newCategory.save")
    XCTAssertTrue(reveal(app, save))
    XCTAssertGreaterThanOrEqual(save.frame.height, 44)
    tap(app, "pick.newCategory.save")
    XCTAssertTrue(app.staticTexts["Sorted into Coffee beans"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "review.position").waitForLabel("2 of 30"))
  }
}
