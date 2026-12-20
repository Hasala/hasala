import XCTest

/// The beta reads one mailbox: adding one takes the place of Add a mailbox, and another email
/// replaces it after asking. Each mailbox screen's copy is checked by
/// HasalaTests/ReleaseSurfaceAuditTests; the Debug flows (sign in again, disconnect, banks) by
/// HasalaTests/MailboxScreenContractTests.
final class ReleaseSurfaceMailboxTests: ReleaseSurfaceTestCase {
  @MainActor
  private func bankAlerts(_ scenario: String) -> XCUIApplication {
    let app = launchRelease(scenario)
    app.buttons["header.profile"].firstMatch.tap()
    let card = app.buttons["profile.bankAlerts"]
    XCTAssertTrue(card.waitForExistence(timeout: 10), "the Profile card is not a button")
    card.tap()
    XCTAssertTrue(el(app, "bankAlerts.hero").waitForExistence(timeout: 15), "Bank alerts did not open")
    return app
  }

  @MainActor
  func testAddingAMailboxTakesThePlaceOfAddAMailbox() throws {
    let app = bankAlerts("noMailbox")
    tap(app, "bankAlerts.addMailbox")
    XCTAssertTrue(el(app, "mail.choose").waitForExistence(timeout: uiWait), "Add a mailbox did not open")
    assertText(app, "Pick where your bank sends alerts.", "Add a mailbox")
    assertNoText(app, ["Pick another email", "each one separately"], "Add a mailbox")
    tap(app, "mail.choose.gmail")
    let connect = el(app, "mail.connect.gmail")
    XCTAssertTrue(connect.waitForExistence(timeout: uiWait))
    XCTAssertEqual(connect.label, "Continue with Google")
    connect.tap()
    answerPastEmail(app)
    assertMailboxAdded(app, "gmail-1")
    assertAbsent(app, ["bankAlerts.addMailbox"], "Bank alerts")
    attach(app, "Release · Bank alerts · Gmail connected")
  }

  @MainActor
  func testSwitchFromGmailToOutlook() throws {
    let app = bankAlerts("gmailLinked")
    XCTAssertTrue(el(app, "bankAlerts.mailbox.gmail-1").waitForExistence(timeout: uiWait))
    assertAbsent(app, ["bankAlerts.addMailbox"], "Bank alerts")
    tap(app, "bankAlerts.changeMailbox")
    XCTAssertTrue(el(app, "mail.choose").waitForExistence(timeout: uiWait), "Use another email did not open")
    assertText(app, "Your pick replaces the current mailbox.", "Use another email")
    assertText(app, "maya@example.com is connected.", "Use another email")
    assertNoText(app, ["Add another Google account"], "Use another email")
    tap(app, "mail.choose.outlook")
    let connect = el(app, "mail.connect.outlook")
    XCTAssertTrue(connect.waitForExistence(timeout: uiWait))
    connect.tap()
    answerPastEmail(app)
    let alert = app.alerts["Change your email?"]
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait), "the switch was not confirmed first")
    XCTAssertTrue(alert.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH %@", "Hasala reads your bank alerts from Outlook instead of Gmail."))
      .firstMatch.exists)
    attach(app, "Release · Change your email?")
    alert.buttons["Cancel"].firstMatch.tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: uiWait))
    XCTAssertTrue(connect.exists, "Cancel left the Outlook screen")
    connect.tap()
    answerPastEmail(app)
    XCTAssertTrue(alert.waitForExistence(timeout: uiWait))
    XCTAssertTrue(alert.buttons["Use Outlook, remove them"].firstMatch.exists)
    alert.buttons["Use Outlook, keep the 42 transactions"].firstMatch.tap()
    assertMailboxAdded(app, "outlook-1")
    XCTAssertFalse(el(app, "bankAlerts.mailbox.gmail-1").exists, "Gmail is still read beside Outlook")
    try audit(app)
  }
}
