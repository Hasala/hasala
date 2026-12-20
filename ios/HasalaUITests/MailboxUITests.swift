import XCTest

/// Mail at the largest text size: the accessibility audit needs the real app. What the mail
/// screens say and do is in HasalaTests/Screens/MailboxScreenContractTests.
final class MailboxUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  @MainActor
  func testBankAlertsAndMailboxAtLargeText() throws {
    var app = launch(scenario: nil, screen: "bankAlerts", arguments: Self.largeText)
    XCTAssertTrue(el(app, "bankAlerts.hero").waitForExistence(timeout: 15))
    try audit(app, atLargeText: true)
    for id in ["bankAlerts.addMailbox", "bankAlerts.bank.dib", "bankAlerts.howItReads"] {
      XCTAssertTrue(scroll(app, toShow: el(app, id)), "\(id) never came into view")
      try audit(app, atLargeText: true)
    }
    for (screen, anchor) in [("mail.detail", "mailbox.card"), ("mail.detailSignIn", "mailbox.signInAgain")] {
      app = launch(scenario: nil, screen: screen, arguments: Self.largeText)
      XCTAssertTrue(el(app, anchor).waitForExistence(timeout: 15), "\(screen) did not open")
      try audit(app, atLargeText: true)
      XCTAssertTrue(reveal(app, el(app, "mailbox.disconnect")), "Disconnect never came into view on \(screen)")
      try audit(app, atLargeText: true)
    }
    for (screen, anchor) in [("mail.profile.gmail", "mail.notYours"), ("mail.add.errorCancelled", "mail.error.chooseDifferent"),
                             ("mail.add.errorNoMailbox", "mail.error.retry")] {
      app = launch(scenario: nil, screen: screen, arguments: Self.largeText)
      XCTAssertTrue(el(app, anchor).waitForExistence(timeout: 15), "\(screen) did not open")
      attach(app, "\(screen) · AX3")
      try audit(app, atLargeText: true)
    }
    app = launch(scenario: nil, screen: "mail.add.errorAdmin", arguments: Self.largeText)
    let admin = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", "Only personal Microsoft accounts work.")).firstMatch
    XCTAssertTrue(admin.waitForExistence(timeout: 15), "the work account screen did not open")
    attach(app, "mail.add.errorAdmin · AX3")
    try audit(app, atLargeText: true)
  }
}
