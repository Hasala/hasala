import XCTest

/// The beta's sign-in flows: recovery in place of a password reset, and the security actions it
/// keeps. What each screen offers or hides is checked by HasalaTests/ReleaseSurfaceAuditTests.
final class ReleaseSurfaceSignInTests: ReleaseSurfaceTestCase {
  @MainActor
  func testAWrongPasswordLeadsToRecoveryInsteadOfAReset() throws {
    let app = launchRelease("signInPassword", waitForHome: false)
    let signIn = el(app, "stories.signIn")
    XCTAssertTrue(signIn.waitForExistence(timeout: 15))
    signIn.tap()
    type(app, "signIn.email", "maya@example.com")
    type(app, "signIn.password", "not my password")
    tap(app, "signIn.withPassword")
    XCTAssertTrue(app.staticTexts["Wrong email or password. Try again or use your 12 words."]
      .waitForExistence(timeout: 10))
    assertNoText(app, ["reset your password"], "Sign in · wrong password")
    tap(app, "signIn.forgot")
    XCTAssertTrue(el(app, "recover.start").waitForExistence(timeout: uiWait), "Forgot did not open recovery")
  }

  @MainActor
  func testRecoveryToANewPasskey() throws {
    let app = launchRelease("signInPassword", waitForHome: false)
    let signIn = el(app, "stories.signIn")
    XCTAssertTrue(signIn.waitForExistence(timeout: 15))
    signIn.tap()
    tap(app, "signIn.recover")
    XCTAssertTrue(el(app, "recover.start").waitForExistence(timeout: uiWait))
    tap(app, "recover.start")
    type(app, "phraseEntry.field", Self.phrase.joined(separator: " ") + "\n")
    XCTAssertTrue(el(app, "code.field").waitForExistence(timeout: 10))
    type(app, "code.field", "123456")
    XCTAssertTrue(el(app, "recover.passkey").waitForExistence(timeout: 10))
    assertPresent(app, ["recover.choosePasskey", "recover.choosePassword"], "Set a new way to sign in")
    assertAbsent(app, ["recover.password"], "Set a new way to sign in")
    XCTAssertTrue(app.staticTexts["Your old passkeys and password stop working, and other devices are signed out."].exists)
    tap(app, "recover.passkey")
    XCTAssertTrue(app.staticTexts["You're back in, Maya Rahman."].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["Old passkeys, password"].exists)
    attach(app, "Release · You're back in")
    try audit(app)
    tap(app, "recover.home")
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15))
  }

  static let phrase = ["absurd", "avoid", "scissors", "anxiety", "gather", "lottery", "category", "door", "army",
                       "half", "long", "camera"]

  @MainActor
  func testSecuritySignsOutHereOrEverywhereAfterAsking() throws {
    let app = launchRelease()
    app.buttons["header.profile"].firstMatch.tap()
    let security = el(app, "profile.security")
    XCTAssertTrue(security.waitForExistence(timeout: uiWait))
    XCTAssertTrue(reveal(app, security))
    security.tap()
    XCTAssertTrue(el(app, "security.hero").waitForExistence(timeout: 10))
    attach(app, "Release · Sign-in & security")
    try audit(app)

    tap(app, "security.signOut")
    let signOut = app.alerts["Sign out of this iPhone?"]
    XCTAssertTrue(signOut.waitForExistence(timeout: uiWait))
    XCTAssertTrue(signOut.staticTexts["Your data stays here, locked. Sign in again to open it."].exists)
    signOut.buttons["Cancel"].tap()

    tap(app, "security.signOutEverywhere")
    let everywhere = app.alerts["Sign out everywhere?"]
    XCTAssertTrue(everywhere.waitForExistence(timeout: uiWait))
    XCTAssertTrue(everywhere.staticTexts["Every device signs out, this one too. Your data and sealed backup stay."].exists)
    assertNoText(app, ["erase"], "Sign out everywhere?")
    everywhere.buttons["Cancel"].tap()
    XCTAssertTrue(el(app, "security.hero").waitForExistence(timeout: uiWait))
  }
}
