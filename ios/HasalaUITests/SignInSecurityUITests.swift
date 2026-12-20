import XCTest

/// What signing in, unlocking and Sign-in & security need a real keyboard, pasteboard, frame or
/// process argument for. The screens' content is SignInScreenContractTests' and
/// SecurityScreenContractTests' business.
final class SignInSecurityUITests: XCTestCase {
  static let phrase = ["absurd", "avoid", "scissors", "anxiety", "gather", "lottery", "category", "door", "army",
                       "half", "long", "camera"]
  static let largeText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

  override func setUp() {
    continueAfterFailure = false
  }

  /// At the default and a large size the sign-in form stays above the keyboard, its links step aside,
  /// and Return on the email moves to the password.
  @MainActor
  func testSignInFormStaysAboveTheKeyboard() throws {
    for arguments in [[], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]] {
      let app = launch(scenario: nil, screen: "signin", release: true, arguments: arguments)
      XCTAssertTrue(el(app, "signIn.recover").waitForExistence(timeout: 15))
      let links = ["signIn.recover", "signIn.support"]
      tap(app, "signIn.email")
      assertClearOfKeyboard(app, shown: ["signIn.email", "signIn.password", "signIn.withPassword"], hidden: links,
                            "Keyboard · Sign in · email")
      el(app, "signIn.email").typeText("maya@example.com\n")
      let password = el(app, "signIn.password")
      let focused = NSPredicate(format: "hasKeyboardFocus == true")
      XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: password)],
                                      timeout: uiWait), .completed, "Return on the email didn't move to the password")
      XCTAssertEqual(el(app, "signIn.email").value as? String, "maya@example.com")
      assertClearOfKeyboard(app, shown: ["signIn.password", "signIn.withPassword"], hidden: links,
                            "Keyboard · Sign in · password")
      app.terminate()
    }
  }

  /// In Release, sign-in names this iPhone's biometry (Touch ID here) and offers the password.
  @MainActor
  func testSignInNamesThisIPhonesBiometryAndThePassword() throws {
    let app = launch(scenario: nil, screen: "signin", release: true, arguments: ["-HasalaBiometry", "touchID"])
    XCTAssertTrue(app.buttons["Sign in with Touch ID"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.staticTexts["or use your password"].exists)
    XCTAssertTrue(el(app, "signIn.support").exists)
    XCTAssertFalse(el(app, "signIn.support.web").exists)
    XCTAssertFalse(app.buttons["Sign in with Face ID"].exists)
  }
  /// The 12-word entry keeps Paste and its note above the suggestion bar; with the twelfth word in,
  /// the submit button shows with the keyboard up, and Return on the twelfth word sends the code.
  @MainActor
  func testThePhraseEntryWorksWithTheKeyboardUp() throws {
    let app = launch(scenario: "unlockPasswordOnly")
    tap(app, "unlock.words", timeout: 15)
    XCTAssertTrue(el(app, "phraseEntry.field").waitForExistence(timeout: 10))
    assertEntryClearOfTheBar(app)
    type(app, "phraseEntry.field", Self.phrase.joined(separator: " "))
    let submit = el(app, "unlock.submit")
    XCTAssertTrue(submit.waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.keyboards.firstMatch.exists)
    XCTAssertTrue(submit.isHittable)
    submit.tap()
    XCTAssertTrue(el(app, "phraseEntry.field").waitForNonExistence(timeout: uiWait))
    app.terminate()

    let recover = launch(scenario: "signInPassword")
    tap(recover, "stories.signIn", timeout: 15)
    tap(recover, "signIn.recover")
    tap(recover, "recover.start")
    XCTAssertTrue(el(recover, "phraseEntry.field").waitForExistence(timeout: 10))
    type(recover, "phraseEntry.field", Self.phrase.prefix(6).joined(separator: " ") + " ")
    assertEntryClearOfTheBar(recover)
    el(recover, "phraseEntry.field").typeText(Self.phrase.dropFirst(6).joined(separator: " ") + "\n")
    XCTAssertTrue(el(recover, "code.field").waitForExistence(timeout: 10), "Return on the twelfth word sent nothing")
  }

  /// While the screen is captured the entry is masked and typed words never show.
  @MainActor
  func testTheWordsStayHiddenWhileTheScreenIsCaptured() throws {
    let app = launch(scenario: "unlockPasswordOnly", arguments: ["-HasalaScreenCaptured"])
    XCTAssertTrue(el(app, "unlock.words").waitForExistence(timeout: 15))
    tap(app, "unlock.words")
    XCTAssertTrue(el(app, "phraseEntry.field").waitForExistence(timeout: 10))
    XCTAssertTrue(el(app, "phraseEntry.masked").waitForExistence(timeout: uiWait))
    type(app, "phraseEntry.field", Self.phrase.prefix(2).joined(separator: " ") + " ")
    XCTAssertFalse(app.staticTexts[Self.phrase[0]].exists)
  }
  /// A phrase pasted with the system Paste control is taken off the pasteboard when the entry closes.
  @MainActor
  func testLeavingTheEntryTakesAPastedPhraseOffThePasteboard() throws {
    let app = launch(scenario: "signInPassword", pasteboard: Self.phrase.joined(separator: " "))
    tap(app, "stories.signIn", timeout: 15)
    tap(app, "signIn.recover")
    tap(app, "recover.start")
    XCTAssertTrue(el(app, "phraseEntry.paste").waitForExistence(timeout: 10))
    tap(app, "phraseEntry.paste")
    XCTAssertTrue(app.staticTexts["Enter your recovery phrase"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(UIPasteboard.general.hasStrings)
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(el(app, "recover.start").waitForExistence(timeout: uiWait))
    // Bug: the clear is guarded on the pasteboard's changeCount at the paste, which moves each time
    // the phrase field gains or loses focus, so the words stay. SignInScreenContractTests has it too.
    XCTExpectFailure("the pasted 12 words stay on the pasteboard after the entry closes") {
      XCTAssertFalse(UIPasteboard.general.hasStrings)
    }
  }
  /// The frozen banner never covers the header's buttons, and Profile still opens under it.
  @MainActor
  func testTheFrozenBannerLeavesTheHeaderReachable() throws {
    for (scenario, action) in [("frozen", "frozenBanner.unfreeze"), ("frozenOperator", "frozenBanner.details")] {
      let app = launch(scenario: scenario)
      tap(app, "frozen.leave")
      let profile = app.buttons["header.profile"].firstMatch
      XCTAssertTrue(profile.waitForExistence(timeout: uiWait))
      XCTAssertTrue(el(app, action).waitForExistence(timeout: uiWait))
      for banner in [action, "frozenBanner.signOut"] {
        for header in ["header.hideAmounts", "header.notifications", "header.profile"] {
          let a = el(app, banner).frame
          let b = app.buttons[header].firstMatch.frame
          XCTAssertFalse(a.intersects(b), "\(banner) \(a) covers \(header) \(b) (\(scenario))")
        }
      }
      XCTAssertTrue(profile.isHittable)
      profile.tap()
      XCTAssertTrue(el(app, "profile.security").waitForExistence(timeout: uiWait), "Profile did not open (\(scenario))")
      app.terminate()
    }
  }
  /// At AX5 the frozen banner folds into one menu that still unfreezes.
  @MainActor
  func testTheFrozenBannerIsOneMenuAtAccessibilitySizes() throws {
    let app = launch(
      scenario: "frozen",
      arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    tap(app, "frozen.leave")
    let menu = el(app, "frozenBanner.menu")
    XCTAssertTrue(menu.waitForExistence(timeout: uiWait))
    XCTAssertLessThanOrEqual(menu.frame.height, 90)
    XCTAssertTrue(menu.isHittable)
    menu.tap()
    XCTAssertTrue(app.buttons["Unfreeze"].waitForExistence(timeout: uiWait))
    XCTAssertTrue(app.buttons["Sign out"].exists)
    app.buttons["Unfreeze"].tap()
    XCTAssertTrue(app.staticTexts["Your account is frozen"].waitForExistence(timeout: uiWait))
  }
  /// Unlock and Sign-in & security pass the accessibility audit at AX3.
  @MainActor
  func testUnlockAndSecurityAtLargeTextSizes() throws {
    let unlock = launch(scenario: "unlockWithPasskey", arguments: Self.largeText)
    XCTAssertTrue(el(unlock, "unlock.passkey").waitForExistence(timeout: 15))
    try audit(unlock, atLargeText: true)
    unlock.terminate()

    let app = launch(scenario: "passwordOnly", arguments: Self.largeText)
    XCTAssertTrue(el(app, "home.hero.left").waitForExistence(timeout: 15))
    app.buttons["header.profile"].firstMatch.tap()
    tap(app, "profile.security")
    XCTAssertTrue(app.staticTexts["Password only"].waitForExistence(timeout: 10))
    try audit(app, atLargeText: true)
  }
}

extension SignInSecurityUITests {
  @MainActor
  private func assertEntryClearOfTheBar(_ app: XCUIApplication, line: UInt = #line) {
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: uiWait), "no keyboard", line: line)
    let bar = el(app, "phraseEntry.suggestions")
    XCTAssertTrue(bar.waitForExistence(timeout: uiWait), "no suggestion bar", line: line)
    let paste = el(app, "phraseEntry.paste")
    let helper = app.staticTexts["Suggestions come from the recovery word list, never your keyboard history."]
    func clear() -> Bool {
      paste.exists && paste.frame.maxY <= bar.frame.minY + 0.5
        && (!helper.exists || helper.frame.maxY <= bar.frame.minY + 0.5)
    }
    let deadline = Date().addingTimeInterval(5)
    while !clear(), Date() < deadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
    XCTAssertTrue(clear(), "under the bar (\(bar.frame)): Paste \(paste.frame), helper \(helper.frame)", line: line)
  }
}
