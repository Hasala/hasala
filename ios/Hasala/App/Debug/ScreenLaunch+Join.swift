#if HASALA_MOCKS
  import Foundation
  import UIKit

  extension ScreenLaunch {
    static let joinScreens: [Screen] = [
      Screen("welcome.story1", scenario: "newUser"),
      Screen("welcome.story2", scenario: "newUser", prepare: { $0.onboarding.storyPage = 1 }),
      Screen("welcome.story3", scenario: "newUser", prepare: { $0.onboarding.storyPage = 2 }),
      Screen("welcome.story4", scenario: "newUser", prepare: { $0.onboarding.storyPage = 3 }),
      Screen("welcome.whoSees", scenario: "newUser", prepare: { graph in
        graph.onboarding.storyPage = 2
        graph.onboarding.signup.whoCanSeeOpen = true
      }),
      Screen("welcome.inviteFound", scenario: "newUser", prepare: { _ in
        UIPasteboard.general.string = inviteLinkText
      }),
      Screen("join.invite", scenario: "newUser") { graph in
        let signup = graph.onboarding.signup
        signup.path = [.invite]
        signup.paste(InviteCode.group(inviteCode))
      },
      Screen("join.aboutOpen", scenario: "newUser", drive: { graph in
        (graph.session.account as? MockAccountService)?.mode = .open
        await graph.onboarding.signup.getStarted()
      }),
      Screen("join.full", scenario: "newUser", drive: { graph in
        let account = graph.session.account as? MockAccountService
        account?.mode = .open
        account?.full = true
        let signup = graph.onboarding.signup
        await signup.getStarted()
        signup.displayName = "Maya Rahman"
        signup.email = "maya@example.com"
        await signup.submitAboutYou()
      }),
      Screen("join.inviteNotFound", scenario: "newUser") { await signUp($0, to: .verifyEmail, invite: "ZZZZ") },
      Screen("join.inviteReady", scenario: "newUser", prepare: { $0.session.pendingInvite = inviteLink }),
      Screen("join.aboutTyped", scenario: "newUser") { await signUp($0, to: .aboutYou) },
      Screen("join.aboutLink", scenario: "newUser") { graph in
        let signup = graph.onboarding.signup
        if let inviteLink { signup.applyInviteLink(inviteLink) }
        signup.path = [.inviteReady]
        signup.submitInvite()
        signup.displayName = "Maya Rahman"
        signup.email = "maya@example.com"
        await signup.submitAboutYou()
        signup.back()
      },
      Screen("join.code", scenario: "newUser") { graph in
        await signUp(graph, to: .verifyEmail)
        graph.onboarding.signup.code = "482"
      },
      Screen("join.codeWrong", scenario: "newUser") { graph in
        await signUp(graph, to: .verifyEmail)
        graph.onboarding.signup.code = "482931"
        await graph.onboarding.signup.submitCode()
      },
      Screen("join.codeExpired", scenario: "newUser") { graph in
        await signUp(graph, to: .verifyEmail)
        for _ in 0..<5 {
          graph.onboarding.signup.code = "000000"
          await graph.onboarding.signup.submitCode()
        }
      },
      Screen("join.method", scenario: "newUser") { await signUp($0, to: .method) },
      Screen("join.passwordShort", scenario: "newUser") { graph in
        await signUp(graph, to: .password)
        graph.onboarding.signup.newPassword = "lantern4"
      },
      Screen("join.passwordStrong", scenario: "newUser") { graph in
        await signUp(graph, to: .password)
        graph.onboarding.signup.newPassword = "copper lantern quietly 42"
        graph.onboarding.signup.confirmPassword = "copper lantern quietly 42"
        graph.onboarding.signup.passwordShown = true
      },
      Screen("phrase.why", scenario: "newUser") { await signUp($0, to: .phraseIntro) },
      Screen("phrase.hidden", scenario: "newUser") { await signUp($0, to: .phraseShow) },
      Screen("phrase.revealed", scenario: "newUser") { graph in
        await signUp(graph, to: .phraseShow)
        graph.onboarding.signup.phraseRevealed = true
      },
      Screen("phrase.saved", scenario: "newUser") { await signUp($0, to: .accountReady) },
      Screen("phrase.savedPassword", scenario: "newUser") { graph in
        await signUp(graph, to: .password)
        let signup = graph.onboarding.signup
        signup.newPassword = "copper lantern quietly 42"
        signup.confirmPassword = "copper lantern quietly 42"
        signup.submitPassword()
        signup.go(.phraseShow)
        signup.phraseRevealed = true
        await signup.finish()
      },
      Screen("resume.interrupted", scenario: "relaunchInterrupted"),
    ]

    static let inviteCode = "ABCDEFGHIJKLMNOPQRSTUVWX"

    static let inviteLinkText = "https://hasala.app/i/\(inviteCode)#" + String(repeating: "k", count: 43)

    static let inviteLink: InviteLink? = InviteLink.parse(URL(string: inviteLinkText)!)

    enum JoinStop: Int, Comparable {
      case aboutYou, verifyEmail, method, password, phraseIntro, phraseShow, accountReady
      static func < (a: JoinStop, b: JoinStop) -> Bool { a.rawValue < b.rawValue }
    }

    static func signUp(_ graph: MockGraph, to stop: JoinStop, invite prefix: String = "") async {
      let signup = graph.onboarding.signup
      (graph.session.account as? MockAccountService)?.passkeyPRF = false
      signup.path = [.invite]
      signup.inviteText = prefix + String(inviteCode.dropFirst(prefix.count))
      signup.submitInvite()
      signup.displayName = "Maya Rahman"
      signup.email = "maya@example.com"
      guard stop > .aboutYou else { return }
      await signup.submitAboutYou()
      guard stop > .verifyEmail else { return }
      signup.code = MockAccountService.emailCode
      await signup.submitCode()
      guard stop > .method else { return }
      if stop == .password {
        signup.method = .password
        await signup.continueWithMethod()
        return
      }
      signup.method = .passkey
      await signup.continueWithMethod()
      guard stop > .phraseIntro else { return }
      signup.go(.phraseShow)
      guard stop > .phraseShow else { return }
      signup.phraseRevealed = true
      await signup.finish()
    }
  }
#endif
