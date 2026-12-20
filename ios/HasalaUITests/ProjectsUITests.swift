import XCTest

/// Projects' flows are checked in-process (HasalaTests/Screens/ProjectsScreenContractTests). What stays is
/// the accessibility audit at a large text size.
final class ProjectsUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  private func launchProjects(arguments: [String] = []) -> XCUIApplication {
    let app = launch(scenario: "maya", motion: "off", arguments: arguments)
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15))
    app.tabBars.firstMatch.buttons["Projects"].tap()
    XCTAssertTrue(el(app, "projects.new").waitForExistence(timeout: uiWait))
    return app
  }

  @MainActor
  private func makeKitchen(_ app: XCUIApplication, large: Bool = false) throws {
    let new = el(app, "projects.new")
    XCTAssertTrue(reveal(app, new))
    attach(app, large ? "AX3 · Projects tab" : "Projects tab")
    new.tap()
    let name = el(app, "projectEditor.name")
    XCTAssertTrue(name.waitForExistence(timeout: uiWait))
    attach(app, large ? "AX3 · New project" : "New project")
    try audit(app, overSheet: true)
    if large { try auditClipping(app) }
    type("Kitchen refresh", into: name)
    type(app, "projectEditor.budget", "8000")
    tap(app, "projectEditor.icon.rent")
    attach(app, large ? "AX3 · New project · Filled" : "New project · Filled")
    tap(app, "projectEditor.save", opening: "project.hero")
    // The toast covers the page; audit what is under it once it goes.
    XCTAssertTrue(app.staticTexts["Kitchen refresh created"].waitForNonExistence(timeout: 10))
  }

  @MainActor
  func testProjectsAtLargeText() throws {
    let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
    let app = launchProjects(arguments: large)
    try makeKitchen(app, large: true)
    attach(app, "AX3 · Project · Kitchen refresh")
    try audit(app)
    try auditClipping(app)
    for id in ["project.countInPlan", "project.addTransactions", "project.markComplete"] {
      XCTAssertTrue(reveal(app, el(app, id)), "could not reach \(id)")
      try audit(app)
      try auditClipping(app)
    }
    tap(app, "project.addTransactions", opening: "projectAdd.merchant")
    attach(app, "AX3 · Add transactions")
    try audit(app)
    try auditClipping(app)
    back(app)
    back(app)
    XCTAssertTrue(el(app, "projects.new").waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Projects")
    try audit(app)
    try auditClipping(app)
    XCTAssertTrue(reveal(app, el(app, "projects.project.japan")))
    try audit(app)
    try auditClipping(app)
  }
}

/// The text-clipped audit at a large text size, minus labels that speak a figure in dirhams: the
/// label reads "8,000 dirhams" where the screen draws "8,000", so the audit measures more text than is
/// drawn and reports a clip that isn't there.
@MainActor
fileprivate func auditClipping(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
  var clipped: [String] = []
  try app.performAccessibilityAudit(for: .textClipped) { issue in
    guard let e = issue.element else { return true }
    if e.label.contains("dirhams") || e.elementType == .searchField { return true }
    clipped.append("'\(e.label)' [\(e.identifier)] \(e.frame)")
    return true
  }
  if !clipped.isEmpty { XCTFail("text clipped:\n" + clipped.joined(separator: "\n"), file: file, line: line) }
}
