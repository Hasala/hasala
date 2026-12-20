import CorePrimitives
import CoreWire
import Foundation
import HasalaSpec
import Testing

@testable import CoreStore

/// The outbox tables of ledger.sqlite, as plain state:
/// - ops wait in the order they were queued;
/// - one batch at a time goes in flight; it must carry on from the authored head (counter and
///   hash) with no gap, and name each waiting op once; anything else is refused whole;
/// - an acknowledgement moves its blobs' ops from waiting to acknowledged and raises the head,
///   never lowering it; discarding a batch sends its ops back to waiting as they were;
/// - an acknowledged op stays until the pull reaches its own writer's row, whatever that row's
///   disposition, and is forgotten only then;
/// - the outbox overlay is the acknowledged ops not yet pulled, then the waiting ones;
/// - the epoch mark is never lowered, and a latch's build goes with the latch.
struct OutboxModel: Spec {
  struct Blob: Hashable {
    var counter: Int
    var ops: [Int]
  }

  enum Bad: String, Hashable { case gap, wrongPrev, notWaiting, twice, empty }

  enum Action: Hashable, CustomStringConvertible {
    case enqueue(Int)
    case batch([Int])
    case badBatch(Bad)
    case ack(first: Bool, last: Bool)
    case ackStale
    case discard
    case pull(own: Bool, disposition: WireRowRecord.Disposition)
    case forget(lag: Int)
    case epoch(UInt32)
    case latch(OutboxLatch?, build: String?)

    var description: String {
      switch self {
      case .enqueue(let n): "enqueue \(n)"
      case .batch(let b): "batch \(b)"
      case .badBatch(let b): "bad batch \(b.rawValue)"
      case .ack(let f, let l): "ack first:\(f) last:\(l)"
      case .ackStale: "ack an older head"
      case .discard: "discard"
      case .pull(let own, let d): "pull \(own ? "own" : "other") \(d.rawValue)"
      case .forget(let lag): "forget lag \(lag)"
      case .epoch(let e): "epoch \(e)"
      case .latch(let l, let b): "latch \(l?.rawValue ?? "nil") \(b ?? "nil")"
      }
    }
  }

  var queued = 0
  var waiting: [Int] = []
  var inflight: [Blob] = []
  var head = 0
  var acknowledged: [(op: Int, counter: Int)] = []
  var ownRows: [Int: Int] = [:]  // counter → seq
  var cursor = 0
  var epoch: UInt32 = 1
  var latch: OutboxLatch?
  var build: String?
  var error: StoreError?

  static func == (a: Self, b: Self) -> Bool { a.key == b.key }
  func hash(into h: inout Hasher) { h.combine(key) }
  private var key: String {
    "\(queued)|\(waiting)|\(inflight)|\(head)|\(acknowledged.map { "\($0.op):\($0.counter)" })|\(ownRows.sorted { $0.key < $1.key }.map { "\($0.key)@\($0.value)" })|\(cursor)|\(epoch)|\(latch?.rawValue ?? "-")|\(build ?? "-")"
  }

  var actions: [Action] {
    [
      .enqueue(1), .enqueue(2), .batch([1]), .batch([2]), .batch([1, 1]), .badBatch(.gap), .badBatch(.wrongPrev), .badBatch(.notWaiting),
      .badBatch(.twice), .badBatch(.empty), .ack(first: true, last: true), .ack(first: true, last: false), .ack(first: false, last: true),
      .ackStale, .discard, .pull(own: true, disposition: .folded), .pull(own: true, disposition: .setAside), .pull(own: false, disposition: .folded),
      .forget(lag: 0), .forget(lag: 1), .epoch(2), .epoch(1), .latch(.hardStop, build: "261101.1"), .latch(.accountFull, build: nil),
      .latch(nil, build: "261101.1"),
    ]
  }

  /// The ops a batch of these blob sizes takes from the front of the queue, or nil when too few wait.
  func blobs(_ sizes: [Int]) -> [Blob]? {
    guard sizes.reduce(0, +) <= waiting.count else { return nil }
    var out: [Blob] = []
    var at = 0
    for (i, n) in sizes.enumerated() {
      out.append(Blob(counter: head + 1 + i, ops: Array(waiting[at..<(at + n)])))
      at += n
    }
    return out
  }

  /// The acknowledged counters with no row of their own yet, lowest first.
  var unpulled: [Int] { Array(Set(acknowledged.map(\.counter)).filter { ownRows[$0] == nil }).sorted() }

  mutating func apply(_ action: Action) -> Bool {
    error = nil
    switch action {
    case .enqueue(let n):
      for _ in 0..<n {
        queued += 1
        waiting.append(queued)
      }
    case .batch(let sizes):
      guard let b = blobs(sizes) else { return false }
      guard inflight.isEmpty else {
        error = .batchInFlight
        return false
      }
      inflight = b
    case .badBatch(let bad):
      guard !waiting.isEmpty else { return false }
      _ = bad
      error = inflight.isEmpty ? .staleBatch : .batchInFlight
      return false
    case .ack(let first, let last):
      guard !inflight.isEmpty else { return false }
      var chosen: [Blob] = []
      if first { chosen.append(inflight.first!) }
      if last, inflight.count > 1 || !first { chosen.append(inflight.last!) }
      for b in chosen {
        for op in b.ops {
          waiting.removeAll { $0 == op }
          acknowledged.append((op, b.counter))
        }
        inflight.removeAll { $0.counter == b.counter }
      }
      acknowledged.sort { $0.op < $1.op }
      head = max(head, chosen.map(\.counter).max()!)
    case .ackStale:
      guard head > 1 else { return false }
    case .discard:
      inflight = []
    case .pull(let own, _):
      if own {
        guard let c = unpulled.first else { return false }
        cursor += 1
        ownRows[c] = cursor
      } else {
        cursor += 1
      }
    case .forget(let lag):
      let through = cursor - lag
      acknowledged.removeAll { ownRows[$0.counter].map { $0 <= through } ?? false }
    case .epoch(let e):
      epoch = max(epoch, e)
    case .latch(let l, let b):
      latch = l
      build = l == nil ? nil : b
    }
    return true
  }
}

@Suite("CoreStore: the outbox tables against their spec")
struct OutboxStoreSpec {
  final class Real {
    let store: LedgerStore
    var error: StoreError?
    var seq: Int64 = 0
    var queued = 0
    init() {
      store = try! created()
      try! store.setEpochHWM(1)
    }
  }

  static func op(_ n: Int) -> String { "op\(n)" }
  static func hash(_ counter: Int) -> Hash32 { counter == 0 ? .zero : h(UInt8(counter)) }
  static func blob(_ counter: Int, ids: [String], prev: Hash32? = nil) -> InflightBlob {
    InflightBlob(
      counter: Int64(counter), batchID: "B", prevHash: prev ?? hash(counter - 1), blobHash: hash(counter), sizeBucket: 1024,
      blob: Data(count: 1024), opIDs: ids, headSig: nil, createdAt: 0)
  }

  static var twin: Twin<OutboxModel, Real> {
    Twin(
      make: { Real() },
      apply: { real, action in
        let s = real.store
        real.error = nil
        do {
          let st = try s.syncState()
          let head = Int(st.authoredHead.counter)
          let waiting = try s.pendingOps().map(\.opID)
          switch action {
          case .enqueue(let n):
            try s.enqueue(
              (1...n).map { i in
                PendingOp(
                  opID: Self.op(real.queued + i), opJSON: Data("{}".utf8), opType: "home_currency_set", entityKind: nil, entityID: nil, enqueuedAt: 0)
              })
            real.queued += n
          case .batch(let sizes):
            guard sizes.reduce(0, +) <= waiting.count else { return false }
            var at = 0
            var blobs: [InflightBlob] = []
            for (i, n) in sizes.enumerated() {
              blobs.append(Self.blob(head + 1 + i, ids: Array(waiting[at..<(at + n)])))
              at += n
            }
            try s.persistBatch(blobs)
          case .badBatch(let bad):
            guard let first = waiting.first else { return false }
            let b: [InflightBlob]
            switch bad {
            case .gap: b = [Self.blob(head + 2, ids: [first], prev: Self.hash(head))]
            case .wrongPrev: b = [Self.blob(head + 1, ids: [first], prev: h(0xEE))]
            case .notWaiting: b = [Self.blob(head + 1, ids: ["ghost"])]
            case .twice: b = [Self.blob(head + 1, ids: [first]), Self.blob(head + 2, ids: [first])]
            case .empty: b = []
            }
            try s.persistBatch(b)
          case .ack(let first, let last):
            let inflight = try s.inflight()
            guard !inflight.isEmpty else { return false }
            var counters: [Int64] = []
            if first { counters.append(inflight.first!.counter) }
            if last, inflight.count > 1 || !first { counters.append(inflight.last!.counter) }
            let top = Int(counters.max()!)
            try s.acknowledge(counters: counters, head: Chain.Head(counter: Int64(top), hash: Self.hash(top)), at: 5)
          case .ackStale:
            guard head > 1 else { return false }
            try s.acknowledge(counters: [], head: Chain.Head(counter: 1, hash: Self.hash(1)), at: 5)
          case .discard:
            try s.discardInflight()
          case .pull(let own, let disposition):
            let counter: Int64
            if own {
              let rows = try s.db.read { db in
                try Int64.fetchAll(
                  db,
                  sql: """
                    SELECT DISTINCT writer_counter FROM acknowledged_ops
                    WHERE writer_counter NOT IN (SELECT writer_counter FROM wire_rows WHERE writer_id = ?) ORDER BY writer_counter
                    """, arguments: [writer.string])
              }
              guard let c = rows.first else { return false }
              counter = c
            } else {
              counter = real.seq + 1
            }
            real.seq += 1
            let row = WireRowRecord(
              seq: real.seq, writerID: own ? writer : other, counter: counter, sizeBucket: 1024, blobHash: Self.hash(Int(counter)),
              prevHash: Self.hash(Int(counter) - 1), createdAt: "t", blob: Data([0]), headSig: nil, disposition: disposition)
            try s.persistPage(rows: [row], heads: [:], cursor: real.seq, at: 1)
          case .forget(let lag):
            try s.forgetAcknowledged(writerID: writer, foldedThrough: real.seq - Int64(lag))
          case .epoch(let e):
            try s.setEpochHWM(e)
          case .latch(let l, let b):
            try s.setLatch(l, build: b)
          }
          return true
        } catch let e as StoreError {
          real.error = e
          return false
        } catch {
          return false
        }
      },
      differences: { real, model in
        var out: [String] = []
        let s = real.store
        func same<T: Equatable>(_ what: String, _ got: T, _ want: T) {
          if got != want { out.append("\(what): \(got), want \(want)") }
        }
        do {
          if let e = model.error { same("refusal", real.error, e) }
          same("waiting", try s.pendingOps().map(\.opID), model.waiting.map(Self.op))
          same("waiting count", try s.pendingCount(), model.waiting.count)
          let inflight = try s.inflight()
          same("in flight", inflight.map(\.counter), model.inflight.map { Int64($0.counter) })
          same("in-flight ops", inflight.map(\.opIDs), model.inflight.map { $0.ops.map(Self.op) })
          let st = try s.syncState()
          same("head", st.authoredHead, Chain.Head(counter: Int64(model.head), hash: Self.hash(model.head)))
          same("cursor", st.cursorHot, Int64(model.cursor))
          same("epoch", st.epochHWM, model.epoch)
          same("latch", st.latch, model.latch)
          same("latch build", st.latchBuild, model.build)
          let unpulled = model.acknowledged.filter { model.ownRows[$0.counter] == nil }.map { Self.op($0.op) }
          same("acknowledged, kept", try s.acknowledgedOps(writerID: writer, foldedThrough: 0).map(\.opID), model.acknowledged.map { Self.op($0.op) })
          same("acknowledged, not pulled", try s.acknowledgedOps(writerID: writer, foldedThrough: Int64(model.cursor)).map(\.opID), unpulled)
          same("overlay", try s.outboxOverlay(writerID: writer, foldedThrough: Int64(model.cursor)).map(\.opID), unpulled + model.waiting.map(Self.op))
        } catch {
          out.append("read failed: \(error)")
        }
        return out
      })
  }

  @Test("every sequence of three outbox steps does what the spec does")
  func exhaustive() throws {
    try explore(from: OutboxModel(), Self.twin, depth: 3)
  }

  @Test("long runs of outbox steps do what the spec does")
  func walks() throws {
    try walk(from: OutboxModel(), Self.twin, walks: 60, steps: 40)
  }
}
