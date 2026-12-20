import CoreCategorize
import Foundation
import HasalaSpec
import Synchronization
import Testing

@testable import HasalaCloud

/// What Clef in the cloud sends and how it reads the answer (`CloudCategoryModel`):
///
/// - Privacy: with no built-in category allowed nothing is sent. Otherwise one POST to /v1/category
///   with only Content-Type and Hasala-Client, and a body of exactly one subject plus the built-in
///   categories allowed, in order, each with its built-in name (never the account's name for it) and
///   its hint or null. The subject loses control characters, is trimmed of spacing and BOMs, and is
///   cut to 128 scalars.
/// - Grade: the choice is suggested when it was sent and it has at least 0.60 and leads the next by
///   0.20; it auto-files when it also has 0.70 and leads by 0.40, and only if the switch is on. A
///   reply with another tag fails as other.
/// - Refusal: a 403 turns the model off for the life of the instance and its copies, recorded once;
///   once off (or recorded before it starts) nothing more is sent. 400 and 413 are refused but leave
///   it on. Availability is notEnabled with the switch off, then notEligible when off.
@Suite("Spec: Clef in the cloud")
struct CloudSpec {
  static let scalars: [Character] = ["a", "Z", "7", " ", "\t", "\n", "\u{01}", "\u{7F}", "\u{FEFF}", "م", "ط", "é", "*", "🍕"]

  struct Ask: CustomStringConvertible {
    var subject: String
    var allowed: [AllowedCategory]
    var description: String {
      "subject \(subject.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: " ")) allowed \(allowed.map { "\($0.id)=\($0.name)/\($0.hint ?? "nil")" })"
    }
  }

  nonisolated(unsafe) static let subject: Gen<String> = Gen.oneOf([
    Gen.element(of: scalars).array(max: 24).map { String($0) },
    zip(Gen.element(of: scalars).array(max: 4), Gen.int(100...200), Gen.element(of: ["مطعم ", "A", "\u{01}", " "])).map { lead, n, unit in
      String(lead) + String(repeating: unit, count: n) + "x"
    },
  ])

  /// Some of the built-ins, renamed or not, with or without a hint, among the account's own categories.
  nonisolated(unsafe) static let allowed: Gen<[AllowedCategory]> = zip(
    Gen.element(of: Array(TaxonomyV1.builtins.indices)).array(max: 6), Gen.int(0...3).array(max: 6), Gen.int(0...2)
  ).map { picks, how, customs in
    var seen: Set<String> = []
    var out: [AllowedCategory] = []
    for (i, p) in picks.enumerated() where seen.insert(TaxonomyV1.builtins[p].id).inserted {
      let b = TaxonomyV1.builtins[p]
      let h = how.isEmpty ? 0 : how[i % how.count]
      out.append(AllowedCategory(id: b.id, name: h == 1 ? "Renamed Spot \(i)" : b.name, hint: h == 2 ? nil : "hint for \(b.id)"))
    }
    for c in 0..<customs { out.insert(AllowedCategory(id: "u_custom\(c)", name: "Custom Pets \(c)", hint: nil), at: c % (out.count + 1)) }
    return out
  }

  static func cleaned(_ s: String) -> String {
    let kept = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }))
    var scalars = Array(kept.unicodeScalars)
    let trim: (Unicode.Scalar) -> Bool = { $0 == "\u{FEFF}" || $0.properties.isWhitespace }
    while let f = scalars.first, trim(f) { scalars.removeFirst() }
    while let l = scalars.last, trim(l) { scalars.removeLast() }
    return String(String.UnicodeScalarView(scalars.prefix(128)))
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("the request holds one cleaned subject and the built-in categories allowed, by their built-in names, and nothing else")
  func request() async throws {
    try await forAll(zip(Self.subject, Self.allowed).map { Ask(subject: $0, allowed: $1) }, count: 300) { a in
      let ex = StubExchange(status: 200, json: reply(choice: "unknown", ["unknown": 0.9]))
      let answer = await model(ex).suggest(subject: a.subject, allowed: a.allowed)
      let builtins = a.allowed.filter { TaxonomyV1.builtin($0.id) != nil }
      if builtins.isEmpty {
        guard ex.requests.isEmpty, answer == .unknown else { throw Wrong(description: "sent with no built-in category") }
        return true
      }
      guard ex.requests.count == 1, let r = ex.requests.first else { throw Wrong(description: "\(ex.requests.count) requests") }
      guard r.method == "POST", r.url.absoluteString == "https://assist.example.test/v1/category",
        r.headers == ["Content-Type": "application/json", "Hasala-Client": "ios/1.2.3"]
      else { throw Wrong(description: "request \(r.method) \(r.url) \(r.headers)") }
      guard let obj = try JSONSerialization.jsonObject(with: r.body) as? [String: Any], Set(obj.keys) == ["subject", "categories"],
        let subject = obj["subject"] as? String, let cats = obj["categories"] as? [[String: Any]]
      else { throw Wrong(description: "body \(String(decoding: r.body, as: UTF8.self))") }
      guard Array(subject.unicodeScalars) == Array(Self.cleaned(a.subject).unicodeScalars) else {
        throw Wrong(description: "subject \(subject.unicodeScalars.map(\.value)) want \(Self.cleaned(a.subject).unicodeScalars.map(\.value))")
      }
      guard cats.count == builtins.count else { throw Wrong(description: "\(cats.count) categories") }
      for (c, want) in zip(cats, builtins) {
        let hintOK = want.hint.map { c["hint"] as? String == $0 } ?? (c["hint"] is NSNull)
        guard Set(c.keys) == ["id", "name", "hint"], c["id"] as? String == want.id, c["name"] as? String == TaxonomyV1.builtin(want.id)!.name, hintOK
        else { throw Wrong(description: "category \(c) for \(want)") }
      }
      let text = String(decoding: r.body, as: UTF8.self)
      guard !text.contains("Renamed Spot"), !text.contains("Custom Pets"), !text.contains("u_custom") else { throw Wrong(description: "leaked \(text)") }
      return true
    }
  }

  struct Reply: CustomStringConvertible {
    var choice: String
    var hundredths: [String: Int]
    var tag: String
    var autoFile: Bool
    var description: String { "\(tag) choice \(choice) \(hundredths.sorted { $0.key < $1.key }) autoFile \(autoFile)" }
    var json: String {
      let probs = hundredths.sorted { $0.key < $1.key }.map { "\"\($0.key)\":\(Double($0.value) / 100)" }.joined(separator: ",")
      return "{\"tag\":\"\(tag)\",\"choice\":\"\(choice)\",\"probabilities\":{\(probs)}}"
    }
  }

  static let names = ["dining", "groceries", "shopping", "unknown", "u_pets"]

  nonisolated(unsafe) static let replies: Gen<Reply> = zip(
    zip(Gen.element(of: names), Gen.int(0...4)),
    zip(Gen.element(of: [55, 59, 60, 61, 65, 69, 70, 71, 75, 80, 85, 97, 100]), zip(Gen.element(of: names), Gen.int(0...70)).array(max: 3)),
    zip(Gen.element(of: ["cf-clef/1", "cf-clef/1", "cf-clef/1", "cf-clef/2"]), Gen.bool)
  ).map { c, p, t in
    var h: [String: Int] = [:]
    if c.1 != 0 { h[c.0] = p.0 }
    // The Worker's probabilities need not sum to one, so a runner-up may come close.
    for (name, v) in p.1 where name != c.0 { h[name] = v }
    return Reply(choice: c.0, hundredths: h, tag: t.0, autoFile: t.1)
  }

  @Test("a sent choice is suggested at 0.60 leading by 0.20 and auto-files at 0.70 leading by 0.40 with the switch on")
  func grade() async throws {
    try await forAll(Self.replies, count: 400) { r in
      let m = model(StubExchange(status: 200, json: r.json), autoFile: r.autoFile)
      let got = await m.suggestGraded(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed + [customCategory])
      let want: (ModelAnswer, Bool)
      if r.tag != "cf-clef/1" {
        want = (.failed(.other), false)
      } else if let p = r.hundredths[r.choice], TaxonomyV1.builtin(r.choice) != nil {
        let second = r.hundredths.filter { $0.key != r.choice }.map(\.value).max() ?? 0
        want = p >= 60 && p - second >= 20 ? (.category(r.choice), r.autoFile && p >= 70 && p - second >= 40) : (.unknown, false)
      } else {
        want = (.unknown, false)
      }
      guard got.answer == want.0, got.autoFile == want.1 else { throw Wrong(description: "got \(got) want \(want)") }
      guard await m.suggest(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed) == want.0 else { throw Wrong(description: "suggest differs") }
      return true
    }
  }

  /// One step: a call to a model (an existing one, a copy, or a new instance), with the switch on or off.
  struct Step: CustomStringConvertible {
    enum Which { case same, copy, fresh }
    var which: Which
    var enabled: Bool
    var status: Int
    var description: String { "\(which) \(enabled ? "on" : "off") \(status)" }
  }

  nonisolated(unsafe) static let steps: Gen<[Step]> = zip(
    Gen.element(of: [Step.Which.same, .same, .copy, .fresh]), Gen.int(0...5), Gen.element(of: [200, 400, 403, 413, 429, 503, 502, 500])
  ).map { Step(which: $0, enabled: $1 != 0, status: $2) }.array(max: 8)

  @Test("a 403 turns the model off for the instance and its copies, recorded once; 400 and 413 leave it on")
  func refusal() async throws {
    try await forAll(zip(Self.steps, Gen.bool), count: 300) { steps, recordedBefore in
      let stored = Mutex(recordedBefore)
      let writes = Mutex(0)
      let enabled = Atomic<Bool>(true)
      let record = CloudRefusalRecord(
        isRecorded: { stored.withLock { $0 } },
        record: {
          stored.withLock { $0 = true }
          writes.withLock { $0 += 1 }
        })
      var sent = 0
      var current: CloudCategoryModel? = nil
      var off = recordedBefore
      var wantWrites = 0
      let ex = StubExchange(.response(CloudResponse(status: 200, body: Data(reply(choice: "dining", ["dining": 0.97]).utf8))))
      let exchange = ByStatus(inner: ex)
      func make() -> CloudCategoryModel {
        CloudCategoryModel(
          baseURL: base, clientVersion: "1.2.3", isEnabled: { enabled.load(ordering: .relaxed) }, isAutoFileEnabled: { true }, exchange: exchange,
          refusal: record, pause: {}, onScreen: { true })
      }
      for s in steps {
        enabled.store(s.enabled, ordering: .relaxed)
        exchange.status.withLock { $0 = s.status }
        switch s.which {
        case .same where current != nil: break
        case .copy where current != nil: current = current.map { $0 }
        default:
          current = make()
          off = stored.withLock { $0 }
        }
        let m = current!
        let wantAvailability: ModelAvailability = !s.enabled ? .notEnabled : off ? .notEligible : .available
        guard m.availability() == wantAvailability else { throw Wrong(description: "availability \(m.availability()) want \(wantAvailability)") }
        let got = await m.suggestGraded(subject: "CAFE EXAMPLE JBR", allowed: builtinAllowed)
        let want: ModelAnswer
        if off {
          want = .failed(.refused)
        } else if !s.enabled {
          want = .failed(.notEnabled)
        } else {
          sent += 1
          switch s.status {
          case 200: want = .category("dining")
          case 403:
            wantWrites += 1
            off = true
            want = .failed(.refused)
          case 400, 413: want = .failed(.refused)
          case 429: want = .failed(.rateLimited)
          case 503: want = .failed(.busy)
          case 502: want = .failed(.decoding)
          default: want = .failed(.other)
          }
        }
        guard got.answer == want, got.autoFile == (want == .category("dining")) else { throw Wrong(description: "\(s): \(got) want \(want)") }
        guard ex.requests.count == sent else { throw Wrong(description: "\(s): \(ex.requests.count) requests want \(sent)") }
      }
      // Only one instance is live at a time and an instance that is off sends nothing, so each 403 sent is
      // the first that instance saw, and is written once.
      guard writes.withLock({ $0 }) == wantWrites, wantWrites <= 1 else {
        throw Wrong(description: "\(writes.withLock { $0 }) writes, want \(wantWrites)")
      }
      return true
    }
  }
}

/// Answers each request with the status set for the step, logging it through the inner stub.
final class ByStatus: CloudHTTPExchange {
  let status = Mutex(200)
  let inner: StubExchange
  init(inner: StubExchange) { self.inner = inner }
  func send(_ request: CloudRequest) async throws(CloudExchangeError) -> CloudResponse {
    let r = try await inner.send(request)
    let code = status.withLock { $0 }
    return code == 200 ? r : CloudResponse(status: code, body: Data("{\"error\":\"x\"}".utf8))
  }
}
