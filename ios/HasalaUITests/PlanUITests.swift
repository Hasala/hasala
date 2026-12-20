import XCTest

/// The plan screens' figures and controls are checked in-process (HasalaTests/Screens/PlanScreenContractTests),
/// the money rules by PlanSpec. What stays needs the real app: the budget sheet's source picker (its button
/// can't be activated in-process) and target sizes, and layout and audits at large text sizes.
final class PlanUITests: XCTestCase {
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
  private func waitUntilStill(_ element: XCUIElement) {
    var last = element.frame
    for _ in 0..<20 {
      Thread.sleep(forTimeInterval: 0.25)
      let now = element.frame
      if now == last { return }
      last = now
    }
  }

  @MainActor
  func testABudgetRiseCanComeFromAnotherCategory() throws {
    let app = launch(screen: "plan.budget")
    let field = el(app, "budget.amount")
    XCTAssertTrue(field.waitForExistence(timeout: 15))
    waitUntilStill(el(app, "budget.close"))
    try audit(app)
    for button in ["Add 200", "Less", "More", "Close"] {
      let target = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'plan.more'", button)).firstMatch
      XCTAssertGreaterThanOrEqual(target.frame.height, 44, button)
    }
    app.buttons["Add 200"].tap()
    attach(app, "Plan · Dining budget · 1,800")
    let source = el(app, "budget.source")
    XCTAssertTrue(source.label.hasPrefix("Take it from"))
    source.tap()
    let travel = el(app, "source.travel")
    XCTAssertTrue(travel.waitForExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "source.rta").isSelected)
    attach(app, "Plan · Dining budget · Take it from")
    try audit(app)
    travel.tap()
    XCTAssertTrue(el(app, "budget.consequence").waitForExistence(timeout: uiWait))
    XCTAssertEqual(el(app, "budget.consequence").label, "Travel keeps 2,300 dirhams")
    for _ in 0..<12 { app.buttons["Add 200"].tap() }
    XCTAssertTrue(el(app, "budget.refusal").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "budget.save").isEnabled)
    for _ in 0..<24 { app.buttons["Less"].tap() }
    XCTAssertEqual(el(app, "budget.save").label, "Set to AED 1,800")
    el(app, "budget.save").tap()
    XCTAssertTrue(app.staticTexts["Moved to Dining"].waitForExistence(timeout: uiWait))
    back(app)
    let row = el(app, "plan.row.travel")
    XCTAssertTrue(reveal(app, row))
    XCTAssertTrue(row.label.hasPrefix("Travel, AED 2,300.00 left"), row.label)
  }


  @MainActor
  func testPlanAtLargeTextSizes() throws {
    let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
    let app = launchHome(arguments: large)

    openPlan(app)
    XCTAssertTrue(el(app, "plan.readyToAssign").waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Plan")
    try audit(app)
    // The "Ready to assign" overline wraps by design at this size, which the audit calls clipped.
    try auditClipping(app, ignoring: "Ready to assign")
    for id in ["plan.row.rent", "plan.row.insurance", "plan.row.dining", "plan.row.subscriptions",
               "plan.row.emergency-fund", "plan.project.japan"] {
      XCTAssertTrue(reveal(app, el(app, id)), "could not reach \(id)")
      attach(app, "AX3 · Plan · \(id)")
      try audit(app)
      try auditClipping(app)
    }

    let dining = el(app, "plan.row.dining")
    XCTAssertTrue(scroll(app, toShow: dining) || reveal(app, dining))
    dining.tap()
    XCTAssertTrue(el(app, "category.hero").waitForExistence(timeout: uiWait))
    try audit(app)
    try auditClipping(app)
    for id in ["plan.chart", "plan.txn.talabat-3", "plan.rule.r-zuma", "category.moveMoney"] {
      XCTAssertTrue(reveal(app, el(app, id)), "could not reach \(id)")
      attach(app, "AX3 · Plan · Dining · \(id)")
      try audit(app)
      try auditClipping(app)
    }

    tap(app, "category.changeBudget")
    XCTAssertTrue(el(app, "budget.amount").waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Plan · Dining budget")
    try audit(app)
    try auditClipping(app)
    XCTAssertTrue(reveal(app, el(app, "budget.save")))
    try audit(app)
    try auditClipping(app)
    tap(app, "budget.close")

    tap(app, "category.moveMoney")
    XCTAssertTrue(el(app, "move.amount").waitForExistence(timeout: uiWait))
    attach(app, "AX3 · Plan · Move money")
    try audit(app)
    try auditClipping(app)
    XCTAssertTrue(reveal(app, el(app, "move.save")))
    try audit(app)
    try auditClipping(app)
  }
}

/// The text-clipped audit at a large text size, minus labels that speak a figure in dirhams: the
/// label reads "8,000 dirhams" where the screen draws "8,000", so the audit measures more text than is
/// drawn and reports a clip that isn't there.
@MainActor
fileprivate func auditClipping(_ app: XCUIApplication, ignoring kept: String? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
  var clipped: [String] = []
  try app.performAccessibilityAudit(for: .textClipped) { issue in
    guard let e = issue.element else { return true }
    if e.label.contains("dirhams") || kept.map({ e.label.localizedCaseInsensitiveCompare($0) == .orderedSame }) == true || e.elementType == .searchField { return true }
    clipped.append("'\(e.label)' [\(e.identifier)] \(e.frame)")
    return true
  }
  if !clipped.isEmpty { XCTFail("text clipped:\n" + clipped.joined(separator: "\n"), file: file, line: line) }
}
