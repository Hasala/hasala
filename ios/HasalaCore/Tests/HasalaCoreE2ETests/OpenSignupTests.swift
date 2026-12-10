import CoreAuth
import CoreSync
import CoreTestSupport
import Foundation
import Testing

@Suite("Open sign-up")
struct OpenSignupTests {
  @Test("the mode comes from /meta; an older server, or none, means invites")
  func mode() async throws {
    let w = World()
    let a = w.phone("a")
    #expect(await AccountCreation.signupMode(a.env) == .invite)
    w.server.setSignupMode("open")
    #expect(await AccountCreation.signupMode(a.env) == .open)
    w.server.setSignupMode("invite")
    #expect(await AccountCreation.signupMode(a.env) == .invite)
    w.server.refuseNext("GET /api/v1/meta", status: 503, code: "unavailable")
    w.server.setSignupMode("open")
    #expect(await AccountCreation.signupMode(a.env) == .invite)
  }

  @Test("a server that does not answer in time means invites")
  func slow() async throws {
    let a = Phone(transport: Hanging(), clock: FakeClock(), seed: "a")
    let started = ContinuousClock.now
    #expect(await AccountCreation.signupMode(a.env, within: .zero) == .invite)
    #expect(ContinuousClock.now - started < .seconds(5))
  }

  @Test("in open mode a sign-up with no code makes an account; in invite mode it is refused")
  func noCode() async throws {
    let w = World()
    let a = w.phone("a")
    do {
      _ = try await AccountCreation.beginSignup(
        a.env, inviteCode: nil, email: "maya@example.com", displayName: "Maya", inviteLinkKey: nil)
      Issue.record("expected not_invited")
    } catch {
      #expect(error.failureClass == .notInvited)
    }
    w.server.setSignupMode("open")
    let signup = try await AccountCreation.beginSignup(
      a.env, inviteCode: nil, email: "maya@example.com", displayName: "Maya", inviteLinkKey: nil)
    #expect(!signup.emailProven)
    try await AccountCreation.verifySignup(a.env, signup, code: try #require(w.server.lastCode))
    let keys = try NewAccountKeys.generate(random: a.env.random)
    let account = try await AccountCreation.createWithPassword(a.env, signup: signup, password: password, keys: keys)
    #expect(account.binding.email_norm == "maya@example.com")
  }

  @Test("in open mode an invite code is still honoured")
  func codeInOpenMode() async throws {
    let w = World()
    w.server.setSignupMode("open")
    let a = w.phone("a")
    let signup = try await AccountCreation.beginSignup(
      a.env, inviteCode: invite, email: "maya@example.com", displayName: "Maya", inviteLinkKey: nil)
    #expect(!signup.id.isEmpty)
  }

  @Test("a full beta refuses at the start with signup_full")
  func fullAtBegin() async throws {
    let w = World()
    w.server.setSignupMode("open", openAccountLimit: 1)
    _ = try await w.passwordAccount(w.phone("first"), email: "first@example.com")
    let b = w.phone("b")
    do {
      _ = try await AccountCreation.beginSignup(
        b.env, inviteCode: nil, email: "noor@example.com", displayName: "Noor", inviteLinkKey: nil)
      Issue.record("expected signup_full")
    } catch {
      #expect(error.failureClass == .signupFull)
      #expect(error.failure?.code == "signup_full")
    }
  }

  @Test("a beta that fills during the sign-up refuses the last step with signup_full")
  func fullAtRegister() async throws {
    let w = World()
    w.server.setSignupMode("open", openAccountLimit: 1)
    let b = w.phone("b")
    let signup = try await AccountCreation.beginSignup(
      b.env, inviteCode: nil, email: "noor@example.com", displayName: "Noor", inviteLinkKey: nil)
    try await AccountCreation.verifySignup(b.env, signup, code: try #require(w.server.lastCode))
    _ = try await w.passwordAccount(w.phone("first"), email: "first@example.com")
    let keys = try NewAccountKeys.generate(random: b.env.random)
    do {
      _ = try await AccountCreation.createWithPassword(b.env, signup: signup, password: password, keys: keys)
      Issue.record("expected signup_full")
    } catch {
      #expect(error.failureClass == .signupFull)
    }
  }

  @Test("signup_full is its own class, apart from not_invited")
  func failureClass() {
    func f(_ s: Int, _ c: String) -> CeremonyError { .api(.refused(APIFailure(status: s, code: c))) }
    #expect(f(403, "signup_full").failureClass == .signupFull)
    #expect(f(403, "not_invited").failureClass == .notInvited)
    #expect(f(400, "signup_full").failureClass == .other)
  }
}

private struct Hanging: Transport {
  func send(_ request: APIRequest) async throws(TransportError) -> APIResponse {
    do {
      try await Task.sleep(for: .seconds(60))
    } catch {
      throw .cancelled
    }
    throw .offline(.timedOut)
  }
}
