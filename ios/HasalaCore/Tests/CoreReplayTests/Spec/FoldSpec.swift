import CoreWire
import Foundation
import HasalaSpec
import Testing

@testable import CoreReplay

/// The fold as a function of the log, over generated ledgers:
/// - folding the same blobs again gives the same state, byte for byte;
/// - a snapshot taken after any blob, written out, read back and folded on with the rest of
///   the log, gives the full fold (so a phone may resume from its cache anywhere);
/// - a blob delivered again at the seq it already took changes nothing but a
///   `duplicate_delivery` notice for each op, and a blob behind the folded seq stops the fold;
/// - the witness (what devices compare) leaves out what only this phone keeps: where a home
///   amount came from, a text's channel and arrival, when a row was filed, the newest stamp
///   per writer.
/// Snapshots refuse anything that is not their current format, so the log is folded again.
@Suite("replay: fold over generated ledgers")
struct FoldSpec {
  static func fold(_ blobs: some Sequence<PositionedBlob>, onto start: State = State()) throws -> State {
    var s = start
    for b in blobs { try Replay.foldBlob(b, into: &s) }
    return s
  }

  static func roundTrip(_ s: State) throws -> State {
    try SnapshotCodec.decode(try SnapshotCodec.encode(StateSnapshot(state: s))).state
  }

  @Test("refolding, and resuming from a snapshot taken anywhere, both give the full fold")
  func refoldAndResume() throws {
    try forAll(zip(World.steps(), Gen.int(0...40)), count: 150) { steps, cut in
      let run = try World.run(steps)
      let full = run.state
      let again = try Self.fold(run.blobs)
      try require(again == full && again.serialized() == full.serialized(), "a second fold differs")
      let at = cut % (run.blobs.count + 1)
      let prefix = try Self.fold(run.blobs.prefix(at))
      let restored = try Self.roundTrip(prefix)
      try require(restored == prefix, "a snapshot after blob \(at) does not read back as it was")
      let resumed = try Self.fold(run.blobs.dropFirst(at), onto: restored)
      try require(resumed == full && resumed.serialized() == full.serialized(), "resuming after blob \(at) differs from the full fold")
      return true
    }
  }

  @Test("a blob delivered again changes nothing but a notice; one behind the fold stops it")
  func redelivery() throws {
    try forAll(zip(World.steps(), Gen.int(0...40)), count: 150) { steps, pick in
      let run = try World.run(steps)
      guard let last = run.blobs.last, case .ops(let ops) = OpCodec.decodeR10(last.body), !ops.isEmpty else { return true }
      var s = run.state
      for (i, op) in ops.enumerated() {
        try Replay.apply(LogEntry(op: op, position: OpPosition(seq: last.seq, index: i), writerID: last.writerID), to: &s)
      }
      var expected = run.state
      expected.anomalies += ops.map { Anomaly(kind: "duplicate_delivery", detail: "\($0.opID) was already applied at seq \(last.seq)", atSeq: last.seq) }
      try require(s.serialized() == expected.serialized(), "a redelivered blob changed the state")
      let behind = run.blobs[pick % run.blobs.count]
      var t = run.state
      do {
        try Replay.foldBlob(behind, into: &t)
        throw Broken("blob \(behind.seq) folded again after \(run.state.cursors.hot)")
      } catch let stop as ReplayStop {
        guard case .order = stop else { throw Broken("expected an order stop, got \(stop)") }
      }
      return true
    }
  }

  @Test("the witness leaves out what only this phone keeps")
  func witnessIsShared() throws {
    try forAll(World.steps(), count: 150) { steps in
      let s = try World.run(steps).state
      var bare = s
      for id in bare.txns.keys {
        bare.txns[id]!.homeSource = nil
        bare.txns[id]!.homeRateMicro = nil
        bare.txns[id]!.channel = nil
        bare.txns[id]!.receivedAt = nil
      }
      for k in bare.heads.keys { bare.heads[k]!.categorizedAtMs = nil }
      bare.maxAuthored = [:]
      try require(bare.serialized() == s.serialized(), "the witness carries a phone-only field")
      return true
    }
  }

  @Test("a snapshot in any other format is refused, so the log is folded again")
  func oldSnapshotsRefused() throws {
    var draws = Draws(seed: 7)
    let s = try World.run(World.steps().run(&draws)).state
    for format in [1, 2, 3, StateSnapshot.currentFormat + 1] {
      var old = StateSnapshot(state: s)
      old.formatVersion = format
      #expect(throws: SnapshotError.version) { try SnapshotCodec.decode(try SnapshotCodec.encode(old)) }
    }
    var other = StateSnapshot(state: s)
    other.foldPrint = "0"
    #expect(throws: SnapshotError.foldSemantics) { try SnapshotCodec.decode(try SnapshotCodec.encode(other)) }
    let plist = PropertyListEncoder()
    plist.outputFormat = .binary
    #expect(throws: SnapshotError.undecodable) { try SnapshotCodec.decode(try plist.encode(StateSnapshot(state: s))) }
  }
}
