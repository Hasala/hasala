import HasalaDesign
import LocalAuthentication
import SwiftUI
import Testing

@testable import Hasala

/// The lock's behaviour is `AppLockSpec`'s; these pin its words and the system's error codes.
@MainActor
@Suite("App lock · words")
struct AppLockControllerTests {
  final class FakeLAContext: LockContext {
    var available = true
    var biometry: LockBiometry = .faceID
    var biometryIssue: BiometryIssue?
    var checks: [LockCheck] = []
    var reasons: [String] = []

    func canEvaluate() -> Bool { available }

    func evaluate(reason: String) async -> LockCheck {
      reasons.append(reason)
      return checks.isEmpty ? .passed : checks.removeFirst()
    }
  }

  final class Clock {
    let start = ContinuousClock.now
    var elapsed: Duration = .zero
    var now: ContinuousClock.Instant { start.advanced(by: elapsed) }
  }

  final class Pref {
    var on: Bool
    init(_ on: Bool) { self.on = on }
  }

  let context = FakeLAContext()
  let clock = Clock()

  func controller(enabled: Bool) -> (AppLockController, Pref) {
    let pref = Pref(enabled)
    let lock = AppLockController(
      makeContext: { [context] in context }, isEnabled: { pref.on }, now: { [clock] in clock.now })
    return (lock, pref)
  }

  @Test func changingTheSettingAsksFirst() async {
    let (lock, _) = controller(enabled: false)
    context.checks = [.cancelled, .passed]
    #expect(await lock.confirmChange(to: true) == false)
    #expect(await lock.confirmChange(to: true))
    #expect(context.reasons == ["Turn on Face ID lock for Hasala.", "Turn on Face ID lock for Hasala."])
  }

  @Test func theWordsFollowTheBiometry() {
    #expect(LockBiometry(.faceID).unlockTitle == "Unlock with Face ID")
    #expect(LockBiometry(.touchID).lockTitle == "Touch ID lock")
    #expect(LockBiometry(.none).unlockTitle == "Unlock with passcode")
    #expect(LockBiometry(.faceID).icon == .faceID)
    #expect(LockBiometry(.touchID).icon == .lock)
  }

  @Test func systemErrorsMapToChecks() {
    #expect(LockCheck(LAError(.userCancel)) == .cancelled)
    #expect(LockCheck(LAError(.systemCancel)) == .cancelled)
    #expect(LockCheck(LAError(.notInteractive)) == .cancelled)
    #expect(LockCheck(LAError(.passcodeNotSet)) == .unavailable)
    #expect(LockCheck(LAError(.authenticationFailed)) == .failed)
    #expect(LockCheck(nil) == .failed)
  }
}
