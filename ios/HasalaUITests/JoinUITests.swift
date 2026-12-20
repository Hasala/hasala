import XCTest

/// What sign-up needs a real finger, keyboard or system control for. The screens' content is
/// JoinScreenContractTests' business.
final class JoinUITests: XCTestCase {
  static let invite = "ABCDEFGHIJKLMNOPQRSTUVWX"
  static let noPRF = "-HasalaPasskeyNoPRF"
  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  override func setUp() {
    continueAfterFailure = false
  }

  /// Swiping walks the stories to the last, which holds there and is kept under a pushed step.
  @MainActor
  func testStoriesSwipeToTheLastThenGetStarted() throws {
    let app = launch(scenario: "newUser")
    let progress = el(app, "stories.progress")
    XCTAssertTrue(progress.waitForExistence(timeout: 15))
    for _ in 0..<3 {
      el(app, "stories.pager").swipeLeft()
    }
    XCTAssertTrue(progress.waitForLabel("Page 4 of 4", timeout: 10), "the pager did not reach story 4")
    XCTAssertTrue(el(app, "Sort a week in a minute.").isHittable)
    el(app, "stories.pager").swipeLeft()
    XCTAssertTrue(progress.waitForLabel("Page 4 of 4", timeout: uiWait))
    tap(app, "stories.getStarted")
    XCTAssertTrue(el(app, "invite.field").waitForExistence(timeout: 10))
    back(app)
    XCTAssertTrue(progress.waitForLabel("Page 4 of 4", timeout: 10))
  }

  /// With Reduce Motion a tap on the right of a story moves on.
  @MainActor
  func testATapMovesTheStoriesOnWithReduceMotion() throws {
    let app = launch(scenario: "newUser", motion: "reduce")
    let progress = el(app, "stories.progress")
    XCTAssertTrue(progress.waitForExistence(timeout: 15))
    el(app, "stories.pager").coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3)).tap()
    XCTAssertTrue(progress.waitForLabel("Page 2 of 4", timeout: 10), "a tap did not move on")
    XCTAssertTrue(el(app, "Your bank emails do the typing.").isHittable)
  }

  /// The system Paste control fills a copied bare code, grouped, with no prompt.
  @MainActor
  func testPasteFillsTheInviteCodeWithoutAPrompt() throws {
    let app = launch(scenario: "newUser", pasteboard: "abcd efgh-ijkl mnop qrst uvwx")
    XCTAssertTrue(el(app, "stories.getStarted").waitForExistence(timeout: 15))
    XCTAssertFalse(el(app, "stories.inviteFound").exists)
    tap(app, "stories.getStarted")
    tap(app, "invite.paste")
    XCTAssertTrue(el(app, "invite.field").waitForValue("ABCD-EFGH-IJKL-MNOP-QRST-UVWX", timeout: uiWait))
    XCTAssertTrue(el(app, "invite.continue").isEnabled)
  }

  /// The system Paste control on a copied link that is no invite opens the code field and leaves
  /// the pasteboard alone.
  @MainActor
  func testACopiedLinkThatIsNoInviteOpensTheCodeField() throws {
    let app = launch(scenario: "newUser", pasteboard: "https://example.com/hello")
    tap(app, "stories.useInvite", timeout: 15)
    XCTAssertTrue(el(app, "invite.field").waitForExistence(timeout: uiWait))
    XCTAssertEqual(UIPasteboard.general.string, "https://example.com/hello")
  }

  /// At the default and a large size, the dock's links step aside for the keyboard and the fields
  /// and the main button stay clear of it.
  @MainActor
  func testDockLinksStepAsideForTheKeyboard() throws {
    for arguments in [[], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]] {
      let app = launch(scenario: "newUser", screen: "join.invite", arguments: arguments)
      tap(app, "invite.field")
      assertClearOfKeyboard(app, shown: ["invite.field"], button: "invite.continue", hidden: ["invite.waitlist"],
                            "Keyboard · Invite")

      let about = launch(scenario: "newUser", screen: "join.aboutTyped", arguments: arguments)
      tap(about, "about.name")
      assertClearOfKeyboard(about, shown: ["about.name", "about.email"], button: "about.continue",
                            hidden: ["about.signIn"], "Keyboard · About you")

      let password = launch(scenario: "newUser", screen: "join.method", arguments: arguments)
      tap(password, "method.password")
      tap(password, "method.continue")
      tap(password, "password.new")
      assertClearOfKeyboard(password, shown: ["password.new", "password.confirm"], button: "password.create",
                            hidden: ["password.useFaceID"], "Keyboard · Password")
    }
  }

  /// Every sign-up screen passes the accessibility audit at AX3, including a copied link's card and a
  /// full beta.
  @MainActor
  func testJoinScreensAtLargeTextSizes() throws {
    let copied = launch(scenario: "newUser", arguments: Self.largeText, pasteboard: "https://example.com/hello")
    XCTAssertTrue(el(copied, "stories.inviteFound").waitForExistence(timeout: 15))
    try audit(copied, atLargeText: true)
    tap(copied, "stories.getStarted")
    XCTAssertTrue(el(copied, "invite.field").waitForExistence(timeout: uiWait))

    let full = launch(scenario: "newUser", screen: "join.full", arguments: ["-HasalaSignup", "full"] + Self.largeText)
    XCTAssertTrue(el(full, "signup.full").waitForExistence(timeout: uiWait))
    try audit(full, atLargeText: true)

    let app = launch(scenario: "newUser", arguments: Self.largeText + [Self.noPRF])
    XCTAssertTrue(el(app, "stories.getStarted").waitForExistence(timeout: 15))
    try audit(app, atLargeText: true)
    tap(app, "stories.getStarted")
    XCTAssertTrue(el(app, "invite.field").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    type(app, "invite.field", Self.invite)
    tap(app, "invite.continue")
    type(app, "about.name", "Maya Rahman")
    type(app, "about.email", "maya@example.com")
    try audit(app, atLargeText: true)
    tap(app, "about.continue", opening: "code.field")
    try audit(app, atLargeText: true)
    type(app, "code.field", "123456")
    XCTAssertTrue(el(app, "method.passkey").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    tap(app, "method.continue")
    XCTAssertTrue(el(app, "phrase.start").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    tap(app, "phrase.start")
    tap(app, "phrase.reveal")
    XCTAssertTrue(el(app, "phrase.hide").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
    tap(app, "phrase.written")
    XCTAssertTrue(el(app, "ready.continue").waitForExistence(timeout: uiWait))
    try audit(app, atLargeText: true)
  }
}
