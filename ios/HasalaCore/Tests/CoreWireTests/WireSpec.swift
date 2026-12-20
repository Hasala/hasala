import CoreJSON
import CorePrimitives
import CoreTime
import Foundation
import HasalaSpec
import Testing

@testable import CoreWire

/// The wire rules, each stated once and checked over generated ops, heads and chains.
///
/// - Op blobs: any list of valid ops encodes, and decoding gives the same ops back with
///   `authored_at` in canonical `.sssZ` UTC; encoding is canonical (encode ∘ decode ∘ encode =
///   encode); the blob's `v` is the highest op `v` (1 when empty).
/// - Decoding never crashes: any edit of a valid blob is set aside, is the hard stop, or is ops
///   the writer accepts too, whose encoding is a fixed point (payload numbers settle as JavaScript
///   Numbers on the first encode).
/// - The frame AAD is `user|hot|writer|counter`, 82 + digits(counter) bytes; counters are 1-based.
/// - Checkpoint payloads: heads round-trip sorted by UTF-8 (writer_id, stream); a duplicate is
///   refused on encode, and an unsorted payload is set aside on decode.
/// - Chains: a well-linked run of rows verifies from its pinned head, and the head after it is
///   its last row; any changed counter, prev_hash, claimed hash, blob, or a missing row breaks it.
/// - `bucket(for:)` is the smallest bucket that holds n, nil past the largest.
@Suite("wire spec")
struct WireSpec {
  static func hex64(_ seed: UInt64) -> String {
    var r = SplitMix64(seed: seed)
    return (0..<4).map { _ in Hex.encode(withUnsafeBytes(of: r.next().bigEndian) { Array($0) }) }.joined()
  }

  static func payload(depth: Int) -> Gen<JSONValue> {
    let leaf = Gen.oneOf([
      Gen.always(JSONValue.null), Gen.bool.map(JSONValue.bool),
      Gen<Int64>.int(-9_007_199_254_740_991...9_007_199_254_740_991).map { .number(JSONNumber($0)) },
      Gen.string("ab1é \"\\\n😀", max: 6).map(JSONValue.string),
    ])
    guard depth > 0 else { return leaf }
    let inner = payload(depth: depth - 1)
    return Gen.oneOf([
      leaf, inner.array(max: 3).map(JSONValue.array),
      zip(Gen.element(of: ["a", "b", "1", "0", "currency", "é"]), inner).array(max: 4).map { .object(JSONObject($0)) },
    ])
  }

  /// RFC 3339 times as an author might write them: any offset, any fraction length.
  nonisolated(unsafe) static let authoredAt: Gen<String> = zip(
    zip(Gen<Int>.int(2000...2099), Gen<Int>.int(1...12), Gen<Int>.int(1...28)),
    zip(Gen<Int>.int(0...23), Gen<Int>.int(0...59), Gen<Int>.int(0...59)),
    zip(Gen.string("0123456789", max: 5), Gen<Int>.int(-(23 * 60 + 59)...(23 * 60 + 59)), Gen.bool)
  ).map { date, time, rest in
    func p(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    let (fraction, offset, zulu) = rest
    let zone = zulu ? "Z" : (offset < 0 ? "-" : "+") + p(abs(offset) / 60) + ":" + p(abs(offset) % 60)
    return "\(date.0)-\(p(date.1))-\(p(date.2))T\(p(time.0)):\(p(time.1)):\(p(time.2))"
      + (fraction.isEmpty ? "" : "." + fraction) + zone
  }

  nonisolated(unsafe) static let op: Gen<Op> = zip(
    zip(Gen.element(of: OpType.allCases), Gen<Int>.int(0...3), Gen.string("0123456789ABCDEFGHJKMNPQRSTVWXYZ", max: 26)),
    zip(authoredAt, Gen<Int64>.int(0...JSONNumber.maxSafeInteger).optional(), Gen<UInt64>.int(0...UInt64.max)),
    zip(payload(depth: 2), Gen.string("T0x-", max: 4), Gen.element(of: ["same", "different"]))
  ).map { head, middle, tail in
    let (type, bump, id) = head
    let (time, parent, seed) = middle
    let (body, entityID, disposition) = tail
    let v = min(SchemaVersion.current, type.minVersion + bump)
    let payload: JSONValue =
      type == .txnDuplicateDisposition
      ? .object(JSONObject([("other_txn_id", .string("T" + entityID)), ("disposition", .string(disposition))])) : body
    return Op(
      v: v, type: type, opID: "01J" + id, authoredAt: time,
      entity: type.entityKind.map { EntityRef(kind: $0, id: "E" + entityID) },
      parentVersion: type.isParentFree ? nil : parent, ingestID: type.carriesIngestID ? hex64(seed) : nil,
      payload: payload)
  }

  @Test("valid ops round-trip through a blob, canonically, and the blob v is the highest op v")
  func opsRoundTrip() throws {
    try forAll(Self.op.array(max: 5), count: 300) { ops in
      let bytes = try OpCodec.encodeBlobOps(ops)
      let back = try OpCodec.decodeBlobOps(bytes)
      guard back.count == ops.count else { throw SpecFailure("count") }
      for (a, b) in zip(ops, back) {
        let canonical = try canonicalTime(a.authoredAt)
        guard a.v == b.v, a.type == b.type, a.opID == b.opID, a.entity == b.entity, a.parentVersion == b.parentVersion,
          a.ingestID == b.ingestID, b.authoredAt == canonical,
          JSONWriter().string(a.payload) == JSONWriter().string(b.payload)
        else { throw SpecFailure("\(a) came back as \(b)") }
      }
      guard try OpCodec.encodeBlobOps(back) == bytes else { throw SpecFailure("not canonical") }
      let v = try JSONParser.parse(bytes)["v"]?.numberValue?.v4Int
      return v == Int64(ops.map(\.v).max() ?? 1)
    }
  }

  @Test("decoding never crashes, and whatever it accepts encodes back to itself")
  func decodeAnyEdit() throws {
    let edit = zip(Gen<Int>.int(0...2000), Gen<Int>.int(0...2), Gen.element(of: Array(#"{}[],:"\0159-.eEvn5 "#.utf8) + [0xff, 0x00]))
    try forAll(zip(Self.op.array(max: 3), edit.array(max: 4)), count: 500) { ops, edits in
      var bytes = try OpCodec.encodeBlobOps(ops)
      for (at, kind, b) in edits {
        let i = bytes.isEmpty ? 0 : at % bytes.count
        switch kind {
        case 0 where !bytes.isEmpty: bytes.remove(at: i)
        case 1: bytes.insert(b, at: i)
        default: if !bytes.isEmpty { bytes[i] = b }
        }
      }
      switch OpCodec.decodeR10(bytes) {
      case .hardStop(let s): return s == .updateRequired
      case .setAside(let reason, _): return reason == .opsUndecodable
      case .ops(let decoded):
        // Payload numbers are rewritten as JavaScript Numbers on encode (JSON.stringify, as the
        // oracle does), so a literal past 2^53 may change once; after that the form is fixed.
        let once = try OpCodec.encodeBlobOps(decoded)
        guard case .ops(let again) = OpCodec.decodeR10(once) else { throw SpecFailure("re-encoded ops do not decode") }
        return try OpCodec.encodeBlobOps(again) == once
      }
    }
  }

  @Test("the AAD is user|hot|writer|counter, 82 + digits(counter) bytes; counters are 1-based")
  func aad() throws {
    try forAll(Gen.oneOf([Gen<Int64>.int(Int64.min...Int64.max), Gen<Int64>.int(-2...100)]), count: 300) { counter in
      guard counter >= 1 else { return (try? Envelope(userID: user, writerID: writer, counter: counter)) == nil }
      let e = try Envelope(userID: user, writerID: writer, counter: counter)
      return e.aad == Data("\(user.string)|hot|\(writer.string)|\(counter)".utf8) && e.aad.count == 82 + String(counter).count
    }
  }

  @Test("checkpoint heads round-trip sorted; duplicates and unsorted payloads are refused")
  func checkpoints() throws {
    let head = zip(Gen.element(of: ["a", "z", "B", "é", "e\u{301}", "ios-1", "ingest"]), Gen.element(of: ["hot", "cold", "b"]),
      zip(Gen<UInt64>.int(0...UInt64.max), Gen<UInt64>.int(0...UInt64.max)))
      .map { w, s, n in CheckpointHead(writerID: w, stream: s, counter: String(n.0), hash: Self.hex64(n.1)) }
    try forAll(zip(head.array(max: 6), Gen<Int>.int(0...10)), count: 300) { heads, pick in
      var seen = Set<[UInt8]>()
      let unique = heads.filter { seen.insert(Array("\($0.writerID)\u{0}\($0.stream)".utf8)).inserted }
      let payload = try Checkpoint.encodePayload(unique)
      let back = try Checkpoint.decodePayload(payload)
      let keys = back.map { Array($0.writerID.utf8) + [0] + Array($0.stream.utf8) }
      guard Set(back) == Set(unique), back.count == unique.count, keys == keys.sorted(by: { $0.lexicographicallyPrecedes($1) })
      else { throw SpecFailure("round trip \(back)") }
      guard !unique.isEmpty else { return true }
      let dup = unique[pick % unique.count]
      guard (try? Checkpoint.encodePayload(unique + [dup])) == nil else { throw SpecFailure("duplicate accepted") }
      guard unique.count > 1 else { return true }
      let reversed = JSONValue.object(JSONObject([("heads", .array(payload["heads"]!.arrayValue!.reversed()))]))
      return (try? Checkpoint.decodePayload(reversed)) == nil
    }
  }

  enum Damage: CaseIterable { case counter, prevHash, blobHash, blob, dropRow }

  @Test("a well-linked chain verifies; any damage to a row breaks it")
  func chains() throws {
    let rows = zip(Gen<Int>.int(1...6), Gen<UInt64>.int(0...UInt64.max), Gen<Int64>.int(0...3))
    try forAll(zip(rows, Gen.element(of: Damage.allCases), Gen<Int>.int(0...10)), count: 300) { shape, damage, at in
      let (n, seed, pinnedCounter) = shape
      var r = SplitMix64(seed: seed)
      let pinned = pinnedCounter == 0 ? Chain.Head.genesis : Chain.Head(counter: pinnedCounter, hash: Hash32.of(Data([UInt8(pinnedCounter)])))
      var prev = pinned.hash
      var chain: [Chain.Row] = []
      for k in 0..<n {
        let blob = Data((0..<(Int(r.next() % 64) + 1)).map { _ in UInt8(truncatingIfNeeded: r.next()) })
        let h = Chain.hash(prev: prev, frame: blob)
        chain.append(Chain.Row(writerID: writer.string, stream: "hot", counter: pinned.counter + 1 + Int64(k), prevHash: prev, blobHash: h, blob: blob))
        prev = h
      }
      try Chain.verify(writerID: writer.string, stream: "hot", rows: chain, pinned: pinned)
      guard Chain.headAfter(chain, pinned: pinned) == Chain.Head(counter: chain.last!.counter, hash: prev) else {
        throw SpecFailure("head after")
      }
      let list = chain.enumerated().map {
        Chain.HashRow(seq: Int64($0.offset + 1), writerID: $0.element.writerID, counter: $0.element.counter, prevHash: $0.element.prevHash, blobHash: $0.element.blobHash)
      }
      guard try Chain.verifyHashList(writerID: writer.string, stream: "hot", list: list, pinned: pinned).hash == prev else {
        throw SpecFailure("hash list")
      }
      try Chain.verifyFetchedRange(pinned: Dictionary(uniqueKeysWithValues: chain.map { ($0.counter, $0.blobHash) }), rows: chain)

      var bad = chain
      let i = at % bad.count
      let row = bad[i]
      let other = Hash32.of(Data("other".utf8))
      switch damage {
      case .counter: bad[i] = Chain.Row(writerID: row.writerID, stream: row.stream, counter: row.counter + 1, prevHash: row.prevHash, blobHash: row.blobHash, blob: row.blob)
      case .prevHash: bad[i] = Chain.Row(writerID: row.writerID, stream: row.stream, counter: row.counter, prevHash: other, blobHash: row.blobHash, blob: row.blob)
      case .blobHash: bad[i] = Chain.Row(writerID: row.writerID, stream: row.stream, counter: row.counter, prevHash: row.prevHash, blobHash: other, blob: row.blob)
      case .blob: bad[i] = Chain.Row(writerID: row.writerID, stream: row.stream, counter: row.counter, prevHash: row.prevHash, blobHash: row.blobHash, blob: row.blob + [0])
      case .dropRow:
        guard bad.count > 1, i < bad.count - 1 else { return true }
        bad.remove(at: i)
      }
      return (try? Chain.verify(writerID: writer.string, stream: "hot", rows: bad, pinned: pinned)) == nil
    }
  }

  @Test("bucket(for:) is the smallest bucket that holds n")
  func buckets() throws {
    try forAll(Gen.oneOf([Gen<Int>.int(0...1_100_000), Gen.element(of: FrameV3.buckets.flatMap { [$0 - 1, $0, $0 + 1] })])) { n in
      FrameV3.bucket(for: n) == FrameV3.buckets.filter { $0 >= n }.min()
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
