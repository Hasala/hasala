import CoreJSON
import CoreMail
import CoreMailbox
import CoreTemplate
import CoreTestSupport
import Foundation
import Testing

/// The filing gate, checked over every combination of the facts a parsed message carries:
/// a card files itself only when its fields were read, the sender passed authentication
/// as a trusted bank, it was not forwarded, Gmail did not call it spam (and said so), its
/// recipient is this mailbox or cannot be checked (but is known), any heuristic reader was
/// confident, and nothing holds it. Everything else is a draft waiting in Review, with the
/// same amount and gates it would have filed with.
@Suite struct FinalizeGateSpec {
  @Test func aCardFilesItselfOnlyWhenEveryGatePasses() throws {
    let templates = BundledTemplates.load(channel: .mail).templates
    let m = SyntheticMail.dibCard(id: "g1", dateMs: Rig.t0)
    guard case .mail(let base) = MessageDisposer.parse(
      raw: m.raw, messageID: m.id, internalDateMs: m.internalDateMs, topLevelFrom: m.from, templates: templates,
      bankDomains: ["dib.ae"], trusted: ["dib.ae"], provider: .gmail, linkedAddress: SyntheticMail.defaultTo, spam: false,
      analyze: AuthResults.analyze)
    else { throw SpecFailure("the base card did not parse") }
    let fields = try #require(base.fields)
    var checked = 0
    for ar in ["pass", "fail", "not_topmost"] {
      for trusted in [true, false] {
        for forwarded in [false, true] {
          for spam in [false, true, nil] as [Bool?] {
            for recipient in [.confirmed, .unconfirmed, .mismatch, nil] as [RecipientCheck?] {
              for reader in [nil, "generic"] as [String?] {
                for confident in [nil, false, true] as [Bool?] {
                  for held in [nil, false, true] as [Bool?] {
                    for read in [true, false] {
                      var p = base
                      p.gates.ar = ar
                      p.gates.senderTrusted = trusted
                      p.gates.forwarded = forwarded
                      p.gates.reader = reader
                      p.spam = spam
                      p.recipient = recipient
                      p.readerConfident = confident
                      p.held = held
                      p.fields = read ? fields : nil
                      let files =
                        read && ar == "pass" && trusted && !forwarded && spam == false
                        && (recipient == .confirmed || recipient == .unconfirmed)
                        && (reader == nil || confident == true) && held != true
                      let d = MessageDisposer.finalize(p, provider: .gmail, grantID: "g", categorizer: NoCategorizer())
                      let facts = "ar \(ar) trusted \(trusted) fwd \(forwarded) spam \(String(describing: spam)) to \(String(describing: recipient)) reader \(reader ?? "-") confident \(String(describing: confident)) held \(String(describing: held)) read \(read)"
                      guard d.needsReview == !files, d.payload["needs_review"] == .bool(!files) else {
                        throw SpecFailure("\(facts): needsReview \(d.needsReview), want \(!files)")
                      }
                      let wantAmount: JSONValue? = read ? .string(String(fields.amountMinor)) : nil
                      guard d.payload["unparsed"] == .bool(!read), d.payload["amount_minor"] == wantAmount
                      else { throw SpecFailure("\(facts): wrong shape \(d.payload.canonical)") }
                      let gates = d.payload["gates"]
                      let wantReader: JSONValue? = reader.map { .string($0) }
                      guard gates?["ar"] == .string(ar), gates?["sender"] == .string(trusted ? "trusted" : "untrusted"),
                        gates?["forwarded"] == .bool(forwarded), gates?["reader"] == wantReader
                      else { throw SpecFailure("\(facts): gates \(String(describing: gates))") }
                      if read, d.payload["tier"] != .string(reader == nil ? "template" : "heuristic") {
                        throw SpecFailure("\(facts): tier \(String(describing: d.payload["tier"]))")
                      }
                      guard d.messageID == "g1", d.payload["provenance"]?["message_id"] == .string("g1") else {
                        throw SpecFailure("\(facts): provenance \(d.payload.canonical)")
                      }
                      checked += 1
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    #expect(checked == 3 * 2 * 2 * 3 * 4 * 2 * 3 * 3 * 2)
  }
}
