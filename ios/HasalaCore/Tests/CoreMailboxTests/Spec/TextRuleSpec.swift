import CoreExtract
import CoreProjection
import CoreJSON
import CoreTemplate
import CoreTime
import Foundation
import HasalaSpec
import Testing

@testable import CoreMailbox

/// The pure rules a bank text is filed by, each checked against its plain statement over
/// every combination or over generated rows biased to the window edges.
@Suite("spec: bank text rules")
struct TextRuleSpec {
  static let minute: Int64 = 60_000
  static let day: Int64 = 86_400_000

  static func kept(fields: Bool = true, precision: String = "time", postedAt: String = "2026-06-05T06:11:00.000Z") -> BankTextKept {
    BankTextKept(
      sender: .bank, bank: "dib", template: BankTextTemplateHit(id: "dib.sms.purchase.v1", version: 1, senderMatches: true),
      fields: fields
        ? ParsedFields(
          amountMinor: 12_345, currency: "AED", direction: "debit", merchant: "SAMPLE SHOP", last4: "1234", postedAt: postedAt,
          precision: precision, isTransfer: false) : nil,
      merchant: "SAMPLE SHOP", last4: "1234", postedAt: postedAt, precision: precision, marked: false, held: false,
      countsAsPayment: true)
  }

  // MARK: - Filing

  /// A text files by itself only when all of these hold: it came from the Shortcuts
  /// automation (never a paste), the user answered that no bank mailbox is linked, it was
  /// read to fields, a template read it or both readers confirmed it, it carries no
  /// marker (a code beside a payment clause), no hold (standing instruction, clearing,
  /// pending wording) and no transfer partner.
  @Test("a text files by itself exactly when every filing condition holds, over every combination")
  func filingConditions() throws {
    var checked = 0
    for origin in [BankTextOrigin.automation, .paste] {
      for link in BankTextLink.allCases {
        for bits in 0..<(1 << 6) {
          let b = (0..<6).map { bits & (1 << $0) != 0 }
          var k = Self.kept(fields: b[0])
          if !b[1] { k.template = nil }
          k.readerConfident = b[2]
          k.marked = b[3]
          k.held = b[4]
          let partner = b[5]
          let want =
            origin == .automation && link == .notLinked && b[0] && (b[1] || b[2]) && !b[3] && !b[4] && !partner
          let got = BankTextPayload.filesItself(k, link: link, origin: origin, transferPartner: partner)
          #expect(got == want, "\(origin) \(link) fields \(b[0]) template \(b[1]) confident \(b[2]) marked \(b[3]) held \(b[4]) partner \(partner)")
          checked += 1
        }
      }
    }
    #expect(checked == 384)
  }

  // MARK: - Rows near each other

  static let refs: [String?] = [nil, "none", "dib.sms.debit.v1@1", "dib.sms.own-transfer.v1@1", "dib.sms.purchase.v1@1"]
  /// The transfer roles, stated: DIB's debit alert and own-transfer notice pair up.
  static let roles: [String: TextTransferRole] = ["dib.sms.debit.v1@1": .alert, "dib.sms.own-transfer.v1@1": .notice]

  /// Gaps biased to the 10-minute, 30-minute and 24-hour edges.
  static func gap(_ windows: [Int64]) -> Gen<Int64> {
    let edges: [Int64] = windows.flatMap { w -> [Int64] in [w, -w, w + 1, -w - 1, w - 1] } + [0]
    return .oneOf([.element(of: edges), .int(-2 * windows.max()!...2 * windows.max()!)])
  }

  static func row(id: String, around ms: Int64, gaps: [Int64]) -> Gen<BankTextRow> {
    Gen { d in
      let unparsed = Gen<Int>.int(0...5).run(&d) == 0
      return BankTextRow(
        id: id, bank: Gen<String?>.element(of: [nil, "", "dib", "enbd"]).run(&d),
        amountMinor: Gen<Int64>.element(of: [1234, 1235, 7345]).run(&d),
        currency: Gen<String>.element(of: ["AED", "USD"]).run(&d), direction: Gen<String>.element(of: ["debit", "credit"]).run(&d),
        last4: Gen<String>.element(of: ["", "1234", "5678"]).run(&d), postedMs: ms + gap(gaps).run(&d),
        templateRef: Gen<String?>.element(of: refs).run(&d), unparsed: unparsed)
    }
  }

  nonisolated(unsafe) static let mail: Gen<TextTwinMail> = Gen { d in
    TextTwinMail(
      bank: Gen<String?>.element(of: [nil, "dib", "enbd"]).run(&d), last4: Gen<String>.element(of: ["", "1234", "5678"]).run(&d),
      amountMinor: Gen<Int64>.element(of: [1234, 1235, 7345]).run(&d), currency: Gen<String>.element(of: ["AED", "USD"]).run(&d),
      direction: Gen<String>.element(of: ["debit", "credit"]).run(&d), postedMs: TextRig.t0)
  }

  /// A text row is the twin of a mail (D10) when it is within 24 hours of it, in the same
  /// direction, with no other bank and no other card, and the same amount when both are
  /// in one currency. An unparsed text row twins any mail of its bank in the window; a
  /// text with no bank twins any bank's mail. The merchant never counts.
  static func twins(_ t: BankTextRow, _ m: TextTwinMail) -> Bool {
    let tb = t.bank ?? ""
    return abs(t.postedMs - m.postedMs) <= BankTextTwin.windowMs && (t.unparsed || t.direction == m.direction)
      && (tb.isEmpty || tb == (m.bank ?? "")) && (t.last4.isEmpty || m.last4.isEmpty || t.last4 == m.last4)
      && (t.unparsed || t.currency != m.currency || t.amountMinor == m.amountMinor)
  }

  static func nearest(_ rows: [BankTextRow], around ms: Int64, where keep: (BankTextRow) -> Bool) -> BankTextRow? {
    rows.filter(keep).min { (abs($0.postedMs - ms), $0.id) < (abs($1.postedMs - ms), $1.id) }
  }

  @Test("the twin of a mail: the rule, the nearest twin named, the window and the overlap span")
  func textTwinOfAMail() throws {
    let w = BankTextTwin.windowMs
    let gen = zip(Self.mail, Gen { d in (0..<Gen<Int>.int(0...6).run(&d)).map { Self.row(id: "t\($0)", around: TextRig.t0, gaps: [w]).run(&d) } })
    try forAll(gen, count: 500) { (m, rows) in
      for t in rows { try holds(BankTextTwin.matches(t, m) == Self.twins(t, m), "matches \(t) \(m)") }
      let want = Self.nearest(rows, around: m.postedMs) { Self.twins($0, m) }
      try holds(BankTextTwin.twin(of: m, among: rows) == want, "nearest twin")
      let sorted = BankTextTwin.sorted(rows)
      try holds(sorted.map(\.postedMs) == sorted.map(\.postedMs).sorted(), "rows not sorted")
      for width in [w, 10 * Self.minute] {
        let got = Array(BankTextTwin.window(sorted, around: m.postedMs, width))
        try holds(got == sorted.filter { abs($0.postedMs - m.postedMs) <= width }, "window \(width)")
      }
      guard let oldest = rows.map(\.postedMs).min(), let newest = rows.map(\.postedMs).max() else { return true }
      let o = TextOverlap(span: TextRowSpan(oldestPostedMs: oldest, newestPostedMs: newest, count: rows.count), rows: rows)
      try holds(o.rows == sorted && o.fromMs == oldest - w && o.toMs == newest + w, "overlap span")
      for ms in [oldest - w - 1, oldest - w, newest + w, newest + w + 1, m.postedMs] {
        try holds(o.covers(ms) == (ms >= oldest - w && ms <= newest + w), "covers \(ms)")
      }
      return true
    }
  }

  /// A DIB debit alert and an own-transfer notice of one payment are a transfer pair:
  /// the other role, the same bank, direction, amount and currency, within 30 minutes; the
  /// nearest is named. Only a parsed debit with a bank and a role has a partner.
  ///
  /// A reader-only debit (no template) and a template alert or notice of one payment within
  /// 30 minutes overlap, either way round, unless their banks differ (no bank matches any).
  @Test("the transfer pair and the reader overlap, over generated rows")
  func transferPair() throws {
    for ref in Self.refs.compactMap({ $0 }) { #expect(TextTransferRole.of(templateRef: ref) == Self.roles[ref], "\(ref)") }
    let window = BankTextTransferPair.windowMs
    #expect(window == 30 * Self.minute)
    let gen = zip(
      Self.row(id: "me", around: TextRig.t0, gaps: [0]),
      Gen { d in (0..<Gen<Int>.int(0...6).run(&d)).map { Self.row(id: "o\($0)", around: TextRig.t0, gaps: [window]).run(&d) } })
    try forAll(gen, count: 800) { (me, others) in
      let role = me.templateRef.flatMap { Self.roles[$0] }
      let readerOnly = me.templateRef == nil || me.templateRef == "none"
      var want: BankTextRow?
      if !me.unparsed, me.direction == "debit", let bank = me.bank, let role {
        want = Self.nearest(others, around: me.postedMs) { o in
          !o.unparsed && o.templateRef.flatMap { Self.roles[$0] } == (role == .alert ? .notice : .alert) && o.bank == bank
            && o.direction == me.direction && o.amountMinor == me.amountMinor && o.currency == me.currency
            && abs(o.postedMs - me.postedMs) <= window
        }
      }
      try holds(BankTextTransferPair.partner(of: me, among: others) == want, "partner of \(me)")
      let overlap =
        !me.unparsed && me.direction == "debit" && (role != nil || readerOnly)
        && others.contains { o in
          guard !o.unparsed, o.direction == me.direction, o.amountMinor == me.amountMinor, o.currency == me.currency,
            abs(o.postedMs - me.postedMs) <= window
          else { return false }
          let (ob, mb) = (o.bank ?? "", me.bank ?? "")
          let oReaderOnly = o.templateRef == nil || o.templateRef == "none"
          return role != nil ? oReaderOnly && (ob.isEmpty || ob == mb) : o.templateRef.flatMap { Self.roles[$0] } != nil && (mb.isEmpty || mb == ob)
        }
      try holds(BankTextTransferPair.readerOverlap(of: me, among: others) == overlap, "reader overlap of \(me)")
      return true
    }
  }

  // MARK: - The key

  /// Each text's key is 64 lowercase hex digits, the same for the same secret, sender,
  /// normalized text, arrival minute and repeat number, and different when any of them
  /// differs (no sender and an empty one are the same). Fields are length-prefixed, so
  /// moving bytes from one field to the next changes the key. Only a 32-byte secret and a
  /// repeat number from 0 make a key.
  @Test("the ingest key of a text: deterministic, well formed, and different whenever a field is")
  func key() throws {
    let a = Data((0..<32).map { UInt8($0 &* 7 &+ 3) })
    let b = Data(repeating: 1, count: 32)
    struct Fields: Hashable, CustomStringConvertible {
      var secret: Data, sender: String?, text: String, ms: Int64, n: Int
      var canonical: [AnyHashable] { [secret, sender ?? "", text, ms / 60_000, n] }
      var description: String { "\(secret.first ?? 0) \(sender ?? "nil") \(text) \(ms) \(n)" }
    }
    let field = Gen<Fields> { d in
      Fields(
        secret: Gen<Data>.element(of: [a, b]).run(&d), sender: Gen<String?>.element(of: ["dib-sms", "dib-sm", "", nil]).run(&d),
        text: Gen<String>.element(of: ["abc", "sabc", "dib-smsabc", "abc1", "مشتريات"]).run(&d),
        ms: Gen<Int64>.element(of: [60_000, 119_999, 120_000, 6_000, 0]).run(&d), n: Gen<Int>.element(of: [0, 1, 10]).run(&d))
    }
    func key(_ f: Fields) -> String? {
      BankTextKey.ingestID(secret: f.secret, sender: f.sender, normalizedText: f.text, arrivalMinuteMs: f.ms, n: f.n)
    }
    try forAll(zip(field, field), count: 500) { (x, y) in
      guard let kx = key(x), let ky = key(y) else { throw SpecBreak("no key") }
      try holds(kx.utf8.count == 64 && kx.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }, "malformed \(kx)")
      try holds((kx == ky) == (x.canonical == y.canonical), "keys \(kx == ky ? "equal" : "differ") for \(x) and \(y)")
      return true
    }
    for bad in [Data(count: 31), Data(count: 33), Data()] {
      #expect(BankTextKey.ingestID(secret: bad, sender: nil, normalizedText: "x", arrivalMinuteMs: 0, n: 0) == nil)
    }
    #expect(BankTextKey.ingestID(secret: a, sender: nil, normalizedText: "x", arrivalMinuteMs: 0, n: -1) == nil)
  }

  // MARK: - The time of a date-only text

  /// A text that names only its day is given a time inside that day: the arrival minute
  /// when it arrives that day; the day's start when it arrives before it; and when it
  /// arrives after it, as far before the day's last minute as it arrived after the day's
  /// end, wrapping every whole day. A text read to the minute keeps its time.
  @Test("a date-only text is timed inside its own day")
  func dateOnlyTime() throws {
    let firstDay = TextRig.t0 - 12 * 3_600_000
    let gen = zip(Gen<Int64>.int(-3...3), Gen<Int64>.oneOf([.int(-3 * 1440...6 * 1440), .element(of: [-1, 0, 1, 1439, 1440, 1441, 2879, 2880, 2881])]), Gen.bool)
    try forAll(gen, count: 500) { (dayShift, arrivalMinute, unparsed) in
      let start = firstDay + dayShift * Self.day
      let end = start + Self.day
      let arrival = start + arrivalMinute * Self.minute
      let k = Self.kept(fields: !unparsed, precision: "day", postedAt: Instant.iso(start)!)
      let t = k.timed(arrivalMinuteMs: arrival)
      let want = arrival < start ? start : arrival < end ? arrival : end - Self.minute - (arrival - end) % Self.day
      try holds(want >= start && want < end, "the stated time \(want) is outside the day")
      try holds(t.postedAt == Instant.iso(want) && t.precision == "time", "posted \(t.postedAt) want \(Instant.iso(want)!)")
      if !unparsed { try holds(t.fields?.postedAt == t.postedAt && t.fields?.precision == "time", "fields not timed") }
      let precise = Self.kept(fields: !unparsed, precision: "time", postedAt: Instant.iso(start + 7 * Self.minute)!)
      try holds(precise.timed(arrivalMinuteMs: arrival) == precise, "a timed text was moved")
      return true
    }
  }

  // MARK: - Refunds

  /// A credit read by a refund or reversal template is filed under refunds, with the
  /// template as its source; anything else, and any debit, has no refund decision.
  @Test("refund and reversal templates file credits under refunds, over every bundled template")
  func refunds() {
    let refundIDs: Set = ["dib.card-refund.v1", "dib.card-reversal.v1", "dib.sms.refund.v1", "dib.sms.reversal.v1", "enbd.sms.refund.v1"]
    let all = (BundledTemplates.load(channel: .mail).templates + BundledTemplates.load(channel: .sms).templates).map(\.definition.id)
    for id in all + ["none"] {
      for direction in ["credit", "debit"] {
        let d = MessageDisposer.refundDecision(template: "\(id)@1", direction: direction)
        let want = direction == "credit" && refundIDs.contains(id)
        #expect((d?.category == "refunds") == want && (d == nil) == !want, "\(id) \(direction)")
        if want { #expect(d?.source["entry"]?.stringValue == "template:\(id)", "\(id)") }
      }
    }
    #expect(MessageDisposer.refundDecision(template: nil, direction: "credit") == nil)
  }
}
