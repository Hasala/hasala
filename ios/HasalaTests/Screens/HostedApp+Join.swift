import HasalaModels
import SwiftUI
import Testing
import UIKit

@testable import Hasala

/// What the join, sign-in, security and setup contracts share: the mock account to steer.
@MainActor
extension HostedApp {
  var account: MockAccountService? { graph.session.account as? MockAccountService }

  /// The sign-up model, as the welcome screens drive it.
  var signup: SignupModel { graph.onboarding.signup }

  /// Mock account calls answer at once, so a contract waits on the screen, not on a timer.
  func answerAtOnce() {
    account?.delay = .zero
    (graph.session.services.mailbox as? MockMailbox)?.connectDelay = .zero
  }

  /// Shows the 12 words on the sign-up grid. The grid's reveal is one combined element whose
  /// activation needs a real tap (VoiceOver simulates one), so the contract sets what that tap sets;
  /// the tap itself is OnboardingJourneyUITests' business.
  func revealWords() { signup.phraseRevealed = true }


  /// Every label on screen whose text has this prefix, in reading order.
  func words(prefix: String) -> [String] { words.filter { $0.hasPrefix(prefix) } }
}

/// Launch arguments the mock session reads from the process cannot be passed to a hosted app, so
/// a contract sets the same switches on the mock account after it is made.
enum JoinFixture {
  static let invite = "ABCDEFGHIJKLMNOPQRSTUVWX"
  static let grouped = "ABCD-EFGH-IJKL-MNOP-QRST-UVWX"
  static let inviteLink = "https://hasala.app/i/\(invite)#" + String(repeating: "k", count: 43)
  static let phrase = ["absurd", "avoid", "scissors", "anxiety", "gather", "lottery", "category", "door", "army",
                       "half", "long", "camera"]
  static let password = "copper lantern quietly 42"
}
