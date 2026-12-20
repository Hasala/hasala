import CorePrimitives
import CoreWire
import Foundation
import HasalaSpec
import Testing

@testable import CoreCrypto

/// The crypto rules, each stated once and checked over generated keys, plaintexts and positions.
/// Known-answer vectors and the oracle's exact cases stay in the example files as data.
///
/// - Phrase (BIP-39, 12 words): entropy → words → entropy is the identity, and any typed spelling
///   that differs only in case, compatibility forms or the kind and amount of space reads the same.
/// - Frames (spec 01 §15.3): a sealed frame opens to its plaintext for its envelope, prev_hash and
///   key, at the smallest bucket that holds it. Change any bit and it never opens: an AAD byte is
///   `aadMismatch`, a nonce, ciphertext or tag byte is `aeadFailed` with the alarm; served for
///   another counter or user it is `aadMismatch`; under another prev_hash or key, `aeadFailed`.
/// - Wraps: recovery and PRF wraps, and the phrase box, open to what was sealed with the right
///   secret, user and credential; any changed byte, a byte more or less, another user,
///   credential, secret or recovery key is `unwrapFailed`.
/// - LooksSealed passes a well-formed frame exactly when its size is a bucket.
@Suite("crypto spec")
struct CryptoSpec {
  static func bytes(_ seed: UInt64, _ n: Int) -> Data {
    var r = SplitMix64(seed: seed)
    return Data((0..<n).map { _ in UInt8(truncatingIfNeeded: r.next()) })
  }

  nonisolated(unsafe) static let seeds = Gen<UInt64>.int(0...UInt64.max)

  // MARK: phrase

  @Test("entropy and words round-trip; case, compatibility forms and spacing do not matter")
  func phrase() throws {
    let space = Gen.element(of: [" ", "  ", "\u{00A0}", "\u{202F}", "\t", "\n", "\r\n", "\u{3000}"])
    let spelling = zip(Gen.bool, Gen.bool, space.array(max: 12))
    try forAll(zip(Self.seeds, spelling, Gen.element(of: ["", " ", "\u{FEFF}", "\n "])), count: 200) { seed, s, outer in
      let entropy = Self.bytes(seed, 16)
      let words = try Phrase.words(entropy: entropy)
      guard words.count == 12, try Phrase.entropy(words: words).withUnsafeBytes({ Data($0) }) == entropy else {
        throw SpecFailure("round trip of \(Array(entropy))")
      }
      let (upper, fullWidth, gaps) = s
      var it = gaps.makeIterator()
      let typed = words.map { w -> String in
        var t = upper ? w.uppercased() : w
        if fullWidth {
          t = String(String.UnicodeScalarView(t.unicodeScalars.map { Unicode.Scalar($0.value - 0x21 + 0xFF01)! }))
        }
        return t
      }.reduce("") { $0.isEmpty ? $1 : $0 + (it.next() ?? " ") + $1 }
      let read = try Phrase.entropy(typed: outer + typed + outer).withUnsafeBytes { Data($0) }
      guard read == entropy else { throw SpecFailure("\(typed.debugDescription) read as other entropy") }
      return Phrase.normalize(outer + typed + outer) == words
    }
  }

  // MARK: frames

  @Test("a sealed frame opens to its plaintext; no changed bit ever opens")
  func frames() throws {
    let base = try TamperBase.make()
    let plaintext = Gen.oneOf([
      zip(Self.seeds, Gen<Int>.int(0...3000)).map { Self.bytes($0, $1) },
      Gen<Int>.int(0...40).map { Data(#"{"v":4,"kind":"ops","ops":[]}"#.utf8) + Data(repeating: 0x20, count: $0 * 100) },
    ])
    let frame = zip(plaintext, zip(Gen<Int64>.int(1...Int64.max), Self.seeds), zip(Gen<Int>.int(0...100_000), Gen<Int>.int(0...7)))
    try forAll(frame, count: 120) { p, where_, flip in
      let (counter, seed) = where_
      let env = try Envelope(userID: testUser, writerID: testWriter, counter: counter)
      let prev = Hash32.of(Self.bytes(seed, 8))
      let sealed = try Sealer(epoch: 1, key: base.k1).seal(plaintextOps: p, envelope: env, prevHash: prev, random: StreamRandom(seed: "\(seed)"))
      let frameBytes = sealed.bytes
      guard try frameBytes.count == FrameV3.bucket(for: FrameV3.overhead(aadLength: env.aad.count) + Gzip.compress(p).count),
        LooksSealed.check(frameBytes) == nil, sealed.blobHash == Chain.hash(prev: prev, frame: frameBytes),
        base.opener.open(frameBytes, envelope: env, prevHash: prev) == .opened(p)
      else { throw SpecFailure("seal/open of \(p.count) bytes at counter \(counter)") }

      // Served elsewhere, or read with the wrong chain position or key.
      let otherCounter = try Envelope(userID: testUser, writerID: testWriter, counter: counter == 1 ? 2 : counter - 1)
      let otherUser = try Envelope(userID: UserID("0f1e2d3c-4b5a-4968-8776-655443322110")!, writerID: testWriter, counter: counter)
      let wrongKey = Opener(epochHWM: 1, keys: [try EpochKey(epoch: 1, key: Self.bytes(seed &+ 1, 32))])
      guard base.opener.open(frameBytes, envelope: otherCounter, prevHash: prev) == .hardStop(.tampered(.aadMismatch)),
        base.opener.open(frameBytes, envelope: otherUser, prevHash: prev) == .hardStop(.tampered(.aadMismatch)),
        base.opener.open(frameBytes, envelope: env, prevHash: .zero) == .setAside(.aeadFailed, alarm: true),
        wrongKey.open(frameBytes, envelope: env, prevHash: prev) == .setAside(.aeadFailed, alarm: true)
      else { throw SpecFailure("served elsewhere") }

      // One changed bit.
      let (at, bit) = flip
      let layout = FrameV3.Layout(aadLength: env.aad.count, frameLength: frameBytes.count)
      let i = at % frameBytes.count
      var bad = [UInt8](frameBytes)
      bad[i] ^= UInt8(1 << bit)
      let outcome = base.opener.open(Data(bad), envelope: env, prevHash: prev)
      if case .opened = outcome { throw SpecFailure("bit \(bit) of byte \(i) still opens") }
      if layout.aad.contains(i), outcome != .hardStop(.tampered(.aadMismatch)) {
        throw SpecFailure("AAD byte \(i): \(outcome)")
      }
      if i >= layout.nonce.lowerBound, outcome != .setAside(.aeadFailed, alarm: true) {
        throw SpecFailure("sealed byte \(i): \(outcome)")
      }
      return true
    }
    // The aad_len field: off by one is a mismatch, past the frame is a bad header.
    let l = base.env2.aad.count
    for (high, low, want) in [(0, l + 1, OpenOutcome.hardStop(.tampered(.aadMismatch))), (0, l - 1, .hardStop(.tampered(.aadMismatch))), (0xff, 0xff, .hardStop(.tampered(.badHeader)))] {
      #expect(base.open(base.mutate { $0[5] = UInt8(high); $0[6] = UInt8(low) }) == want)
    }
  }

  // MARK: wraps

  @Test("wraps and the phrase box open with the right secrets and nothing else")
  func wraps() throws {
    let other = UserID("0f1e2d3c-4b5a-4968-8776-655443322110")!
    let input = zip(Self.seeds, zip(Gen<Int>.int(0...200), Gen<Int>.int(0...7)), Gen<Int>.int(16...64))
    try forAll(input, count: 60) { seed, flip, credentialLength in
      let body = try KeyBody(amk: Self.bytes(seed, 32), aakSeed: Self.bytes(seed &+ 1, 32))
      let entropy = Self.bytes(seed &+ 2, 16)
      let prf = Self.bytes(seed &+ 3, 32)
      let credential = Self.bytes(seed &+ 4, credentialLength)
      let random = StreamRandom(seed: "\(seed)")
      let amk = body.amk.withUnsafeBytes { Data($0) }
      let recovery = try Wrap.sealRecovery(body: body, entropy: entropy, userID: testUser, random: random)
      let passkey = try Wrap.sealPRF(body: body, prfOutput: prf, userID: testUser, credentialID: credential, random: random)
      let rk = try KeyDerivation.recoveryPublicKey(entropy: entropy)
      let box = try PhraseBox.seal(entropy: entropy, amk: body.amk, userID: testUser, recoveryPublicKey: rk, random: random)
      guard try Wrap.openRecovery(recovery, entropy: entropy, userID: testUser).encoded().withUnsafeBytes({ Data($0) }) == body.encoded().withUnsafeBytes({ Data($0) }),
        try Wrap.openPRF(passkey, prfOutput: prf, userID: testUser, credentialID: credential).encoded().withUnsafeBytes({ Data($0) }) == body.encoded().withUnsafeBytes({ Data($0) }),
        try PhraseBox.open(box, amk: amk, userID: testUser, recoveryPublicKey: rk).withUnsafeBytes({ Data($0) }) == entropy,
        recovery.count == 127, box.count == 45
      else { throw SpecFailure("round trip") }

      func flipped(_ d: Data) -> Data {
        var b = [UInt8](d)
        b[flip.0 % b.count] ^= UInt8(1 << flip.1)
        return Data(b)
      }
      let attempts: [(String, () throws -> Void)] = [
        ("recovery byte", { _ = try Wrap.openRecovery(flipped(recovery), entropy: entropy, userID: testUser) }),
        ("recovery short", { _ = try Wrap.openRecovery(recovery.dropLast(), entropy: entropy, userID: testUser) }),
        ("recovery long", { _ = try Wrap.openRecovery(recovery + [0], entropy: entropy, userID: testUser) }),
        ("recovery user", { _ = try Wrap.openRecovery(recovery, entropy: entropy, userID: other) }),
        ("recovery phrase", { _ = try Wrap.openRecovery(recovery, entropy: flipped(entropy), userID: testUser) }),
        ("prf as recovery", { _ = try Wrap.openRecovery(passkey, entropy: entropy, userID: testUser) }),
        ("prf byte", { _ = try Wrap.openPRF(flipped(passkey), prfOutput: prf, userID: testUser, credentialID: credential) }),
        ("prf secret", { _ = try Wrap.openPRF(passkey, prfOutput: flipped(prf), userID: testUser, credentialID: credential) }),
        ("prf credential", { _ = try Wrap.openPRF(passkey, prfOutput: prf, userID: testUser, credentialID: flipped(credential)) }),
        ("prf user", { _ = try Wrap.openPRF(passkey, prfOutput: prf, userID: other, credentialID: credential) }),
        ("box byte", { _ = try PhraseBox.open(flipped(box), amk: amk, userID: testUser, recoveryPublicKey: rk) }),
        ("box short", { _ = try PhraseBox.open(box.dropLast(), amk: amk, userID: testUser, recoveryPublicKey: rk) }),
        ("box long", { _ = try PhraseBox.open(box + [0], amk: amk, userID: testUser, recoveryPublicKey: rk) }),
        ("box user", { _ = try PhraseBox.open(box, amk: amk, userID: other, recoveryPublicKey: rk) }),
        ("box recovery key", { _ = try PhraseBox.open(box, amk: amk, userID: testUser, recoveryPublicKey: flipped(rk)) }),
        ("box amk", { _ = try PhraseBox.open(box, amk: flipped(amk), userID: testUser, recoveryPublicKey: rk) }),
      ]
      for (name, attempt) in attempts {
        do {
          try attempt()
          throw SpecFailure("\(name) opened")
        } catch let e as UnwrapError {
          guard e == .unwrapFailed else { throw SpecFailure("\(name): \(e)") }
        }
      }
      return true
    }
  }

  // MARK: LooksSealed

  @Test("LooksSealed passes a well-formed frame exactly when its size is a bucket")
  func looksSealedBuckets() throws {
    let sizes = Gen.oneOf([
      Gen.element(of: FrameV3.buckets.flatMap { [$0 - 1, $0, $0 + 1] }), Gen<Int>.int(0...1_100_000),
    ])
    try forAll(sizes, count: 60) { n in
      guard n >= 7 else { return LooksSealed.check([UInt8](repeating: 3, count: n)) == .bucket }
      let check = LooksSealed.check(PredicateTests.passing(n))
      return FrameV3.buckets.contains(n) ? check == nil : check == .bucket
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
