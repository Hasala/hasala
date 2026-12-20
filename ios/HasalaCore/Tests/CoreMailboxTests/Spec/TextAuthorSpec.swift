import CoreExtract
import CoreJSON
import CoreReplay
import CoreTime
import Foundation
import HasalaSpec
import Synchronization
import Testing

@testable import CoreMailbox

/// Authoring bank texts from the Shortcuts automation and from a paste.
@Suite("spec: bank text authoring")
struct TextAuthorSpec {
  // MARK: - Every text authored once

  static let pool = [
    "dib-purchase-credit-card", "dib-reversal", "dib-debit", "dib-english-purchase", "dib-english-purchase-no-sender",
    "dib-arabic-no-amount", "dib-otp-purchase", "person-chat", "set-up-test-bank", "unknown-sender-payment",
    "set-up-test-outside-window",
  ]
  /// Arrival offsets from the first text: the same minute, across a minute boundary,
  /// past local midnight (a date-only text arriving after its day) and a day later.
  static let offsets: [Int64] = [0, 5_000, 50_000, 59_000, 61_000, 120_000, 12 * 3_600_000 + 30_000, 86_400_000]

  enum Step: CustomStringConvertible {
    case add(Int, Int, BankTextLink)
    case paste(Int, Int, BankTextLink)
    var description: String {
      switch self {
      case .add(let c, let o, let l): "add \(TextAuthorSpec.pool[c]) +\(TextAuthorSpec.offsets[o]) \(l)"
      case .paste(let c, let o, let l): "paste \(TextAuthorSpec.pool[c]) +\(TextAuthorSpec.offsets[o]) \(l)"
      }
    }
  }

  /// Each run draws from a few texts and arrival times, so equal texts meet often.
  static var steps: Gen<[Step]> {
    let link = Gen<BankTextLink>.oneOf([.always(.notLinked), .always(.notLinked), .element(of: BankTextLink.allCases)])
    let focus = zip(Gen<Int>.int(0...(pool.count - 1)).array(max: 3), Gen<Int>.int(0...(offsets.count - 1)).array(max: 3))
    return focus.flatMap { cs, os in
      let c = Gen<Int>.element(of: cs.isEmpty ? [0] : cs)
      let o = Gen<Int>.element(of: os.isEmpty ? [0] : os)
      return Gen<Step>.oneOf([
        zip(c, o, link).map { Step.add($0, $1, $2) }, zip(c, o, link).map { Step.add($0, $1, $2) },
        zip(c, o, link).map { Step.paste($0, $1, $2) },
      ]).array(max: 10)
    }
  }

  /// Rules, over generated runs of the automation and pastes, with any link answer:
  /// - A text that is no payment (a code, a decline, a chat) is dropped as the reader
  ///   says, and the set-up test passes, without asking about the link or writing.
  /// - While a bank mailbox is linked nothing is written: the automation counts the text
  ///   as ignored (as a payment only when it is one), a paste is refused.
  /// - Otherwise each kept text is written exactly once, as one row: its repeat number
  ///   is how many equal texts (same sender, words and arrival minute) came before it.
  /// - A text files by itself only from the automation, when no mailbox is linked, and
  ///   never as a repeat; the row's review flag says the same as the outcome.
  /// - Keys never collide, and the ledger folds with no anomaly but a possible duplicate.
  @Test("every kept text is written once, numbered among equal texts, and files only when it may")
  func writtenOnce() async throws {
    let cases = try Self.pool.map { try TextCase.named($0) }
    var seenFiled = 0
    var seenRepeats = 0
    try await forAll(Self.steps, count: 40) { steps in
      let rig = try TextRig()
      var seen: [String: Int] = [:]
      var written = 0
      for step in steps {
        let (c, offset, link, paste): (TextCase, Int64, BankTextLink, Bool) =
          switch step {
          case .add(let c, let o, let l): (cases[c], Self.offsets[o], l, false)
          case .paste(let c, let o, let l): (cases[c], Self.offsets[o], l, true)
          }
        let at = c.receivedAtMs + offset
        let arrival =
          paste ? BankTextArrival(text: c.text, sender: nil, receivedAtMs: at) : BankTextArrival(
            text: c.text, sender: c.sender, receivedAtMs: at, testWindowOpen: c.windowOpen)
        let reading = BankTextReader.read(arrival).reading
        let calls = LinkCalls(link)
        let out =
          paste
          ? await rig.author.paste(c.text, atMs: at, secret: TextRig.secret, link: link)
          : await rig.author.add(arrival, secret: TextRig.secret, link: { calls.call() })
        let before = written
        written = try rig.ingests().count
        if paste && link == .linked {
          try holds(out == .pasteRefused, "\(step): \(out)")
        } else {
          switch reading {
          case .setUpTest: try holds(out == .testPassed && calls.count == 0, "\(step): \(out)")
          case .dropped(let k, let counted, let bank):
            try holds(out == .dropped(k, counted: counted, bank: bank) && calls.count == 0, "\(step): \(out)")
          case .kept(let k):
            try holds(paste || calls.count == 1, "\(step): the link was asked \(calls.count) times")
            if link == .linked {
              try holds(out == .ignored(counted: k.countsAsPayment, bank: k.bank), "\(step): \(out)")
            } else {
              guard let a = out.added else { throw SpecBreak("\(step): \(out)") }
              let key = "\(BankTextReader.sender(arrival.sender).id)|\(BankTextReader.normalized(c.text))|\(arrival.arrivalMinuteMs)"
              try holds(a.repeatNumber == seen[key, default: 0], "\(step): repeat \(a.repeatNumber), want \(seen[key, default: 0])")
              seen[key, default: 0] += 1
              if a.filed { seenFiled += 1 }
              if a.repeatNumber > 0 { seenRepeats += 1 }
              try holds(written == before + 1, "\(step): \(written - before) rows written")
              try holds(a.bank == k.bank && a.keptAtMs == at, "\(step): bank \(a.bank ?? "nil")")
              if paste || link != .notLinked || a.repeatNumber > 0 { try holds(!a.filed, "\(step): filed") }
              let p = try rig.payload(a.txnID)
              try holds(p["needs_review"]?.boolValue == !a.filed && p["channel"]?.stringValue == "sms", "\(step): payload \(p)")
              try holds(p["unparsed"]?.boolValue == a.unparsed, "\(step): unparsed")
              if a.unparsed { try holds(try rig.row(a.txnID)?.reviewLane == "unreadable", "\(step): review lane") }
            }
          }
        }
        if written != before && out.added == nil { throw SpecBreak("\(step): wrote a row for \(out)") }
      }
      let ingests = try rig.ingests()
      try holds(Set(ingests.compactMap(\.ingestID)).count == ingests.count, "two rows share a key")
      let s = try rig.fold()
      try holds(s.txns.count == ingests.count, "\(s.txns.count) rows for \(ingests.count) ingests")
      try holds(s.anomalies.allSatisfy { $0.kind == "possible_duplicate" }, "anomalies \(s.anomalies.map(\.kind))")
      return true
    }
    #expect(seenFiled > 10 && seenRepeats > 10, "the runs filed \(seenFiled) and repeated \(seenRepeats)")
  }

  /// Equal texts written at once, by one author or by several on one ledger, take the
  /// repeat numbers 0, 1, 2… once each, and no two share a key.
  @Test("equal texts written at once share out the repeat numbers")
  func concurrent() async throws {
    let c = try TextCase.named("dib-reversal")
    try await forAll(zip(Gen<Int>.int(1...3), Gen<Int>.int(2...4)), count: 8) { (authors, runs) in
      let rig = try TextRig()
      let all = [rig.author] + (1..<authors).map { _ in BankTextAuthor(ledger: rig.ledger) }
      let outcomes = await withTaskGroup(of: BankTextOutcome.self) { g in
        for i in 0..<runs { g.addTask { await all[i % authors].add(c.arrival, secret: TextRig.secret, link: { .notLinked }) } }
        var out: [BankTextOutcome] = []
        for await o in g { out.append(o) }
        return out
      }
      try holds(outcomes.compactMap(\.added).map(\.repeatNumber).sorted() == Array(0..<runs), "\(outcomes)")
      try holds(Set(try rig.ingests().compactMap(\.ingestID)).count == runs, "keys collide")
      try holds(try rig.fold().anomalies.isEmpty, "anomalies")
      return true
    }
  }

  // MARK: - A text that may already be on the ledger

  /// The texts the guard is checked on: a template purchase with a bank, a DIB debit
  /// alert (one half of a transfer pair) and a reader-filed purchase with no bank.
  enum Subject: Int, CaseIterable, CustomStringConvertible {
    case template, alert, bankless
    var description: String { "\(self.rawValue == 0 ? "template purchase" : rawValue == 1 ? "debit alert" : "bankless reader text")" }
  }

  static func subject(_ s: Subject) throws -> TextCase {
    switch s {
    case .template: try TextCase.named("dib-purchase-credit-card")
    case .alert: try TextCase.named("dib-debit")
    case .bankless: SpecTexts.novel(8)
    }
  }

  struct Nearby: CustomStringConvertible {
    var subject: Subject
    var rows: [BankTextRow]
    var mail: [TextTwinMail]
    var unreadable: Bool
    var description: String { "\(subject) rows \(rows) mail \(mail) unreadable \(unreadable)" }
  }

  /// Rows and mail near the subject's payment: the same payment or one field off, with
  /// gaps at the 10-minute, 30-minute and 24-hour edges.
  static func nearby(_ me: BankTextRow) -> Gen<(rows: [BankTextRow], mail: [TextTwinMail], unreadable: Bool)> {
    let minute: Int64 = 60_000
    let gap = Gen<Int64>.element(of: [0, 2, -2, 10, -10, 11, -11, 30, -30, 31, 1440, -1440, 1441].map { $0 * minute })
    let row = Gen<BankTextRow> { d in
      var r = me
      r.bank = Gen<String?>.element(of: [me.bank, me.bank, nil, "", "enbd"]).run(&d)
      r.amountMinor = me.amountMinor + Gen<Int64>.element(of: [0, 0, 1]).run(&d)
      r.currency = Gen<String>.element(of: [me.currency, me.currency, "USD"]).run(&d)
      r.direction = Gen<String>.element(of: [me.direction, me.direction, "credit"]).run(&d)
      r.last4 = Gen<String>.element(of: [me.last4, "", "9999"]).run(&d)
      r.postedMs = me.postedMs + gap.run(&d)
      r.templateRef = Gen<String?>.element(of: [me.templateRef, nil, "none", "dib.sms.debit.v1@1", "dib.sms.own-transfer.v1@1"]).run(&d)
      r.unparsed = Gen<Int>.int(0...5).run(&d) == 0
      return r
    }
    let mail = Gen<TextTwinMail> { d in
      TextTwinMail(
        bank: Gen<String?>.element(of: [me.bank ?? "dib", "enbd", nil]).run(&d), last4: Gen<String>.element(of: ["", me.last4, "9999"]).run(&d),
        amountMinor: me.amountMinor + Gen<Int64>.element(of: [0, 1]).run(&d), currency: Gen<String>.element(of: [me.currency, "USD"]).run(&d),
        direction: Gen<String>.element(of: [me.direction, "credit"]).run(&d), postedMs: me.postedMs + gap.run(&d))
    }
    return Gen { d in
      let rows = row.array(max: 4).run(&d).enumerated().map { i, r in
        var r = r
        r.id = "01JC00000000000000000000R\(i)"
        return r
      }
      return (rows, mail.array(max: 3).run(&d), Gen<Int>.int(0...7).run(&d) == 0)
    }
  }

  /// Rule: a text that would file waits in Review instead when the ledger may already
  /// hold its payment, or when it cannot tell:
  /// - the ledger's rows cannot be read;
  /// - it is a transfer alert or notice, or a reader-only debit, and a row of the other
  ///   half of a transfer, or a reader-only debit beside a template alert or notice, of the
  ///   same payment lies within 30 minutes (a transfer partner is named);
  /// - a mail row of the last 24 hours is its twin;
  /// - a text row of the same payment lies within 10 minutes (same amount, currency and
  ///   direction, no other card) and either side has no bank or the two were read
  ///   differently (another template, or a template beside a reader).
  @Test("a text waits in Review when the ledger may already hold its payment")
  func mayAlreadyBeOnTheLedger() async throws {
    var subjects: [Subject: (TextCase, BankTextRow)] = [:]
    for s in Subject.allCases {
      let c = try Self.subject(s)
      var layouts = LearnedLayouts()
      if s == .bankless { for n in 0..<8 { layouts = BankTextReader.read(SpecTexts.novel(n).arrival, layouts: layouts).layouts } }
      guard let k = BankTextReader.read(c.arrival, layouts: layouts).reading.kept?.timed(arrivalMinuteMs: c.arrival.arrivalMinuteMs),
        let f = k.fields
      else { throw SpecBreak("\(s) not read") }
      #expect(BankTextPayload.filesItself(k, link: .notLinked, origin: .automation, transferPartner: false), "\(s) would not file")
      let me = BankTextRow(
        id: "", bank: k.bank, amountMinor: f.amountMinor, currency: f.currency, direction: f.direction, last4: f.last4,
        postedMs: try parseInstantMs(f.postedAt), templateRef: k.template?.ref, unparsed: false)
      subjects[s] = (c, me)
    }
    let gen = Gen<Subject>.element(of: Subject.allCases).flatMap { s in
      Self.nearby(subjects[s]!.1).map { Nearby(subject: s, rows: $0.rows, mail: $0.mail, unreadable: $0.unreadable) }
    }
    var outcomes = [0, 0]
    try await forAll(gen, count: 200) { n in
      let (c, me) = subjects[n.subject]!
      let ledger = SpecTextLedger()
      let author = BankTextAuthor(ledger: ledger)
      if n.subject == .bankless {
        for i in 0..<8 { _ = await author.add(SpecTexts.novel(i).arrival, secret: TextRig.secret, link: { .notLinked }) }
      }
      await ledger.set(rows: n.rows, mail: n.mail, unreadable: n.unreadable)
      guard let added = await author.add(c.arrival, secret: TextRig.secret, link: { .notLinked }).added else {
        throw SpecBreak("not added")
      }
      var partner: BankTextRow?
      var waits = false
      if me.transferRole != nil || (me.readerOnly && me.direction == "debit") {
        if n.unreadable {
          waits = true
        } else {
          partner = BankTextTransferPair.partner(of: me, among: n.rows)
          waits = partner != nil || BankTextTransferPair.readerOverlap(of: me, among: n.rows)
        }
      }
      let w = BankTextTwin.windowMs
      if !waits {
        waits =
          n.unreadable || n.mail.contains { abs($0.postedMs - me.postedMs) <= w && BankTextTwin.matches(me, $0) }
          || n.rows.contains { r in
            let samePayment =
              !r.unparsed && r.amountMinor == me.amountMinor && r.currency == me.currency && r.direction == me.direction
              && (r.last4.isEmpty || me.last4.isEmpty || r.last4 == me.last4) && abs(r.postedMs - me.postedMs) <= 10 * 60_000
            let readAs = { (x: BankTextRow) in x.templateRef == "none" ? nil : x.templateRef }
            return samePayment && ((me.bank ?? "").isEmpty || (r.bank ?? "").isEmpty || readAs(r) != readAs(me))
          }
      }
      try holds(added.filed == !waits, "filed \(added.filed), want \(!waits)")
      try holds(added.transferPartner == partner?.id, "partner \(added.transferPartner ?? "nil")")
      try holds(added.bank == me.bank, "bank")
      outcomes[added.filed ? 1 : 0] += 1
      return true
    }
    #expect(outcomes.allSatisfy { $0 > 30 }, "waited \(outcomes[0]), filed \(outcomes[1])")
  }

  // MARK: - A draft the ledger refuses

  /// Rule: when the ledger refuses a draft as invalid, too large or over a cap, the
  /// author tries the next, keeping less each time, until one is written:
  /// the read draft, then an unparsed row with the merchant, bank, card and the text's
  /// time, then without the merchant, then without bank and card and at the arrival
  /// minute (each only if it differs from those before). Every draft has the text's key,
  /// carries the archive of the row a paste replaces, and folds alone with no anomaly;
  /// every fallback waits in Review. An error that is no refusal stops at once; refusing
  /// every draft fails with the refusal.
  @Test("each refusal falls back to a smaller unparsed row; other errors stop")
  func fallbacks() async throws {
    var texts = try TextCase.all().filter { BankTextReader.read($0.arrival).reading.kept != nil }
    // Date-only texts dated two days before they arrive.
    texts.append(TextCase(name: "early-debit", sender: "DIB-SMS", text: "خصم بمبلغ 234.56 في 03-06-2026 OUTGOING DOMESTIC FUND TR رصيدك الحالى4,444.44", receivedAtMs: TextRig.t0))
    let errors = ["invalid_op", "op_too_large", "refused_cap", "enqueue", "context_offline", "not_authored"]
    let gen = zip(Gen<Int>.int(0...(texts.count - 1)), Gen<Int>.int(0...4), zip(Gen<Int>.int(0...(errors.count - 1)), Gen.bool))
    try await forAll(gen, count: 150) { (i, refusals, rest) in
      let (e, paste) = rest
      let c = texts[i]
      let error = errors[e]
      let replacing: String? = paste ? "01JC0000000000000000000009" : nil
      func run(_ ledger: RefusingSpecLedger) async -> BankTextOutcome {
        paste
          ? await BankTextAuthor(ledger: ledger).paste(c.text, atMs: c.receivedAtMs, secret: TextRig.secret, link: .notLinked, replacing: replacing)
          : await BankTextAuthor(ledger: ledger).add(c.arrival, secret: TextRig.secret, link: { .notLinked })
      }
      // Every draft, from a ledger that refuses them all.
      let everything = RefusingSpecLedger(refusing: 99)
      try holds(await run(everything) == .failed("invalid_op"), "refusing every draft")
      let drafts = await everything.attempts.map(\.draft)
      let arrival = paste ? BankTextArrival(text: c.text, sender: nil, receivedAtMs: c.receivedAtMs) : c.arrival
      guard let k = BankTextReader.read(arrival).reading.kept?.timed(arrivalMinuteMs: arrival.arrivalMinuteMs) else {
        throw SpecBreak("not kept")
      }
      let received = Instant.iso(arrival.arrivalMinuteMs)!
      let posted = k.precision == "time" && (try? parseInstantMs(k.postedAt)) != nil ? k.postedAt : received
      var want: [(merchant: String, bank: String?, last4: String, posted: String)] = []
      for v in [(k.merchant, k.bank, k.last4, posted), ("", k.bank, k.last4, posted), ("", nil, "", received)] {
        let bank = (v.1 ?? "").isEmpty ? nil : v.1
        if !want.contains(where: { $0.merchant == v.0 && $0.bank == bank && $0.last4 == v.2 && $0.posted == v.3 }) {
          want.append((v.0, bank, v.2, v.3))
        }
      }
      if drafts.first?.payload["unparsed"]?.boolValue == true { want.removeFirst() }
      try holds(drafts.count == want.count + 1, "\(drafts.count) drafts, want \(want.count + 1)")
      try holds(Set(drafts.map(\.ingestID)).count == 1, "the drafts' keys differ")
      for d in drafts { try holds(try SpecTexts.folds(d), "a draft does not fold: \(d.payload)") }
      for (d, w) in zip(drafts.dropFirst(), want) {
        let p = d.payload
        try holds(d.needsReview && p["needs_review"]?.boolValue == true && p["unparsed"]?.boolValue == true, "fallback files")
        try holds(p["tier"]?.stringValue == "none" && p["amount_minor"] == nil && p["currency"] == nil && p["direction"] == nil, "fallback keeps fields")
        try holds(p["category"] == .null && p["channel"]?.stringValue == "sms" && p["received_at"]?.stringValue == received, "fallback shape")
        try holds(p["gates"]?["template"]?.stringValue == "none" && p["gates"]?["sender"]?.stringValue == "untrusted", "fallback gates")
        try holds(p["merchant_raw"]?.stringValue == w.merchant && p["bank"]?.stringValue == w.bank, "fallback merchant/bank \(p)")
        try holds(p["last4"]?.stringValue == w.last4 && p["posted_at"]?.stringValue == w.posted, "fallback card/time \(p)")
      }
      try holds(await everything.attempts.allSatisfy { $0.archiving == replacing }, "the archive did not ride along")
      // Now the ledger refuses some, with this error.
      let ledger = RefusingSpecLedger(refusing: refusals, with: error)
      let out = await run(ledger)
      let tries = await ledger.attempts.count
      let isRefusal = BankTextAuthor.refusal(MailboxLedgerError(error))
      if refusals == 0 {
        try holds(tries == 1 && out.added?.unparsed == (drafts[0].payload["unparsed"]?.boolValue == true), "\(out)")
      } else if !isRefusal {
        try holds(tries == 1 && out == .failed(error), "\(error): \(tries) tries, \(out)")
      } else if refusals >= drafts.count {
        try holds(tries == drafts.count && out == .failed(error), "\(tries) tries, \(out)")
      } else {
        try holds(tries == refusals + 1 && out.added?.unparsed == true && out.added?.filed == false, "\(tries) tries, \(out)")
      }
      return true
    }
    #expect(["invalid_op", "op_too_large", "refused_cap"].allSatisfy { BankTextAuthor.refusal(MailboxLedgerError($0)) })
    #expect(!["enqueue", "context_offline", "not_authored"].contains { BankTextAuthor.refusal(MailboxLedgerError($0)) })
  }
}
