import XCTest

/// Release flows that need the real app: the tab bar, typing into search, and a launch argument
/// only the app process reads. What each screen shows or hides is checked in-process by
/// HasalaTests/ReleaseSurfaceAuditTests, run by ios/scripts/test-release-surface.sh.
final class ReleaseSurfaceTests: ReleaseSurfaceTestCase {
  @MainActor
  func testTheTabBarShowsOnlyWhatWorks() throws {
    let app = launchRelease()
    let tabBar = app.tabBars.firstMatch
    XCTAssertEqual(tabBar.buttons.count, 5, "tabs: \(tabBar.buttons.allElementsBoundByIndex.map(\.label))")
    for tab in ["Home", "Projects", "Review", "Activity", "Add a transaction"] {
      XCTAssertTrue(tabBar.buttons[tab].exists, "no \(tab) tab")
    }
    XCTAssertFalse(tabBar.buttons["Plan"].exists, "Plan is in the tab bar")
  }

  @MainActor
  func testSearchFindsAndOpensATransaction() throws {
    let app = launchRelease()
    app.buttons["header.search"].firstMatch.tap()
    assertPresent(app, ["search.placeholder", "search.ask.dining", "search.ask.rent", "search.ask.carrefour"], "Search")

    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: uiWait))
    type("carre", into: field)
    let result = el(app, "search.txn.carrefour")
    XCTAssertTrue(result.waitForExistence(timeout: uiWait), "carre found no Carrefour")
    XCTAssertTrue(el(app, "search.top").exists)
    XCTAssertFalse(el(app, "search.placeholder").exists)

    result.tap()
    XCTAssertTrue(el(app, "txn.merchant").waitForLabel("Carrefour"))
  }

  @MainActor
  func testAQuestionAnswersOrFallsBackToWords() throws {
    let app = launchRelease()
    app.buttons["header.search"].firstMatch.tap()
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: uiWait))
    type("carrefour september", into: field)
    XCTAssertTrue(el(app, "search.ask.thinking").waitForNonExistence(timeout: 30), "the question never settled")
    let answered = el(app, "search.answer").waitForExistence(timeout: 2)
    if !answered {
      XCTAssertTrue(el(app, "search.txn.carrefour").exists, "the names in the question found nothing")
    }
    attach(app, answered ? "Search · Release · answered" : "Search · Release · keyword fallback")
  }

  /// `-HasalaLockedTexts` is read from the app's own arguments, so this stays a UI test.
  @MainActor
  func testTheNoticeAfterUnlock() throws {
    let app = launch(scenario: "textsWorking", release: true, arguments: ["-HasalaLockedTexts", "1"])
    let alert = app.alerts["Bank texts while locked"]
    XCTAssertTrue(alert.waitForExistence(timeout: 30), "the notice did not show")
    XCTAssertEqual(
      alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 text that looks like a payment arrived'")).count, 1)
    alert.buttons["OK"].tap()
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15), "Home did not appear")
  }
}
