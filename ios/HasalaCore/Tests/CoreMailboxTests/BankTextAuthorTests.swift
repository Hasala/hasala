import CoreCategorize
import CoreDomain
import CoreExtract
import CoreJSON
import CoreMailbox
import CorePrimitives
import CoreReplay
import CoreTemplate
import CoreTestSupport
import CoreTime
import CoreWire
import Foundation
import Synchronization
import Testing

@testable import CoreMailbox

@Suite("bank texts: the runtime ledger's mail rows")
struct BankTextFilingTests {
  @Test("the ledger's mail rows are the live, parsed mailbox rows that are no text, in the window")
  func ledgerMailRows() async throws {
    let rig = try TextRig()
    let text = try #require(await rig.add(try TextCase.named("dib-purchase-credit-card")).added)
    let mail = JSONObject([
      ("amount_minor", .string("4200")), ("currency", .string("AED")), ("direction", .string("debit")),
      ("posted_at", .string("2026-06-05T07:00:00.000Z")), ("posted_precision", .string("time")),
      ("merchant_raw", .string("SYNTHETIC SHOP")), ("last4", .string("")), ("category", .null), ("needs_review", .bool(false)),
      ("tier", .string("template")), ("entry_method", .string("mailbox")), ("bank", .string("dib")),
      ("gates", .object(JSONObject([("ar", .string("pass")), ("sender", .string("trusted")), ("template", .string("none")), ("forwarded", .bool(false))]))),
      ("provenance", .object(JSONObject([("provider", .string("gmail")), ("grant_id", .string("g1")), ("message_id", .string("m1"))]))),
    ])
    let manual = JSONObject([
      ("amount_minor", .string("4200")), ("currency", .string("AED")), ("direction", .string("debit")),
      ("posted_at", .string("2026-06-05T07:00:00.000Z")), ("merchant_raw", .string("SYNTHETIC SHOP")), ("last4", .string("")),
      ("category", .null), ("needs_review", .bool(false)), ("entry_method", .string("manual")),
    ])
    try await rig.ledger.author { a throws(AuthorError) in
      _ = try a.ingest(payload: mail, ingestID: String(repeating: "a", count: 64))
      _ = try a.ingest(payload: manual, ingestID: String(repeating: "b", count: 64))
    }
    let posted = try parseInstantMs("2026-06-05T07:00:00.000Z")
    let rows = await rig.ledger.mailRows(postedFromMs: posted - 86_400_000, toMs: posted + 86_400_000)
    #expect(rows == [TextTwinMail(bank: "dib", last4: "", amountMinor: 4200, currency: "AED", direction: "debit", postedMs: posted)])
    #expect(await rig.ledger.mailRows(postedFromMs: posted + 1, toMs: posted + 86_400_000)?.isEmpty == true)
    #expect(try rig.row(text.txnID)?.isText == true)
  }
}

@Suite("bank texts: the transfer pair")
struct BankTextTransferPairTests {
  static func ownTransfer(_ amount: String) -> String {
    "تحويل بين حساباتك بمبلغ AED \(amount) من حساب 001-000-123XXXX-01 الي حساب 001-000-456XXXX-01 في 05-06-2026 MB Fund Transfer رصيد حساب الخصم هو AED 9,876.54 وحساب الايداع هو AED 8,765.43"
  }

  static func debit(_ amount: String) -> String { "خصم بمبلغ \(amount) في 05-06-2026 OUTGOING DOMESTIC FUND TR رصيدك الحالى4,444.44" }

  @Test("an archived text row is no transfer partner; textRows lists only live text rows")
  func archivedIsNoPartner() async throws {
    let rig = try TextRig()
    let alert = try #require(
      await rig.add(TextCase(name: "a", sender: "DIB-SMS", text: Self.debit("234.56"), receivedAtMs: TextRig.t0)).added)
    #expect(try rig.observer.reader.textRows(postedFromMs: TextRig.t0 - 3_600_000, toMs: TextRig.t0 + 3_600_000).map(\.id) == [alert.txnID])
    try await rig.ledger.author { a throws(AuthorError) in a.annotate(txnID: alert.txnID, set: [("archived", "user")]) }
    #expect(try rig.observer.reader.textRows(postedFromMs: TextRig.t0 - 3_600_000, toMs: TextRig.t0 + 3_600_000).isEmpty)
    #expect(try rig.observer.reader.textRowSpan()?.count == 1)
    let notice = try #require(
      await rig.add(TextCase(name: "b", sender: "DIB-SMS", text: Self.ownTransfer("234.56"), receivedAtMs: TextRig.t0 + 600_000)).added)
    #expect(notice.transferPartner == nil)
    #expect(try rig.fold().anomalies.isEmpty)
  }

}

@Suite("bank texts: the unparsed text row, paste and categorization")
struct BankTextRowTests {

  @Test("a paste that replaces an unparsed text row archives it in the same blob, and the fold accepts it")
  func pasteReplaces() async throws {
    let rig = try TextRig()
    let unread = try #require(await rig.add(try TextCase.named("dib-arabic-no-amount")).added)
    let pasted = try #require(
      await rig.author.paste(
        try TextCase.named("dib-purchase-credit-card").text, atMs: TextRig.t0 + 3_600_000, secret: TextRig.secret, link: .unknownUnanswered,
        replacing: unread.txnID
      ).added)
    #expect(!pasted.filed)
    let ops = try rig.pendingOps()
    let annotate = try #require(ops.last)
    #expect(annotate.type == .txnAnnotated && annotate.payload["txn_id"]?.stringValue == unread.txnID)
    #expect(annotate.payload["set"]?["archived"]?.stringValue == "user")
    let rows = try rig.store.pendingOps()
    #expect(Set(rows.suffix(2).map(\.enqueuedAt)).count == 1 && rows.suffix(2).first?.opType == "txn_ingested")
    let s = try rig.fold()
    #expect(s.anomalies.isEmpty && s.txns[unread.txnID]?.annotation("archived") == "user")
    let p = try rig.payload(pasted.txnID)
    #expect(p["received_at"]?.stringValue == "2026-06-05T09:00:00.000Z")
  }

  @Test("only rows read by the SMS purchase template may leave the device under Cloud suggestions")
  func cloudSuggestions() async throws {
    let rig = try TextRig()
    var ids: [String: String] = [:]
    for name in [
      "dib-purchase-credit-card", "dib-own-transfer", "dib-salary", "dib-credit-transfer", "dib-refund", "dib-reversal", "dib-card-payment",
      "dib-debit", "dib-english-purchase", "dib-arabic-no-amount",
    ] {
      ids[name] = try #require(await rig.add(try TextCase.named(name)).added?.txnID, "\(name)")
    }
    let rows = Dictionary(uniqueKeysWithValues: try rig.observer.reader.sweepRows().map { ($0.id, $0) })
    for (name, id) in ids {
      let r = try #require(rows[id], "\(name)")
      #expect(r.text, "\(name)")
      #expect(ModelSuggestionSweep.mayLeaveDevice(r) == (name == "dib-purchase-credit-card"), "\(name)")
      #expect(!ModelSuggestionSweep.mayStayOnDevice(r), "\(name)")
    }
  }

  @Test("learned layouts train on bank senders and on texts with no sender, keyed sms:<sender> or sms:, only when a row is authored, and live only in the author's memory")
  func layouts() async throws {
    let rig = try TextRig()
    _ = await rig.add(try TextCase.named("person-sent-money"))
    #expect(await rig.author.layouts == LearnedLayouts())
    _ = await rig.add(try TextCase.named("dib-english-purchase"), link: .linked)
    #expect(await rig.author.layouts == LearnedLayouts())
    _ = await rig.add(try TextCase.named("dib-otp-purchase"))
    #expect(await rig.author.layouts == LearnedLayouts())
    _ = await rig.add(try TextCase.named("dib-english-purchase"))
    #expect(await rig.author.layouts.senders.keys.sorted() == ["sms:dib-sms"])
    _ = await rig.add(try TextCase.named("dib-english-purchase-no-sender"))
    #expect(await rig.author.layouts.senders.keys.sorted() == ["sms:", "sms:dib-sms"])
    let next = BankTextAuthor(ledger: rig.ledger)
    #expect(await next.layouts == LearnedLayouts())
    _ = try #require(await next.add(try TextCase.named("dib-english-purchase").arrival, secret: TextRig.secret, link: { .notLinked }).added)
    #expect(await next.layouts.senders.keys.sorted() == ["sms:dib-sms"])
  }
}

@Suite("bank texts: no text in an op")
struct BankTextNoTextInOpTests {
  static func strings(_ v: JSONValue, _ out: inout [String]) {
    switch v {
    case .string(let s): out.append(s)
    case .array(let a): for x in a { strings(x, &out) }
    case .object(let o): for m in o.members where m.key != "bank" { strings(m.value, &out) }
    default: break
    }
  }

  static func pieces(_ text: String) -> [String] {
    var out: [String] = []
    for line in text.split(separator: "\n") {
      out.append(String(line))
      var current = ""
      for ch in line {
        current.append(ch)
        if ".!?؟،؛".contains(ch) {
          out.append(current.trimmingCharacters(in: .whitespaces))
          current = ""
        }
      }
      if !current.isEmpty { out.append(current.trimmingCharacters(in: .whitespaces)) }
    }
    return out.filter { $0.utf8.count >= 12 }
  }

  @Test("no op holds the body, a sentence or line of it, the sender or the secret")
  func scan() async throws {
    var checked = 0
    for c in try TextCase.all() {
      let rig = try TextRig()
      _ = await rig.add(c)
      _ = await rig.author.paste(c.text, atMs: c.receivedAtMs, secret: TextRig.secret, link: .notLinked)
      for op in try rig.ingests() {
        checked += 1
        let json = String(decoding: try OpCodec.encodeBlobOps([op]), as: UTF8.self)
        #expect(!json.contains(Hex.encode(TextRig.secret)) && !json.contains(Base64.encode(TextRig.secret)), "\(c.name)")
        var values: [String] = []
        Self.strings(op.payload, &values)
        let body = BankTextReader.normalized(c.text)
        let merchant = op.payload["merchant_raw"]?.stringValue ?? ""
        let template = op.payload["gates"]?["template"]?.stringValue
        for v in values {
          #expect(v != body || body.utf8.count < 12, "\(c.name): the whole body is in an op")
          if let s = c.sender, !s.isEmpty, v != template { #expect(!v.localizedCaseInsensitiveContains(s), "\(c.name): the sender is in an op") }
          for piece in Self.pieces(body) where v.contains(piece) {
            #expect(v == merchant && merchant.contains(piece), "\(c.name): a line of the text is in an op")
          }
        }
        if c.sender == nil || c.sender?.first == "+" || c.sender == "SAMPLEINFO",
          op.payload["gates"]?["template"]?.stringValue == "none"
        {
          #expect(merchant.split(separator: " ").count <= TextGate.merchantWordLimit && merchant.utf8.count <= TextGate.merchantByteLimit, "\(c.name)")
        }
      }
    }
    #expect(checked > 60)
  }

  @Test("a person's text keeps a merchant only from a card-purchase label, at most 4 words and 40 bytes; a transfer's payee is not kept")
  func personMerchant() throws {
    func merchant(_ name: String) throws -> String? {
      let (r, _) = BankTextReader.read(try TextCase.named(name).arrival)
      return r.kept.map { $0.fields?.merchant ?? $0.merchant }
    }
    #expect(try merchant("person-card-purchase") == "SYNTHETIC BAKERY DOWNTOWN DUBAI")
    #expect(try merchant("person-sent-money") == "")
    #expect(try merchant("no-sender-transfer-to-payee") == "")
    #expect(try merchant("no-sender-transfer-no-currency") == "")
    #expect(TextGate.limited("ABCDEFGHIJ ABCDEFGHIJ ABCDEFGHIJ ABCDEFGHIJ") == "ABCDEFGHIJ ABCDEFGHIJ ABCDEFGHIJ")
    #expect(TextGate.limited(String(repeating: "م", count: 30)).utf8.count <= 40)
    #expect(try merchant("dib-english-purchase") == "SYNTHETIC SHOP")
  }
}

@Suite("bank texts: the authored op is the fold golden's op")
struct BankTextGoldenOpTests {
  static func golden(_ caseName: String, _ opID: String) throws -> JSONValue {
    let doc = try TextGolden.json("swift/fold-v4-sms-texts.json")
    let c = try #require(doc["cases"]?.arrayValue?.first { $0["name"]?.stringValue == caseName })
    let ops = (c["log"]?.arrayValue ?? []).flatMap { $0["ops"]?.arrayValue ?? [] }
    let op = try #require(ops.first { $0["op_id"]?.stringValue == opID })
    return try #require(op["payload"]).sortingKeysByUTF8()
  }

  @Test("every text row in conformance/swift/fold-v4-sms-texts.json is what the author writes for its synthetic text")
  func sameOps() async throws {
    let rig = try TextRig()
    let filed = try #require(await rig.add(try TextCase.named("dib-purchase-credit-card")).added)
    #expect(JSONValue.object(try rig.payload(filed.txnID)).sortingKeysByUTF8() == (try Self.golden("sms-template-row", "op-sms-1")))

    let other = try TextRig()
    let unread = try #require(await other.add(try TextCase.named("dib-arabic-no-amount")).added)
    #expect(JSONValue.object(try other.payload(unread.txnID)).sortingKeysByUTF8() == (try Self.golden("sms-unparsed-pasted-over", "op-sms-1")))
    let pasted = try #require(
      await other.author.paste(
        try TextCase.named("dib-purchase-credit-card").text, atMs: TextRig.t0 + 3_600_000, secret: TextRig.secret,
        link: .unknownUnanswered, replacing: unread.txnID
      ).added)
    #expect(JSONValue.object(try other.payload(pasted.txnID)).sortingKeysByUTF8() == (try Self.golden("sms-unparsed-pasted-over", "op-sms-2")))
    let reader = try #require(await other.add(try TextCase.named("dib-english-purchase-no-sender")).added)
    #expect(JSONValue.object(try other.payload(reader.txnID)).sortingKeysByUTF8() == (try Self.golden("sms-reader-repeat-no-bank", "op-sms-1")))

    let pair = try TextRig()
    let alert = try #require(
      await pair.add(TextCase(name: "a", sender: "DIB-SMS", text: BankTextTransferPairTests.debit("234.56"), receivedAtMs: TextRig.t0)).added)
    let notice = try #require(
      await pair.add(
        TextCase(name: "b", sender: "DIB-SMS", text: BankTextTransferPairTests.ownTransfer("234.56"), receivedAtMs: TextRig.t0 + 600_000)
      ).added)
    #expect(notice.transferPartner == alert.txnID)
    #expect(JSONValue.object(try pair.payload(alert.txnID)).sortingKeysByUTF8() == (try Self.golden("sms-transfer-pair-kept", "op-sms-1")))
    #expect(JSONValue.object(try pair.payload(notice.txnID)).sortingKeysByUTF8() == (try Self.golden("sms-transfer-pair-kept", "op-sms-2")))
  }
}

@Suite("bank texts: while the account's writers are held")
struct BankTextHoldTests {
  final class Opened: Sendable {
    private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

    func open() {
      let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
        s.open = true
        defer { s.waiters = [] }
        return s.waiters
      }
      for w in waiters { w.resume() }
    }

    func wait() async {
      await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
        let now = state.withLock { s -> Bool in
          if !s.open { s.waiters.append(k) }
          return s.open
        }
        if now { k.resume() }
      }
    }

    var isOpen: Bool { state.withLock { $0.open } }
  }

  @Test("a held ledger writes no text, automation or paste, until the hold is released")
  func aHeldLedgerWritesNoText() async throws {
    let rig = try TextRig()
    let c = try TextCase.named("dib-purchase-credit-card")
    await rig.ledger.textWrites.hold()
    #expect(await rig.add(c) == .failed("serial"))
    #expect(await rig.author.paste(c.text, atMs: TextRig.t0, secret: TextRig.secret, link: .notLinked) == .failed("serial"))
    #expect(try rig.store.pendingCount() == 0)
    rig.ledger.textWrites.releaseHold()
    #expect(await rig.add(c).added != nil)
    #expect(try rig.ingests().count == 1)
  }

  @Test("a hold waits for a text already being written, and one queued behind it is refused")
  func aHoldWaitsForTheTextInFlight() async throws {
    let rig = try TextRig()
    let c = try TextCase.named("dib-purchase-credit-card")
    let entered = Opened()
    let finish = Opened()
    let writing = Task {
      await rig.author.add(
        c.arrival, secret: TextRig.secret,
        link: {
          entered.open()
          await finish.wait()
          return .notLinked
        })
    }
    await entered.wait()
    let held = Opened()
    let holding = Task {
      await rig.ledger.textWrites.hold()
      held.open()
    }
    let queued = Task { await rig.add(c) }
    try await Task.sleep(for: .milliseconds(100))
    #expect(!held.isOpen)
    finish.open()
    await holding.value
    #expect(try rig.ingests().count == 1)
    #expect(await writing.value.added != nil)
    #expect(await queued.value == .failed("serial"))
    #expect(try rig.ingests().count == 1)
  }
}
