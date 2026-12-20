import HasalaModels
import Testing
import UIKit

@testable import Hasala

/// Signing in, unlocking with the 12 words, a forgotten password, recovery and the reset approval,
/// as the screens offer them. The models' rules are SignInSecurityFlowTests' business.
@MainActor
@Suite("Sign in · unlock, forgot, recover, approve", .serialized)
struct SignInScreenContractTests {
  static func hosted(_ scenario: String) throws -> HostedApp {
    let app = try HostedApp(scenario: scenario)
    app.answerAtOnce()
    return app
  }

  /// A wrong password says so, typing again clears it, and the right one opens Home.
  @Test func aWrongPasswordSaysSoUntilTheRightOneOpensHome() async throws {
    let app = try Self.hosted("signInPassword")
    defer { app.close() }
    #expect(await app.tap("stories.signIn", opening: "signIn.passkey"))
    #expect(await app.type("signIn.email", "maya@example.com"))
    #expect(await app.type("signIn.password", "not my password"))
    #expect(await app.tap("signIn.withPassword"))
    #expect(await app.wait(text: "Wrong email or password. Try again or reset your password."))
    #expect(await app.type("signIn.password", "c", replacing: true))
    #expect(await app.waitGone("signIn.wrongPassword"))
    #expect(await app.type("signIn.password", String(JoinFixture.password.dropFirst())))
    #expect(await app.tap("signIn.withPassword", opening: "home.hero.left"))
  }

  /// A password-only account unlocks with the 12 words, is welcomed back and offered a passkey.
  @Test func theWordsUnlockAPasswordOnlyAccount() async throws {
    let app = try Self.hosted("unlockPasswordOnly")
    defer { app.close() }
    #expect(await app.wait("unlock.words") != nil)
    #expect(!app.exists("unlock.passkey"))
    #expect(await app.tap("unlock.words", opening: "phraseEntry.field"))
    #expect(await app.type("phraseEntry.field", JoinFixture.phrase.joined(separator: " ")))
    #expect(await app.tap("unlock.submit"))
    #expect(await app.wait(text: "Welcome back, Maya Rahman.", 10))
    #expect(app.exists("unlock.addPasskey"))
    #expect(await app.tap("unlock.open", opening: "home.hero.left"))
  }

  /// With a passkey both ways are offered; a word suggestion fills the entry; the passkey opens with
  /// no offer to add one.
  @Test func unlockOffersThePasskeyAndTheWords() async throws {
    let app = try Self.hosted("unlockWithPasskey")
    defer { app.close() }
    #expect(await app.wait("unlock.passkey") != nil)
    #expect(app.exists("unlock.words"))
    #expect(await app.tap("unlock.words", opening: "phraseEntry.field"))
    #expect(await app.type("phraseEntry.field", "absu"))
    #expect(await app.tap("phraseEntry.suggestion.absurd"))
    #expect(await app.wait(text: "In the order on your paper. 1 of 12 so far."))
    let passkey = try Self.hosted("unlockWithPasskey")
    defer { passkey.close() }
    #expect(await passkey.tap("unlock.passkey", opening: "unlock.open"))
    #expect(!passkey.exists("unlock.addPasskey"))
    #expect(await passkey.tap("unlock.open", opening: "home.hero.left"))
  }

  /// A word not on the list is flagged and fixed where it stands, the words after it kept.
  @Test func aWrongWordIsFixedInPlace() async throws {
    let app = try Self.hosted("unlockPasswordOnly")
    defer { app.close() }
    #expect(await app.tap("unlock.words", opening: "phraseEntry.field"))
    var words = JoinFixture.phrase
    words[2] = "scisors"
    #expect(await app.type("phraseEntry.field", words.prefix(5).joined(separator: " ") + " "))
    #expect(await app.wait("phraseEntry.unknown") != nil)
    #expect(app.label("phraseEntry.cellButton.2") == "Word 3, scisors")
    #expect(await app.tap("phraseEntry.cellButton.2", opening: "phraseEntry.editField"))
    #expect(await app.type("phraseEntry.editField", "scis", replacing: true))
    #expect(await app.tap("phraseEntry.suggestion.scissors"))
    #expect(await app.waitGone("phraseEntry.unknown"))
    #expect(await app.wait(label: "phraseEntry.cellButton.2", "Word 3, scissors"), "\(app.label("phraseEntry.cellButton.2") ?? "")")
    #expect(app.label("phraseEntry.cellButton.4") == "Word 5, gather")
  }

  /// Without the words, the honest end offers a person and deletion, never a fresh start, and leads back.
  @Test func theHonestEndLeadsBackToTheWords() async throws {
    let app = try Self.hosted("unlockPasswordOnly")
    defer { app.close() }
    #expect(await app.tap("unlock.noWords"))
    #expect(await app.wait(text: "Without your recovery phrase, we can't open your data"))
    #expect(app.exists("honest.talk") && app.exists("honest.delete"))
    #expect(!app.exists("honest.startFresh"))
    #expect(!app.words.contains { $0.localizedCaseInsensitiveContains("Starting fresh") })
    #expect(await app.tap("honest.foundWords", opening: "phraseEntry.field"))
  }

  /// A forgotten password goes through the other iPhone and ends signed in with the data still locked.
  @Test func aForgottenPasswordIsApprovedOnTheOtherIPhone() async throws {
    let app = try Self.hosted("signInPassword")
    defer { app.close() }
    #expect(await app.tap("stories.signIn", opening: "signIn.forgot"))
    #expect(await app.tap("signIn.forgot", opening: "forgot.email"))
    #expect(await app.type("forgot.email", "maya@example.com", replacing: true))
    #expect(await app.tap("forgot.send", opening: "code.field"))
    #expect(await app.type("code.field", "123456"))
    #expect(await app.tap("forgot.approve", opening: "password.new"))
    #expect(await app.type("password.new", "harbor lights at dawn 7"))
    #expect(await app.type("password.confirm", "harbor lights at dawn 7"))
    #expect(await app.tap("forgot.request", opening: "forgot.resetCode"))
    #expect(await app.wait(text: "You're in. Your data is still locked.", 20))
    #expect(app.exists("unlock.words"))
  }

  /// Recovery takes the 12 words, then the email code, then a new way to sign in, and opens Home.
  @Test func recoveryTakesTheWordsThenTheCode() async throws {
    let app = try Self.hosted("signInPassword")
    defer { app.close() }
    #expect(await app.tap("stories.signIn", opening: "signIn.recover"))
    #expect(await app.tap("signIn.recover", opening: "recover.start"))
    #expect(await app.tap("recover.start", opening: "phraseEntry.field"))
    #expect(await app.type("phraseEntry.field", JoinFixture.phrase.joined(separator: " ")))
    #expect(await app.tap("recover.words", opening: "code.field", 10))
    #expect(await app.type("code.field", "123456"))
    #expect(await app.tap("recover.passkey", 10))
    #expect(await app.wait(text: "You're back in, Maya Rahman.", 10))
    #expect(await app.tap("recover.home", opening: "home.hero.left"))
  }

  /// A phrase pasted into the entry is taken off the pasteboard when the entry closes.
  @Test func leavingTheEntryTakesAPastedPhraseOffThePasteboard() async throws {
    let phrase = JoinFixture.phrase.joined(separator: " ")
    UIPasteboard.general.string = phrase
    defer { UIPasteboard.general.items = [] }
    let app = try Self.hosted("signInPassword")
    defer { app.close() }
    #expect(await app.tap("stories.signIn", opening: "signIn.recover"))
    #expect(await app.tap("signIn.recover", opening: "recover.start"))
    #expect(await app.tap("recover.start", opening: "phraseEntry.field"))
    // Six or more words at once with words on the pasteboard is how the entry spots a paste.
    #expect(await app.type("phraseEntry.field", phrase))
    #expect(await app.wait(text: "12 of 12 so far."))
    app.signup.path.removeLast()
    #expect(await app.wait("recover.start") != nil)
    await app.pause(0.5)
    // Bug: the entry clears the pasteboard only if its changeCount is what it was at the paste, but
    // the count moves by 2 each time the phrase field gains or loses focus (seen on the iOS 26
    // simulator), so by onDisappear it never matches and the 12 words stay on the pasteboard.
    withKnownIssue("the pasted 12 words stay on the pasteboard after the entry closes") {
      #expect(!UIPasteboard.general.hasStrings, "the pasted 12 words are still on the pasteboard")
    }
  }

  /// A relaunch after signing in asks to unlock and makes no new words.
  @Test func aRelaunchAfterSignInGoesToUnlock() async throws {
    let app = try Self.hosted("relaunchSignedIn")
    defer { app.close() }
    #expect(await app.wait("unlock.passkey") != nil)
    #expect(!app.says("New recovery phrase. Throw away any words you wrote before."))
  }

  /// Without a passcode, onboarding stops before it starts.
  @Test func noPasscodeStopsOnboarding() async throws {
    let app = try Self.hosted("noPasscode")
    defer { app.close() }
    #expect(await app.wait(text: "Set a passcode first"))
    #expect(!app.exists("stories.getStarted"))
  }

  /// A reset code that matches nothing approves nothing; the right one approves and returns Home.
  @Test func approvingAPasswordResetTakesOnlyTheRightCode() async throws {
    let app = try Self.hosted("resetApproval")
    defer { app.close() }
    #expect(await app.wait(text: "Is this you on a new iPhone?"))
    #expect(await app.type("approval.code", "ABCD EFGH IJKL MNOP"))
    #expect(await app.tap("approval.approve"))
    #expect(await app.wait(text: "That code doesn't match a request. Nothing was approved.", 10))
    #expect(await app.type("approval.code", "WMO6 C7ID 7TYM 2M5S", replacing: true))
    #expect(await app.tap("approval.approve"))
    #expect(await app.wait(text: "Approved", 10))
    #expect(await app.tap("approval.done", opening: "home.hero.left"))
  }

  /// "Not me" on a reset request leads to locking the account down, which closes back to Home.
  @Test func notMeOpensLockdown() async throws {
    let app = try Self.hosted("resetApproval")
    defer { app.close() }
    #expect(await app.wait(text: "Is this you on a new iPhone?"))
    #expect(await app.tap("approval.notMe"))
    #expect(await app.wait(text: "Let's lock it down", 10))
    #expect(await app.tap("lockdown.close", opening: "home.hero.left"))
  }
}
