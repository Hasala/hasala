import CoreMailbox
import CoreTestSupport
import Foundation
import HasalaSpec
import Testing

/// The quota rule, checked against a counter over generated runs of cycles:
/// a cycle that Gmail rate-limits is a strike; the third strike in a row says `.quota`
/// instead of `.gmail`. A cycle with no halt that completed or read some mail starts the
/// count again; a cycle that halts for another reason leaves it as it is.
@Suite struct QuotaStrikeSpec {
  enum Turn: CustomStringConvertible {
    /// Gmail refuses the listing with a 429.
    case listingLimited
    /// One new card reads, another is rate-limited through every retry.
    case messageLimited
    /// A wake with no new history: nothing to list.
    case quiet
    /// A new card arrives and is read.
    case newMail
    /// The listing fails with a server error.
    case serverError
    /// A deadline cut after reading some of the window, with no halt.
    case cutAfterReading

    var description: String {
      switch self {
      case .listingLimited: "listing429"
      case .messageLimited: "message429"
      case .quiet: "quiet"
      case .newMail: "newMail"
      case .serverError: "listing500"
      case .cutAfterReading: "cut"
      }
    }
  }

  static var turns: Gen<[Turn]> {
    let turn = Gen.element(of: [Turn.listingLimited, .listingLimited, .messageLimited, .quiet, .newMail, .serverError, .cutAfterReading])
    return Gen { d in (0..<Gen.int(1...12).run(&d)).map { _ in turn.run(&d) } }
  }

  @Test(arguments: [Backend.sqlite, .memory])
  func theThirdRateLimitedCycleInARowSaysQuota(_ backend: Backend) async throws {
    try await forAll(Self.turns, count: 40) { turns in
      let rig = Rig(backend: backend, config: { $0.downloadWidth = 1 })
      await rig.connectAndActivate()
      var strikes = 0
      var n = 0
      func card(_ age: Int64 = 30_000) -> String {
        n += 1
        let id = "q\(n)x"
        rig.gmail.add(SyntheticMail.dibCard(id: id, amount: "\(n).00", dateMs: rig.clock.nowMs() - age))
        rig.gmail.historyID = String(Int(rig.gmail.historyID)! + 1)
        return id
      }
      for (i, turn) in turns.enumerated() {
        rig.clock.advance(60_000)
        let r: CycleReport
        switch turn {
        case .listingLimited:
          rig.gmail.historyID = String(Int(rig.gmail.historyID)! + 1)
          rig.gmail.fail("/gmail/v1/users/me/messages", with: [429])
          r = await rig.engine.runCycle(trigger: .refresh)
          strikes += 1
        case .messageLimited:
          _ = card()
          rig.gmail.fail("/messages/\(card())", with: Array(repeating: 429, count: 5))
          r = await rig.engine.runCycle(trigger: .refresh)
          strikes += 1
        case .quiet:
          r = await rig.engine.runCycle(trigger: .silentPush)
          strikes = 0
        case .newMail:
          _ = card()
          r = await rig.engine.runCycle(trigger: .refresh)
          strikes = 0
        case .serverError:
          rig.gmail.historyID = String(Int(rig.gmail.historyID)! + 1)
          rig.gmail.fail("/gmail/v1/users/me/messages", with: [503])
          r = await rig.engine.runCycle(trigger: .refresh)
        case .cutAfterReading:
          // Each download takes 400 ms, so the deadline falls after the first of four.
          for _ in 0..<4 { _ = card() }
          let clock = rig.clock
          rig.gmail.limiter = { path in
            if path.contains("/messages/") { clock.advance(400) }
            return nil
          }
          r = await rig.engine.runCycle(trigger: .processing, deadlineMs: rig.clock.nowMs() + 5_000 + 600)
          rig.gmail.limiter = nil
          guard r.haltedOn == nil, !r.completed, r.fetched + r.ops + r.staged > 0 else {
            throw SpecFailure("turn \(i) of \(turns) was meant to be cut after reading: \(r)")
          }
          strikes = 0
        }
        let want: MailboxHaltCode? =
          switch turn {
          case .listingLimited, .messageLimited: strikes >= 3 ? .quota : .gmail
          case .serverError: .gmail
          case .quiet, .newMail: nil
          case .cutAfterReading: nil
          }
        if r.haltedOn != want {
          throw SpecFailure("turn \(i) \(turn) of \(turns): halted on \(r.haltedOn.map(\.rawValue) ?? "-"), want \(want.map(\.rawValue) ?? "-") (strikes \(strikes))")
        }
      }
      return true
    }
  }
}
