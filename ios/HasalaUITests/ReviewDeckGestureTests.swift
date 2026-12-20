import XCTest

/// Only what needs a real finger. What the deck does with a sort is checked against its spec
/// in HasalaTests/Spec, and what the screen shows is checked there too, in-process.
final class ReviewDeckGestureTests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  @MainActor
  func testDraggingOntoACategoryFilesItWithoutASheet() {
    let app = launch(scenario: "maya")
    let deck = ReviewDeckDriver(app: app, wait: uiWait)
    deck.open()
    XCTAssertEqual(deck.position, "1 of 6")
    deck.dropOnACategory(.right)
    XCTAssertTrue(deck.waitForToast().contains("Sorted into "))
    XCTAssertFalse(deck.sheetIsOpen)
    XCTAssertEqual(deck.position, "2 of 6")
  }

  @MainActor
  func testDroppingOnMoreAsksWhichCategoryOnAShortSheet() {
    let app = launch(scenario: "maya")
    let deck = ReviewDeckDriver(app: app, wait: uiWait)
    deck.open()
    deck.dropOnMore(.left)
    deck.waitForSheet()
    XCTAssertTrue((1...4).contains(deck.tiles.count), "the sheet shows \(deck.tiles.count) tiles")
    deck.tiles[0].tap()
    XCTAssertTrue(deck.waitForToast().contains("Sorted into "))
    XCTAssertEqual(deck.position, "2 of 6")
  }

  @MainActor
  func testAShortDragPutsTheCardBack() {
    let app = launch(scenario: "maya")
    let deck = ReviewDeckDriver(app: app, wait: uiWait)
    deck.open()
    // Every direction: a short drag must never commit.
    for nudge in [CGVector(dx: 60, dy: 0), CGVector(dx: -60, dy: 0), CGVector(dx: 0, dy: -50), CGVector(dx: 0, dy: 50)] {
      deck.nudge(by: nudge)
      XCTAssertFalse(deck.sheetIsOpen, "a short drag of \(nudge) opened the sheet")
      XCTAssertEqual(deck.position, "1 of 6", "a short drag of \(nudge) moved the deck on")
      XCTAssertFalse(deck.toast.exists, "a short drag of \(nudge) said: \(deck.toastWords)")
    }
  }
}
