import CoreCategorize
import CorePrimitives
import CoreReplay
import CoreTestSupport
import Foundation
import Synchronization
import Testing

@testable import CoreDomain

final class BacklogCloud: GradedCategoryModel, Sendable {
  let modelTag = "cf-clef/1"
  let answers: [String: (answer: ModelAnswer, autoFile: Bool)]
  let fallback: (answer: ModelAnswer, autoFile: Bool)
  let failAt: (call: Int, failure: ModelFailure)?
  let delay: Duration?
  let state = Mutex<(calls: [String], available: Bool, inFlight: Int, most: Int)>(([], true, 0, 0))

  init(
    _ answers: [String: (answer: ModelAnswer, autoFile: Bool)] = [:], fallback: (answer: ModelAnswer, autoFile: Bool) = (.unknown, false),
    failAt: (call: Int, failure: ModelFailure)? = nil, delay: Duration? = nil
  ) {
    self.answers = answers
    self.fallback = fallback
    self.failAt = failAt
    self.delay = delay
  }

  var calls: [String] { state.withLock { $0.calls } }
  var most: Int { state.withLock { $0.most } }
  func setAvailable(_ on: Bool) { state.withLock { $0.available = on } }

  func availability() -> ModelAvailability { state.withLock { $0.available } ? .available : .notEnabled }
  func suggest(subject: String, allowed: [AllowedCategory]) async -> ModelAnswer { .unknown }
  func suggestGraded(subject: String, allowed: [AllowedCategory]) async -> (answer: ModelAnswer, autoFile: Bool) {
    let n = state.withLock { s in
      s.calls.append(subject)
      s.inFlight += 1
      s.most = max(s.most, s.inFlight)
      return s.calls.count
    }
    if let delay { try? await Task.sleep(for: delay) }
    state.withLock { $0.inFlight -= 1 }
    if let failAt, n >= failAt.call { return (.failed(failAt.failure), false) }
    return answers[subject] ?? fallback
  }
}

@Suite("BacklogSort")
struct BacklogSortTests {
  typealias T = ModelSuggestionSweepTests

  static func pass(
    _ l: T.Ledger, _ cloud: BacklogCloud, memo: BacklogSort.Memo = .init(), cache: any ModelAnswerCache = MemoryCache(),
    autoFile: Bool = true, dayLeft: Int = .max, concurrency: Int = BacklogSort.concurrency, random: (any RandomSource)? = nil
  ) async throws -> BacklogSort.Pass {
    try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: T.allowed, cloud: cloud, memo: memo, cache: cache, now: { now },
      autoFile: autoFile, dayLeft: dayLeft, concurrency: concurrency, random: random)
  }

  static func names(_ n: Int) -> [(String, String)] {
    (0..<n).map { i in ("PLACE \(Character(UnicodeScalar(65 + i / 26)!))\(Character(UnicodeScalar(65 + i % 26)!))", "debit") }
  }

  static func review(_ blobs: [AuthoredBlob]) throws -> [String: Bool] {
    var out: [String: Bool] = [:]
    for op in blobs.flatMap(\.ops) { out[try #require(op.entity?.id)] = op.payload["needs_review"]?.boolValue }
    return out
  }



  @Test("an answer held from earlier in the session for a category that is gone files nothing; the name is asked again")
  func goneCategory() async throws {
    var l = T.Ledger()
    let ids = try l.ingest([("UNSURE SHOP", "debit"), ("SURE SHOP", "debit")])
    var memo = BacklogSort.Memo()
    memo.asked = ["unsure shop", "sure shop"]
    memo.answers["unsure shop"] = .init(category: "dining", modelTag: "cf-clef/1", autoFile: true)
    memo.answers["sure shop"] = .init(category: "groceries", modelTag: "cf-clef/1", autoFile: true)
    let allowed = T.allowed.filter { $0.id != "dining" }
    #expect(allowed.count == T.allowed.count - 1)
    let waiting = try BacklogSort.counts(
      rows: l.rows(), categorizer: T.categorizer, allowed: allowed, modelTag: "cf-clef/1", cache: MemoryCache(), now: now, memo: memo)
    #expect(waiting.waitingNames == 1 && waiting.pendingTxnIDs == [ids[0]])
    let quiet = BacklogCloud()
    let held = try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: allowed, cloud: quiet, memo: memo, cache: MemoryCache(), now: { now },
      autoFile: true, dayLeft: 0)
    #expect(quiet.calls.isEmpty && held.stop == .dayCap)
    #expect(held.suggestions.map(\.txnID) == [ids[1]] && held.suggestions.allSatisfy { $0.category != "dining" })
    let cloud = BacklogCloud(["unsure shop": (.category("shopping"), false)])
    let p = try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: allowed, cloud: cloud, memo: memo, cache: MemoryCache(), now: { now },
      autoFile: true)
    #expect(cloud.calls == ["unsure shop"])
    #expect(Dictionary(uniqueKeysWithValues: p.suggestions.map { ($0.txnID, $0.category) }) == [ids[0]: "shopping", ids[1]: "groceries"])
    #expect(p.memo.answers["unsure shop"]?.category == "shopping")
  }


  @Test("a pass cancelled while its calls run spends no try: the requests still count and the names are asked again", arguments: [BacklogSort.concurrency, 1])
  func cancelledPass(width: Int) async throws {
    var l = T.Ledger()
    _ = try l.ingest([("PLACE ONE", "debit"), ("PLACE TWO", "debit"), ("PLACE THREE", "debit")])
    let rows = l.rows()
    let hanging = BacklogCloud(delay: .seconds(60))
    let running = Task {
      try await BacklogSort.pass(
        rows: rows, categorizer: T.categorizer, allowed: T.allowed, cloud: hanging, memo: .init(), cache: MemoryCache(), now: { now },
        autoFile: true, concurrency: width, callTimeout: .seconds(60))
    }
    while hanging.calls.count < width { await Task.yield() }
    running.cancel()
    let p = try await running.value
    #expect(p.calls == width && hanging.calls.count == width)
    #expect(p.memo.tries.isEmpty && p.memo.asked.isEmpty && p.pending == 3 && p.stop == nil)
    let cloud = BacklogCloud()
    let again = try await Self.pass(l, cloud, memo: p.memo)
    #expect(cloud.calls.count == 3 && again.memo.asked.count == 3 && again.pending == 0)
  }

  @Test("a call that runs past its limit is still a try")
  func deadlineIsATry() async throws {
    var l = T.Ledger()
    _ = try l.ingest([("SLOW SHOP", "debit")])
    let slow = BacklogCloud(delay: .seconds(60))
    let p = try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: T.allowed, cloud: slow, memo: .init(), cache: MemoryCache(), now: { now },
      autoFile: true, callTimeout: .milliseconds(10))
    #expect(p.calls == 1 && p.memo.tries == ["slow shop": 1] && p.pending == 1)
  }

  @Test("a changed category list asks again the names left unknown; names given up stay set aside for the session")
  func changedListAsksUnknownAgain() async throws {
    var l = T.Ledger()
    let ids = try l.ingest([("SURE SHOP", "debit"), ("MYSTERY PLACE 77", "debit"), ("SLOW SHOP", "debit")])
    let cloud = BacklogCloud(["sure shop": (.category("groceries"), true), "slow shop": (.failed(.timeout), false)])
    let cache = MemoryCache()
    var memo = BacklogSort.Memo()
    for _ in 1...BacklogSort.maxTries { memo = try await Self.pass(l, cloud, memo: memo, cache: cache).memo }
    #expect(memo.asked == ["sure shop", "mystery place 77", "slow shop"] && memo.tries["slow shop"] == BacklogSort.maxTries)
    let asked = cloud.calls.count
    let same = try await Self.pass(l, cloud, memo: memo, cache: cache)
    #expect(same.calls == 0 && same.pending == 0 && cloud.calls.count == asked)

    let fewer = T.allowed.filter { $0.id != "dining" }
    let waiting = try BacklogSort.counts(
      rows: l.rows(), categorizer: T.categorizer, allowed: fewer, modelTag: "cf-clef/1", cache: cache, now: now, memo: memo)
    #expect(waiting.waitingNames == 1 && waiting.pendingTxnIDs == [ids[1]])
    let after = BacklogCloud()
    let p = try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: fewer, cloud: after, memo: memo, cache: cache, now: { now }, autoFile: true)
    #expect(after.calls == ["mystery place 77"] && p.calls == 1 && p.pending == 0)
    #expect(p.memo.asked == ["sure shop", "mystery place 77", "slow shop"])
    #expect(p.memo.tries["slow shop"] == BacklogSort.maxTries && p.memo.answers["sure shop"]?.category == "groceries")
    let unchanged = try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: fewer, cloud: after, memo: p.memo, cache: cache, now: { now }, autoFile: true)
    #expect(unchanged.calls == 0 && after.calls.count == 1)

    let back = BacklogCloud()
    let restored = try await Self.pass(l, back, memo: unchanged.memo, cache: cache)
    #expect(back.calls.isEmpty && restored.calls == 0 && restored.pending == 0)
    #expect(restored.memo.asked == ["sure shop", "slow shop"])
  }

  @Test("a context-overflow retry is a request: it counts toward the pass and the device budget")
  func overflowRetry() async throws {
    final class OverflowsOnce: GradedCategoryModel, Sendable {
      let modelTag = "cf-clef/1"
      let calls = Mutex(0)
      func availability() -> ModelAvailability { .available }
      func suggest(subject: String, allowed: [AllowedCategory]) async -> ModelAnswer { .unknown }
      func suggestGraded(subject: String, allowed: [AllowedCategory]) async -> (answer: ModelAnswer, autoFile: Bool) {
        let n = calls.withLock { c in
          c += 1
          return c
        }
        return n == 1 ? (.failed(.contextOverflow), false) : (.unknown, false)
      }
    }
    var l = T.Ledger()
    _ = try l.ingest(Self.names(14))
    let cloud = OverflowsOnce()
    let p = try await BacklogSort.pass(
      rows: l.rows(), categorizer: T.categorizer, allowed: T.allowed, cloud: cloud, memo: .init(), cache: MemoryCache(), now: { now },
      autoFile: true)
    let budget = ModelTier.Context.backlog.budget.calls
    #expect(budget == BacklogSort.passNames)
    #expect(cloud.calls.withLock { $0 } == budget)
    #expect(p.calls == budget && p.memo.asked.count == budget - 1 && p.pending == 14 - (budget - 1))
  }

  @Test("a failure after the requests keeps the memo, so they are counted and the names are not asked again")
  func interrupted() async throws {
    struct Boom: Error {}
    final class FailingCache: ModelAnswerCache, Sendable {
      func answer(subject: String, taxonomyHash: String, modelTag: String, now: Int64) throws -> CachedAnswer? { nil }
      func recordUnknown(_ entries: [(subject: String, modelTag: String)], taxonomyHash: String, now: Int64) throws { throw Boom() }
      func recordAnswers(_ entries: [ModelTier.StagedSuggestion], taxonomyHash: String, now: Int64) throws { throw Boom() }
      func keptAnswer(subject: String, modelTag: String) throws -> String? { nil }
      func keepAnswers(_ entries: [ModelTier.StagedSuggestion]) throws { throw Boom() }
      func dropKept(_ entries: [(subject: String, modelTag: String)]) throws { throw Boom() }
    }
    var l = T.Ledger()
    _ = try l.ingest([("SURE SHOP", "debit"), ("MYSTERY PLACE 77", "debit")])
    let cloud = BacklogCloud(["sure shop": (.category("groceries"), true)])
    let rows = l.rows()
    do {
      _ = try await BacklogSort.run(
        rows: rows, categorizer: T.categorizer, allowed: T.allowed, cloud: cloud, memo: .init(), cache: MemoryCache(),
        now: { now }, autoFile: true, stamps: AuthorStamps(), reread: { throw Boom() })
      Issue.record("the reread failed, so the run must throw")
    } catch let e as BacklogSort.Interrupted {
      #expect(e.calls == 2 && e.memo.answers["sure shop"]?.category == "groceries")
      #expect(e.memo.asked == ["sure shop", "mystery place 77"])
    }
    do {
      _ = try await Self.pass(l, cloud, cache: FailingCache())
      Issue.record("the cache failed, so the pass must throw")
    } catch let e as BacklogSort.Interrupted {
      #expect(e.calls == 2 && e.memo.asked.count == 2)
    }
    #expect(BacklogSort.Pass.failed(.init()).failed)
    let failed = BacklogSort.Pass.failed(.init(), calls: 3)
    #expect(failed.failed && failed.calls == 3)
  }

  @Test("a pass that hit a limit and then could not write still reports the limit")
  func limitOutlivesAFailedWrite() async throws {
    struct Boom: Error {}
    var l = T.Ledger()
    _ = try l.ingest([("SURE SHOP", "debit"), ("MYSTERY PLACE 77", "debit"), ("THIRD PLACE 88", "debit")])
    let snapshot = l
    func cloud() -> BacklogCloud { BacklogCloud(fallback: (.category("groceries"), false), failAt: (2, .rateLimited)) }
    let write = try await BacklogSort.run(
      rows: snapshot.rows(), categorizer: T.categorizer, allowed: T.allowed, cloud: cloud(), memo: .init(), cache: MemoryCache(),
      now: { now }, autoFile: true, concurrency: 1, stamps: AuthorStamps(), serial: WriteSerial(),
      reread: { (snapshot.rows(), snapshot.context()) }, enqueue: { _ in throw Boom() })
    #expect(write.failed && write.outcome.failed && write.outcome.stop == .rateLimited && write.outcome.calls == 2)
    do {
      _ = try await BacklogSort.run(
        rows: snapshot.rows(), categorizer: T.categorizer, allowed: T.allowed, cloud: cloud(), memo: .init(), cache: MemoryCache(),
        now: { now }, autoFile: true, concurrency: 1, stamps: AuthorStamps(), serial: WriteSerial(),
        reread: { throw Boom() }, enqueue: { _ in })
      Issue.record("the reread failed, so the run must throw")
    } catch let e as BacklogSort.Interrupted {
      #expect(e.pass.failed && e.pass.stop == .rateLimited && e.pass.calls == 2)
    }
    final class NoRecords: ModelAnswerCache, Sendable {
      func answer(subject: String, taxonomyHash: String, modelTag: String, now: Int64) throws -> CachedAnswer? { nil }
      func recordUnknown(_ entries: [(subject: String, modelTag: String)], taxonomyHash: String, now: Int64) throws {}
      func recordAnswers(_ entries: [ModelTier.StagedSuggestion], taxonomyHash: String, now: Int64) throws { throw Boom() }
      func keptAnswer(subject: String, modelTag: String) throws -> String? { nil }
      func keepAnswers(_ entries: [ModelTier.StagedSuggestion]) throws {}
      func dropKept(_ entries: [(subject: String, modelTag: String)]) throws {}
    }
    do {
      _ = try await Self.pass(snapshot, cloud(), cache: NoRecords(), concurrency: 1)
      Issue.record("the cache failed, so the pass must throw")
    } catch let e as BacklogSort.Interrupted {
      #expect(e.pass.failed && e.pass.stop == .rateLimited && e.pass.calls == 2)
    }
    let failed = BacklogSort.Pass.failed(.init(), calls: 1, stop: .rateLimited)
    let decided = BacklogSort.next(after: failed, importRunning: false, backoffs: 0, nowMs: now)
    #expect(failed.failed && decided.next == .pass(afterMs: BacklogSort.backoffMs[0]) && decided.backoffs == 1)
  }

  @Test("what a pass will file is told before its first write, also when that write fails")
  func toldBeforeTheWrite() async throws {
    struct Boom: Error {}
    var l = T.Ledger()
    let ids = try l.ingest([("SURE SHOP", "debit"), ("UNSURE SHOP", "debit")], needsReview: false)
    let snapshot = l
    func cloud() -> BacklogCloud {
      BacklogCloud(["sure shop": (.category("groceries"), true), "unsure shop": (.category("dining"), false)])
    }
    func sort(enqueue: @escaping @Sendable (AuthoredBlob) async throws -> Void, told: @escaping @Sendable (BacklogSort.Filing) async -> Void)
      async throws -> BacklogSort.Committed
    {
      try await BacklogSort.run(
        rows: snapshot.rows(), categorizer: T.categorizer, allowed: T.allowed, cloud: cloud(), memo: .init(), cache: MemoryCache(),
        now: { now }, autoFile: true, stamps: AuthorStamps(), serial: WriteSerial(),
        reread: { (snapshot.rows(), snapshot.context()) }, willFile: told, enqueue: enqueue)
    }
    let events = Locked<[String]>([])
    let told = Locked<BacklogSort.Filing?>(nil)
    let good = try await sort(enqueue: { _ in events.withLock { $0.append("write") } }) { f in
      told.withLock { $0 = f }
      events.withLock { $0.append("told") }
    }
    #expect(events.withLock { $0.first } == "told" && events.withLock { $0.filter { $0 == "told" }.count } == 1)
    #expect(told.withLock { $0 } == good.filing && good.filing.filed == [ids[0]: l.state.txns[ids[0]]!.version + 1])
    told.withLock { $0 = nil }
    let bad = try await sort(enqueue: { _ in throw Boom() }) { f in told.withLock { $0 = f } }
    #expect(bad.failed && bad.filing == BacklogSort.Filing())
    #expect(told.withLock { $0 }?.filed == [ids[0]: l.state.txns[ids[0]]!.version + 1])
  }

  @Test("a commit that fails part way keeps the filing of the blobs it enqueued")
  func partialCommit() async throws {
    struct Boom: Error {}
    var l = T.Ledger()
    let ids = try l.ingest([("SURE SHOP", "debit"), ("OTHER SURE SHOP", "debit"), ("THIRD SHOP", "debit")])
    var blobs: [AuthoredBlob] = []
    for id in ids.prefix(2) {
      var a = OpAuthor(l.context())
      a.categorize(
        txnID: id, parentVersion: l.state.txns[id]!.version, category: "groceries", needsReview: false,
        source: CategorySource(kind: .model, model: "cf-clef/1"))
      let b = try a.build()
      try l.fold(b)
      blobs.append(b)
    }
    let filing = BacklogSort.Filing(filed: [ids[0]: 2, ids[1]: 2], suggested: [ids[2]])
    let enqueued = Mutex(0)
    let partial = await BacklogSort.commit(blobs, filing: filing) { _ in
      let n = enqueued.withLock { n -> Int in
        n += 1
        return n
      }
      if n == 2 { throw Boom() }
    }
    #expect(partial.failed && partial.filing.filed == [ids[0]: 2] && partial.filing.suggested.isEmpty)
    let whole = await BacklogSort.commit(blobs, filing: filing) { _ in }
    #expect(!whole.failed && whole.filing == filing)
    let none = await BacklogSort.commit(blobs, filing: filing) { _ in throw Boom() }
    #expect(none.failed && none.filing == BacklogSort.Filing())
  }

  @Test("an answer kept from an earlier pass never files a row whose name may not leave the device")
  func blockedLater() async throws {
    var l = T.Ledger()
    let card = try l.ingest([("SHARED NAME", "debit")], template: "dib.card.v1@1")
    let cloud = BacklogCloud(fallback: (.category("dining"), true))
    let first = try await Self.pass(l, cloud)
    #expect(first.suggestions.map(\.txnID) == card)
    let transfer = try l.ingest([("SHARED NAME", "debit")], template: "enbd.transfer.v1@2")
    let second = try await Self.pass(l, cloud, memo: first.memo)
    #expect(second.calls == 0 && second.memo.answers["shared name"] != nil)
    #expect(!second.suggestions.contains { transfer.contains($0.txnID) })
    #expect(second.suggestions.isEmpty)
  }

  @Test("filing is idempotent: a rerun after a kill skips filed and user-edited rows and sends nothing more")
  func idempotent() async throws {
    var l = T.Ledger()
    let ids = try l.ingest([("SURE SHOP", "debit"), ("OTHER SURE SHOP", "debit"), ("MYSTERY PLACE 77", "debit")], needsReview: false)
    let cloud = BacklogCloud(["sure shop": (.category("groceries"), true), "other sure shop": (.category("dining"), true)])
    let cache = MemoryCache()
    let p = try await Self.pass(l, cloud, cache: cache)
    var u = OpAuthor(l.context())
    u.categorize(txnID: ids[1], parentVersion: l.state.txns[ids[1]]!.version, category: "shopping")
    try l.fold(try u.build())
    let blobs = try ModelSuggestionSweep.author(p.suggestions, current: l.rows(), context: l.context())
    #expect(try Self.review(blobs) == [ids[0]: false])
    for b in blobs { try l.fold(b) }
    #expect(l.state.txns[ids[1]]?.category == "shopping" && l.state.txns[ids[1]]?.categorySource?.kind == .user)
    #expect(try ModelSuggestionSweep.author(p.suggestions, current: l.rows(), context: l.context()).isEmpty)
    let again = try await Self.pass(l, cloud, memo: BacklogSort.Memo(), cache: cache)
    #expect(again.calls == 0 && again.suggestions.isEmpty && again.pending == 0)
    #expect(cloud.calls.count == 3)
  }

  @Test("a row files only with Sort automatically on and a confident graded answer")
  func threshold() async throws {
    var l = T.Ledger()
    let ids = try l.ingest([("SURE SHOP", "debit"), ("UNSURE SHOP", "debit")], needsReview: false)
    let cloud = BacklogCloud(["sure shop": (.category("groceries"), true), "unsure shop": (.category("dining"), false)])
    let on = try await Self.pass(l, cloud)
    let onBlobs = try ModelSuggestionSweep.author(on.suggestions, current: l.rows(), context: l.context())
    #expect(try Self.review(onBlobs) == [ids[0]: false, ids[1]: true])
    let off = try await Self.pass(l, cloud, memo: on.memo, autoFile: false)
    #expect(off.calls == 0)
    let offBlobs = try ModelSuggestionSweep.author(off.suggestions, current: l.rows(), context: l.context())
    #expect(try Self.review(offBlobs) == [ids[0]: true, ids[1]: true])
    let apple = ModelSuggestionSweep.Suggestion(txnID: ids[0], version: 1, category: "dining", modelTag: "apple-fm/26.1", autoFile: true)
    #expect(apple.needsReview)
  }


  @Test("three calls at once in a backlog pass; one at a time when asked")
  func concurrency() async throws {
    var l = T.Ledger()
    _ = try l.ingest(Self.names(12))
    let wide = BacklogCloud(delay: .milliseconds(20))
    let p = try await Self.pass(l, wide)
    #expect(p.calls == 12 && wide.most == BacklogSort.concurrency)
    let narrow = BacklogCloud(delay: .milliseconds(5))
    let q = try await Self.pass(l, narrow, concurrency: 1)
    #expect(q.calls == 12 && narrow.most == 1)
  }

  @Test("the ask order is shuffled, and the same seed gives the same order")
  func shuffle() async throws {
    var l = T.Ledger()
    _ = try l.ingest(Self.names(30))
    let first = BacklogCloud()
    _ = try await Self.pass(l, first, concurrency: 1, random: SeededRandom(seed: "order"))
    let second = BacklogCloud()
    _ = try await Self.pass(l, second, concurrency: 1, random: SeededRandom(seed: "order"))
    let plain = BacklogCloud()
    _ = try await Self.pass(l, plain, concurrency: 1)
    #expect(first.calls == second.calls && first.calls.count == 12)
    #expect(first.calls != plain.calls)
    let other = BacklogCloud()
    _ = try await Self.pass(l, other, concurrency: 1, random: SeededRandom(seed: "other order"))
    #expect(other.calls != first.calls)
    let items = (0..<20).map(String.init)
    #expect(Set(BacklogSort.shuffled(items, random: SeededRandom(seed: "x"))) == Set(items))
    #expect(BacklogSort.shuffled(items, random: SeededRandom(seed: "x")) == BacklogSort.shuffled(items, random: SeededRandom(seed: "x")))
  }



  @Test("a rate limit waits 1, 3 and 10 minutes, then pauses; a 503 pauses 15 minutes; a refusal ends the run")
  func caps() async throws {
    var l = T.Ledger()
    _ = try l.ingest([("PLACE ONE", "debit"), ("PLACE TWO", "debit"), ("PLACE THREE", "debit"), ("PLACE FOUR", "debit")])
    let limited = BacklogCloud(failAt: (2, .rateLimited))
    let p = try await Self.pass(l, limited, concurrency: 1)
    #expect(p.stop == .rateLimited && limited.calls.count == 2 && p.calls == 2 && p.memo.tries.isEmpty)
    var backoffs = 0
    var waits: [Int64] = []
    for _ in 0..<4 {
      let (next, b) = BacklogSort.next(after: p, importRunning: true, backoffs: backoffs, nowMs: now)
      backoffs = b
      if case .pass(let ms) = next {
        waits.append(ms)
      } else {
        #expect(next == .pause(.rateLimited, untilMs: now + 600_000) && b == 0)
      }
    }
    #expect(waits == [60_000, 180_000, 600_000])
    let wide = BacklogCloud(failAt: (2, .rateLimited), delay: .milliseconds(5))
    let w = try await Self.pass(l, wide)
    #expect(w.stop == .rateLimited && w.memo.tries.isEmpty && w.memo.asked.count <= 1 && w.pending >= 3)
    let busy = BacklogCloud(failAt: (1, .busy))
    let b = try await Self.pass(l, busy, concurrency: 1)
    #expect(b.stop == .busy && busy.calls.count == 1 && b.memo.tries.isEmpty)
    #expect(BacklogSort.next(after: b, importRunning: true, backoffs: 2, nowMs: now) == (.pause(.busy, untilMs: now + 15 * 60_000), 0))
    for (failure, stop) in [(ModelFailure.refused, BacklogSort.Stop.refused), (.notEnabled, .off)] {
      let cloud = BacklogCloud(failAt: (1, failure))
      let r = try await Self.pass(l, cloud, concurrency: 1)
      #expect(r.stop == stop && cloud.calls.count == 1)
      #expect(BacklogSort.next(after: r, importRunning: true, backoffs: 0, nowMs: now).next == .done(stop))
    }
  }

  @Test("a pass with no rate limit resets the backoff")
  func backoffReset() {
    let limited = BacklogSort.Pass(suggestions: [], memo: .init(), pending: 3, calls: 1, stop: .rateLimited)
    let good = BacklogSort.Pass(suggestions: [], memo: .init(), pending: 3, calls: 1, stop: nil)
    let idle = BacklogSort.Pass(suggestions: [], memo: .init(), pending: 0, calls: 1, stop: nil)
    let after = BacklogSort.next(after: limited, importRunning: true, backoffs: 2, nowMs: now)
    #expect(after == (.pass(afterMs: BacklogSort.backoffMs[2]), 3))
    #expect(BacklogSort.next(after: good, importRunning: true, backoffs: 3, nowMs: now) == (.pass(afterMs: BacklogSort.passSpacingMs), 0))
    #expect(BacklogSort.next(after: idle, importRunning: true, backoffs: 3, nowMs: now) == (.waitForRows, 0))
    #expect(BacklogSort.next(after: limited, importRunning: true, backoffs: 0, nowMs: now) == (.pass(afterMs: BacklogSort.backoffMs[0]), 1))
  }


  @Test("transfers, account alerts and manual rows never leave the device")
  func staysOnDevice() async throws {
    var l = T.Ledger()
    _ = try l.ingest([("EXAMPLE PERSON NAME", "debit")], template: "enbd.transfer.v1@2")
    _ = try l.ingest([("ACCOUNT TEXT", "debit")], template: "dib.account.v1@1")
    _ = try l.ingest([("MANUAL SHOP", "debit")], template: nil)
    _ = try l.ingest([("SHARED NAME", "debit")], template: "dib.card.v1@1")
    _ = try l.ingest([("SHARED NAME", "debit")], template: "enbd.transfer.v1@2")
    _ = try l.ingest([("CARD SHOP", "debit")], template: "enbd.alert.v1@1")
    let cloud = BacklogCloud(fallback: (.category("dining"), true))
    let p = try await Self.pass(l, cloud)
    #expect(cloud.calls == ["card shop"] && p.pending == 0)
  }


  @Test("run re-reads before authoring, so an edit made during the requests wins")
  func run() async throws {
    var l = T.Ledger()
    let ids = try l.ingest([("SURE SHOP", "debit"), ("OTHER SURE SHOP", "debit")], needsReview: false)
    let cloud = BacklogCloud(fallback: (.category("groceries"), true))
    let read = l.rows()
    var u = OpAuthor(l.context())
    u.categorize(txnID: ids[1], parentVersion: l.state.txns[ids[1]]!.version, category: "shopping")
    try l.fold(try u.build())
    let snapshot = l
    let stamps = AuthorStamps()
    let r = try await BacklogSort.run(
      rows: read, categorizer: T.categorizer, allowed: T.allowed, cloud: cloud, memo: .init(), cache: MemoryCache(), now: { now },
      autoFile: true, stamps: stamps, reread: { (snapshot.rows(), snapshot.context()) })
    #expect(try Self.review(r.blobs) == [ids[0]: false])
    #expect(stamps.lastMs == r.blobs.last?.lastAuthoredMs)
    #expect(r.pass.calls == 2)
    #expect(r.filing == BacklogSort.Filing(filed: [ids[0]: snapshot.state.txns[ids[0]]!.version + 1]))
  }

  @Test("category answers are cached: a later run and the foreground sweep never ask the name again")
  func categoryCache() async throws {
    var l = T.Ledger()
    let first = try l.ingest([("SURE SHOP", "debit"), ("UNSURE SHOP", "debit")], needsReview: false)
    let cloud = BacklogCloud(["sure shop": (.category("groceries"), true), "unsure shop": (.category("dining"), false)])
    let cache = MemoryCache()
    let p = try await Self.pass(l, cloud, cache: cache)
    #expect(p.calls == 2)
    let taxonomy = ModelTier.taxonomyHash(T.allowed)
    #expect(try cache.answer(subject: "sure shop", taxonomyHash: taxonomy, modelTag: "cf-clef/1", now: now) == .category("groceries", autoFile: true))
    #expect(try cache.answer(subject: "unsure shop", taxonomyHash: taxonomy, modelTag: "cf-clef/1", now: now) == .category("dining", autoFile: false))
    let later = try l.ingest([("SURE SHOP", "debit"), ("UNSURE SHOP", "debit")], needsReview: false)
    let again = try await Self.pass(l, cloud, cache: cache)
    #expect(again.calls == 0 && cloud.calls.count == 2 && again.pending == 0)
    let byID = Dictionary(uniqueKeysWithValues: again.suggestions.map { ($0.txnID, $0) })
    #expect(byID[later[0]]?.category == "groceries" && byID[later[0]]?.needsReview == false)
    #expect(byID[later[1]]?.category == "dining" && byID[later[1]]?.needsReview == true)
    #expect(byID[first[0]] != nil)
    let device = SweepModel("apple-fm/26.1", fallback: .category("shopping"))
    let sweepCloud = SweepModel("cf-clef/1", fallback: .category("shopping"))
    let swept = try await ModelSuggestionSweep.suggest(
      rows: l.rows(), categorizer: T.categorizer, allowed: T.allowed, stages: [.cloud(sweepCloud), .onDevice(device)], context: .foreground,
      cache: cache, now: { now }, autoFile: false)
    #expect(sweepCloud.calls.isEmpty && device.calls.isEmpty)
    #expect(Set(swept.filter { $0.category == "groceries" }.map(\.txnID)) == [first[0], later[0]])
    #expect(swept.allSatisfy { $0.modelTag == "cf-clef/1" && $0.needsReview })
  }

  @Test("the sweep records its cloud answers, and a cached unknown still falls through to the next stage")
  func sweepRecords() async throws {
    var l = T.Ledger()
    _ = try l.ingest([("FRESH SHOP", "debit"), ("MYSTERY PLACE 77", "debit")])
    let cache = MemoryCache()
    let taxonomy = ModelTier.taxonomyHash(T.allowed)
    try cache.recordUnknown([(subject: "mystery place 77", modelTag: "cf-clef/1")], taxonomyHash: taxonomy, now: now)
    let device = SweepModel("apple-fm/26.1", fallback: .category("shopping"))
    let cloud = SweepModel("cf-clef/1", answers: ["fresh shop": .category("dining")])
    let swept = try await ModelSuggestionSweep.suggest(
      rows: l.rows(), categorizer: T.categorizer, allowed: T.allowed, stages: [.cloud(cloud), .onDevice(device)], context: .foreground,
      cache: cache, now: { now })
    #expect(cloud.calls == ["fresh shop"] && device.calls == ["mystery place 77"])
    #expect(Set(swept.map(\.category)) == ["dining", "shopping"])
    #expect(try cache.answer(subject: "fresh shop", taxonomyHash: taxonomy, modelTag: "cf-clef/1", now: now) == .category("dining", autoFile: false))
    #expect(try cache.answer(subject: "mystery place 77", taxonomyHash: taxonomy, modelTag: "apple-fm/26.1", now: now) == .category("shopping", autoFile: false))
  }


  static func filed(_ l: inout T.Ledger, _ merchants: [String], tag: String = "cf-clef/1") throws -> [String] {
    let ids = try l.ingest(merchants.map { ($0, "debit") }, needsReview: false)
    let suggestions = ids.map { id in
      ModelSuggestionSweep.Suggestion(txnID: id, version: l.state.txns[id]!.version, category: "dining", modelTag: tag, autoFile: true)
    }
    for b in try ModelSuggestionSweep.author(suggestions, current: l.rows(), context: l.context()) { try l.fold(b) }
    return ids
  }

  @Test("sending back takes the rows filed here that are unchanged, as suggestions, and nothing else")
  func sendBack() async throws {
    var l = T.Ledger()
    let ids = try Self.filed(&l, ["SHOP ONE", "SHOP TWO", "SHOP THREE"])
    let outside = try Self.filed(&l, ["SHOP FOUR"])
    let apple = try Self.filed(&l, ["SHOP FIVE"], tag: "apple-fm/26.1")
    let suggested = try l.ingest([("SHOP SIX", "debit")])
    for b in try ModelSuggestionSweep.author(
      [.init(txnID: suggested[0], version: l.state.txns[suggested[0]]!.version, category: "dining", modelTag: "cf-clef/1")],
      current: l.rows(), context: l.context())
    { try l.fold(b) }
    var filed: [String: Int64] = [:]
    for id in ids + apple + suggested { filed[id] = l.state.txns[id]!.version }
    #expect(ids.allSatisfy { !l.state.txns[$0]!.needsReview && l.state.txns[$0]!.categorySource?.model == "cf-clef/1" })
    var u = OpAuthor(l.context())
    u.categorize(txnID: ids[1], parentVersion: l.state.txns[ids[1]]!.version, category: "shopping")
    try l.fold(try u.build())
    let snapshot = l
    let stamps = AuthorStamps()
    let r = try await BacklogSort.sendBack(filed: filed, stamps: stamps, reread: { (snapshot.rows(), snapshot.context()) })
    #expect(r.rows == 2 && stamps.lastMs == r.blobs.last?.lastAuthoredMs)
    #expect(try Self.review(r.blobs) == [ids[0]: true, ids[2]: true])
    for b in r.blobs { try l.fold(b) }
    for id in [ids[0], ids[2]] {
      let t = l.state.txns[id]!
      #expect(t.needsReview && t.category == "dining" && t.categorySource?.kind == .model && t.categorySource?.model == "cf-clef/1")
    }
    #expect(l.state.txns[ids[1]]?.category == "shopping" && l.state.txns[ids[1]]?.categorySource?.kind == .user)
    #expect(!l.state.txns[outside[0]]!.needsReview)
    let none = try await BacklogSort.sendBack(filed: filed, stamps: stamps, reread: { [l] in (l.rows(), l.context()) })
    #expect(none.rows == 0 && none.blobs.isEmpty)
    #expect(ModelSuggestionSweep.queue(rows: l.rows(), categorizer: T.categorizer).isEmpty)
  }
}
