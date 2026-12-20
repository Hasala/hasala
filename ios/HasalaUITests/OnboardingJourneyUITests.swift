import XCTest

/// The whole first run with a real finger: stories, sign-up, setup and Finish setting up, and what
/// setup remembers through Back. Each screen's rules are the screen contracts' business.
final class OnboardingJourneyUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  /// A new user swipes the stories, signs up with a passkey, connects Gmail and finishes setting up.
  @MainActor
  func testNewUserToHome() throws {
    let app = launch(scenario: "newUser")
    joinWithPasskey(app)

    XCTAssertTrue(el(app, "bank.summary").label.contains("3 picked"))
    tap(app, "bank.change")
    XCTAssertTrue(el(app, "bank.enbd").waitForExistence(timeout: uiWait), "Your banks did not open")
    XCTAssertTrue(el(app, "bank.enbd").isSelected)
    XCTAssertTrue(el(app, "bank.dib").isSelected)
    XCTAssertTrue(el(app, "bank.adib").isSelected)
    tap(app, "banks.done")
    let connect = el(app, "mail.connect.gmail")
    XCTAssertTrue(connect.waitForExistence(timeout: uiWait))
    XCTAssertEqual(connect.label, "Continue with Google")
    XCTAssertTrue(el(app, "mail.googleBriefing").exists, "Google's screens aren't explained")
    connect.tap()
    answerPastEmail(app)

    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 10), "Home did not open after the connect")
    XCTAssertTrue(el(app, "home.finish").waitForExistence(timeout: uiWait), "Home has no Finish setting up")
    let words = el(app, "home.finish.phrase")
    XCTAssertTrue(words.waitForExistence(timeout: uiWait), "Home doesn't ask for the 12 words")
    XCTAssertLessThan(words.frame.minY, el(app, "home.finish.plan").frame.minY, "the 12 words aren't first")
    words.tap()
    XCTAssertTrue(app.staticTexts["Show your 12 words"].waitForExistence(timeout: uiWait), "Face ID wasn't asked first")
    tap(app, "confirm.submit")
    XCTAssertTrue(el(app, "phrase.reveal").waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["scissors"].exists, "the words weren't hidden until tapped")
    tap(app, "phrase.reveal")
    XCTAssertTrue(app.staticTexts["scissors"].waitForExistence(timeout: uiWait))
    tap(app, "phrase.done")
    XCTAssertTrue(words.waitForNonExistence(timeout: uiWait), "the 12 words stayed after they were shown")
    tap(app, "home.finish.plan")

    XCTAssertTrue(el(app, "keypad.2").waitForExistence(timeout: uiWait))
    XCTAssertFalse(app.keyboards.firstMatch.exists, "the system keyboard opened for money")
    typeOnKeypad(app, "25000")
    XCTAssertTrue(incomeFigure(app).contains("25,000"), "the figure reads \(incomeFigure(app))")
    tap(app, "income.continue")

    let needs = el(app, "plan.split.handle.0")
    XCTAssertTrue(needs.waitForExistence(timeout: uiWait))
    XCTAssertEqual(needs.value as? String, "50%, Wants 30%")
    XCTAssertTrue(says(app, "AED 12,500"), "the needs amount is missing")
    tap(app, "plan.use")

    XCTAssertTrue(el(app, "home.finish.plan").waitForNonExistence(timeout: uiWait), "the plan item stayed")
    let note = el(app, "home.finish.notifications")
    XCTAssertTrue(note.waitForExistence(timeout: uiWait))
    XCTAssertTrue(enabled(note, timeout: 30), "notifications weren't offered after the import")
    note.tap()
    tap(app, "notifications.allow")
    XCTAssertTrue(el(app, "home.finish").waitForNonExistence(timeout: uiWait), "Finish setting up stayed")
  }


  /// Banks, salary, payday and a dragged split survive Back, closing the plan, and the connect.
  @MainActor
  func testSetupRemembersEverything() throws {
    let app = launch(scenario: "setupBank")

    XCTAssertTrue(el(app, "bank.summary").waitForExistence(timeout: 15))
    tap(app, "bank.change")
    tap(app, "bank.dib")
    tap(app, "bank.adib")
    assertBanksAsLeft(app)
    tap(app, "banks.done")
    XCTAssertTrue(el(app, "bank.summary").label.contains("1 picked"))
    tap(app, "mail.connect.gmail")
    answerPastEmail(app)
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 10), "Home did not open")

    tap(app, "home.finish.plan")
    XCTAssertTrue(el(app, "keypad.2").waitForExistence(timeout: uiWait))
    typeOnKeypad(app, "25000")
    tap(app, "income.payday.25")
    XCTAssertTrue(el(app, "income.payday.25").waitForLabel("Payday, 25th"), "the 25th wasn't chosen")
    tap(app, "income.continue")
    let handle = el(app, "plan.split.handle.0")
    XCTAssertTrue(handle.waitForExistence(timeout: uiWait))
    nudge(app, handle, steps: 1)
    XCTAssertTrue(handle.waitForValue("55%, Wants 25%"), "the needs handle reads \(handle.value ?? "nothing")")
    back(app)
    XCTAssertTrue(el(app, "keypad.1").waitForExistence(timeout: uiWait))
    XCTAssertTrue(incomeFigure(app).contains("25,000"), "the salary was lost: \(incomeFigure(app))")
    XCTAssertEqual(el(app, "income.payday.25").label, "Payday, 25th", "the payday was lost")
    tap(app, "income.continue")
    XCTAssertTrue(el(app, "plan.split.handle.0").waitForValue("55%, Wants 25%"), "the split was lost")
    XCTAssertEqual(el(app, "plan.split.handle.1").value as? String, "25%, Savings 20%", "the split was lost")

    back(app)
    tap(app, "plan.setup.close")
    XCTAssertTrue(el(app, "home.finish.plan").waitForExistence(timeout: uiWait), "the plan item left unsaved")
    tap(app, "home.finish.plan")
    XCTAssertTrue(el(app, "keypad.1").waitForExistence(timeout: uiWait))
    XCTAssertTrue(incomeFigure(app).contains("25,000"), "the salary was lost: \(incomeFigure(app))")
    XCTAssertEqual(el(app, "income.payday.25").label, "Payday, 25th", "the payday was lost")
    tap(app, "income.continue")
    XCTAssertTrue(el(app, "plan.split.handle.0").waitForValue("55%, Wants 25%"), "the split was lost")
    tap(app, "plan.use")
    XCTAssertTrue(el(app, "home.finish.plan").waitForNonExistence(timeout: uiWait), "the plan item stayed")

    app.buttons["header.profile"].firstMatch.tap()
    tap(app, "profile.bankAlerts")
    XCTAssertTrue(el(app, "bankAlerts.mailbox.gmail-1").waitForExistence(timeout: uiWait))
    XCTAssertFalse(el(app, "bankAlerts.mailbox.gmail-2").exists, "Google's sign-in ran twice")
    XCTAssertTrue(el(app, "bankAlerts.bank.enbd").exists, "the account doesn't read Emirates NBD")
    XCTAssertFalse(el(app, "bankAlerts.bank.dib").exists, "the account reads DIB, which was left out")
    XCTAssertFalse(el(app, "bankAlerts.bank.adib").exists, "the account reads ADIB, which was left out")
  }


  @MainActor
  private func joinWithPasskey(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let progress = el(app, "stories.progress")
    XCTAssertTrue(progress.waitForExistence(timeout: 15), file: file, line: line)
    for _ in 0..<3 { el(app, "stories.pager").swipeLeft() }
    XCTAssertTrue(progress.waitForLabel("Page 4 of 4", timeout: 10), "the pager did not reach story 4",
                  file: file, line: line)
    tap(app, "stories.getStarted", file: file, line: line)
    type(app, "invite.field", JoinUITests.invite, file: file, line: line)
    tap(app, "invite.continue", file: file, line: line)
    type(app, "about.name", "Maya Rahman", file: file, line: line)
    type(app, "about.email", "maya@example.com", file: file, line: line)
    tap(app, "about.continue", file: file, line: line)
    type(app, "code.field", "123456", file: file, line: line)

    let passkey = el(app, "method.passkey")
    XCTAssertTrue(passkey.waitForExistence(timeout: 10), file: file, line: line)
    XCTAssertTrue(passkey.isSelected, "the passkey isn't the default", file: file, line: line)
    tap(app, "method.continue", file: file, line: line)

    XCTAssertTrue(el(app, "bank.summary").waitForExistence(timeout: 10), "setup did not follow", file: file, line: line)
    XCTAssertFalse(el(app, "phrase.start").exists, "the words came before setup", file: file, line: line)
  }

  @MainActor
  private func assertBanksAsLeft(_ app: XCUIApplication, line: UInt = #line) {
    XCTAssertTrue(el(app, "bank.enbd").isSelected, "Emirates NBD was dropped", line: line)
    XCTAssertFalse(el(app, "bank.dib").isSelected, "DIB came back", line: line)
    XCTAssertFalse(el(app, "bank.adib").isSelected, "ADIB came back", line: line)
  }

  @MainActor
  private func enabled(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if element.exists, element.isEnabled { return true }
      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
    return element.isEnabled
  }

  @MainActor
  private func says(_ app: XCUIApplication, _ text: String) -> Bool {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
      .waitForExistence(timeout: uiWait)
  }
}
