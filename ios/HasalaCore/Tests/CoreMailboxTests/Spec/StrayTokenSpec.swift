import CoreMailbox
import CoreTestSupport
import Foundation
import HasalaSpec
import Testing

/// A token left on an unlinked iPhone by a connect that stopped partway, checked against
/// a model over generated runs: the lane asks the server who holds the link only while a
/// token is there, on a launch or a Try Again, on its first cycle, when the clock went back,
/// or 10 minutes after the last answer. When another iPhone holds this provider's link the
/// token is forgotten, never revoked (the holder is using that grant). Any other answer
/// keeps it; an answer the server could not give is asked again at the next cycle.
@Suite struct StrayTokenSpec {
  enum Step: CustomStringConvertible {
    case cycle(MailboxTrigger)
    case advance(Int64)
    case clockBack
    case link(MailboxLinkStatus)
    case offline(Bool)
    case otherProvider(Bool)
    case plantToken

    var description: String {
      switch self {
      case .cycle(let t): "cycle(\(t.rawValue))"
      case .advance(let ms): "advance(\(ms / 60_000)min)"
      case .clockBack: "clockBack"
      case .link(let l): "link(\(l))"
      case .offline(let v): "offline(\(v))"
      case .otherProvider(let v): "otherProvider(\(v))"
      case .plantToken: "plantToken"
      }
    }
  }

  static let triggers: [MailboxTrigger] = [.launch, .retry, .foreground, .refresh, .silentPush, .appRefresh, .processing, .timer]

  static var steps: Gen<[Step]> {
    let step = Gen<Step>.oneOf([
      Gen.element(of: triggers).map { .cycle($0) },
      Gen.element(of: triggers).map { .cycle($0) },
      Gen.element(of: [60_000, 9 * 60_000, 10 * 60_000, 11 * 60_000] as [Int64]).map { .advance($0) },
      Gen.always(.clockBack),
      Gen.element(of: [MailboxLinkStatus.noLink, .holder(isThisDevice: true, watchExpiresAtMs: nil),
        .holder(isThisDevice: false, watchExpiresAtMs: nil)]).map { .link($0) },
      Gen.bool.map { .offline($0) },
      Gen.bool.map { .otherProvider($0) },
      Gen.always(.plantToken),
    ])
    return Gen { d in (0..<Gen.int(1...16).run(&d)).map { _ in step.run(&d) } }
  }

  @Test func aStrayTokenIsAskedAboutOnTheHolderCadenceAndForgottenOnlyForAnotherHolder() async throws {
    try await forAll(Self.steps, count: 60) { steps in
      let rig = Rig()
      let token = "synthetic-token-of-the-stopped-connect"
      try rig.keychain.write(token)
      await rig.server.setLink(.holder(isThisDevice: false, watchExpiresAtMs: nil))
      // The model.
      var hasToken = true
      var askedAt: Int64?
      var link = MailboxLinkStatus.holder(isThisDevice: false, watchExpiresAtMs: nil)
      var offline = false
      var otherProvider = false
      var reads = 0
      for (i, step) in steps.enumerated() {
        func fail(_ s: String) -> SpecFailure { SpecFailure("step \(i) \(step) of \(steps): \(s)") }
        switch step {
        case .cycle(let trigger):
          let now = rig.clock.nowMs()
          let due = trigger == .launch || trigger == .retry || askedAt.map { now < $0 || now - $0 >= 10 * 60_000 } ?? true
          if due && hasToken {
            reads += 1
            if otherProvider {
              askedAt = now
            } else if !offline {
              askedAt = now
              if case .holder(isThisDevice: false, _) = link { hasToken = false }
            }
          }
          let r = await rig.engine.runCycle(trigger: trigger)
          guard r.phase == .unlinked, r.haltedOn == nil, await rig.state().phase == .unlinked else {
            throw fail("the unlinked lane moved: \(r)")
          }
        case .advance(let ms): rig.clock.advance(ms)
        case .clockBack: rig.clock.advance(-3_600_000)
        case .link(let l):
          link = l
          await rig.server.setLink(l)
        case .offline(let v):
          offline = v
          await rig.server.setOffline(v)
        case .otherProvider(let v):
          otherProvider = v
          await rig.server.setLinkProvider(v ? .outlook : nil)
        case .plantToken:
          hasToken = true
          try rig.keychain.write(token)
        }
        let realReads = await rig.server.linkStatusReads
        guard realReads == reads else { throw fail("the server was asked \(realReads) times, want \(reads)") }
        let kept = try rig.keychain.read() != nil
        guard kept == hasToken else { throw fail("token kept \(kept), want \(hasToken)") }
        guard !rig.gmail.requests.contains(where: { $0.path.hasSuffix("/revoke") }) else { throw fail("a stray token was revoked") }
      }
      return true
    }
  }
}
