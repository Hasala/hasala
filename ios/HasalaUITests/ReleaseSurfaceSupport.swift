import XCTest

/// Launches the app with `-HasalaReleaseSurface` for the release flows that need the real app.
/// Copy and visibility on every screen are checked in-process by HasalaTests/ReleaseSurfaceAuditTests.
class ReleaseSurfaceTestCase: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func launchRelease(
    _ scenario: String = "maya", waitForHome: Bool = true, screen: String? = nil, arguments: [String] = []
  ) -> XCUIApplication {
    let app = launch(scenario: scenario, screen: screen, release: true, arguments: arguments)
    if waitForHome {
      XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15), "Home did not appear")
    }
    return app
  }

  @MainActor
  func assertAbsent(_ app: XCUIApplication, _ ids: [String], _ screen: String, line: UInt = #line) {
    for id in ids {
      XCTAssertFalse(app.descendants(matching: .any)[id].exists, "\(screen) offers \(id)", line: line)
    }
  }

  @MainActor
  func assertPresent(_ app: XCUIApplication, _ ids: [String], _ screen: String, line: UInt = #line) {
    for id in ids {
      XCTAssertTrue(el(app, id).waitForExistence(timeout: uiWait), "\(screen) is missing \(id)", line: line)
    }
  }

  @MainActor
  func assertNoText(_ app: XCUIApplication, _ phrases: [String], _ screen: String, line: UInt = #line) {
    for phrase in phrases {
      let hits = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", phrase))
      XCTAssertEqual(hits.count, 0, "\(screen) says '\(phrase)'", line: line)
    }
  }

  @MainActor
  func assertText(_ app: XCUIApplication, _ phrase: String, _ screen: String, line: UInt = #line) {
    let hit = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", phrase)).firstMatch
    XCTAssertTrue(hit.waitForExistence(timeout: uiWait), "\(screen) does not say '\(phrase)'", line: line)
  }
}
