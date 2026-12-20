import XCTest

/// The Review deck as a UI test should speak of it: in the deck's actions, not element ids.
/// Every id and coordinate the deck's gesture tests need lives here, so a layout change edits
/// this file and no test.
@MainActor
struct ReviewDeckDriver {
  enum Side {
    case left, right

    private var x: CGFloat { self == .right ? 0.84 : 0.16 }
    /// The middle of the column of targets at that edge. Three categories sit above More, so the
    /// middle is always nearest a category, whichever way the layout shifts by a few points.
    var aCategory: CGVector { CGVector(dx: x, dy: 0.52) }
    /// Just past the bottom of the column, where More is the nearest target.
    var moreTarget: CGVector { CGVector(dx: x, dy: 0.645) }
  }

  let app: XCUIApplication
  let wait: TimeInterval

  private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

  var card: XCUIElement { el("review.card") }
  var position: String { el("review.position").label }
  var sheetIsOpen: Bool { el("pick.close").exists }
  var toast: XCUIElement { el("toast") }

  func open(file: StaticString = #filePath, line: UInt = #line) {
    app.tabBars.firstMatch.buttons["Review"].tap()
    XCTAssertTrue(card.waitForExistence(timeout: wait), "the deck did not show", file: file, line: line)
  }

  /// Drags the top card onto one of the categories offered at that side and lets go on it.
  func dropOnACategory(_ side: Side) {
    let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
    let to = app.coordinate(withNormalizedOffset: side.aCategory)
    from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
  }

  /// Drags the top card to More at that side: the way to ask for the whole list.
  func dropOnMore(_ side: Side) {
    let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
    let to = app.coordinate(withNormalizedOffset: side.moreTarget)
    from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
  }

  /// A slow drag of a few points from the middle of the card, held, then let go.
  func nudge(by offset: CGVector) {
    let middle = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(offset), withVelocity: 120, thenHoldForDuration: 0.3)
  }

  /// The tiles on the open sheet, in reading order.
  var tiles: [XCUIElement] {
    let all = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pick.' AND NOT (identifier IN %@)",
                                               ["pick.close", "pick.more", "pick.newCategory", "pick.alwaysUse"]))
    return (0..<all.count).map { all.element(boundBy: $0) }
  }

  func waitForSheet(file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(el("pick.close").waitForExistence(timeout: wait), "the sheet did not open", file: file, line: line)
  }

  func waitForToast(file: StaticString = #filePath, line: UInt = #line) -> String {
    XCTAssertTrue(toast.waitForExistence(timeout: wait), "no toast", file: file, line: line)
    return toastWords
  }

  /// The toast is a container; its words are the texts inside it.
  var toastWords: String {
    let texts = toast.descendants(matching: .staticText).allElementsBoundByIndex.map(\.label)
    return ([toast.label] + texts).filter { !$0.isEmpty }.joined(separator: " · ")
  }
}
