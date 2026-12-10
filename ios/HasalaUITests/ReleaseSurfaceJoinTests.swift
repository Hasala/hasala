import XCTest

final class ReleaseSurfaceJoinTests: ReleaseSurfaceTestCase {
  @MainActor
  func testSignupPromisesOnlyWhatWorks() throws {
    let app = launchRelease("newUser", waitForHome: false)
    XCTAssertTrue(el(app, "stories.getStarted").waitForExistence(timeout: 15))
    assertPersonalAccountsOnly(app, "Stories")
    assertNoPlaceholders(app, "Stories")
    tap(app, "stories.getStarted")
    assertNoPlaceholders(app, "Invite code")
    type(app, "invite.field", "ABCDEFGHIJKLMNOPQRSTUVWX")
    tap(app, "invite.continue")
    type(app, "about.name", "Maya Rahman")
    type(app, "about.email", "maya@example.com")
    assertNoPlaceholders(app, "About you")
    tap(app, "about.continue")
    type(app, "code.field", "123456")
    XCTAssertTrue(el(app, "method.password").waitForExistence(timeout: 10))
    attach(app, "Release · How do you want to sign in")
    assertNoPlaceholders(app, "Sign-in method")
    tap(app, "method.password")
    tap(app, "method.continue")
    type(app, "password.new", "copper lantern quietly 42")
    type(app, "password.confirm", "copper lantern quietly 42")
    assertNoPlaceholders(app, "Password")
    tap(app, "password.create")

    XCTAssertTrue(el(app, "phrase.start").waitForExistence(timeout: 10))
    attach(app, "Release · 12 words")
    assertNoPlaceholders(app, "12 words")
    assertNoText(app, ["code we email"], "12 words")
    assertText(app, "No passkey there? These words unlock your data.", "12 words")
    try audit(app)
    tap(app, "phrase.start")
    tap(app, "phrase.reveal")
    tap(app, "phrase.written")
    XCTAssertTrue(el(app, "ready.continue").waitForExistence(timeout: 10))
    assertNoPlaceholders(app, "Account ready")
    assertPersonalAccountsOnly(app, "Account ready")
    assertText(app, "Keep the paper safe, away from this iPhone. Your words can't be shown again.",
               "Account ready")
    assertNoText(app, ["Add Face ID in Profile"], "Account ready")
    tap(app, "ready.whoSees")
    XCTAssertTrue(el(app, "whoSees.close").waitForExistence(timeout: 10))
    let mail = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Google or Microsoft'"))
      .firstMatch
    XCTAssertTrue(mail.waitForExistence(timeout: uiWait), "the mail row does not name Google or Microsoft")
    assertPersonalAccountsOnly(app, "Who can see what")
    tap(app, "whoSees.close")
    tap(app, "ready.continue")
    XCTAssertTrue(el(app, "bank.summary").waitForExistence(timeout: 10), "setup did not follow")
  }

  @MainActor
  func testOpenSignupPromisesOnlyWhatWorks() throws {
    let app = launchRelease("newUser", waitForHome: false, arguments: ["-HasalaSignup", "open"])
    tap(app, "stories.getStarted", timeout: 15)
    XCTAssertTrue(el(app, "about.name").waitForExistence(timeout: uiWait), "open sign-up asked for a code")
    assertNoPlaceholders(app, "About you · open sign-up")
    tap(app, "about.inviteCode")
    XCTAssertTrue(el(app, "invite.field").waitForExistence(timeout: uiWait))
    assertNoPlaceholders(app, "Invite code · open sign-up")
    back(app)
    type(app, "about.name", "Maya Rahman")
    type(app, "about.email", "maya@example.com")
    tap(app, "about.continue")
    type(app, "code.field", "123456")
    XCTAssertTrue(el(app, "method.password").waitForExistence(timeout: 10))
    attach(app, "Release · open sign-up · How do you want to sign in")
    try audit(app)
  }

  @MainActor
  func testAFullBetaPromisesOnlyWhatWorks() throws {
    let app = launchRelease("newUser", waitForHome: false, screen: "join.full")
    XCTAssertTrue(el(app, "signup.full").waitForExistence(timeout: uiWait))
    assertNoPlaceholders(app, "About you · beta full")
    attach(app, "Release · beta full")
    try audit(app)
  }

  @MainActor
  func testPasskeySignupAsksForTheWordsOnHome() throws {
    let app = launchRelease("newUser", waitForHome: false)
    tap(app, "stories.getStarted", timeout: 15)
    type(app, "invite.field", "ABCDEFGHIJKLMNOPQRSTUVWX")
    tap(app, "invite.continue")
    type(app, "about.name", "Maya Rahman")
    type(app, "about.email", "maya@example.com")
    tap(app, "about.continue")
    type(app, "code.field", "123456")
    XCTAssertTrue(el(app, "method.passkey").waitForExistence(timeout: 10))
    tap(app, "method.continue")
    XCTAssertTrue(el(app, "bank.summary").waitForExistence(timeout: 10), "setup did not follow the passkey")
    XCTAssertFalse(el(app, "phrase.start").exists)
    tap(app, "mail.connect.gmail")
    answerPastEmail(app)
    let card = el(app, "home.finish.phrase")
    XCTAssertTrue(card.waitForExistence(timeout: 15), "Home doesn't ask for the 12 words")
    assertNoPlaceholders(app, "Home · Finish setting up")
    attach(app, "Release · Home · 12 words")
    try audit(app)
    card.tap()
    tap(app, "confirm.submit")
    XCTAssertTrue(el(app, "phrase.reveal").waitForExistence(timeout: 10))
    assertNoPlaceholders(app, "Your recovery phrase")
    tap(app, "phrase.reveal")
    XCTAssertTrue(app.staticTexts["scissors"].waitForExistence(timeout: uiWait))
    tap(app, "phrase.done")
    XCTAssertTrue(card.waitForNonExistence(timeout: uiWait), "the card stayed after the words were shown")
  }

  @MainActor
  func testStoriesAndWhoCanSeeWhatNameGoogleAndMicrosoft() throws {
    let app = launchRelease("newUser", waitForHome: false, screen: "welcome.whoSees")
    XCTAssertTrue(el(app, "whoSees.close").waitForExistence(timeout: 15))
    let mail = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Google or Microsoft'"))
      .firstMatch
    XCTAssertTrue(mail.waitForExistence(timeout: uiWait), "the mail row does not name Google or Microsoft")
    assertPersonalAccountsOnly(app, "Who can see what")
    assertNoPlaceholders(app, "Who can see what")
    attach(app, "Release · Who can see what")
    try audit(app)
    tap(app, "whoSees.close")
    XCTAssertTrue(el(app, "stories.getStarted").waitForExistence(timeout: 10))
    assertPersonalAccountsOnly(app, "Stories")
    assertNoPlaceholders(app, "Stories")
  }
}
