import XCTest

/// A passkey sign-up in the beta skips the 12 words and Home asks for them later. Each sign-up
/// screen's copy is checked by HasalaTests/ReleaseSurfaceAuditTests.
final class ReleaseSurfaceJoinTests: ReleaseSurfaceTestCase {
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
    attach(app, "Release · Home · 12 words")
    card.tap()
    tap(app, "confirm.submit")
    XCTAssertTrue(el(app, "phrase.reveal").waitForExistence(timeout: 10))
    tap(app, "phrase.reveal")
    XCTAssertTrue(app.staticTexts["scissors"].waitForExistence(timeout: uiWait))
    tap(app, "phrase.done")
    XCTAssertTrue(card.waitForNonExistence(timeout: uiWait), "the card stayed after the words were shown")
  }
}
