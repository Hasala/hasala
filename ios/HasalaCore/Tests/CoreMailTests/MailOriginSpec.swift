import HasalaSpec
import Testing

@testable import CoreMail

/// Bank-origin verification of a mail, stated once as a model and checked over generated
/// header blocks.
///
/// Gmail: the mail is trusted iff
///   - among the Authentication-Results fields exactly one is stamped `mx.google.com`, and it
///     is the topmost Authentication-Results field (else `no_ar` / `multiple_ar` / `not_topmost`),
///   - the message has exactly one From, and that A-R holds a `dkim=pass` whose signing domain
///     (header.d, or the domain of header.i when there is no header.d) is a plain LDH name with a
///     dot that equals the From domain, is a parent of it, or is a child of it,
///   - and every `dmarc` result in it names that same From domain in header.from.
///   The verified domain is that dkim domain; the signature its header.b.
/// Outlook (EOP): trusted iff exactly one A-R is in Microsoft form (no authserv-id) and it is
///   topmost, exactly one AuthAs header says Anonymous and exactly one AuthSource ends in
///   `.prod.outlook.com` (else `no_eop`), it has exactly one compauth=pass and one dmarc=pass,
///   and the dmarc header.from is the one From's domain.
/// An unreadable A-R value is `parse_error` before anything else is looked at.
///
/// Every tampering the generator can make (a wrong or look-alike domain, a missing or failed
/// result, a second or foreign A-R above the real one, a missing or doubled From, a spoofed A-R
/// in the body) must land where the model says.
@Suite("Mail origin spec")
struct MailOriginSpec {
  // MARK: generated header blocks

  static let domains = [
    "bank.example", "mail.bank.example", "Bank.Example", "ank.example", "esp.example", "bank.example.evil.example",
    "notbank.example", "example", "bank..example", "-bank.example", "localhost",
  ]

  enum Method {
    case dkim(result: String, d: String?, i: String?, b: String?)
    case spf(result: String, mailfrom: String)
    case dmarc(result: String, from: String?)
    case compauth(result: String)
    case junk
  }

  struct AR {
    /// nil: Microsoft form, no authserv-id.
    var authserv: String?
    var methods: [Method]
  }

  enum Line {
    case ar(AR)
    case from(display: Int, domain: String)
    case authAs(String)
    case authSource(String)
    case other(String)
  }

  struct Block: CustomStringConvertible {
    var lines: [Line]
    var eol: String
    var fold: Bool
    var comments: Bool
    var upperNames: Bool
    var bodySpoof: Bool
    var description: String { render(self).debugDescription }
  }

  static let results = ["pass", "pass", "pass", "PASS", "fail", "neutral", "none"]

  nonisolated(unsafe) static let method: Gen<Method> = .oneOf([
    zip(.element(of: results), Gen.element(of: domains).optional(), Gen.element(of: domains).optional()).flatMap { r, d, i in
      Gen.element(of: ["c3ludGhl", "YmFua3Np", ""]).optional().map { Method.dkim(result: r, d: d, i: i, b: $0) }
    },
    zip(.element(of: results), .element(of: domains)).map { Method.spf(result: $0, mailfrom: $1) },
    zip(.element(of: results), Gen.element(of: domains).optional()).map { Method.dmarc(result: $0, from: $1) },
    Gen.element(of: results).map { Method.compauth(result: $0) },
    .always(.junk),
  ])

  static let authservs: [String?] = [
    "mx.google.com", "mx.google.com", "MX.GOOGLE.COM", "\"mx.google.com\"", nil, nil,
    "attacker.test", "mx.google.com:25", "some-forwarder.test",
  ]

  nonisolated(unsafe) static let ar: Gen<AR> = zip(.element(of: authservs), method.array(max: 5)).map { AR(authserv: $0, methods: $1) }

  nonisolated(unsafe) static let line: Gen<Line> = .oneOf([
    ar.map(Line.ar),
    ar.map(Line.ar),
    zip(Gen.int(0...2), .element(of: domains)).map { Line.from(display: $0, domain: $1) },
    zip(Gen.int(0...2), .element(of: domains)).map { Line.from(display: $0, domain: $1) },
    Gen.element(of: ["Anonymous", " anonymous ", "Internal"]).map(Line.authAs),
    Gen.element(of: ["AM0PR01MB0001.eurprd01.prod.outlook.com", "evil.example", "x.prod.outlook.com.evil.example"])
      .map(Line.authSource),
    Gen.element(of: ["Subject: Transaction alert", "X-Pad: hello", "ARC-Authentication-Results: i=1; mx.google.com; dkim=pass header.d=bank.example"])
      .map(Line.other),
  ])

  /// Biased toward blocks that nearly pass: a real Gmail or EOP stamp and a From are put first
  /// often, so tampering one piece is what the generator usually tries.
  nonisolated(unsafe) static let block: Gen<Block> = zip(
    Gen.int(0...4),
    line.array(max: 7),
    zip(Gen.element(of: ["\r\n", "\n", "\r"]), Gen.bool, Gen.bool)
  ).flatMap { prefix, rest, style in
    zip(Gen.bool, Gen.bool, Gen.element(of: domains.prefix(3).map { $0 })).map { upper, spoof, dom in
      var lines: [Line] = []
      switch prefix {
      case 1:
        lines = [.ar(AR(authserv: "mx.google.com", methods: [.dkim(result: "pass", d: nil, i: dom, b: "c3ludGhl")])), .from(display: 1, domain: "bank.example")]
      case 2:
        lines = [
          .ar(AR(authserv: nil, methods: [.spf(result: "pass", mailfrom: dom), .dmarc(result: "pass", from: dom), .compauth(result: "pass")])),
          .authAs("Anonymous"), .authSource("AM0PR01MB0001.eurprd01.prod.outlook.com"), .from(display: 0, domain: "bank.example"),
        ]
      case 3:
        // An aligned DKIM pass beside a dmarc result whose header.from may name another domain.
        lines = [
          .ar(AR(authserv: "mx.google.com", methods: [.dkim(result: "pass", d: "bank.example", i: nil, b: "c3ludGhl"), .dmarc(result: "pass", from: dom)])),
          .from(display: 1, domain: "bank.example"),
        ]
      default: break
      }
      return Block(lines: lines + rest, eol: style.0, fold: style.1, comments: style.2, upperNames: upper, bodySpoof: spoof)
    }
  }

  static func render(_ b: Block) -> String {
    func name(_ n: String) -> String { b.upperNames ? n.uppercased() : n }
    func methodText(_ m: Method) -> String {
      let note = b.comments ? " (2048-bit key; note (nested))" : ""
      switch m {
      case .dkim(let r, let d, let i, let sig):
        var s = "dkim=\(r)\(note)"
        if let i { s += " header.i=@\(i)" }
        if let d { s += " header.d=\(d)" }
        if let sig { s += " header.s=s1 header.b=\(sig)" }
        return s
      case .spf(let r, let mf): return "spf=\(r) smtp.mailfrom=alerts@\(mf)"
      case .dmarc(let r, let f): return "dmarc=\(r)\(note) action=none" + (f.map { " header.from=\($0)" } ?? "")
      case .compauth(let r): return "compauth=\(r) reason=100"
      case .junk: return "garbage"
      }
    }
    var out: [String] = []
    for l in b.lines {
      switch l {
      case .ar(let ar):
        let segs = (ar.authserv.map { [$0] } ?? []) + ar.methods.map(methodText)
        let sep = b.fold ? ";" + b.eol + "\t" : "; "
        out.append(name("Authentication-Results") + ": " + segs.joined(separator: sep))
      case .from(let display, let d):
        out.append(name("From") + ": " + ["alerts@\(d)", "Bank <alerts@\(d)>", "\"B, Alice\" <alerts@\(d)>"][display])
      case .authAs(let v): out.append("X-MS-Exchange-Organization-AuthAs: " + v)
      case .authSource(let v): out.append("X-MS-Exchange-Organization-AuthSource: " + v)
      case .other(let s): out.append(s)
      }
    }
    var raw = out.joined(separator: b.eol) + b.eol + b.eol
    if b.bodySpoof { raw += "Authentication-Results: mx.google.com; dkim=pass header.d=bank.example" + b.eol }
    return raw
  }

  // MARK: the model

  static func ldh(_ raw: String?) -> String {
    guard var v = raw else { return "" }
    if let at = v.lastIndex(of: "@") { v = String(v[v.index(after: at)...]) }
    v = v.lowercased()
    let labels = v.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2 else { return "" }
    for l in labels {
      guard let f = l.first, let e = l.last, l.count <= 63, f.isASCII, f.isLetter || f.isNumber, e.isLetter || e.isNumber,
        l.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
      else { return "" }
    }
    return v
  }

  static func aligned(_ d: String, _ f: String) -> Bool {
    if d.isEmpty || f.isEmpty { return false }
    return d == f || f.hasSuffix("." + d) || (f.contains(".") && d.hasSuffix("." + f))
  }

  /// How the parser sees an A-R: a Microsoft-form value is one whose first token holds `=`;
  /// otherwise the first token is the authserv-id (so a junk or missing first method of a
  /// would-be Microsoft value becomes its authserv-id).
  static func effective(_ a: AR) -> AR {
    if a.authserv != nil { return a }
    guard let first = a.methods.first else { return AR(authserv: "", methods: []) }
    if case .junk = first { return AR(authserv: "garbage", methods: Array(a.methods.dropFirst())) }
    return a
  }

  static func isGmail(_ a: AR) -> Bool {
    guard let s = a.authserv else { return false }
    return s.replacingOccurrences(of: "\"", with: "").lowercased() == "mx.google.com"
  }

  static func readable(_ a: AR) -> Bool { !a.methods.contains { if case .junk = $0 { true } else { false } } }

  static func fromDomain(_ b: Block) -> String? {
    let froms = b.lines.compactMap { if case .from(_, let d) = $0 { d } else { nil } }
    guard froms.count == 1 else { return nil }
    return froms[0].lowercased()
  }

  static func gmailModel(_ b: Block) -> AuthResults.Analysis {
    func no(_ r: AuthResults.Reason) -> AuthResults.Analysis { .init(verdict: .init(trusted: false, reason: r), domain: nil) }
    let ars = b.lines.compactMap { if case .ar(let a) = $0 { effective(a) } else { nil } }
    if ars.isEmpty { return no(.noAR) }
    if !ars.allSatisfy(readable) { return no(.parseError) }
    let gmail = ars.indices.filter { isGmail(ars[$0]) }
    if gmail.isEmpty { return no(.noAR) }
    if gmail.count > 1 { return no(.multipleAR) }
    if gmail[0] != 0 { return no(.notTopmost) }
    let from = fromDomain(b) ?? ""
    for m in ars[0].methods {
      if case .dmarc(_, let f) = m, ldh(f) != from { return no(.fail) }
    }
    for m in ars[0].methods {
      guard case .dkim(let r, let d, let i, let sig) = m, r.lowercased() == "pass" else { continue }
      let dom = d != nil ? ldh(d) : ldh(i)
      if aligned(dom, from) {
        return .init(verdict: .init(trusted: true, reason: .pass), domain: dom, signature: sig?.isEmpty == false ? sig : nil)
      }
    }
    return no(.fail)
  }

  static func outlookModel(_ b: Block) -> AuthResults.Analysis {
    func no(_ r: AuthResults.Reason) -> AuthResults.Analysis { .init(verdict: .init(trusted: false, reason: r), domain: nil) }
    let ars = b.lines.compactMap { if case .ar(let a) = $0 { effective(a) } else { nil } }
    if !ars.allSatisfy(readable) { return no(.parseError) }
    let ms = ars.indices.filter { ars[$0].authserv == nil }
    if ms.isEmpty { return no(.noAR) }
    if ms.count > 1 { return no(.multipleAR) }
    if ms[0] != 0 { return no(.notTopmost) }
    let authAs = b.lines.compactMap { if case .authAs(let v) = $0 { v } else { nil } }
    let authSource = b.lines.compactMap { if case .authSource(let v) = $0 { v } else { nil } }
    guard authAs.count == 1, authAs[0].trimmingCharacters(in: .whitespaces).lowercased() == "anonymous",
      authSource.count == 1, authSource[0].lowercased().hasSuffix(".prod.outlook.com")
    else { return no(.noEOP) }
    let ms0 = ars[0].methods
    let compauth = ms0.compactMap { if case .compauth(let r) = $0 { r } else { nil } }
    let dmarc = ms0.compactMap { if case .dmarc(let r, let f) = $0 { (r, f) } else { nil } }
    guard compauth.count == 1, compauth[0].lowercased() == "pass", dmarc.count == 1, dmarc[0].0.lowercased() == "pass"
    else { return no(.fail) }
    let domain = ldh(dmarc[0].1)
    guard !domain.isEmpty, fromDomain(b) == domain else { return no(.fail) }
    return .init(verdict: .init(trusted: true, reason: .pass), domain: domain)
  }

  struct Mismatch: Error, CustomStringConvertible {
    let description: String
  }

  // MARK: the specs

  @Test("Gmail and Outlook verdicts, verified domain and signature agree with the model on every generated header block")
  func verdicts() throws {
    var trusted = (gmail: 0, outlook: 0)
    try forAll(Self.block, count: 1_500) { b in
      let raw = Self.render(b)
      let (gm, ol) = (AuthResults.analyze(raw), AuthResults.analyzeOutlook(raw))
      let (wantG, wantO) = (Self.gmailModel(b), Self.outlookModel(b))
      if gm != wantG { throw Mismatch(description: "gmail: got \(gm), model \(wantG)") }
      if ol != wantO { throw Mismatch(description: "outlook: got \(ol), model \(wantO)") }
      if AuthResults.verifiedDomain(raw) != wantG.domain || AuthResults.verifiedDomain(raw, provider: .outlook) != wantO.domain {
        throw Mismatch(description: "verifiedDomain disagrees with analyze")
      }
      if wantG.verdict.trusted { trusted.gmail += 1 }
      if wantO.verdict.trusted { trusted.outlook += 1 }
      return true
    }
    // The generator must reach the trusted side of both rules often, or the spec proves little.
    #expect(trusted.gmail > 50 && trusted.outlook > 20, "\(trusted)")
  }

  /// One-off syntax the generator does not draw: kept as a short list, each checked against
  /// the verdict it must give.
  static let edges: [(String, AuthResults.Reason, String?)] = [
    // CFWS comments holding ';', quoted values, an address in header.d, dkim/1
    ("Authentication-Results: mx.google.com;\r\n  dkim=pass (key; note; with; semicolons) header.d=bank.example\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: \"mx.google.com\"; dkim=\"pass\" header.d=\"bank.example\"\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: mx.google.com; dkim=pass header.d=alerts@Bank.Example\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: mx.google.com; dkim/1=pass header.d=bank.example\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: mx.google.com; dkim=pass header.i=\"alerts@bank.example\"@evil.example\r\nFrom: Bank <alerts@bank.example>", .fail, nil),
    ("Authentication-Results: mx.google.com; dkim=pass header.d=b ank.example", .parseError, nil),
    ("Authentication-Results: mx.google.com; dkim=pass header.d=bänk.example\r\nFrom: a@bänk.example", .fail, nil),
    ("Authentication-Results: mx.google.com; dkim=pass header.d=\(String(repeating: "a", count: 64)).example", .fail, nil),
    // JavaScript-twin whitespace and case folding
    ("Authentication-Results: mx.google.com; dkim=pass header.d=bank.example\r\n\u{A0}Authentication-Results: mx.google.com; dkim=pass header.d=evil.example\r\nFrom: Bank <alerts@bank.example>", .multipleAR, nil),
    ("Authentication-Results:\u{FEFF} mx.google.com; dkim=pass header.d=bank.example\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: mx.google.com; dkim=pass header.d=\"\u{A0}bank.example\u{A0}\"\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: mx.google.com; d\u{212A}im=pass header.d=bank.example\r\nFrom: Bank <alerts@bank.example>", .pass, "bank.example"),
    ("Authentication-Results: mx.google.com; dkim=pass\u{A0}header.d=bank.example\r\nFrom: Bank <alerts@bank.example>", .fail, nil),
    // bounds: nothing throws, over-large and over-folded are parse_error, empty is no_ar
    ("X-Pad: " + String(repeating: "a", count: 300_000), .parseError, nil),
    ("X: " + String(repeating: "🏦", count: 140_000), .parseError, nil),
    (
      (["Authentication-Results: mx.google.com; dkim=pass header.d=bank.example"] + Array(repeating: " x", count: AuthResults.maxFieldLines + 1))
        .joined(separator: "\r\n"), .parseError, nil
    ),
    ("", .noAR, nil),
    ("From: x\r\n\r\nAuthentication-Results: mx.google.com; dkim=pass header.d=bank.example\r\n", .noAR, nil),
  ]

  @Test("the edge syntax gives the verdict it must; junk never throws or trusts")
  func edgeCases() {
    for (raw, reason, domain) in Self.edges {
      let a = AuthResults.analyze(raw)
      #expect(a.verdict == .init(trusted: reason == .pass, reason: reason), "\(raw.prefix(160).debugDescription)")
      #expect(a.domain == domain, "\(raw.prefix(160).debugDescription)")
    }
    #expect(!AuthResults.gmailVerdict("\u{0}\u{1} not a header at all \n\n more junk").trusted)
  }

  @Test("the header block is everything before the first blank line of any style, after one leading BOM")
  func headerBlock() throws {
    let headerLine = Gen.string("Ab: -1\u{FEFF}é", max: 10).filter { !$0.isEmpty }
    try forAll(zip(headerLine.array(max: 5), Gen.element(of: ["\r\n", "\n", "\r"]), Gen.string("xy\r\n", max: 12))) { lines, eol, body in
      let head = lines.joined(separator: eol)
      guard !head.isEmpty else { return true }
      let raw = head + eol + eol + body
      if MailHeaders.headerBlock(raw) != head { throw Mismatch(description: "string form") }
      if MailHeaders.headerBlock(rawMessage: [0xEF, 0xBB, 0xBF] + Array(raw.utf8)) != head { throw Mismatch(description: "bytes after a BOM") }
      return MailHeaders.headerBlock(head) == head
    }
    #expect(MailHeaders.headerBlock(rawMessage: [0xEF, 0xBB, 0xBF] + Array("\r\n\r\nA: 1\r\n\r\n".utf8)) == "")
    #expect(MailHeaders.headerBlock(rawMessage: [0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF] + Array("A: 1\r\n\r\nbody".utf8)) == "\u{FEFF}A: 1")
    let big = "Authentication-Results: mx.google.com; dkim=pass header.d=bank.example\r\nFrom: a@bank.example\r\n\r\n"
      + String(repeating: "x", count: 900_000)
    #expect(AuthResults.gmailVerdict(MailHeaders.headerBlock(big)).trusted)
  }

  @Test("a forwarder is one of the v1 list or a subdomain of one, in any case, with one trailing dot; nothing else is")
  func forwarders() throws {
    #expect(ForwarderDomains.v1.count == 18)
    #expect(ForwarderDomains.v1 == ForwarderDomains.v1.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) })
    let label = Gen.element(of: ["mail", "a", "x-1", "gmail", "com"])
    let candidate = zip(label.array(max: 2), Gen.element(of: ForwarderDomains.v1 + ["dib.ae", "emiratesnbd.com", "notgmail.com", "gmail.com.evil.example"]), zip(Gen.bool, Gen.bool))
    try forAll(candidate) { labels, base, style in
      var d = (labels + [base]).joined(separator: ".")
      let want = ForwarderDomains.v1.contains { d == $0 || d.hasSuffix("." + $0) }
      if style.0 { d = d.uppercased() }
      if style.1 { d = " " + d + ". " }
      return ForwarderDomains.contains(d) == want
    }
    #expect(!ForwarderDomains.contains("") && !ForwarderDomains.contains("."))
  }
}
