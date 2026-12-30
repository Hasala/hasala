import XCTest

final class InvestmentsUITests: XCTestCase {
  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
  static let nvidia = "investments.row.ibkr-1:NVDA.NASDAQ"
  static let emaar = "investments.row.h-emaar"
  static let qamar = "investments.row.h-qamar"

  override func setUp() {
    continueAfterFailure = false
  }

  /// Opens a debug screen. The screen names its own scenario unless one is given.
  @MainActor
  private func open(_ screen: String, scenario: String? = "maya", arguments: [String] = []) -> XCUIApplication {
    launch(scenario: scenario, screen: screen, motion: "off", arguments: arguments)
  }

  @MainActor
  private func openPage(_ screen: String = "investments", arguments: [String] = []) -> XCUIApplication {
    let app = open(screen, arguments: arguments)
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait), "Investments did not appear")
    return app
  }

  @MainActor
  private func toast(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: uiWait), "no toast \(title)", file: file, line: line)
  }

  @MainActor
  private func show(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
    let e = el(app, id)
    XCTAssertTrue(e.waitForExistence(timeout: uiWait), "\(id) is missing", file: file, line: line)
    XCTAssertTrue(reveal(app, e), "could not reach \(id)", file: file, line: line)
  }

  @MainActor
  private func labelled(_ app: XCUIApplication, _ text: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
  }

  /// Puts the keyboard away with the form's own Done, under the docked button, as a person would.
  @MainActor
  private func putKeyboardAway(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let done = el(app, "investments.keyboard.done")
    XCTAssertTrue(done.waitForExistence(timeout: uiWait), "the keyboard has no Done button", file: file, line: line)
    done.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiWait), "the keyboard stayed up",
                  file: file, line: line)
  }

  /// Taps the keys of the on-screen keyboard, as a person does, then waits for the form to settle. Text sent
  /// with typeText reaches the simulator as a hardware keyboard's, and the simulator then takes the
  /// on-screen keyboard down for a second or so: what sits above the keyboard can't be measured after it.
  @MainActor
  private func tapKeys(
    _ app: XCUIApplication, into field: XCUIElement, _ text: String, file: StaticString = #filePath,
    line: UInt = #line
  ) {
    XCTAssertTrue(field.waitForExistence(timeout: uiWait), "\(field) is missing", file: file, line: line)
    field.tap()
    XCTAssertTrue(field.waitForKeyboardFocus(), "\(field) did not get the keyboard", file: file, line: line)
    for character in text {
      let key = app.keyboards.keys[String(character)]
      XCTAssertTrue(key.waitForExistence(timeout: uiWait), "no \(character) key", file: file, line: line)
      key.tap()
    }
    waitForStill(app)
  }

  /// Types one key at a time, as a person does. A money field groups its digits as they come, and a key
  /// typed in the instant it regroups can be lost when keys come faster than anyone types.
  @MainActor
  private func typeKeys(_ app: XCUIApplication, _ id: String, _ text: String, file: StaticString = #filePath,
                        line: UInt = #line) {
    let field = el(app, id)
    XCTAssertTrue(field.waitForExistence(timeout: uiWait), "\(id) is missing", file: file, line: line)
    type(String(text.prefix(1)), into: field, file: file, line: line)
    for key in text.dropFirst() {
      field.typeText(String(key))
    }
  }

  // MARK: The page

  @MainActor
  func testThePageShowsWorthTheSplitAndEveryHolding() throws {
    let app = openPage()
    XCTAssertTrue(app.navigationBars["Investments"].exists)
    XCTAssertEqual(el(app, "investments.worth").label, "AED 189,405.00")
    XCTAssertTrue(el(app, "investments.putIn").label.contains("157,232"), el(app, "investments.putIn").label)
    let verdict = el(app, "investments.verdict").label
    XCTAssertTrue(verdict.contains("Up") && verdict.contains("32,172") && verdict.contains("20.5"), verdict)
    XCTAssertTrue(el(app, "investments.note").label.contains("Lumen Data was last checked"),
                  el(app, "investments.note").label)
    XCTAssertTrue(app.staticTexts["Where it is"].exists)
    attach(app, "Investments")
    try audit(app)

    // The switch changes what the split is by.
    XCTAssertTrue(el(app, "investments.split").exists)
    XCTAssertTrue(app.buttons["Type"].isSelected)
    XCTAssertTrue(labelled(app, "US shares").exists)
    app.buttons["Place"].tap()
    XCTAssertTrue(app.buttons["Place"].isSelected)
    XCTAssertTrue(labelled(app, "Interactive Brokers").waitForExistence(timeout: uiWait))
    app.buttons["Pricing"].tap()
    XCTAssertTrue(labelled(app, "Set by you").waitForExistence(timeout: uiWait))
    app.buttons["Type"].tap()

    // Every holding has a row, in its group.
    show(app, Self.nvidia)
    XCTAssertTrue(app.staticTexts["Holdings"].exists)
    XCTAssertTrue(app.staticTexts["Prices from Friday's close"].exists)
    XCTAssertTrue(el(app, Self.nvidia).label.contains("Nvidia"), el(app, Self.nvidia).label)
    attach(app, "investments-scrolled")
    try audit(app)
    for id in ["h-emaar", "h-salik", "h-fab", "h-qamar", "h-lumen", "ibkr-1:AAPL.NASDAQ", "ibkr-1:VOO.ARCA",
               "ibkr-1:cash:AED"] {
      show(app, "investments.row.\(id)")
    }
    show(app, "investments.add")
    attach(app, "Investments · End")
    try audit(app)
  }

  @MainActor
  func testAmountsHideOnThePageAndOnAHolding() throws {
    let app = openPage("investments.hidden")
    XCTAssertEqual(el(app, "investments.worth").label, "Amount hidden")
    XCTAssertFalse(el(app, "investments.putIn").label.contains("157,232"))
    XCTAssertFalse(app.staticTexts["189,405.00"].exists)
    show(app, Self.nvidia)
    XCTAssertFalse(el(app, Self.nvidia).label.contains("27,764"), el(app, Self.nvidia).label)
    attach(app, "Investments · Amounts hidden")
    el(app, Self.nvidia).tap()
    XCTAssertTrue(el(app, "holding.worth").waitForExistence(timeout: uiWait))
    XCTAssertEqual(el(app, "holding.worth").label, "Amount hidden")
    attach(app, "Holding · Amounts hidden")
  }

  @MainActor
  func testTheEmptyStateOffersToAdd() throws {
    let app = open("investments.empty", scenario: nil)
    XCTAssertTrue(app.staticTexts["No investments yet"].waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "investments.worth").exists)
    attach(app, "Investments · Empty")
    try audit(app)
    tap(app, "investments.add", opening: "investments.add.listed")
    XCTAssertTrue(el(app, "investments.add.broker").exists)
  }

  @MainActor
  func testAFailedSyncShowsInTheNoteAndKeepsTheHoldings() throws {
    let app = openPage("investments.syncFailed")
    let note = el(app, "investments.note")
    XCTAssertTrue(note.label.contains("Interactive Brokers did not answer. Last synced 3 days ago."), note.label)
    XCTAssertTrue(note.label.contains("Try again"), note.label)
    attach(app, "Investments · Sync failed")
    try audit(app)
    note.tap()
    // The mock fails again: the note stays, and so does everything it synced before.
    XCTAssertTrue(note.waitForExistence(timeout: uiWait))
    XCTAssertEqual(el(app, "investments.worth").label, "AED 189,405.00")
    show(app, Self.nvidia)
  }

  @MainActor
  func testLargeTextReflows() throws {
    let app = openPage(arguments: Self.largeText)
    XCTAssertEqual(el(app, "investments.worth").label, "AED 189,405.00")
    attach(app, "Investments · Large text")
    try audit(app, atLargeText: true)
    show(app, Self.qamar)
    attach(app, "Investments · Large text · Holdings")
    try audit(app, atLargeText: true)
    el(app, Self.qamar).tap()
    XCTAssertTrue(el(app, "holding.update").waitForExistence(timeout: uiWait))
    attach(app, "Holding · Large text")
    try audit(app, atLargeText: true)
  }

  @MainActor
  func testSheetsReflowAtLargeText() throws {
    var app = open("investments.add", arguments: Self.largeText)
    XCTAssertTrue(el(app, "investments.add.startup").waitForExistence(timeout: uiWait))
    attach(app, "Add an investment · Large text")
    try audit(app, atLargeText: true, overSheet: true)
    tap(app, "investments.add.startup", opening: "investments.form.name")
    attach(app, "Add a startup · Large text")
    try audit(app, atLargeText: true, overSheet: true)

    app = open("investments.connect", arguments: Self.largeText)
    XCTAssertTrue(el(app, "investments.connect.query").waitForExistence(timeout: uiWait))
    attach(app, "Connect · Large text")
    try audit(app, atLargeText: true, overSheet: true)

    app = open("investments.update.price", arguments: Self.largeText)
    XCTAssertTrue(el(app, "holding.event.price").waitForExistence(timeout: uiWait))
    attach(app, "Update price · Large text")
    try audit(app, atLargeText: true, overSheet: true)
  }

  // MARK: The other states

  @MainActor
  private func row(_ app: XCUIApplication, named name: String) -> XCUIElement {
    app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'investments.row.' AND label CONTAINS %@", name)
    ).firstMatch
  }

  @MainActor
  func testADownPageSaysDownInWords() throws {
    let app = openPage("investments.down")
    let verdict = el(app, "investments.verdict").label
    XCTAssertTrue(verdict.contains("Down") && verdict.contains("19,609.93"), verdict)
    attach(app, "Investments · Down")
    try audit(app)
  }

  @MainActor
  func testAHoldingWithNoRateIsLeftOutAndSaysSo() throws {
    let app = openPage("investments.noRate")
    XCTAssertEqual(el(app, "investments.worth").label, "AED 189,405.00", "a holding with no rate moved the total")
    let line = el(app, "investments.notCounted")
    XCTAssertTrue(line.exists, "nothing says a holding was left out")
    XCTAssertTrue(line.label.contains("EUR"), line.label)
    try audit(app)

    let lisbon = row(app, named: "Flat share in Lisbon")
    XCTAssertTrue(lisbon.waitForExistence(timeout: uiWait))
    XCTAssertTrue(reveal(app, lisbon))
    XCTAssertTrue(lisbon.label.contains("not counted"), lisbon.label)
    // Its group adds nothing to the total, so the header shows no figure: a bare 0.00 would read as worthless.
    let header = el(app, "investments.group.other")
    XCTAssertTrue(header.exists, "the group has no header")
    XCTAssertFalse(header.label.contains("0.00"), header.label)
    attach(app, "Investments · No rate · Row")
    try audit(app)
    lisbon.tap()
    XCTAssertTrue(el(app, "holding.notCounted").waitForExistence(timeout: uiWait))
    XCTAssertEqual(el(app, "holding.worth").label, "EUR 27,500.00")
    try audit(app)
  }

  @MainActor
  func testLongNamesWrap() throws {
    let app = openPage("investments.longNames")
    let building = row(app, named: "A one-fifth share of the family building")
    XCTAssertTrue(building.waitForExistence(timeout: uiWait))
    XCTAssertTrue(reveal(app, building))
    attach(app, "Investments · Long names")
    try audit(app)
    building.tap()
    XCTAssertTrue(el(app, "holding.worth").waitForExistence(timeout: uiWait))
    attach(app, "Holding · Long name")
    try audit(app)
  }

  @MainActor
  func testClosedHoldingsHaveTheirOwnSection() throws {
    let app = openPage("investments.closed")
    XCTAssertFalse(el(app, "investments.row.h-lumen").exists, "a closed holding is still listed as held")
    let closed = el(app, "investments.closed.h-lumen")
    XCTAssertTrue(closed.waitForExistence(timeout: uiWait))
    XCTAssertTrue(reveal(app, closed))
    XCTAssertTrue(closed.label.contains("Lumen Data"), closed.label)
    attach(app, "Investments · Closed")
    try audit(app)
    closed.tap()
    XCTAssertTrue(el(app, "holding.worth").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "holding.update").exists, "a closed holding offers an update")
    show(app, "holding.readOnly")
    XCTAssertTrue(el(app, "holding.readOnly").label.contains("closed"), el(app, "holding.readOnly").label)
    attach(app, "Holding · Closed")
  }

  // MARK: A holding

  @MainActor
  func testASyncedHoldingIsReadOnlyAndYourOwnIsNot() throws {
    let app = openPage()
    show(app, Self.nvidia)
    el(app, Self.nvidia).tap()
    XCTAssertTrue(el(app, "holding.worth").waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.navigationBars["Nvidia"].exists)
    XCTAssertEqual(el(app, "holding.worth").label, "AED 27,764.10")
    XCTAssertTrue(el(app, "holding.putIn").label.contains("19,996"), el(app, "holding.putIn").label)
    XCTAssertFalse(el(app, "holding.update").exists, "a synced holding offers no update")
    XCTAssertFalse(el(app, "holding.action.buy").exists)
    attach(app, "Holding · Synced")
    try audit(app)
    show(app, "holding.readOnly")
    XCTAssertTrue(app.staticTexts["Synced from Interactive Brokers"].exists)
    back(app)

    show(app, Self.qamar)
    el(app, Self.qamar).tap()
    XCTAssertTrue(el(app, "holding.update").waitForExistence(timeout: uiWait))
    XCTAssertEqual(el(app, "holding.worth").label, "AED 36,725.00")
    XCTAssertTrue(el(app, "holding.verdict").label.contains("At cost"), el(app, "holding.verdict").label)
    XCTAssertTrue(el(app, "holding.note").label.contains("You last checked this 7 months ago."))
    attach(app, "Holding · SAFE")
    try audit(app)
    // A SAFE counts money, not shares: money goes in and comes out until it converts (contract 11.5).
    for kind in ["buy", "sell", "convert", "payout", "writeoff"] { show(app, "holding.action.\(kind)") }
    XCTAssertTrue(el(app, "holding.action.buy").label.contains("Put in more"), el(app, "holding.action.buy").label)
    XCTAssertTrue(el(app, "holding.action.sell").label.contains("Took some out"), el(app, "holding.action.sell").label)
    XCTAssertTrue(el(app, "holding.update").label.contains("Update value"), el(app, "holding.update").label)
    attach(app, "Holding · SAFE · When it changes")
  }

  @MainActor
  func testUpdateAPrice() throws {
    let app = open("investments.holding.manual")
    XCTAssertTrue(el(app, "holding.worth").waitForExistence(timeout: uiWait))
    XCTAssertEqual(el(app, "holding.worth").label, "AED 16,140.00")
    tap(app, "holding.update", opening: "holding.event.price")
    XCTAssertTrue(app.navigationBars["Update price"].exists)
    XCTAssertEqual(el(app, "holding.event.price").value as? String, "13.45")
    replaceText(app, "holding.event.price", "14.2")
    XCTAssertTrue(app.staticTexts["1,200 shares are worth 17,040.00"].waitForExistence(timeout: uiWait))
    attach(app, "Update price")
    try audit(app, overSheet: true)
    tap(app, "holding.event.save")
    toast(app, "Price updated")
    XCTAssertTrue(el(app, "holding.worth").waitForLabel("AED 17,040.00"), el(app, "holding.worth").label)
  }

  @MainActor
  func testRemovingAnEntryAsksFirst() throws {
    let app = open("investments.holding.safe")
    show(app, "holding.event.e-qamar-mark")
    el(app, "holding.event.e-qamar-mark").tap()
    let alert = app.alerts["Remove this entry?"]
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    attach(app, "Remove an entry")
    alert.buttons["Cancel"].tap()
    XCTAssertTrue(el(app, "holding.event.e-qamar-mark").exists, "Cancel removed the entry")

    el(app, "holding.event.e-qamar-mark").tap()
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    alert.buttons["Remove"].tap()
    toast(app, "Entry removed")
    XCTAssertTrue(el(app, "holding.event.e-qamar-mark").waitForNonExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "holding.event.e-qamar-buy").exists)
  }

  // MARK: Adding

  @MainActor
  func testAddAStartupThenRemoveIt() throws {
    let app = openPage()
    tap(app, "investments.add.toolbar", opening: "investments.add.startup")
    XCTAssertTrue(app.navigationBars["Add an investment"].exists)
    for id in ["broker", "listed", "private", "other"] {
      XCTAssertTrue(el(app, "investments.add.\(id)").exists, "investments.add.\(id) is missing")
    }
    attach(app, "Add an investment")
    try audit(app, overSheet: true)

    tap(app, "investments.add.startup", opening: "investments.form.name")
    XCTAssertTrue(app.navigationBars["Startup"].exists)
    XCTAssertFalse(el(app, "investments.form.save").isEnabled, "Add is on before anything is typed")
    type(app, "investments.form.name", "Nujoom Labs")
    typeKeys(app, "investments.form.putIn", "25000")
    XCTAssertEqual(el(app, "investments.form.putIn").value as? String, "25,000")
    attach(app, "Add a startup")

    // Typed work is asked about before it is thrown away. A tap outside the question keeps it.
    back(app)
    tap(app, "investments.add.close")
    XCTAssertTrue(app.staticTexts["Discard this investment?"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(el(app, "discard.confirm").exists)
    attach(app, "Discard an investment")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
    XCTAssertTrue(el(app, "discard.confirm").waitForNonExistence(timeout: uiWait))
    tap(app, "investments.add.startup", opening: "investments.form.name")
    XCTAssertEqual(el(app, "investments.form.name").value as? String, "Nujoom Labs", "going back lost what was typed")

    tap(app, "investments.form.save")
    toast(app, "Added Nujoom Labs")
    let row = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH 'investments.row.' AND label CONTAINS 'Nujoom Labs'")
    ).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: uiWait), "the new holding has no row")
    XCTAssertTrue(reveal(app, row))
    row.tap()
    XCTAssertTrue(el(app, "holding.worth").waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.navigationBars["Nujoom Labs"].exists)

    tap(app, "holding.more")
    let remove = app.buttons["Remove"].firstMatch
    XCTAssertTrue(remove.waitForExistence(timeout: uiWait))
    remove.tap()
    let alert = app.alerts["Remove Nujoom Labs?"]
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    attach(app, "Remove a holding")
    alert.buttons["Remove"].tap()
    toast(app, "Removed Nujoom Labs")
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait), "it did not go back to the page")
    XCTAssertTrue(row.waitForNonExistence(timeout: uiWait))
  }

  // MARK: The broker

  @MainActor
  func testConnectTheBroker() throws {
    let app = open("investments.connect")
    let connect = el(app, "investments.connect.submit")
    XCTAssertTrue(connect.waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.navigationBars["Interactive Brokers"].exists)
    XCTAssertTrue(app.staticTexts["Read-only, by design"].exists)
    XCTAssertFalse(connect.isEnabled, "Connect is on with nothing typed")
    attach(app, "Connect Interactive Brokers")
    try audit(app, overSheet: true)

    type(app, "investments.connect.query", "0")
    // With the keyboard up, the docked Connect button covers the token field.
    putKeyboardAway(app)
    type(app, "investments.connect.token", "made-up-token")
    // The token is never shown back.
    XCTAssertNotEqual(el(app, "investments.connect.token").value as? String, "made-up-token")
    XCTAssertFalse(app.staticTexts["made-up-token"].exists)
    putKeyboardAway(app)
    tap(app, "investments.connect.submit")
    let error = el(app, "investments.connect.error")
    XCTAssertTrue(error.waitForExistence(timeout: uiWait), "a refused query shows no reason")
    XCTAssertTrue(labelled(app, "couldn't find that query").exists)
    attach(app, "Connect · Refused")

    replaceText(app, "investments.connect.query", "123456")
    putKeyboardAway(app)
    tap(app, "investments.connect.submit")
    toast(app, "Interactive Brokers connected")
    XCTAssertTrue(connect.waitForNonExistence(timeout: uiWait), "the sheet stayed open")
    // A removal is final, so the link made again is a new connection, with rows of its own.
    let nvidia = row(app, named: "Nvidia")
    XCTAssertTrue(nvidia.waitForExistence(timeout: uiWait), "the synced holdings have no rows")
    XCTAssertTrue(reveal(app, nvidia))
    XCTAssertFalse(el(app, Self.nvidia).exists, "a removed connection's holding came back")
  }

  @MainActor
  func testRemovingTheBrokerAsksFirst() throws {
    let app = open("investments.connect.connected")
    let status = el(app, "investments.connect.status")
    XCTAssertTrue(status.waitForExistence(timeout: uiWait))
    XCTAssertTrue(status.label.contains("Connected"), status.label)
    XCTAssertFalse(el(app, "investments.connect.token").exists, "a working connection asks for no token")
    XCTAssertTrue(el(app, "investments.connect.refresh").exists)
    attach(app, "Interactive Brokers · Connected")
    try audit(app, overSheet: true)

    tap(app, "investments.connect.remove")
    let alert = app.alerts["Remove Interactive Brokers?"]
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    attach(app, "Remove Interactive Brokers")
    alert.buttons["Cancel"].tap()
    XCTAssertTrue(status.exists, "Cancel removed the connection")

    tap(app, "investments.connect.remove")
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    alert.buttons["Remove"].tap()
    toast(app, "Removed Interactive Brokers")
    XCTAssertTrue(status.waitForNonExistence(timeout: uiWait), "the sheet stayed open")
    XCTAssertTrue(el(app, "investments.worth").waitForLabel("AED 113,487.50"), el(app, "investments.worth").label)
    show(app, Self.emaar)
    XCTAssertFalse(el(app, Self.nvidia).exists, "a synced holding outlived its connection")
  }

  // MARK: The ways in

  @MainActor
  func testHomeAndProfileOpenThePage() throws {
    let app = launch(scenario: "maya", motion: "off")
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: uiWait))
    show(app, "widget.investments")
    XCTAssertTrue(el(app, "widget.investments").label.contains("Investments"), el(app, "widget.investments").label)
    attach(app, "Home · Investments widget")
    el(app, "widget.investments").tap()
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait), "the widget did not open the page")
    back(app)

    app.buttons["header.profile"].firstMatch.tap()
    show(app, "profile.investments")
    XCTAssertTrue(el(app, "profile.investments").label.contains("8 holdings and cash"),
                  el(app, "profile.investments").label)
    el(app, "profile.investments").tap()
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait), "Profile did not open the page")
    XCTAssertEqual(el(app, "investments.worth").label, "AED 189,405.00")
    attach(app, "Investments · In Profile")
    // Sheets open over the profile sheet from here.
    tap(app, "investments.add.toolbar", opening: "investments.add.listed")
    tap(app, "investments.add.close")
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait))
  }

  /// The surface a Release build shows offers Investments the same way: the widget opens the page, Profile
  /// has the row and the gallery has the widget.
  @MainActor
  func testTheReleaseSurfaceOffersInvestments() throws {
    let app = launch(scenario: "maya", release: true, motion: "off")
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: uiWait))
    let widget = app.buttons["widget.investments"]
    XCTAssertTrue(widget.waitForExistence(timeout: uiWait), "the widget opens nothing on the release surface")
    XCTAssertTrue(scroll(app, toShow: widget))
    widget.tap()
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait), "the widget did not open the page")
    XCTAssertEqual(el(app, "investments.worth").label, "AED 189,405.00")
    attach(app, "Release · Investments")
    try audit(app)
    back(app)

    app.buttons["header.profile"].firstMatch.tap()
    show(app, "profile.investments")
    attach(app, "Release · Profile · Investments")
    el(app, "profile.close").tap()
    XCTAssertTrue(el(app, "profile.investments").waitForNonExistence(timeout: uiWait))

    tap(app, "home.addWidget", opening: "gallery.sheet")
    let tile = el(app, "gallery.investments")
    XCTAssertTrue(tile.exists, "the gallery leaves Investments out")
    XCTAssertEqual(tile.value as? String, "On Home")
  }

  // MARK: Typing

  /// Return ends a name: no line break goes into it and the keyboard goes away.
  @MainActor
  func testReturnEndsAName() throws {
    let app = open("investments.add")
    tap(app, "investments.add.listed", opening: "investments.form.name")
    type(app, "investments.form.name", "Dubai Islamic Bank\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiWait), "Return left the keyboard up")
    XCTAssertEqual(el(app, "investments.form.name").value as? String, "Dubai Islamic Bank")
  }

  /// While typing, the field shows above the docked button, the button above the form's Done and the Done
  /// above the keyboard, with no scrolling, down to the last field. The button stays put from one field to
  /// the next and can be tapped with the keyboard still up.
  @MainActor
  func testTheFieldAndTheButtonClearTheKeyboardBar() throws {
    let app = open("investments.event.buy")
    tapKeys(app, into: el(app, "holding.event.units"), "300")
    let done = el(app, "investments.keyboard.done")
    XCTAssertTrue(done.waitForExistence(timeout: uiWait), "the form has no Done while typing")
    XCTAssertFalse(app.toolbars.buttons["Done"].exists, "the keyboard's own Done bar is back")
    let save = el(app, "holding.event.save")
    let first = save.frame
    let amount = el(app, "holding.event.amount")
    tapKeys(app, into: amount, "4200")
    XCTAssertEqual(amount.value as? String, "4,200")
    let keyboard = app.keyboards.firstMatch
    // No scrolling: the field being typed in shows above the button, the button above Done, Done above
    // the keyboard; and the button has not moved since the first field.
    XCTAssertLessThanOrEqual(amount.frame.maxY, save.frame.minY + 1, "the field is under the button")
    XCTAssertLessThanOrEqual(save.frame.maxY, done.frame.minY + 1, "the button is under Done")
    XCTAssertLessThanOrEqual(done.frame.maxY, keyboard.frame.minY + 1, "Done is under the keyboard")
    XCTAssertEqual(save.frame.minY, first.minY, accuracy: 2, "the button moved between fields")
    attach(app, "Bought more · Number pad up · Button clear")
    // The last field before the button, on the full keyboard: brought out from under the button by
    // scrolling the fields, as a person would.
    let date = app.staticTexts["Bought on"]
    let from = date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    from.press(
      forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -250)), withVelocity: .default,
      thenHoldForDuration: 0.3)
    waitForStill(app)
    let note = el(app, "holding.event.note")
    XCTAssertTrue(note.isHittable, "the note cannot be reached with the keyboard up")
    note.tap()
    XCTAssertTrue(note.waitForKeyboardFocus(), "the note did not get the keyboard")
    waitForStill(app)
    XCTAssertLessThanOrEqual(note.frame.maxY, save.frame.minY + 1, "the note is under the button")
    XCTAssertLessThanOrEqual(save.frame.maxY, done.frame.minY + 1, "the button is under Done")
    XCTAssertLessThanOrEqual(done.frame.maxY, keyboard.frame.minY + 1, "Done is under the keyboard")
    attach(app, "Bought more · Keyboard up on the note · Button clear")
    // The button works with the keyboard still up.
    save.tap()
    toast(app, "Added to Emaar Properties")
  }

  /// What a typed figure comes to, in the line under its field, shows while typing: the field scrolls into
  /// view with that line, clear of the docked button, not just its box.
  @MainActor
  func testTheLineUnderAFieldShowsWhileTyping() throws {
    let app = open("investments.add")
    tap(app, "investments.add.listed", opening: "investments.form.name")
    // Return ends a name and puts the keyboard away.
    type(app, "investments.form.name", "Emirates NBD\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: uiWait), "Return left the keyboard up")
    let units = el(app, "investments.form.units")
    XCTAssertTrue(reveal(app, units), "could not reach the shares")
    tapKeys(app, into: units, "500")
    putKeyboardAway(app)
    let putIn = el(app, "investments.form.putIn")
    XCTAssertTrue(reveal(app, putIn), "could not reach what was paid")
    tapKeys(app, into: putIn, "3500")
    putKeyboardAway(app)
    let price = el(app, "investments.form.price")
    XCTAssertTrue(reveal(app, price), "could not reach the price")
    tapKeys(app, into: price, "7.25")
    let line = app.staticTexts["500 shares are worth 3,625.00"]
    let save = el(app, "investments.form.save")
    let done = el(app, "investments.keyboard.done")
    XCTAssertTrue(line.exists, "the price's line says nothing")
    XCTAssertFalse(el(app, "investments.form.missing").exists, "the form still waits for something")
    XCTAssertLessThanOrEqual(save.frame.maxY, done.frame.minY + 1, "the button is not riding on the keyboard")
    // The bar the button sits in starts 12 points above it.
    XCTAssertLessThanOrEqual(line.frame.maxY, save.frame.minY - 10, "the price's line is under the button")
    attach(app, "Listed share · Price typed · Its line clear of the button")
  }

  /// What the button is waiting for sits just above it, where it can be read while typing.
  @MainActor
  func testWhatTheButtonWaitsForShowsWhileTyping() throws {
    let app = open("investments.event.buy")
    tapKeys(app, into: el(app, "holding.event.units"), "300")
    XCTAssertTrue(el(app, "investments.keyboard.done").waitForExistence(timeout: uiWait))
    let missing = el(app, "holding.event.missing")
    let save = el(app, "holding.event.save")
    XCTAssertTrue(missing.exists, "nothing says what is missing")
    XCTAssertFalse(save.isEnabled, "Add is on before the amount is typed")
    XCTAssertLessThanOrEqual(missing.frame.maxY, save.frame.minY + 1, "the line is not above the button")
    XCTAssertTrue(missing.isHittable, "the line is hidden while typing")
  }

  /// The edit form shows the currency it keeps, and offers no other.
  @MainActor
  func testEditingShowsTheCurrencyAsFixed() throws {
    let app = open("investments.edit")
    let currency = el(app, "investments.form.currency")
    XCTAssertTrue(currency.waitForExistence(timeout: uiWait), "the edit form hides the currency")
    XCTAssertEqual(currency.label, "Currency, USD")
    XCTAssertFalse(currency.elementType == .button, "the currency is offered for change")
  }

  /// One holding splits one way only, so the page leaves "Where it is" out.
  @MainActor
  func testOneHoldingHasNoSplit() throws {
    let app = launch(scenario: nil, screen: "investments.one", motion: "off")
    XCTAssertTrue(el(app, "investments.worth").waitForExistence(timeout: uiWait))
    XCTAssertTrue(row(app, named: "Emaar Properties").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "investments.split").exists, "a split of one part at 100% is shown")
  }
}
