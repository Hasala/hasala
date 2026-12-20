import CoreAuth
import CoreReplay
import Foundation
import HasalaSpec
import Testing

@testable import CoreProjection
@testable import CoreSync

/// The page observer against plain state, over generated runs of pulls, failures and restarts:
/// - its state is the fold of every committed page, exactly once each: an abandoned page
///   leaves it, and a page that does not follow it halts as out of order and changes nothing;
/// - every committed page saves a snapshot at its cursor;
/// - the projection is written when a pull that committed something ends; if it cannot be
///   written it stays owed, and the failure shows, until a pull's end or a reproject writes it;
///   a pull's end with nothing owed writes nothing;
/// - a new observer on the same store starts from the snapshot, and writes the projection only
///   if it is behind or was written with outbox ops, or the outbox has some;
/// - the projection always shows the outbox's ops, pending, over the fold it was written from.
@Suite("CoreSync: the page observer against its spec")
struct PageObserverSpec {
  typealias T = LedgerPageObserverTests

  enum Step: CustomStringConvertible {
    case page(Int), abandoned, outOfOrder, block, allow, pullEnded, reproject, restart, enqueue

    var description: String {
      switch self {
      case .page(let n): "page of \(n)"
      case .abandoned: "abandoned page"
      case .outOfOrder: "out-of-order page"
      case .block: "projection breaks"
      case .allow: "projection mends"
      case .pullEnded: "pull ends"
      case .reproject: "reproject"
      case .restart: "restart"
      case .enqueue: "queue an op of mine"
      }
    }
  }

  static var steps: Gen<[Step]> {
    Gen.oneOf([
      Gen.int(1...3).map { Step.page($0) }, Gen.int(1...3).map { Step.page($0) },
      Gen.element(of: [Step.abandoned, .outOfOrder, .block, .allow, .pullEnded, .reproject, .restart, .enqueue]),
    ]).array(max: 24)
  }

  /// What the observer should hold, as counts of the generated blobs.
  struct Model {
    var committed = 0
    var projected = 0
    var projectedMine = 0
    var mine = 0
    var dirty = false
    var failure = false
    var blocked = false
    var writes = 0

    mutating func project() -> Bool {
      guard !blocked else {
        failure = true
        return false
      }
      writes += 1
      projected = committed
      projectedMine = mine
      failure = false
      dirty = false
      return true
    }
  }

  static let merchants = ["CARREFOUR", "TALABAT", "NOON", "ENOC", "VOX CINEMAS", "DEWA", "UBER", "CAREEM"]

  static func blob(_ i: Int) throws -> [Op] {
    if i == 0 { return try T.setup() }
    return try T.ingest("\(merchants[i % merchants.count]) \(i)", Int64(1_000 + i * 37), at: T.now + Int64(i) * 1_000)
  }

  @Test("pulls, abandoned and out-of-order pages, broken projections and restarts keep the state and projection the spec's")
  func runs() async throws {
    try await forAll(Self.steps, count: 60) { steps in
      var r = try T.Rig()
      try await r.observer.open()
      var m = Model()
      var made: [[Op]] = []
      func blobs(upTo n: Int) throws -> [[Op]] {
        while made.count < n { made.append(try Self.blob(made.count)) }
        return Array(made.prefix(n))
      }
      var mine: [Op] = []
      let firstGeneration = r.projection.generation
      for (i, step) in steps.enumerated() {
        switch step {
        case .page(let n):
          let page = try blobs(upTo: m.committed + n).enumerated().dropFirst(m.committed).map { (seq: Int64($0.offset + 1), ops: $0.element) }
          let (rows, records, heads) = try r.decided(page, counterBase: Int64(m.committed + 1))
          let change = try await r.observer.fold(rows)
          try r.store.persistPage(rows: records, heads: heads, cursor: page.last!.seq, at: 1, snapshot: change)
          await r.observer.pageCommitted()
          await r.observer.pullEnded()
          m.committed += n
          m.dirty = true
          _ = m.project()
        case .abandoned:
          let next = try blobs(upTo: m.committed + 1)[m.committed]
          let row = PulledRow(seq: Int64(m.committed + 1), writerID: T.peer, counter: Int64(m.committed + 1), outcome: .opened(plaintext: Data(), ops: next))
          _ = try await r.observer.fold([row])
          await r.observer.pageAbandoned()
          await r.observer.pullEnded()
          if m.dirty { _ = m.project() }
        case .outOfOrder:
          guard m.committed > 0 else { continue }
          let row = PulledRow(
            seq: Int64(m.committed), writerID: T.peer, counter: Int64(m.committed + 1), outcome: .opened(plaintext: Data(), ops: try Self.blob(99)))
          do {
            _ = try await r.observer.fold([row])
            throw Broken("step \(i): a page at the folded seq was taken")
          } catch let stop as SyncStop {
            try require(stop == .halted(.inconsistent("order")), "step \(i): \(stop)")
          }
        case .block:
          guard !m.blocked else { continue }
          try await T.blockProjection(r)
          m.blocked = true
        case .allow:
          guard m.blocked else { continue }
          try await T.allowProjection(r)
          m.blocked = false
        case .pullEnded:
          await r.observer.pullEnded()
          if m.dirty { _ = m.project() }
        case .reproject:
          let ok = m.project()
          do {
            try await r.observer.reproject()
            try require(ok, "step \(i): a reproject went through a broken projection")
          } catch let stop as SyncStop {
            try require(!ok && stop == .halted(.inconsistent("projection")), "step \(i): reproject stopped \(stop)")
          }
        case .restart:
          guard !m.blocked else { continue }
          r = try T.Rig(store: r.store, projection: r.projection)
          try await r.observer.open()
          m.dirty = false
          m.failure = false
          if m.projected != m.committed || m.mine > 0 || m.projectedMine > 0 { _ = m.project() }
        case .enqueue:
          let op = try T.ingest("MINE \(m.mine)", 2_700, at: T.now + 500_000 + Int64(m.mine), writer: T.me)
          mine += op
          try r.store.enqueue(
            try op.map {
              PendingOp(opID: $0.opID, opJSON: try T.canonical($0), opType: $0.type.rawValue, entityKind: "txn", entityID: $0.entity?.id, enqueuedAt: 1)
            })
          m.mine += 1
        }

        // The state is the fold of what was committed.
        let committed = try blobs(upTo: m.committed)
        var want = State()
        for (k, ops) in committed.enumerated() { try Replay.foldOps(ops, seq: Int64(k + 1), writerID: T.peer.string, into: &want) }
        try require(try await r.observer.currentState() == want, "step \(i) (\(step)): the state is not the fold of \(m.committed) pages")
        try require(try r.store.foldSnapshot()?.cursorHot ?? 0 == Int64(m.committed), "step \(i): the snapshot is not at the cursor")
        try require((await r.observer.projectionFailure != nil) == m.failure, "step \(i): projection failure shows \(!m.failure)")

        // The projection is written only when the spec writes it.
        try require(r.projection.generation - firstGeneration == UInt64(m.writes), "step \(i): \(r.projection.generation - firstGeneration) writes, want \(m.writes)")

        // The projection is the fold it was written from, with the outbox over it.
        let meta = try r.projection.reader.meta()
        try require((meta?.cursorHot ?? 0) == Int64(m.projected), "step \(i): projected at \(meta?.cursorHot ?? -1), want \(m.projected)")
        try require((meta?.pendingOps ?? 0) == m.projectedMine, "step \(i): projected with \(meta?.pendingOps ?? -1) outbox ops, want \(m.projectedMine)")
        let rows = try r.projection.reader.activity()
        let peerRows = rows.filter { !$0.pending }.map(\.merchantRaw).sorted()
        let wantRows = try blobs(upTo: m.projected).dropFirst().compactMap { $0.first?.payload["merchant_raw"]?.stringValue }.sorted()
        try require(peerRows == wantRows, "step \(i): projected \(peerRows), want \(wantRows)")
        try require(rows.filter(\.pending).count == m.projectedMine, "step \(i): \(rows.filter(\.pending).count) pending rows, want \(m.projectedMine)")
      }
      return true
    }
  }
}

struct Broken: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}

func require(_ ok: Bool, _ what: @autoclosure () -> String) throws {
  if !ok { throw Broken(what()) }
}
