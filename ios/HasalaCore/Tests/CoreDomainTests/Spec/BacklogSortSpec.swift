import CoreCategorize
import CorePrimitives
import CoreReplay
import CoreTestSupport
import HasalaSpec
import Synchronization
import Testing

@testable import CoreDomain

/// A cloud model for walks: each name has a fixed outcome, and a failure can be set to start at a
/// given call of the pass.
final class WalkCloud: GradedCategoryModel, Sendable {
  let modelTag = "cf-clef/1"
  let outcomes: [String: (answer: ModelAnswer, autoFile: Bool)]
  let state = Mutex<(calls: [String], passCalls: Int, fail: (at: Int, failure: ModelFailure)?, available: Bool)>(([], 0, nil, true))

  init(_ outcomes: [String: (answer: ModelAnswer, autoFile: Bool)]) { self.outcomes = outcomes }

  func startPass(fail: (at: Int, failure: ModelFailure)?, available: Bool) {
    state.withLock {
      $0.passCalls = 0
      $0.fail = fail
      $0.available = available
    }
  }

  var calls: [String] { state.withLock { $0.calls } }
  func availability() -> ModelAvailability { state.withLock { $0.available } ? .available : .notEnabled }
  func suggest(subject: String, allowed: [AllowedCategory]) async -> ModelAnswer { await suggestGraded(subject: subject, allowed: allowed).answer }
  func suggestGraded(subject: String, allowed: [AllowedCategory]) async -> (answer: ModelAnswer, autoFile: Bool) {
    let failure = state.withLock { s -> ModelFailure? in
      s.calls.append(subject)
      s.passCalls += 1
      return s.fail.flatMap { s.passCalls >= $0.at ? $0.failure : nil }
    }
    if let failure { return (.failed(failure), false) }
    return outcomes[subject] ?? (.unknown, false)
  }
}

/// Bulk sorting with Clef, pass after pass (`BacklogSort.pass`, `counts`, `next`), against a model:
///
/// - The names waiting are the distinct merchant names of unfiled debits that rules and the
///   dictionary leave, in order, without a name that may not leave the device (one of its rows is a
///   transfer or account alert), one already answered, one asked for good, or one cached unknown.
///   `counts` reports them and the payments that wait for them.
/// - A pass that is switched off asks nothing. Otherwise it asks the first twelve waiting names, no more
///   than the day has left, one at a time here; a failure that stops the stage (rate limit, busy,
///   refusal, switched off) ends it and is no try for that name. An answer or an unknown settles a name;
///   a timeout is a try, and the third try sets it aside.
/// - Every unblocked row whose name has an answer is suggested, filing only with Sort automatically
///   on and a sure answer.
/// - A day with nothing left, or a pass that used the last of it with names still waiting, stops at
///   the day cap.
/// - `next`: a rate limit waits 1, 3, then 10 minutes, then pauses 10; busy pauses 15 minutes; the day cap
///   pauses with no end; another stop ends the run; with no stop, names waiting mean another pass after
///   30 s, and none mean waiting for rows while the import runs or done.
@Suite("Spec: bulk sort passes")
struct BacklogSortSpec {
  typealias T = ModelSuggestionSweepTests

  enum Outcome: CustomStringConvertible {
    case sure(String), unsure(String), unknown, timeout
    var description: String {
      switch self {
      case .sure(let c): "sure \(c)"
      case .unsure(let c): "unsure \(c)"
      case .unknown: "unknown"
      case .timeout: "timeout"
      }
    }
  }

  struct Name {
    var merchant: String
    var outcome: Outcome
    var rows: Int
    var blocked: Bool
  }

  struct PassInput: CustomStringConvertible {
    var available: Bool
    var dayLeft: Int
    var fail: (at: Int, failure: ModelFailure)?
    var autoFile: Bool
    var importRunning: Bool
    var freshRun: Bool
    var description: String {
      "\(freshRun ? "new run " : "")\(available ? "on" : "off") day \(dayLeft == .max ? "∞" : String(dayLeft)) fail \(fail.map { "\($0.failure)@\($0.at)" } ?? "-") auto \(autoFile)"
    }
  }

  struct World: CustomStringConvertible {
    var names: [Name]
    var passes: [PassInput]
    var description: String {
      names.map { "\($0.merchant) ×\($0.rows)\($0.blocked ? " blocked" : "") \($0.outcome)" }.joined(separator: "; ") + "\npasses \(passes)"
    }
  }

  static func merchant(_ i: Int) -> String { "PLACE \(Character(UnicodeScalar(65 + i / 26)!))\(Character(UnicodeScalar(65 + i % 26)!))" }

  static func exactly<X>(_ n: Gen<Int>, _ g: Gen<X>) -> Gen<[X]> {
    n.flatMap { count in Gen<[X]> { d in (0..<count).map { _ in g.run(&d) } } }
  }

  nonisolated(unsafe) static let name = zip(
    Gen.oneOf([Gen.element(of: [Outcome.sure("groceries"), .unsure("dining"), .unknown, .unknown]), Gen.always(Outcome.timeout)]),
    Gen.int(1...3), Gen.int(0...9))

  /// Each world leans on one kind of failure, so a run sees it pass after pass.
  nonisolated(unsafe) static let world: Gen<World> = zip(
    exactly(Gen.element(of: [1, 2, 3, 5, 13, 20, 30]), name),
    Gen.element(of: [ModelFailure.rateLimited, .rateLimited, .busy, .refused, .notEnabled]),
    exactly(
      Gen.element(of: [2, 4, 7]),
      zip(
        zip(Gen.int(0...9), Gen.oneOf([Gen.always(Int.max), Gen.always(Int.max), Gen.int(0...15)]), Gen.bool),
        zip(Gen.oneOf([Gen.int(1...2), Gen.int(1...14)]), Gen.int(0...3)),
        zip(Gen.bool, Gen.int(0...4))
      ))
  ).map { names, failure, passes in
    World(
      names: names.enumerated().map { i, n in Name(merchant: merchant(i), outcome: n.0, rows: n.1, blocked: n.2 == 0) },
      passes: passes.map { a, fail, b in
        PassInput(
          available: a.0 != 0, dayLeft: a.1, fail: fail.1 < 2 ? (fail.0, failure) : nil, autoFile: a.2, importRunning: b.0, freshRun: b.1 == 0)
      })
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  /// The model of what a run remembers.
  struct Model {
    var asked: Set<String> = []
    var answers: [String: (category: String, autoFile: Bool)] = [:]
    var tries: [String: Int] = [:]
    var backoffs = 0
    /// What the answer cache holds across runs: answers and unknowns, never timeouts.
    var cachedAnswers: [String: (category: String, autoFile: Bool)] = [:]
    var cachedUnknown: Set<String> = []
  }

  @Test("passes ask the waiting names twelve at a time within the day, settle or retry them, suggest what is answered, and say what comes next")
  func walk() async throws {
    try await forAll(Self.world, count: 120) { w in
      var l = T.Ledger()
      var ids: [String: [String]] = [:]
      for n in w.names {
        ids[n.merchant] = try l.ingest(Array(repeating: (n.merchant, "debit"), count: n.rows))
        if n.blocked { _ = try l.ingest([(n.merchant, "debit")], template: "enbd.transfer.v1@2") }
      }
      // Rows the bulk sort never asks about: a credit, a name the dictionary files, and one with no letter.
      _ = try l.ingest([("PLACE AA", "credit"), ("CARREFOUR MOE", "debit"), ("12345", "debit")])
      let outcomes = Dictionary(uniqueKeysWithValues: w.names.map { n -> (String, (answer: ModelAnswer, autoFile: Bool)) in
        let s = Canon.subject(n.merchant)
        switch n.outcome {
        case .sure(let c): return (s, (.category(c), true))
        case .unsure(let c): return (s, (.category(c), false))
        case .unknown: return (s, (.unknown, false))
        case .timeout: return (s, (.failed(.timeout), false))
        }
      })
      let cloud = WalkCloud(outcomes)
      let cache = MemoryCache()
      var memo = BacklogSort.Memo()
      var m = Model()
      let rows = l.rows()
      // Names are asked in the sweep queue's order (the order of the rows it reads).
      let blocked = Set(w.names.filter(\.blocked).map { Canon.subject($0.merchant) })
      var seen: Set<String> = []
      let order = ModelSuggestionSweep.queue(rows: rows, categorizer: T.categorizer).map { Canon.subject($0.merchantRaw) }
        .filter { !blocked.contains($0) && ModelStage.cloudAccepts($0) && seen.insert($0).inserted }
      guard Set(order) == Set(w.names.filter { !$0.blocked }.map { Canon.subject($0.merchant) }) else { throw Wrong(description: "queue \(order)") }

      for input in w.passes {
        if input.freshRun {
          // A new run starts with an empty memo; only the answer cache carries over.
          memo = BacklogSort.Memo()
          m.asked = []
          m.answers = [:]
          m.tries = [:]
          m.backoffs = 0
        }
        func waitingNow() -> [String] {
          order.filter { !m.asked.contains($0) && m.answers[$0] == nil && !m.cachedUnknown.contains($0) && m.cachedAnswers[$0] == nil }
        }
        let waiting = waitingNow()
        let counts = try BacklogSort.counts(rows: rows, categorizer: T.categorizer, allowed: T.allowed, modelTag: "cf-clef/1", cache: cache, now: now, memo: memo)
        let waitingRows = Set(w.names.filter { waiting.contains(Canon.subject($0.merchant)) }.flatMap { ids[$0.merchant]! })
        guard counts.waitingNames == waiting.count, counts.pendingTxnIDs == waitingRows else {
          throw Wrong(description: "counts \(counts.waitingNames) want \(waiting.count)")
        }

        cloud.startPass(fail: input.fail, available: input.available)
        let before = cloud.calls.count
        let p = try await BacklogSort.pass(
          rows: rows, categorizer: T.categorizer, allowed: T.allowed, cloud: cloud, memo: memo, cache: cache, now: { now },
          autoFile: input.autoFile, dayLeft: input.dayLeft, concurrency: 1)
        memo = p.memo

        if input.available {
          for s in order where !m.asked.contains(s) && m.answers[s] == nil { m.answers[s] = m.cachedAnswers[s] }
        }
        var calls = 0
        var stop: BacklogSort.Stop?
        var settled = 0
        if !input.available {
          stop = .off
        } else if !waiting.isEmpty && input.dayLeft <= 0 {
          stop = .dayCap
        } else {
          for s in waiting.prefix(min(12, input.dayLeft)) {
            calls += 1
            if let f = input.fail, calls >= f.at {
              stop = BacklogSort.stop(for: f.failure)
              break
            }
            switch outcomes[s]! {
            case (.category(let c), let auto):
              m.answers[s] = (c, auto)
              m.cachedAnswers[s] = (c, auto)
              if m.asked.insert(s).inserted { settled += 1 }
            case (.failed, _):
              m.tries[s, default: 0] += 1
              if m.tries[s]! >= 3, m.asked.insert(s).inserted { settled += 1 }
            default:
              m.cachedUnknown.insert(s)
              if m.asked.insert(s).inserted { settled += 1 }
            }
          }
        }
        let pending = input.available ? waiting.filter { !m.asked.contains($0) && m.answers[$0] == nil }.count : 0
        if stop == nil, pending > 0, input.dayLeft != .max, input.dayLeft - calls <= 0 { stop = .dayCap }

        guard cloud.calls.count - before == calls, p.calls == calls else { throw Wrong(description: "\(input): \(p.calls) calls want \(calls)") }
        guard p.stop == stop, p.pending == pending, p.settled == settled else {
          throw Wrong(description: "\(input): stop \(String(describing: p.stop)) pending \(p.pending) settled \(p.settled) want \(String(describing: stop)) \(pending) \(settled)")
        }
        guard memo.asked == m.asked, memo.tries == m.tries else {
          throw Wrong(description: "\(input): memo asked \(memo.asked.sorted()) tries \(memo.tries) want \(m.asked.sorted()) \(m.tries)")
        }
        var want: [(String, String, Bool)] = []
        if input.available {
          for r in rows where ModelSuggestionSweep.queue(rows: [r], categorizer: T.categorizer).count == 1 {
            let s = Canon.subject(r.merchantRaw)
            guard order.contains(s), let a = m.answers[s] else { continue }
            want.append((r.id, a.category, a.autoFile && input.autoFile))
          }
        }
        let got = p.suggestions.map { ($0.txnID, $0.category, $0.autoFile) }
        guard got.count == want.count, zip(got, want).allSatisfy({ $0 == $1 }) else { throw Wrong(description: "\(input): suggestions \(got) want \(want)") }

        let (next, backoffs) = BacklogSort.next(after: p, importRunning: input.importRunning, backoffs: m.backoffs, nowMs: now)
        let wantNext: (BacklogSort.Next, Int)
        switch stop {
        case .rateLimited?:
          wantNext = m.backoffs < 3 ? (.pass(afterMs: [60_000, 180_000, 600_000][m.backoffs]), m.backoffs + 1) : (.pause(.rateLimited, untilMs: now + 600_000), 0)
        case .busy?: wantNext = (.pause(.busy, untilMs: now + 15 * 60_000), 0)
        case .dayCap?: wantNext = (.pause(.dayCap, untilMs: nil), 0)
        case let s?: wantNext = (.done(s), m.backoffs)
        case nil: wantNext = (pending > 0 ? .pass(afterMs: 30_000) : input.importRunning ? .waitForRows : .done(nil), 0)
        }
        guard next == wantNext.0, backoffs == wantNext.1 else { throw Wrong(description: "\(input): next \(next) \(backoffs) want \(wantNext)") }
        m.backoffs = backoffs
      }
      return true
    }
  }

  @Test("the day ledger counts the names asked in the last 24 hours and says when the cap reopens")
  func day() throws {
    let gen = zip(Gen.int(Int64(-30)...Int64(30)).array(max: 40), Gen.int(Int64(0)...30))
    try forAll(gen, count: 300) { offsets, nowHour in
      // Small scaled ledger: with 400 names a day, use whole blocks of 60 entries per hour offset.
      let hour: Int64 = 3_600_000
      let nowMs = 1_000_000_000_000 + nowHour * hour
      let ledger = offsets.flatMap { o in (0..<60).map { 1_000_000_000_000 + o * hour + Int64($0) } }
      let live = ledger.filter { $0 > nowMs - 86_400_000 && $0 <= nowMs }.sorted()
      guard BacklogSort.dayUsed(ledger, nowMs: nowMs) == live.count else { throw Wrong(description: "used") }
      guard BacklogSort.dayLeft(ledger, nowMs: nowMs) == max(0, 400 - live.count) else { throw Wrong(description: "left") }
      let reopens = live.count >= 400 ? live[live.count - 400] + 86_400_000 : nil
      guard BacklogSort.dayReopensMs(ledger, nowMs: nowMs) == reopens else { throw Wrong(description: "reopens") }
      // With no entry after now and none twice, the cap reopens exactly then.
      if let r = reopens, ledger.allSatisfy({ $0 <= nowMs }), Set(ledger).count == ledger.count {
        // At the reopening time one more name may be asked.
        guard BacklogSort.dayLeft(ledger, nowMs: r) >= 1 else {
          throw Wrong(description: "reopening at \(r)")
        }
      }
      return true
    }
  }
}
