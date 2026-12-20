import HasalaModels
import Testing
import UIKit

@testable import Hasala

/// Sign-up, as the welcome screens offer it: what each step shows and where each control leads.
/// The steps' rules themselves (codes, passwords, invites) are SignupFlowTests' business.
@MainActor
@Suite("Join · the sign-up screens", .serialized)
struct JoinScreenContractTests {
  /// A new user's app, the pasteboard set as given (or emptied) and mock calls answering at once.
  static func newUser(pasteboard: String? = nil, reduceMotion: Bool = true, setUp: (HostedApp) -> Void = { _ in })
    throws -> HostedApp
  {
    if let pasteboard { UIPasteboard.general.string = pasteboard } else { UIPasteboard.general.items = [] }
    let app = try HostedApp(scenario: "newUser", reduceMotion: reduceMotion)
    app.answerAtOnce()
    setUp(app)
    return app
  }

  /// From the stories to "Check your email": invite, then name and email.
  static func toCode(_ app: HostedApp, invite: String = JoinFixture.invite) async {
    #expect(await app.tap("stories.getStarted", opening: "invite.field"))
    #expect(await app.type("invite.field", invite))
    #expect(await app.tap("invite.continue", opening: "about.name"))
    await aboutYou(app)
  }

  static func aboutYou(_ app: HostedApp) async {
    #expect(await app.type("about.name", "Maya Rahman"))
    #expect(await app.type("about.email", "maya@example.com"))
    #expect(await app.tap("about.continue"))
  }

  static func toMethod(_ app: HostedApp) async {
    await toCode(app)
    #expect(await app.type("code.field", "123456"))
    #expect(await app.wait("method.passkey") != nil)
  }

  // MARK: Stories

  /// Who can see what names Google or Microsoft (Debug connects Outlook) and closes back to its story.
  @Test func whoCanSeeWhatOpensOverItsStoryAndCloses() async throws {
    let app = try HostedApp(scenario: nil, screen: "welcome.whoSees")
    defer { app.close() }
    #expect(await app.wait(text: "Your iPhone holds the key. Here's everyone else."))
    #expect(app.says("Google or Microsoft"))
    #expect(await app.tap("whoSees.close"))
    #expect(await app.waitGone("whoSees.close"))
    #expect(app.label("stories.progress") == "Page 3 of 4")
    #expect(await app.tap("stories.whoSees", opening: "whoSees.close"))
  }

  // MARK: Stories

  /// The stories never move on while something covers them: a pushed step or the Who can see what sheet.
  @Test func theStoriesWaitWhileCovered() async throws {
    let app = try Self.newUser(reduceMotion: false)
    defer { app.close() }
    #expect(await app.wait(label: "stories.progress", "Page 2 of 4", 10), "the stories did not move on by themselves")
    #expect(await app.tap("stories.getStarted", opening: "invite.field"))
    await app.pause(7)
    app.signup.path.removeAll()
    #expect(await app.wait("stories.progress") != nil)
    #expect(app.label("stories.progress") == "Page 2 of 4", "the stories moved on under the invite code")
    #expect(await app.tap("stories.whoSees", opening: "whoSees.close"))
    await app.pause(7)
    #expect(await app.tap("whoSees.close"))
    #expect(await app.waitGone("whoSees.close"))
    #expect(app.label("stories.progress") == "Page 2 of 4", "the stories moved on under the sheet")
  }

  // MARK: A copied invite

  /// A copied web link is offered on the stories (the system Paste control reads it); a bare code is not.
  @Test func aCopiedLinkIsOfferedOnTheStoriesAndABareCodeIsNot() async throws {
    defer { UIPasteboard.general.items = [] }
    let linked = try Self.newUser(pasteboard: JoinFixture.inviteLink)
    // The copied link is looked at in the background, which takes a few seconds.
    #expect(await linked.wait("stories.inviteFound", 15) != nil)
    #expect(linked.element("stories.useInvite")?.label == "Paste")
    #expect(linked.exists("stories.getStarted"))
    linked.close()
    let code = try Self.newUser(pasteboard: "abcd efgh-ijkl mnop qrst uvwx")
    defer { code.close() }
    #expect(await code.wait("stories.getStarted") != nil)
    await code.pause(4)
    #expect(!code.exists("stories.inviteFound") && !code.exists("stories.useInvite"))
  }

  /// An invite from a link proves the address: after name and email comes the sign-in method, no code.
  @Test func anInviteFromALinkNeedsNoEmailCode() async throws {
    let app = try HostedApp(scenario: nil, screen: "join.inviteReady")
    defer { app.close() }
    app.answerAtOnce()
    #expect(await app.tap("inviteReady.create", opening: "about.name"))
    await Self.aboutYou(app)
    #expect(await app.wait("method.passkey") != nil, "the link's key did not prove the address")
    #expect(!app.exists("code.field"))
  }

  // MARK: Back and forward

  /// Going back and forward keeps the invite, name, email, sign-in choice and password.
  @Test func backAndForwardKeepWhatWasTyped() async throws {
    let app = try Self.newUser()
    defer { app.close() }
    #expect(await app.tap("stories.getStarted", opening: "invite.field"))
    #expect(await app.type("invite.field", JoinFixture.invite))
    #expect(await app.tap("invite.continue", opening: "about.name"))
    #expect(await app.type("about.name", "Maya Rahman"))
    #expect(await app.type("about.email", "maya@example.com"))
    // Back to the invite and the stories, then forward again.
    app.signup.path.removeLast()
    #expect(await app.until { app.element("invite.field")?.value == JoinFixture.grouped })
    app.signup.path.removeAll()
    #expect(await app.wait("stories.getStarted") != nil)
    #expect(await app.tap("stories.getStarted", opening: "invite.field"))
    #expect(await app.until { app.element("invite.field")?.value == JoinFixture.grouped }, "the invite was lost")
    #expect(app.element("invite.continue")?.enabled == true)
    #expect(await app.tap("invite.continue", opening: "about.name"))
    #expect(app.element("about.name")?.value == "Maya Rahman", "the name was lost")
    #expect(app.element("about.email")?.value == "maya@example.com", "the email was lost")
    #expect(await app.tap("about.continue", opening: "code.field"))
    #expect(await app.type("code.field", "123456"))
    #expect(await app.tap("method.password"))
    #expect(await app.tap("method.continue", opening: "password.new"))
    #expect(await app.type("password.new", JoinFixture.password))
    #expect(await app.type("password.confirm", JoinFixture.password))
    #expect(await app.until { app.element("password.create")?.enabled == true })
    // Back through the method and the code to the name, then forward.
    app.signup.path.removeLast()
    #expect(await app.until { app.element("method.password")?.isSelected == true })
    app.signup.path.removeLast()
    #expect(await app.wait("code.field") != nil)
    app.signup.path.removeLast()
    #expect(await app.wait("about.name") != nil)
    #expect(app.element("about.name")?.value == "Maya Rahman")
    #expect(app.element("about.email")?.value == "maya@example.com")
    #expect(app.exists("about.confirmed"), "the confirmed address lost its chip")
    #expect(await app.tap("about.continue", opening: "method.password"))
    #expect(app.element("method.password")?.isSelected == true)
    #expect(await app.tap("method.continue", opening: "password.create"))
    #expect(app.element("password.create")?.enabled == true, "the password was not kept")
    #expect(await app.tap("password.create", opening: "phrase.start"))
  }

  // MARK: Open sign-up and a full beta

  /// Open sign-up skips the invite step but still offers a way to use a code.
  @Test func openSignupSkipsTheInviteCode() async throws {
    let app = try Self.newUser {
      $0.account?.mode = .open
      $0.account?.passkeyPRF = false
    }
    defer { app.close() }
    #expect(await app.tap("stories.getStarted", opening: "about.name"), "open sign-up did not go to name and email")
    #expect(!app.exists("invite.field"))
    #expect(app.exists("about.inviteCode"), "no way to use an invite code")
    await Self.aboutYou(app)
    #expect(await app.type("code.field", "123456"))
    #expect(await app.tap("method.continue", opening: "phrase.start"))
  }

  /// Under open sign-up a typed code is taken once, with no waitlist.
  @Test func openSignupStillTakesAnInviteCode() async throws {
    let app = try Self.newUser { $0.account?.mode = .open }
    defer { app.close() }
    #expect(await app.tap("stories.getStarted", opening: "about.inviteCode"))
    #expect(await app.tap("about.inviteCode", opening: "invite.field"))
    #expect(await app.type("invite.field", JoinFixture.invite))
    #expect(!app.exists("invite.waitlist"), "open sign-up still sends people to the waitlist")
    #expect(await app.tap("invite.continue", opening: "about.name"))
    #expect(!app.exists("about.inviteCode"), "the code was asked for twice")
    await Self.aboutYou(app)
    #expect(await app.wait("code.field") != nil)
  }

  /// A full beta is explained on the same screen, not as an error.
  @Test func aFullBetaSaysSoWithoutAnError() async throws {
    let app = try HostedApp(scenario: nil, screen: "join.full")
    defer { app.close() }
    let full = try #require(await app.wait("signup.full"), "the full beta was not explained")
    #expect(full.label.contains("Hasala's beta is full right now"))
    #expect(!app.exists("account.failure"), "the full beta looks like an error")
    #expect(!app.exists("code.field"))
    #expect(app.exists("about.name"), "the full beta left the sign-up screen")
  }

  // MARK: The sign-in method and the 12 words

  /// A passkey without PRF leads to the 12 words: a wrong code says so, the words stay hidden until
  /// revealed, and the ready screen names the passkey before setup follows.
  @Test func aPasskeyWithoutPRFShowsTheWords() async throws {
    let app = try Self.newUser { $0.account?.passkeyPRF = false }
    defer { app.close() }
    #expect(await app.tap("stories.getStarted", opening: "invite.field"))
    #expect(await app.type("invite.field", JoinFixture.invite.lowercased()))
    #expect(await app.until { app.element("invite.field")?.value == JoinFixture.grouped })
    #expect(await app.tap("invite.continue", opening: "about.name"))
    await Self.aboutYou(app)
    #expect(await app.type("code.field", "000000"))
    #expect(await app.wait(text: "Wrong code. Check our newest email or get a new one. 4 tries left."))
    #expect(await app.type("code.field", "123456", replacing: true))
    #expect(await app.wait("method.passkey") != nil)
    #expect(await app.tap("method.continue", opening: "phrase.start"))
    #expect(await app.tap("phrase.start", opening: "phrase.reveal"))
    #expect(app.element("phrase.written")?.enabled == false)
    #expect(!app.saysExactly("scissors"))
    #expect(app.element("phrase.reveal")?.label == "Show your 12 words")
    app.revealWords()
    #expect(await app.wait(text: "scissors"))
    #expect(await app.tap("phrase.written", opening: "ready.continue"))
    #expect(app.says("Face ID passkey, In iCloud Keychain"))
    #expect(await app.tap("ready.whoSees", opening: "whoSees.close"))
    #expect(await app.tap("whoSees.close"))
    #expect(await app.waitGone("whoSees.close"))
    #expect(await app.tap("ready.continue", opening: "bank.summary"), "setup did not follow")
  }

  /// A passkey that does not sync also leads to the 12 words.
  @Test func aPasskeyThatDoesNotSyncShowsTheWords() async throws {
    let app = try Self.newUser { $0.account?.passkeySynced = false }
    defer { app.close() }
    await Self.toMethod(app)
    #expect(await app.tap("method.continue", opening: "phrase.start"))
  }

  /// A PRF passkey goes straight to setup and leaves the 12 words for Home's Finish setting up.
  @Test func aPRFPasskeyLeavesTheWordsForHome() async throws {
    let app = try Self.newUser { $0.account?.passkeyPRF = true }
    defer { app.close() }
    await Self.toMethod(app)
    #expect(await app.tap("method.continue", opening: "bank.summary"), "setup did not follow the passkey")
    #expect(!app.exists("phrase.start") && !app.exists("ready.continue"))
    #expect(await app.tap("mail.connect.gmail", opening: "mail.pastMail.import"))
    #expect(await app.tap("mail.pastMail.import"))
    #expect(await app.wait("home.finish.phrase", 10) != nil, "Home doesn't ask for the 12 words")
  }

  /// The password step says what is wrong until the password is long, uncommon and confirmed.
  @Test func aPasswordIsCheckedAsItIsTyped() async throws {
    let app = try Self.newUser()
    defer { app.close() }
    await Self.toMethod(app)
    #expect(await app.tap("method.password"))
    #expect(await app.tap("method.continue", opening: "password.new"))
    #expect(await app.type("password.new", "lantern4"))
    #expect(await app.wait(text: "Too short. 8 of 12 characters."))
    #expect(app.element("password.create")?.enabled == false)
    #expect(await app.type("password.new", "password2026!", replacing: true))
    #expect(await app.wait(text: "Too common. Try a longer phrase or let iPhone suggest one."))
    #expect(app.element("password.create")?.enabled == false)
    #expect(await app.type("password.new", JoinFixture.password, replacing: true))
    #expect(await app.type("password.confirm", JoinFixture.password))
    #expect(await app.wait(text: "Passwords match."))
    #expect(await app.tap("password.create", opening: "phrase.start"))
  }

  /// An invite the server does not know is named as such after name and email.
  @Test func anUnknownInviteSaysSo() async throws {
    let app = try Self.newUser()
    defer { app.close() }
    await Self.toCode(app, invite: "ZZZZ" + String(JoinFixture.invite.dropFirst(4)))
    #expect(await app.wait(text: "We couldn't find that invite. Check each character against your email."))
  }

  /// After an interrupted sign-up the app makes new words and says to throw the old ones away.
  @Test func aRelaunchAfterAnInterruptedSignupMakesNewWords() async throws {
    let app = try HostedApp(scenario: "relaunchInterrupted")
    defer { app.close() }
    app.answerAtOnce()
    #expect(await app.wait(text: "New recovery phrase. Throw away any words you wrote before."))
    #expect(await app.tap("resume.start", opening: "phrase.reveal"))
    // The resumed sign-up's own model, as the grid's tap would set it.
    app.graph.onboarding.replacementModel().phraseRevealed = true
    #expect(await app.wait(text: "scissors"))
    #expect(await app.tap("phrase.written", opening: "ready.continue"))
    #expect(await app.tap("ready.continue", opening: "bank.summary"))
  }
}
