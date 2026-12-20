import CoreJSON
import CoreReplay
import CoreWire
import HasalaSpec
import Testing

@testable import CoreDomain

/// The rules of "the same purchase" (`SamePurchase`): a foreign-currency alert F and a later
/// home-currency posting A of one card purchase.
///
/// - F qualifies when live, parsed, not archived, not a held copy, in another currency than home, and
///   valued at home (an estimate > 0). A qualifies when live, parsed, not archived, not manual, not a
///   held copy, in the home currency, and not already named a possible duplicate.
/// - They pair when direction, bank (both present) and last4 (non-empty) agree, A is posted from F's
///   time up to 7 days after (both ends inclusive), A's amount is within 5% of F's estimate (1% of a
///   stated value, both inclusive), and the merchant keys are equal, one a prefix of the other, or one
///   missing (which the pair then says).
/// - A foreign purchase that a merged alert already settled (archived, its note naming F's amount,
///   at F's home value) is not offered again.
/// - Pairs are one to one, taken nearest first: relative amount gap, then time gap, then the ids. So a
///   free F and a free A that could pair never stay apart. The order of the rows never matters.
/// - Confirm and its undo, decline and its undo, leave the two rows as they were.
@Suite("Spec: same purchase")
struct SamePurchaseSpec {
  static let day: Int64 = 86_400_000
  static let t0: Int64 = 1_791_000_000_000

  struct Rows: CustomStringConvertible {
    var rows: [SamePurchase.Row]
    var shuffle: UInt64
    var description: String {
      rows.map {
        "\($0.id): \($0.amountMinor) \($0.currency)→\($0.amountHomeMinor.map(String.init) ?? "-")\($0.homeStated ? "!" : "") \($0.direction) \($0.bank ?? "-")/\($0.last4) +\(($0.postedMs - t0) / 3_600_000)h \($0.merchantKey)\($0.live ? "" : " dead")\($0.unparsed ? " unparsed" : "")\($0.archived ? " archived" : "")\($0.manual ? " manual" : "")\($0.heldCopy ? " held" : "") dup:\($0.possibleDuplicateOf ?? "-")/\($0.duplicateDisposition ?? "-") note:\($0.note ?? "-")"
      }.joined(separator: "\n")
    }
  }

  static let estimates: [Int64] = [10_000, 10_200]

  /// One flag in sixteen off its usual value, so most rows qualify and the rest probe each gate.
  static func flag(_ usual: Bool) -> Gen<Bool> { Gen.int(0...15).map { $0 == 0 ? !usual : usual } }

  /// The usual value seven times in eight, else one of the others.
  static func usually<T>(_ usual: T, else others: [T]) -> Gen<T> {
    zip(Gen.int(0...7), Gen.element(of: others)).map { $0 == 0 ? $1 : usual }
  }

  static func foreign(_ i: Int) -> Gen<SamePurchase.Row> {
    let identity = zip(usually("debit", else: ["credit"]), usually("enbd", else: ["dib", nil]), usually("4412", else: ["0001", ""]))
    let estimate = zip(Gen.int(0...7), Gen.element(of: estimates)).map { $0 == 0 ? nil : Optional($1) }
    let value = zip(estimate, Gen.bool, usually("USD", else: ["EUR", "AED"]))
    let flags = zip(zip(flag(true), flag(false), flag(false)), flag(false), Gen.int(0...2))
    return zip(identity, value, flags).map { id, v, f in
      let ((live, unparsed, archived), held, at) = f
      return SamePurchase.Row(
        id: "f\(i)", live: live, unparsed: unparsed, archived: archived, amountMinor: 2_500, currency: v.2, amountHomeMinor: v.0,
        homeStated: v.1, direction: id.0, bank: id.1, last4: id.2, postedMs: t0 + Int64(at) * day,
        merchantKey: ["amazon", "amazon mktplace", "amazo", "noon", ""][i % 5], heldCopy: held)
    }
  }

  static func posting(_ i: Int, foreignCount: Int) -> Gen<SamePurchase.Row> {
    let identity = zip(usually("debit", else: ["credit"]), usually("enbd", else: ["dib", nil]), usually("4412", else: ["0001", ""]))
    // Amounts at and either side of the 1% and 5% edges of each estimate.
    let amount = zip(Gen.element(of: estimates), Gen.element(of: [0, 1, -1, 5, -5, 6, -6, 3, 100])).map { e, pct in
      pct == 100 ? e + 1 : e + e * Int64(pct) / 100
    }
    // Posted from a little before the first alert to a little after the 7-day edge of the last.
    // A few times only, so postings tie on time and compete; some at the 7-day edges.
    let at = Gen.element(of: [0, day / 2, 2 * day, 3 * day, 7 * day, 7 * day + 1, 8 * day, 9 * day + 1, -1])
    let flags = zip(zip(flag(true), flag(false), flag(false)), zip(flag(false), flag(false)), Gen.int(0...15))
    let merged = zip(Gen.int(0...4), Gen.element(of: estimates))
    return zip(zip(identity, amount, at), flags, merged).map { x, f, m in
      let (id, amount, at) = x
      let ((live, unparsed, archived), (manual, held), dup) = f
      var row = SamePurchase.Row(
        id: "a\(i)", live: live, unparsed: unparsed, archived: archived, manual: manual, amountMinor: amount, currency: "AED",
        amountHomeMinor: amount, direction: id.0, bank: id.1, last4: id.2, postedMs: t0 + at,
        merchantKey: ["amazon", "amazon mktplace", "noon", "", "amazon"][i % 5], heldCopy: held)
      if dup == 0, foreignCount > 0 {
        row.possibleDuplicateOf = "f\(i % foreignCount)"
        row.duplicateDisposition = i % 2 == 0 ? "different" : nil
      }
      // Some archived postings are merged alerts, their note naming the purchase they settled; a few
      // carry that note but are not archived, so they settle nothing.
      if m.0 <= 1 {
        row.archived = m.0 == 0
        row.amountMinor = m.1
        row.amountHomeMinor = m.1
        row.note = SamePurchase.note(foreignMinor: 2_500, currency: "USD")
      }
      return row
    }
  }

  nonisolated(unsafe) static let rows: Gen<Rows> = zip(Gen.int(0...4), Gen.int(0...5), Gen.int(UInt64(0)...UInt64.max)).flatMap { nf, na, seed in
    Gen<Rows> { d in
      let f = (0..<nf).map { foreign($0).run(&d) }
      let a = (0..<na).map { posting($0, foreignCount: nf).run(&d) }
      return Rows(rows: f + a, shuffle: seed)
    }
  }

  // MARK: - The rules, written out

  static func foreignOK(_ f: SamePurchase.Row) -> Bool {
    f.live && !f.unparsed && !f.archived && !f.heldCopy && f.currency != "AED" && (f.amountHomeMinor ?? 0) > 0
  }

  static func postingOK(_ a: SamePurchase.Row) -> Bool {
    a.live && !a.unparsed && !a.archived && !a.manual && !a.heldCopy && a.currency == "AED" && a.possibleDuplicateOf == nil
  }

  static func pairs(_ f: SamePurchase.Row, _ a: SamePurchase.Row) -> Bool {
    guard foreignOK(f), postingOK(a), let e = f.amountHomeMinor, f.direction == a.direction, let fb = f.bank, fb == a.bank,
      !f.last4.isEmpty, f.last4 == a.last4, a.postedMs >= f.postedMs, a.postedMs - f.postedMs <= 7 * day
    else { return false }
    let gap = Int128(a.amountMinor) - Int128(e)
    guard 100 * (gap < 0 ? -gap : gap) <= Int128(f.homeStated ? 1 : 5) * Int128(e) else { return false }
    let x = f.merchantKey, y = a.merchantKey
    return x.isEmpty || y.isEmpty || x.hasPrefix(y) || y.hasPrefix(x)
  }

  /// Nearest first: the smaller relative amount gap, then the smaller time gap, then the ids.
  static func key(_ f: SamePurchase.Row, _ a: SamePurchase.Row) -> (gap: Int128, est: Int128, time: Int64, f: String, a: String) {
    let e = Int128(f.amountHomeMinor ?? 0)
    let d = Int128(a.amountMinor) - e
    return (d < 0 ? -d : d, e, a.postedMs - f.postedMs, f.id, a.id)
  }

  static func nearer(_ x: (gap: Int128, est: Int128, time: Int64, f: String, a: String), than y: (gap: Int128, est: Int128, time: Int64, f: String, a: String)) -> Bool {
    if x.gap * y.est != y.gap * x.est { return x.gap * y.est < y.gap * x.est }
    if x.time != y.time { return x.time < y.time }
    if x.f != y.f { return x.f < y.f }
    return x.a < y.a
  }

  /// The foreign purchases merged alerts already settled.
  static func settled(_ rows: [SamePurchase.Row]) -> Set<String> {
    var out: Set<String> = []
    for a in rows where a.archived && !(a.note ?? "").isEmpty {
      var open = a
      open.archived = false
      let named = rows.filter { f in
        f.amountHomeMinor == a.amountMinor && a.note == SamePurchase.note(foreignMinor: f.amountMinor, currency: f.currency) && pairs(f, open)
      }
      if let f = named.min(by: { nearer(key($0, open), than: key($1, open)) }) { out.insert(f.id) }
    }
    return out
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("pairs qualify, are one to one and nearest first, skip settled purchases, and never depend on the row order")
  func pairing() throws {
    try forAll(Self.rows, count: 500) { w in
      let got = SamePurchase.pairs(w.rows, home: "AED")
      var rng = SplitMix64(seed: w.shuffle)
      guard SamePurchase.pairs(w.rows.shuffled(using: &rng), home: "AED") == got else { throw Wrong(description: "order changed the pairs") }
      let byID = Dictionary(uniqueKeysWithValues: w.rows.map { ($0.id, $0) })
      let done = Self.settled(w.rows)
      for p in got {
        guard let f = byID[p.foreign], let a = byID[p.home], Self.pairs(f, a), !done.contains(f.id) else { throw Wrong(description: "\(p) does not qualify") }
        guard p.merchantMissing == (f.merchantKey.isEmpty || a.merchantKey.isEmpty) else { throw Wrong(description: "\(p) merchantMissing") }
      }
      guard Set(got.map(\.foreign)).count == got.count, Set(got.map(\.home)).count == got.count else { throw Wrong(description: "not one to one") }
      let takenF = Dictionary(uniqueKeysWithValues: got.map { ($0.foreign, Self.key(byID[$0.foreign]!, byID[$0.home]!)) })
      let takenA = Dictionary(uniqueKeysWithValues: got.map { ($0.home, Self.key(byID[$0.foreign]!, byID[$0.home]!)) })
      for f in w.rows where !done.contains(f.id) {
        for a in w.rows where Self.pairs(f, a) && !got.contains(where: { $0.foreign == f.id && $0.home == a.id }) {
          let k = Self.key(f, a)
          let blocked = takenF[f.id].map { Self.nearer($0, than: k) } == true || takenA[a.id].map { Self.nearer($0, than: k) } == true
          guard blocked else { throw Wrong(description: "\(f.id) and \(a.id) could pair but were left apart") }
        }
      }
      return true
    }
  }

  @Test("the tolerance test is exact for every amount")
  func within() throws {
    let extreme = Gen.oneOf([Gen.int(Int64.min...Int64.max), Gen.element(of: [Int64.max, Int64.min, 0, 1, -1, 10_000, 10_500, 9_500])])
    try forAll(zip(extreme, extreme, Gen.int(Int64(0)...100)), count: 500) { amount, target, pct in
      let d = Int128(amount) - Int128(target)
      return SamePurchase.within(amount, of: target, percent: pct) == (100 * (d < 0 ? -d : d) <= Int128(pct) * Int128(target))
    }
    #expect(SamePurchase.note(foreignMinor: 2_500, currency: "USD") == "Settled the USD 25.00 purchase")
  }

  // MARK: - Confirm, decline and their undos

  static let w = "ios-0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"

  static func payload(_ minor: Int64, _ currency: String, _ at: String, _ merchant: String) -> JSONObject {
    JSONObject([
      ("amount_minor", .string(String(minor))), ("currency", .string(currency)), ("direction", .string("debit")),
      ("posted_at", .string(at)), ("merchant_raw", .string(merchant)), ("last4", .string("4412")),
      ("tier", .string("template")), ("needs_review", .bool(false)), ("entry_method", .string("mailbox")), ("bank", .string("enbd")),
      ("posted_precision", .string("time")), ("category", .string("shopping")),
    ])
  }

  struct Seen: Equatable {
    var home: Int64?
    var source: Txn.HomeSource?
    var rate: Int64?
    var archived: String?
    var note: String?
    var duplicate: String?
    var disposition: String?
    var lane: ReviewLane?
  }

  static func seen(_ t: Txn) -> Seen {
    Seen(
      home: t.amountHomeMinor, source: t.homeSource, rate: t.homeRateMicro, archived: t.annotation("archived"), note: t.annotation("note"),
      duplicate: t.possibleDuplicateOf, disposition: t.duplicateDisposition, lane: ReviewQueue.lane(t))
  }

  struct Purchase: CustomStringConvertible {
    var foreignMinor: Int64
    var rateMicro: Int64
    var homeMinor: Int64
    var note: String?
    var description: String { "USD \(foreignMinor) at \(rateMicro) posted AED \(homeMinor) note \(note ?? "-")" }
  }

  @Test("confirm then undo, and decline then undo, leave both rows as they were")
  func undo() throws {
    let gen = zip(Gen.int(Int64(100)...500_000), Gen.int(Int64(3_000_000)...4_000_000), zip(Gen.int(-4...4), Gen.element(of: [nil, "Lunch"]))).map {
      f, rate, x in Purchase(foreignMinor: f, rateMicro: rate, homeMinor: max(1, f * rate / 1_000_000 * Int64(100 + x.0) / 100), note: x.1)
    }
    try forAll(gen, count: 40) { p in
      var s = State()
      var seq: Int64 = 0
      var last: Int64?
      func fold(_ build: (inout OpAuthor) throws -> Void) throws {
        var a = OpAuthor(AuthorContext(writerID: Self.w, nowMs: now, ownLastMs: last, maxAuthored: [:], random: Counter()))
        try build(&a)
        let blob = try a.build()
        seq += 1
        try Replay.foldOps(blob.ops, seq: seq, writerID: Self.w, into: &s)
        guard s.anomalies.isEmpty else { throw Wrong(description: "anomalies \(s.anomalies)") }
        last = blob.lastAuthoredMs
      }
      var f = "", h = ""
      try fold { a in
        a.setHomeCurrency("AED")
        try a.setRate(currency: "USD", rateMicro: p.rateMicro)
        f = try a.ingest(payload: Self.payload(p.foreignMinor, "USD", "2026-10-09T15:12:00.000Z", "AMAZON"), ingestID: String(repeating: "a", count: 64))
        h = try a.ingest(payload: Self.payload(p.homeMinor, "AED", "2026-10-11T08:00:00.000Z", "AMAZON MKTPLACE"), ingestID: String(repeating: "b", count: 64))
        if let note = p.note { a.annotate(txnID: h, set: [("note", note)]) }
      }
      let before = (Self.seen(s.txns[f]!), Self.seen(s.txns[h]!))
      try fold { $0.confirmSamePurchase(foreignID: f, foreignVersion: s.txns[f]!.version, homeID: h, homeAmountMinor: p.homeMinor, foreignMinor: p.foreignMinor, foreignCurrency: "USD") }
      guard s.txns[f]?.amountHomeMinor == p.homeMinor, s.txns[f]?.homeSource == .stated, s.txns[h]?.annotation("archived") == "user",
        s.txns[h]?.annotation("note") == SamePurchase.note(foreignMinor: p.foreignMinor, currency: "USD"), ReviewQueue.lane(s.txns[h]!) == nil
      else { throw Wrong(description: "confirm did not merge") }
      try fold {
        $0.undoSamePurchase(
          foreignID: f, foreignVersion: s.txns[f]!.version, previousHomeMinor: nil, homeID: h, previousNote: p.note,
          refreeze: (currency: "USD", micro: p.rateMicro))
      }
      guard (Self.seen(s.txns[f]!), Self.seen(s.txns[h]!)) == before else { throw Wrong(description: "undo confirm: \(Self.seen(s.txns[f]!)) \(Self.seen(s.txns[h]!)) want \(before)") }
      try fold { $0.declineSamePurchase(homeID: h, homeVersion: s.txns[h]!.version, foreignID: f) }
      guard s.txns[h]?.possibleDuplicateOf == f, s.txns[h]?.duplicateDisposition == "different", ReviewQueue.lane(s.txns[h]!) == nil
      else { throw Wrong(description: "decline did not settle") }
      try fold { $0.undoDeclineSamePurchase(homeID: h, homeVersion: s.txns[h]!.version) }
      guard (Self.seen(s.txns[f]!), Self.seen(s.txns[h]!)) == before else { throw Wrong(description: "undo decline: \(Self.seen(s.txns[h]!)) want \(before.1)") }
      return true
    }
  }
}
