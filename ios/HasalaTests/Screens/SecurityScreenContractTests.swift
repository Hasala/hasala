import HasalaModels
import Testing
import UIKit

@testable import Hasala

/// Sign-in & security, the 12 words, deleting and freezing the account, as the screens offer them.
@MainActor
@Suite("Security · sign-in & security, words, freeze", .serialized)
struct SecurityScreenContractTests {
  static func security(_ scenario: String, step: SignInLaunchStep? = nil) async throws -> HostedApp {
    let app = try HostedApp(scenario: scenario)
    app.answerAtOnce()
    #expect(await app.wait("home.hero.left") != nil)
    if let step { app.account?.launchStep = step }
    app.router.open(.profile)
    #expect(await app.tap("profile.security"))
    return app
  }

  /// A password-only account shows as such, with no words to view; adding a passkey confirms with
  /// the password and says so when it is wrong.
  @Test func aPasswordOnlyAccountAddsAPasskeyWithItsPassword() async throws {
    let app = try await Self.security("passwordOnly")
    defer { app.close() }
    #expect(await app.wait(text: "Password only", 10))
    #expect(!app.exists("security.viewPhrase"))
    #expect(await app.tap("security.addPasskey"))
    #expect(await app.wait(text: "This iPhone signs it too"))
    #expect(await app.type("confirm.password", "not it at all"))
    #expect(await app.tap("confirm.submit"))
    #expect(await app.wait(text: "That didn't confirm. Try again.", 10))
    #expect(await app.type("confirm.password", JoinFixture.password, replacing: true))
    #expect(await app.tap("confirm.submit"))
    #expect(await app.wait(text: "Protected", 10))
  }

  /// Deleting says how this account confirms, asks once more, and ends on the welcome stories.
  @Test func deleteSaysHowThisAccountConfirms() async throws {
    let app = try await Self.security("passwordOnly")
    defer { app.close() }
    #expect(await app.tap("security.delete", opening: "delete.subtitle"))
    #expect(await app.wait(label: "delete.subtitle", "This can't be undone. You'll confirm with your password.", 10))
    #expect(await app.tap("delete.confirm"))
    #expect(await app.tap(label: "Delete"))
    #expect(await app.type("confirm.password", JoinFixture.password))
    #expect(await app.tap("confirm.submit"))
    #expect(await app.wait("stories.getStarted", 15) != nil)
  }

  /// A passkey account freezes after a confirm, and its passkey unfreezes it back to Home.
  @Test func aPasskeyAccountFreezesAndUnfreezes() async throws {
    let app = try await Self.security("passkeyUser")
    defer { app.close() }
    #expect(await app.wait(text: "Protected", 10))
    #expect(await app.tap("security.freeze"))
    // Wait for the alert: its action has the same words as the link that raised it.
    #expect(await app.wait(text: "Freeze your account?"))
    #expect(await app.tap(label: "Freeze my account"))
    #expect(await app.tap("confirm.submit"))
    #expect(await app.wait(text: "Your account is frozen", 10))
    #expect(await app.tap("frozen.unfreeze", opening: "unfreeze.passkey"))
    #expect(await app.tap("unfreeze.passkey", opening: "home.hero.left", 10))
  }

  /// Home asks for the unseen 12 words; a cancelled confirm or a closed hidden grid leaves the card,
  /// and only words actually shown answer it.
  @Test func onlyShownWordsAnswerHomesCard() async throws {
    let app = try HostedApp(scenario: "passkeyUser")
    defer { app.close() }
    app.answerAtOnce()
    app.graph.session.services.unseenPhrase.noteUnseen(at: .now)
    #expect(await app.wait("home.finish.phrase") != nil, "Home doesn't ask for the 12 words")
    #expect(await app.tap("home.finish.phrase", opening: "confirm.cancel"))
    #expect(await app.tap("confirm.cancel"))
    #expect(await app.waitGone("confirm.cancel"))
    #expect(await app.wait("home.finish.phrase") != nil, "a cancelled Face ID answered the card")
    await app.pause(1)
    #expect(await app.tap("home.finish.phrase", opening: "confirm.submit"))
    #expect(await app.tap("confirm.submit", opening: "phrase.reveal", 10), "Home's card didn't open the words: \(app.words)")
    #expect(app.says("Write these down, in order"), "the first view doesn't ask for paper")
    #expect(await app.tap("phrase.close"))
    #expect(await app.wait("home.finish.phrase") != nil, "closing the hidden grid answered the card")
    #expect(await app.waitGone("phrase.close"))
    await app.pause(1)
    // Shown in Sign-in & security (the launch step reveals them, as the grid's tap would), then done.
    app.account?.launchStep = .viewWords
    app.router.open(.profile)
    #expect(await app.tap("profile.security"))
    #expect(await app.wait(text: "scissors", 10))
    #expect(await app.tap("phrase.done"))
    #expect(await app.wait("security.viewPhrase") != nil)
    #expect(!app.saysExactly("scissors"))
    app.router.sheet = nil
    #expect(await app.wait("home.hero.left") != nil)
    #expect(await app.waitGone("home.finish.phrase"), "the card stayed after the words were shown")
  }

  /// Viewed again, the words start hidden; shown, they read down each column, 1 to 12.
  @Test func theWordsStartHiddenAndReadDownEachColumn() async throws {
    let app = try await Self.security("passkeyUser", step: .viewWords)
    defer { app.close() }
    #expect(await app.wait(text: "scissors", 10))
    let numbers = app.words(prefix: "Word ").compactMap { Int($0.dropFirst(5).prefix { $0.isNumber }) }
    #expect(numbers == Array(1...12))
    #expect(await app.tap("phrase.done"))
    #expect(await app.tap("security.viewPhrase", opening: "confirm.submit"))
    #expect(await app.tap("confirm.submit", opening: "phrase.reveal"))
    #expect(!app.saysExactly("scissors"))
  }

  /// Removing a passkey asks, then confirms with Face ID; cancelling keeps it. Removing a device and
  /// signing out everywhere ask first too.
  @Test func removingAPasskeyAsksThenConfirms() async throws {
    let app = try await Self.security("passkeyUser")
    defer { app.close() }
    #expect(await app.tap("security.removePasskey.pk-2"))
    #expect(await app.wait(text: "Remove the Work iPad passkey?"))
    #expect(app.says("It can't sign in after this. You'll confirm with Face ID next."))
    #expect(await app.tap(label: "Remove"))
    #expect(await app.wait(text: "Remove the Work iPad passkey"))
    #expect(app.says("Face ID confirms it's you, with your passkey."))
    #expect(await app.tap("confirm.cancel"))
    #expect(await app.waitGone("confirm.cancel"))
    await app.pause(1)
    #expect(await app.wait("security.removePasskey.pk-2") != nil)
    #expect(await app.tap("security.removePasskey.pk-2"))
    #expect(await app.tap(label: "Remove"))
    #expect(await app.tap("confirm.submit"))
    #expect(await app.wait("security.notice", 10) != nil)
    #expect(!app.exists("security.removePasskey.pk-2"))
    #expect(await app.tap("security.removeDevice.ios-other"))
    #expect(await app.wait(text: "Remove Maya\u{2019}s iPad?"))
    #expect(await app.tap(label: "Cancel"))
    #expect(await app.tap("security.signOutEverywhere"))
    #expect(await app.wait(text: "Sign out everywhere?"))
    #expect(await app.tap(label: "Cancel"))
  }

  /// Changing the email takes a code from each address and names the new one.
  @Test func changingTheEmailTakesTwoCodes() async throws {
    let app = try await Self.security("passkeyUser")
    defer { app.close() }
    #expect(await app.tap("security.changeEmail", opening: "confirm.submit"))
    #expect(await app.tap("confirm.submit", opening: "changeEmail.new"))
    #expect(await app.type("changeEmail.new", "maya.rahman@example.com"))
    #expect(await app.tap("changeEmail.send", opening: "changeEmail.currentCode"))
    #expect(await app.type("changeEmail.currentCode", "123456"))
    #expect(await app.type("changeEmail.newCode", "123456"))
    #expect(await app.tap("changeEmail.confirm"))
    #expect(await app.until(10) { app.label("security.notice")?.contains("maya.rahman@example.com") == true })
  }

  /// A freeze we made offers no unfreeze, on the wall or on Home's banner.
  @Test func anOperatorFreezeHasNoUnfreeze() async throws {
    let app = try HostedApp(scenario: "frozenOperator")
    defer { app.close() }
    let line = "We froze your account to protect it. Talk to us to unfreeze it."
    #expect(await app.wait(text: line))
    #expect(!app.exists("frozen.unfreeze"))
    #expect(await app.tap("frozen.leave", opening: "frozenBanner.details"))
    #expect(!app.exists("frozenBanner.unfreeze"))
    #expect(await app.tap("frozenBanner.details"))
    #expect(await app.wait(text: line))
    #expect(!app.exists("frozen.unfreeze"))
  }

  /// A freeze only we can lift offers a person and no unfreeze.
  @Test func aFreezeOnlyWeCanLiftOffersAPerson() async throws {
    let app = try HostedApp(scenario: "frozenNeedsUs")
    defer { app.close() }
    #expect(await app.wait("frozen.talk") != nil)
    #expect(!app.exists("frozen.unfreeze"))
    #expect(app.says("only we can lift it"))
  }

  /// A passkey-only account unfreezes with Face ID alone: no password, no divider.
  @Test func aPasskeyOnlyAccountUnfreezesWithFaceIDAlone() async throws {
    let app = try HostedApp(scenario: "frozenPasskeyOnly")
    defer { app.close() }
    #expect(await app.tap("frozen.unfreeze", opening: "unfreeze.passkey"))
    #expect(!app.exists("unfreeze.password") && !app.exists("orDivider.label"))
    #expect(!app.saysExactly("Your passkey is enough on its own."))
  }
}
