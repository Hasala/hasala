import HasalaSpec
import SwiftUI
import Testing

@testable import Hasala

/// The app lock, checked over generated days: the app goes to the background and back,
/// time passes, the person answers or cancels Face ID, taps the unlock button, turns the
/// setting on or off, and the phone's passcode comes and goes.
///
/// Rules, in every state reached:
/// - Off screen, the shield is up. Money is never shown in the app switcher.
/// - Only one Face ID prompt is ever up, and a new one starts only while the app is in front.
/// - The lock opens only on a passed check, or when the phone has no passcode to check with.
/// - With the lock on, coming back after the grace period locks; coming back sooner does not.
/// - With the lock off from the start and never turned on, the app never locks.
/// - "Failed" shows only after a failed check, and clears when the next check starts.
/// - A cancelled prompt is not asked again until the app has been away and come back; a
///   prompt owed while another was up comes once that one ends.
/// - A passed check opens the lock, a failed one stays locked and says so.
/// - Inactive, the app is covered, except for the setting's own Face ID prompt.
@MainActor
@Suite("App lock · holds its rules over generated days", .serialized)
struct AppLockSpec {
  enum Step: CustomStringConvertible {
    case scene(ScenePhase)
    case wait(seconds: Int)
    case answer(LockCheck)
    case tapUnlock
    case toggleSetting
    case passcode(Bool)

    var description: String {
      switch self {
      case .scene(let p): "\(p)"
      case .wait(let s): "wait \(s)s"
      case .answer(let c): "answer \(c)"
      case .tapUnlock: "tap unlock"
      case .toggleSetting: "toggle setting"
      case .passcode(let on): on ? "passcode set" : "passcode removed"
      }
    }
  }

  static let step: Gen<Step> = .oneOf([
    Gen<ScenePhase>.element(of: [.active, .inactive, .background]).map { .scene($0) },
    Gen<ScenePhase>.element(of: [.active, .background]).map { .scene($0) },
    Gen<Int>.element(of: [1, 59, 60, 600]).map { .wait(seconds: $0) },
    Gen<LockCheck>.element(of: [.passed, .cancelled, .failed, .unavailable]).map { .answer($0) },
    Gen<LockCheck>.element(of: [.passed, .cancelled]).map { .answer($0) },
    .always(.tapUnlock),
    .always(.toggleSetting),
    Gen<Bool>.bool.map { .passcode($0) },
  ])
  static let day = zip(Gen<Bool>.bool, step.array(max: 30))

  /// Face ID that waits for the test to answer.
  final class Prompt: LockContext {
    var available = true
    var biometry: LockBiometry { .faceID }
    var waiting: [CheckedContinuation<LockCheck, Never>] = []
    var asked = 0
    func canEvaluate() -> Bool { available }
    func evaluate(reason: String) async -> LockCheck {
      asked += 1
      return await withCheckedContinuation { waiting.append($0) }
    }
  }

  final class World {
    let prompt = Prompt()
    let start = ContinuousClock.now
    var elapsed: Duration = .zero
    var enabled: Bool
    var everEnabled: Bool
    var phase: ScenePhase = .inactive
    var awaySince: Duration?
    /// The kind of prompt now up, so an answer is judged by what it answers.
    var prompting: Kind?
    /// Whether the app has been in the background since the person last cancelled a prompt.
    var awaySinceCancel = true
    /// A prompt the app owes: it was locked when it went away, or locked on coming back.
    var owed = false
    enum Kind { case unlock, setting }
    lazy var lock = AppLockController(
      makeContext: { [unowned self] in prompt }, isEnabled: { [unowned self] in enabled },
      now: { [unowned self] in start.advanced(by: elapsed) })

    init(enabled: Bool) {
      self.enabled = enabled
      everEnabled = enabled
    }
  }

  /// Lets the controller's own tasks run until it is quiet.
  static func settle() async {
    for _ in 0..<40 { await Task.yield() }
  }

  /// The grace period over every away time up to two minutes, through each way of leaving:
  /// it locks and asks at once exactly when the app spent the grace period in the background.
  @Test func theGraceDecidesExactly() async throws {
    for seconds in 0...120 {
      for via in [[ScenePhase.background], [.inactive, .background], [.inactive]] {
        let w = World(enabled: true)
        w.phase = .active
        w.lock.scenePhaseChanged(.active)
        await Self.settle()
        w.prompt.waiting.removeFirst().resume(returning: .passed)
        await Self.settle()
        guard !w.lock.isLocked else { throw SpecIssue("a passed check at launch left the app locked") }
        for p in via { w.lock.scenePhaseChanged(p) }
        w.elapsed += .seconds(seconds)
        w.lock.scenePhaseChanged(.active)
        await Self.settle()
        defer { for c in w.prompt.waiting { c.resume(returning: .cancelled) } }
        // Only time in the background counts: an inactive blip (a banner, Control Centre) never locks.
        let shouldLock = via.contains(.background) && .seconds(seconds) >= AppLockController.grace
        if w.lock.isLocked != shouldLock {
          throw SpecIssue("back after \(seconds)s via \(via): \(w.lock.isLocked ? "locked" : "not locked")")
        }
        if w.prompt.waiting.count != (shouldLock ? 1 : 0) {
          throw SpecIssue("back after \(seconds)s via \(via): \(w.prompt.waiting.count) prompts up")
        }
      }
    }
  }

  @Test func theLockKeepsItsRules() async throws {
    try await forAll(Self.day, count: 200) { (enabled, steps) in
      let w = World(enabled: enabled)
      if w.lock.isLocked != enabled { throw SpecIssue("a cold launch with the lock \(enabled ? "on" : "off") is \(w.lock.isLocked ? "" : "not ")locked") }
      w.owed = w.lock.isLocked
      defer { for c in w.prompt.waiting { c.resume(returning: .cancelled) } }
      for (n, step) in steps.enumerated() {
        let trail = "after [\(steps[...n].map(\.description).joined(separator: ", "))]"
        let lockedBefore = w.lock.isLocked
        let askedBefore = w.prompt.asked
        var answered: LockCheck?
        var answeredKind: World.Kind?
        switch step {
        case .scene(let p):
          if p == .background, w.awaySince == nil { w.awaySince = w.elapsed }
          if p == .background { w.awaySinceCancel = true }
          w.phase = p
          w.lock.scenePhaseChanged(p)
        case .wait(let s):
          w.elapsed += .seconds(s)
        case .answer(let check):
          guard !w.prompt.waiting.isEmpty else { continue }
          answered = check
          answeredKind = w.prompting
          w.prompting = nil
          if check == .cancelled, answeredKind == .unlock { w.awaySinceCancel = false }
          w.prompt.waiting.removeFirst().resume(returning: check)
        case .tapUnlock:
          // The button is on the shield, which only takes taps while the app is in front.
          guard w.phase == .active, w.lock.isLocked else { continue }
          Task { await w.lock.unlock() }
        case .toggleSetting:
          guard w.phase == .active, !w.lock.isLocked else { continue }
          let on = !w.enabled
          Task {
            if await w.lock.confirmChange(to: on) {
              w.enabled = on
              if on { w.everEnabled = true }
            }
          }
        case .passcode(let on):
          w.prompt.available = on
        }
        await Self.settle()
        if w.prompt.asked > askedBefore {
          w.prompting = step.isToggle ? .setting : .unlock
          if step.isScene, !w.awaySinceCancel { throw SpecIssue("after [\(steps[...n].map(\.description).joined(separator: ", "))]: a cancelled prompt was asked again without the app going away") }
        }

        let lock = w.lock
        if w.phase == .background, !lock.showsShield { throw SpecIssue("\(trail): no shield in the background") }
        if w.prompt.waiting.count > 1 { throw SpecIssue("\(trail): \(w.prompt.waiting.count) prompts up at once") }
        if w.prompt.asked > askedBefore, w.phase != .active {
          throw SpecIssue("\(trail): a prompt started while the app was \(w.phase)")
        }
        if lockedBefore, !lock.isLocked {
          let passed = answered == .passed && answeredKind == .unlock
          if !passed, w.prompt.available { throw SpecIssue("\(trail): the lock opened without a passed check") }
        }
        if !w.everEnabled, lock.isLocked { throw SpecIssue("\(trail): locked with the lock never on") }
        if case .scene(.active) = step, let away = w.awaySince {
          let long = w.elapsed - away >= AppLockController.grace
          if long, w.enabled, w.prompt.available, !lockedBefore, !lock.isLocked {
            throw SpecIssue("\(trail): back after \(w.elapsed - away) with the lock on, and not locked")
          }
          if !long, !lockedBefore, lock.isLocked { throw SpecIssue("\(trail): locked after only \(w.elapsed - away) away") }
        }
        if lock.failed, answered != nil, answered != .failed, answered != .unavailable {
          throw SpecIssue("\(trail): shows failed after \(String(describing: answered))")
        }
        if lock.failed, w.prompt.waiting.count == 1, w.prompting == .unlock {
          throw SpecIssue("\(trail): still shows failed while a new check is up")
        }
        if answeredKind == .unlock {
          if answered == .passed, lock.isLocked { throw SpecIssue("\(trail): a passed check left the app locked") }
          if answered == .failed, !(lock.isLocked && lock.failed) { throw SpecIssue("\(trail): a failed check did not stay locked and say so") }
          if answered == .unavailable, !w.prompt.available, lock.isLocked { throw SpecIssue("\(trail): locked with no passcode to unlock with") }
        }
        if case .scene(.active) = step, !w.enabled, !lockedBefore, lock.isLocked { throw SpecIssue("\(trail): locked with the lock off") }
        if case .scene(.inactive) = step, !(w.prompting == .setting && !w.prompt.waiting.isEmpty), !lock.showsShield {
          throw SpecIssue("\(trail): no cover while the app is inactive")
        }
        if case .scene(.inactive) = step, w.prompting == .setting, !w.prompt.waiting.isEmpty, lock.showsShield, !lock.isLocked {
          throw SpecIssue("\(trail): the setting's own Face ID prompt is covered")
        }
        // What the app owes: a prompt once it is back in front, after the one up has ended.
        if case .scene(.background) = step, lock.isLocked { w.owed = true }
        if case .scene(.active) = step, !lockedBefore, lock.isLocked { w.owed = true }
        if w.prompt.asked > askedBefore, w.prompting == .unlock { w.owed = false }
        if !lock.isLocked { w.owed = false }
        if w.owed, w.phase == .active, lock.isLocked, w.prompt.waiting.isEmpty, w.prompt.available {
          throw SpecIssue("\(trail): a prompt was owed and did not come")
        }
        if case .scene(.active) = step { w.awaySince = nil }
      }
      return true
    }
  }
}

extension AppLockSpec.Step {
  var isToggle: Bool { if case .toggleSetting = self { true } else { false } }
  var isScene: Bool { if case .scene = self { true } else { false } }
}
