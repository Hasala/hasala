import CoreAuth
import Foundation
import Testing

@testable import Hasala

@MainActor
@Suite("Open sign-up")
struct OpenSignupFlowTests: AccountSuite {
  private func live(_ server: MiniHasalad) -> SignupModel {
    SignupModel(account: LiveAccountService(env: LiveAccountServiceTests.phone(server)))
  }

  private func fill(_ m: SignupModel) {
    m.displayName = "Maya Rahman"
    m.email = "maya@example.com"
  }

  @Test func aServerWithNoModeKeepsTheInviteStep() async {
    let server = MiniHasalad(invite: Self.code)
    let m = live(server)
    await m.getStarted()
    #expect(m.path == [.invite])
    #expect(!m.openSignup && m.sendsInvite && !m.offersInviteCode)
  }

  @Test func anUnknownModeKeepsTheInviteStep() async {
    let server = MiniHasalad(invite: Self.code)
    server.signupMode = "waitlist"
    let m = live(server)
    await m.getStarted()
    #expect(m.path == [.invite])
  }

  @Test func aServerThatCannotBeReachedKeepsTheInviteStep() async {
    let server = MiniHasalad(invite: Self.code)
    server.signupMode = "open"
    server.offline = true
    let m = live(server)
    await m.getStarted()
    #expect(m.path == [.invite])
  }

  @Test func openModeGoesStraightToNameAndEmailAndSendsNoCode() async throws {
    let server = MiniHasalad(invite: Self.code)
    server.signupMode = "open"
    let m = live(server)
    await m.getStarted()
    #expect(m.path == [.aboutYou])
    #expect(m.openSignup && !m.sendsInvite && m.offersInviteCode)
    #expect(m.emailHelp == "We'll send a code to confirm it. Security alerts go here.")
    fill(m)
    await m.submitAboutYou()
    #expect(m.failure == nil)
    #expect(m.path == [.aboutYou, .verifyEmail])
    #expect(server.invitesSent == [""])
    await m.resendCode()
    #expect(m.failure == nil)
    #expect(server.invitesSent == ["", ""])
    m.code = try #require(server.lastCode)
    await m.submitCode()
    #expect(m.path.last == .method)
    m.method = .password
    await m.continueWithMethod()
    m.newPassword = "copper lantern quietly 42"
    m.confirmPassword = "copper lantern quietly 42"
    m.submitPassword()
    m.phraseRevealed = true
    await m.finish()
    #expect(m.failure == nil)
    #expect(m.path.last == .accountReady)
  }

  @Test func anInviteCodeInOpenModeIsSent() async {
    let server = MiniHasalad(invite: Self.code)
    server.signupMode = "open"
    let m = live(server)
    await m.getStarted()
    m.haveInviteCode()
    #expect(m.path == [.aboutYou, .invite])
    #expect(m.sendsInvite && !m.offersInviteCode)
    m.inviteText = Self.code
    m.submitInvite()
    #expect(m.path == [.aboutYou, .invite, .aboutYou])
    fill(m)
    await m.submitAboutYou()
    #expect(m.path.last == .verifyEmail)
    #expect(server.invitesSent == [Self.code])
  }

  @Test func goingBackFromTheCodeSendsNoCodeAgain() async {
    let server = MiniHasalad(invite: Self.code)
    server.signupMode = "open"
    let m = live(server)
    await m.getStarted()
    m.haveInviteCode()
    m.inviteText = Self.code
    m.back()
    #expect(m.path == [.aboutYou] && !m.sendsInvite)
    fill(m)
    await m.submitAboutYou()
    #expect(server.invitesSent == [""])
  }

  @Test func aFullBetaSaysSoOnTheSameScreen() async {
    let server = MiniHasalad(invite: Self.code)
    server.signupMode = "open"
    server.signupFull = true
    let m = live(server)
    await m.getStarted()
    fill(m)
    await m.submitAboutYou()
    #expect(m.failure == .signupFull)
    #expect(m.path == [.aboutYou])
    #expect(m.ticket == nil)
  }

  @Test func aWrongCodeInOpenModeGoesBackToTheCode() async {
    let account = MockAccountService()
    account.delay = .zero
    account.mode = .open
    let m = SignupModel(account: account)
    await m.getStarted()
    m.haveInviteCode()
    m.inviteText = MockAccountService.unknownInvitePrefix + String(Self.code.dropFirst(4))
    m.submitInvite()
    fill(m)
    await m.submitAboutYou()
    #expect(m.failure == .notInvited)
    #expect(m.path == [.aboutYou, .invite])
  }

  @Test func aServerBackInInviteModeAsksForTheCode() async {
    let account = MockAccountService()
    account.delay = .zero
    account.mode = .open
    let m = SignupModel(account: account)
    await m.getStarted()
    account.mode = .invite
    fill(m)
    await m.submitAboutYou()
    #expect(m.path == [.invite])
    #expect(m.failure == nil)
    #expect(!m.openSignup)
  }

  @Test func aFullBetaAtTheLastStepSaysSo() async {
    let account = MockAccountService()
    account.delay = .zero
    account.mode = .open
    let m = SignupModel(account: account)
    await m.getStarted()
    fill(m)
    await m.submitAboutYou()
    m.code = MockAccountService.emailCode
    await m.submitCode()
    account.refuseFinish = .signupFull
    m.method = .password
    await m.continueWithMethod()
    m.newPassword = "copper lantern quietly 42"
    m.confirmPassword = "copper lantern quietly 42"
    m.submitPassword()
    m.phraseRevealed = true
    await m.finish()
    #expect(m.failure == .signupFull)
    #expect(m.path.last == .phraseIntro)
  }

  @Test func timeRunningOutWithNoInviteSaysNothingOfAnInvite() async {
    let account = MockAccountService()
    account.delay = .zero
    account.mode = .open
    let m = SignupModel(account: account)
    await m.getStarted()
    fill(m)
    await m.submitAboutYou()
    m.code = MockAccountService.emailCode
    await m.submitCode()
    m.method = .password
    await m.continueWithMethod()
    m.newPassword = "copper lantern quietly 42"
    m.confirmPassword = "copper lantern quietly 42"
    m.now = { .now.addingTimeInterval(3600) }
    m.submitPassword()
    #expect(m.failure == .signupExpiredNoInvite)
    #expect(m.path == [.aboutYou])
  }

  @Test func anInviteLinkThatArrivesWhileTheModeIsReadWins() async {
    let account = MockAccountService()
    account.delay = .milliseconds(200)
    account.mode = .open
    let m = SignupModel(account: account)
    let start = Task { await m.getStarted() }
    while !m.startingSignup { await Task.yield() }
    m.path = [.inviteReady]
    await start.value
    #expect(m.path == [.inviteReady])
    #expect(m.sendsInvite)
  }

  @Test func theFullCopyIsNotTheWrongCodeCopy() {
    #expect(AuthFailure.signupFull.message
      == "Hasala's beta is full right now. Join the waitlist at hasala.app, and we'll email you when there's room.")
    #expect(AuthFailure.signupFull.message != AuthFailure.notInvited.message)
    #expect(AuthFailure.signupExpiredNoInvite.message == "Time ran out, so we started again.")
  }
}
