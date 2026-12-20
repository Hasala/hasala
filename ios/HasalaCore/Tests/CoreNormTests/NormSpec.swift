import Foundation
import HasalaSpec
import Testing

@testable import CoreNorm

/// The normalizer's decoding stages, each stated once against a reference and checked over
/// generated input:
/// - UTF-8 decoding is the WHATWG decoder (one U+FFFD per maximal subpart; a BOM is kept);
/// - base64 decodes what a standard encoder wrote, with ASCII whitespace anywhere, and refuses
///   anything else; quoted-printable decodes what a strict encoder wrote, soft breaks included;
/// - RFC 2047 words decode what an encoder wrote (adjacent words join with no separator), and
///   agree with a plain scan that searches from each word;
/// - a header field is its folded lines, each trimmed, joined by one space; the first wins;
/// - a From value reduces to its bare address;
/// - the explicit trim set trims exactly its eight characters;
/// - forward dates read only their four closed layouts, as naive UTC; received times format as
///   RFC 3339 UTC whole seconds (the same as Foundation's);
/// - text collapsing leaves no CR, tab, NBSP, double space or blank line, decodes the six
///   entities in one pass, and is idempotent on text with no `&`;
/// - multipart nesting reads to the cap and is refused past it.
@Suite("Norm spec")
struct NormSpec {
  struct Mismatch: Error, CustomStringConvertible { let description: String }

  static let at: Int64 = 1_785_542_400_000

  // MARK: UTF-8

  /// The WHATWG UTF-8 decoder, written from the Encoding Standard's algorithm.
  static func whatwgUTF8(_ bytes: [UInt8]) -> [UInt32] {
    var out: [UInt32] = []
    var cp: UInt32 = 0, needed = 0, seen = 0
    var lower: UInt8 = 0x80, upper: UInt8 = 0xBF
    var i = 0
    while i < bytes.count {
      let b = bytes[i]
      if needed == 0 {
        switch b {
        case 0x00...0x7F: out.append(UInt32(b))
        case 0xC2...0xDF: needed = 1; cp = UInt32(b & 0x1F)
        case 0xE0...0xEF:
          if b == 0xE0 { lower = 0xA0 }
          if b == 0xED { upper = 0x9F }
          needed = 2; cp = UInt32(b & 0x0F)
        case 0xF0...0xF4:
          if b == 0xF0 { lower = 0x90 }
          if b == 0xF4 { upper = 0x8F }
          needed = 3; cp = UInt32(b & 0x07)
        default: out.append(0xFFFD)
        }
        i += 1
        continue
      }
      if b < lower || b > upper {
        cp = 0; needed = 0; seen = 0; lower = 0x80; upper = 0xBF
        out.append(0xFFFD)
        continue  // reprocess this byte
      }
      lower = 0x80; upper = 0xBF
      cp = cp << 6 | UInt32(b & 0x3F)
      seen += 1
      i += 1
      if seen == needed {
        out.append(cp)
        cp = 0; needed = 0; seen = 0
      }
    }
    if needed != 0 { out.append(0xFFFD) }
    return out
  }

  nonisolated(unsafe) static let utf8Bytes: Gen<[UInt8]> = Gen<UInt8>.oneOf([
    .int(0x00...0x7F), .int(0x80...0xBF), .int(0x80...0xBF), .int(0xC0...0xFF),
    .element(of: [0xC2, 0xDF, 0xE0, 0xED, 0xEF, 0xF0, 0xF4, 0xF5, 0x9F, 0xA0, 0x8F, 0x90]),
  ]).array(max: 16)

  @Test("UTF-8 decodes as the WHATWG decoder; valid text round-trips; a BOM is kept")
  func utf8() throws {
    try forAll(Self.utf8Bytes, count: 2_000) { b in
      let got = NormText.decodeUTF8(b).unicodeScalars.map(\.value)
      let want = Self.whatwgUTF8(b)
      if got != want { throw Mismatch(description: "got \(got), WHATWG \(want)") }
      return true
    }
    try forAll(Gen.string("aé€😀\u{FEFF}\u{10FFFF} ", max: 12)) { s in NormText.decodeUTF8(Array(s.utf8)) == s }
  }

  // MARK: transfer encodings

  nonisolated(unsafe) static let anyBytes = Gen<UInt8>.int(0...255).array(max: 40)
  nonisolated(unsafe) static let wsByte: Gen<UInt8> = .element(of: [0x20, 0x09, 0x0D, 0x0A])

  @Test("base64 decodes what a standard encoder wrote with whitespace anywhere; a stray, missing or misplaced character is refused")
  func base64() throws {
    let gen = zip(Self.anyBytes, Gen.int(0...1_000).array(max: 6), zip(Self.wsByte, Gen.int(0...3), Gen.int(0...1_000)))
    try forAll(gen, count: 500) { bytes, spots, corrupt in
      var enc = Array(Data(bytes).base64EncodedString().utf8)
      let clean = enc
      for s in spots { enc.insert(corrupt.0, at: s % (enc.count + 1)) }
      if try MIME.decodeBase64(enc) != bytes { throw Mismatch(description: "round trip") }
      guard !clean.isEmpty else { return true }
      var bad = clean
      let k = corrupt.2 % bad.count
      switch corrupt.1 {
      case 0: bad.remove(at: k)
      case 1: bad[k] = UInt8(ascii: "*")
      case 2: bad.insert(UInt8(ascii: "A"), at: k)
      default: bad += Array("=AAA".utf8)
      }
      do {
        _ = try MIME.decodeBase64(bad)
        throw Mismatch(description: "accepted \(String(decoding: bad, as: UTF8.self))")
      } catch let e as MIMEFailure {
        return e == .leafDecode
      }
    }
  }

  /// A strict quoted-printable encoder: printable ASCII but `=` as is, a space or tab as is
  /// unless it ends a line, everything else `=XX` in either case of hex; soft breaks anywhere
  /// between units, and raw bytes ≥ 0x80 sometimes left as they are (the decoder passes them).
  static func qpEncode(_ lines: [[UInt8]], breaks: [Int], lowerHex: Bool, rawHigh: Bool, crlf: Bool) -> [UInt8] {
    let hex = Array((lowerHex ? "0123456789abcdef" : "0123456789ABCDEF").utf8)
    var out: [UInt8] = []
    var unit = 0
    for (n, line) in lines.enumerated() {
      for (i, b) in line.enumerated() {
        let last = i == line.count - 1
        if breaks.contains(unit) { out += crlf ? [0x3D, 0x0D, 0x0A] : [0x3D, 0x0A] }
        unit += 1
        if (b >= 33 && b <= 126 && b != 0x3D) || ((b == 0x20 || b == 0x09) && !last) || (rawHigh && b >= 0x80) {
          out.append(b)
        } else {
          out += [0x3D, hex[Int(b >> 4)], hex[Int(b & 15)]]
        }
      }
      if n < lines.count - 1 { out += crlf ? [0x0D, 0x0A] : [0x0A] }
    }
    return out
  }

  @Test("quoted-printable decodes what a strict encoder wrote, hard and soft breaks included")
  func quotedPrintable() throws {
    let line = Gen<UInt8>.oneOf([.int(0x20...0x7E), .element(of: [0x3D, 0x20, 0x09, 0x00, 0x7F]), .int(0x80...0xFF)]).filter { $0 != 0x0A && $0 != 0x0D }
      .array(max: 14)
    let gen = zip(line.array(max: 4), Gen.int(1...60).array(max: 4), zip(Gen.bool, Gen.bool, Gen.bool))
    try forAll(gen, count: 500) { lines, breaks, style in
      let lines = lines.isEmpty ? [[]] : lines
      let enc = Self.qpEncode(lines, breaks: breaks, lowerHex: style.0, rawHigh: style.1, crlf: style.2)
      let want = Array(lines.joined(separator: style.2 ? [0x0D, 0x0A] : [0x0A]))
      let got = try MIME.decodeQuotedPrintable(enc)
      if got != want { throw Mismatch(description: "\(String(decoding: enc, as: UTF8.self).debugDescription) → \(got), want \(want)") }
      return true
    }
  }

  /// Go's documented leniencies, kept as a table.
  static let qpEdges: [(String, String?)] = [
    ("A=ZZB\r\n", "A=ZZB\r\n"), ("x=4", "x=4"), ("AB=", "AB"), ("AB\r\n=", nil), ("A  \r\nB", "A\r\nB"),
    ("A  =\r\nB", "A  B"), ("A=  \r\nB", "AB"), ("\u{01}", nil), ("\u{7F}", nil),
  ]

  @Test("quoted-printable keeps Go's leniencies")
  func quotedPrintableLeniency() {
    for (raw, want) in Self.qpEdges {
      let got = try? MIME.decodeQuotedPrintable(Array(raw.utf8))
      #expect(got.map { String(decoding: $0, as: UTF8.self) } == want, "\(raw.debugDescription)")
    }
  }

  // MARK: RFC 2047

  @Test("RFC 2047: words an encoder wrote decode to the text, adjacent words join with no separator")
  func encodedWords() throws {
    let text = Gen.string("ab Z_=?é€😀ع\t.", max: 14).filter { !$0.isEmpty }
    let gen = zip(text, Gen.int(1...8).array(max: 4), zip(Gen.int(0...255), Gen.element(of: [" ", "\t", "  ", "\r\n "])))
    try forAll(gen, count: 500) { s, cuts, style in
      let bytes = Array(s.utf8)
      var chunks: [[UInt8]] = []
      var rest = bytes[...]
      for c in cuts where rest.count > c {
        chunks.append(Array(rest.prefix(c)))
        rest = rest.dropFirst(c)
      }
      chunks.append(Array(rest))
      let words = chunks.enumerated().map { i, chunk -> String in
        let q = style.0 >> (i % 8) & 1 == 1
        let cs = style.0 & 0x80 == 0 ? "utf-8" : "UTF-8"
        if q {
          let body = chunk.map { b -> String in
            let c = Character(Unicode.Scalar(b))
            return (b < 0x80 && (c.isLetter || c.isNumber)) ? String(c) : b == 0x20 ? "_" : String(format: "=%02X", b)
          }.joined()
          return "=?\(cs)?\(style.0 & 1 == 0 ? "Q" : "q")?\(body)?="
        }
        return "=?\(cs)?B?\(Data(chunk).base64EncodedString())?="
      }
      let raw = Array(words.joined(separator: style.1).utf8)
      let got = try MIME.decodeWords(raw)
      if got != s { throw Mismatch(description: "\(words.joined(separator: style.1)) → \(got.debugDescription)") }
      return true
    }
    let latin1 = try MIME.decodeWords(Array("=?iso-8859-1?Q?a=E9b?=".utf8))
    #expect(latin1 == "aéb")
    let ascii = try MIME.decodeWords(Array("=?us-ascii?B?YcO/Yg==?=".utf8))
    #expect(ascii.unicodeScalars.map(\.value) == [0x61, 0xFFFD, 0xFFFD, 0x62])
    for raw in ["=?x-nope?B?QUJD?=", "=?utf-8?B?!!!?="] { #expect(try MIME.decodeWords(Array(raw.utf8)) == raw) }
    #expect(throws: MIMEFailure.unsupportedCharset("shift_jis")) { try MIME.decodeWords(Array("=?Shift_JIS?B?QUJD?=".utf8)) }
  }

  /// The plain decoder that searches from each word to the end: quadratic, obviously right.
  static func scanEachWordToEnd(_ raw: [UInt8]) throws(MIMEFailure) -> String {
    let v = Array(MIME.trimExplicitBinary(raw[...]))
    if v.isEmpty { return "" }
    let marker: [UInt8] = [0x3d, 0x3f]
    guard let firstIdx = Bytes.index(of: marker, in: v) else { return NormText.decodeUTF8(v) }
    var out: [UInt8] = Array(v[0..<firstIdx])
    var base = firstIdx
    var betweenWords = false
    while true {
      guard let start = Bytes.index(of: marker, in: v, from: base) else { break }
      var cur = start + 2
      guard let q = Bytes.index(of: 0x3f, in: v, from: cur) else { break }
      let charset = Array(v[cur..<q])
      cur = q + 1
      if v.count < cur + 4 { break }
      let encoding = v[cur]
      cur += 1
      if v[cur] != 0x3f { break }
      cur += 1
      guard let j = Bytes.index(of: [0x3f, 0x3d], in: v, from: cur) else { break }
      let text = v[cur..<j]
      let content: [UInt8]?
      switch encoding {
      case 0x42, 0x62: content = MIME.bDecode(text)
      case 0x51, 0x71: content = MIME.qDecode(text)
      default: content = nil
      }
      guard let content else {
        betweenWords = false
        out.append(contentsOf: v[base..<(start + 2)])
        base = start + 2
        continue
      }
      if start > base && (!betweenWords || MIME.hasNonWhitespace(v[base..<start])) { out.append(contentsOf: v[base..<start]) }
      if Bytes.latin1Lower(charset) == Bytes.of("utf-8") {
        out.append(contentsOf: content)
      } else {
        guard let converted = try MIME.convertWord(charset, content) else { return NormText.decodeUTF8(v) }
        out.append(contentsOf: converted.utf8)
      }
      base = j + 2
      betweenWords = true
    }
    out.append(contentsOf: v[base...])
    return NormText.decodeUTF8(out)
  }

  static func outcome(_ f: ([UInt8]) throws(MIMEFailure) -> String, _ raw: [UInt8]) -> String {
    do { return "ok:" + (try f(raw)) } catch { return "err:\(error)" }
  }

  @Test("RFC 2047: any header of word fragments decodes as the plain scan does")
  func encodedWordsMatchThePlainScan() throws {
    let piece = Gen.element(of: [
      "=?", "?=", "?", "=", "utf-8", "iso-8859-1", "x-nope", "B", "Q", "b", "q", "QUJD", "YQ==", "=41", "=E9", "_", " ", "\t", "a", "!", "\r\n",
      // Whole words, so that words with text or space between them come up often.
      "=?utf-8?B?QUJD?=", "=?iso-8859-1?Q?a=E9?=", "=?utf-8?q?a_b?=", "=?x-nope?B?QUJD?=", "=?utf-8?B?!!!?=",
    ])
    try forAll(piece.array(max: 24).map { $0.joined() }, count: 5_000) { s in
      let raw = Array(s.utf8)
      return Self.outcome(MIME.decodeWords, raw) == Self.outcome(Self.scanEachWordToEnd, raw)
    }
  }

  // MARK: headers and addresses

  @Test("a header field is its folded lines, each trimmed, joined by one space; the first of a name wins; keys fold to lower case")
  func headerFields() throws {
    let word = Gen.string("ab9:é=", max: 5).filter { !$0.isEmpty }
    let field = zip(Gen.element(of: ["Subject", "X-Note", "from"]), word.array(max: 5), Gen.int(0...7))
    try forAll(zip(field.array(max: 4), Gen.element(of: ["\r\n", "\n"])), count: 500) { fields, eol in
      var raw = ""
      var want: [String: String] = [:]
      for (name, words, foldMask) in fields {
        var line = name + ":" + (foldMask & 4 == 0 ? " " : "\t ")
        for (i, w) in words.enumerated() {
          if i > 0 { line += foldMask >> (i % 2) & 1 == 1 ? eol + (foldMask & 4 == 0 ? "  " : "\t") : " " }
          line += w
        }
        raw += line + eol
        if want[name.lowercased()] == nil { want[name.lowercased()] = words.joined(separator: " ") }
      }
      let h = try MIME.readHeader(Array((raw + eol + "body").utf8), 0)
      for (k, v) in want {
        let got = String(decoding: h.fields.first { $0.key == Array(k.utf8) }?.value ?? [], as: UTF8.self)
        if got != v { throw Mismatch(description: "\(k): \(got.debugDescription) want \(v.debugDescription)") }
      }
      return true
    }
    for bad in [" leading\r\nFrom: a@b.c\r\n\r\n", "From: a@b.c\r\nNOCOLON\r\n\r\n", "From: a@b.c\r\nBad Key: v\r\n\r\n"] {
      #expect(throws: MIMEFailure.parse) { try MIME.readHeader(Array(bad.utf8), 0) }
    }
  }

  @Test("a From value reduces to its bare address in every display form; junk is kept as it is")
  func bareAddress() throws {
    let local = Gen.string("abz09.+_", max: 8).filter { !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".") && !$0.contains("..") }
    let domain = Gen.element(of: ["b.c", "bank.example", "mail.bank.example"])
    let display = Gen.string("Ab Cé", max: 8)
    try forAll(zip(local, domain, zip(display, Gen.int(0...6)))) { l, d, form in
      let addr = "\(l)@\(d)"
      let value = switch form.1 {
      case 0: addr
      case 1: "<\(addr)>"
      case 2: "\(form.0) <\(addr)>"
      case 3: "\"\(form.0), X\" <\(addr)>"
      case 4: "\(addr), other@x.y"
      case 5: "  \(form.0) <\(addr)>  "
      // Not a mailbox: the last angle pair is taken, trimmed.
      default: "\(form.0)\u{a0}<\u{a0}\(addr) > (junk"
      }
      let got = MIME.bareAddress(value)
      if got != addr { throw Mismatch(description: "\(value.debugDescription) → \(got.debugDescription)") }
      return true
    }
    #expect(MIME.bareAddress("junk <a@b.c> junk") == "a@b.c")
    #expect(MIME.bareAddress("not an address") == "not an address")
    #expect(MIME.bareAddress("") == "")
  }

  @Test("the explicit trim set trims exactly its eight characters, and nothing else")
  func explicitTrim() throws {
    let trimSet = "\u{09}\u{0A}\u{0B}\u{0C}\u{0D} \u{A0}\u{FEFF}"
    let others = "x\u{85}\u{200A}\u{202F}\u{2000}\u{205F}é"
    let core = Gen.string(others + trimSet, max: 8).filter { s in
      guard let f = s.unicodeScalars.first, let l = s.unicodeScalars.last else { return false }
      return !trimSet.unicodeScalars.contains(f) && !trimSet.unicodeScalars.contains(l)
    }
    try forAll(zip(Gen.string(trimSet, max: 4), core, Gen.string(trimSet, max: 4))) { a, c, b in
      NormText.trimExplicit(a + c + b) == c
    }
  }

  // MARK: dates

  static let monthsLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

  static func daysIn(_ m: Int, _ y: Int) -> Int {
    m == 2 ? ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31
  }

  struct When: CustomStringConvertible {
    var y, mo, d, h, mi, s: Int
    var layout: Int
    var zone: String
    var space: String
    var description: String { "\(render) \(y)-\(mo)-\(d) \(h):\(mi):\(s)" }

    var render: String {
      let h12 = h % 12 == 0 ? 12 : h % 12
      let ap = h < 12 ? "AM" : "PM"
      let mon3 = String(NormSpec.monthsLong[mo - 1].prefix(3))
      let tail = zone.isEmpty ? "" : " " + zone
      let y = String(format: "%04d", self.y)
      switch layout {
      case 0: return "\(mon3) \(d), \(y) at \(h12):\(String(format: "%02d", mi))\(space)\(ap)\(tail)"
      case 1: return "Sun, \(mon3) \(d), \(y) at \(h12):\(String(format: "%02d", mi))\(space)\(ap)\(tail)"
      case 2: return "\(d) \(NormSpec.monthsLong[mo - 1]) \(y) at \(h):\(String(format: "%02d:%02d", mi, s))\(tail)"
      default: return "\(d) \(NormSpec.monthsLong[mo - 1]) \(y) at \(h):\(String(format: "%02d", mi))\(tail)"
      }
    }

    var iso: String {
      String(format: "%04d-%02d-%02dT%02d:%02d:%02dZ", y, mo, d, h, mi, layout == 2 ? s : 0)
    }
  }

  nonisolated(unsafe) static let when: Gen<When> = zip(Gen.int(1...2999), Gen.int(1...12), Gen.int(0...3)).flatMap { y, mo, layout in
    zip(Gen.int(1...daysIn(mo, y)), zip(Gen.int(0...23), Gen.int(0...59), Gen.int(0...59)),
      zip(Gen.element(of: ["", "", "GST", "GMT+4", "UTC"]), Gen.element(of: [" ", " ", "\u{202F}", "\u{A0}"])))
      .map { d, t, style in When(y: y, mo: mo, d: d, h: t.0, mi: t.1, s: t.2, layout: layout, zone: style.0, space: style.1) }
  }

  @Test("a forward date in one of the four layouts reads as its naive UTC time; out-of-range fields and other layouts do not read")
  func forwardDates() throws {
    func iso(_ s: String) -> String? { Unwrap.parseForwardDate(s).map(Normalizer.format) }
    try forAll(Self.when, count: 1_000) { w in
      let got = iso(w.render)
      if got != w.iso { throw Mismatch(description: "read \(got ?? "nil")") }
      var bad = w
      bad.d = Self.daysIn(w.mo, w.y) + 1
      if let g = iso(bad.render) { throw Mismatch(description: "read an impossible day as \(g)") }
      if w.layout < 2 {
        if iso(w.render.replacingOccurrences(of: "M", with: "m")) != nil { throw Mismatch(description: "read lower-case am/pm") }
      } else if w.h < 12, iso(w.render.replacingOccurrences(of: " at \(w.h):", with: " at \(w.h + 60):")) != nil {
        throw Mismatch(description: "read an hour past 23")
      }
      return true
    }
    for other in ["14 February 2026 at 6:12:38 PM GST", "2026-03-03T14:07:00Z", "Mar 3, 2026 2:07 PM", "March 3, 2026", "Feb 8, 2026 at 13:52 PM", "Xyz 8, 2026 at 12:52 PM"] {
      #expect(iso(other) == nil, "\(other)")
    }
  }

  @Test("a received time formats as RFC 3339 UTC whole seconds, as Foundation formats it")
  func receivedFormat() throws {
    let fmt = ISO8601DateFormatter()
    fmt.timeZone = TimeZone(identifier: "UTC")
    try forAll(Gen<Int64>.int(-2_208_988_800_000...7_258_118_400_000), count: 1_000) { ms in
      let secs = ms >= 0 ? ms / 1000 : -((-ms + 999) / 1000)
      return Normalizer.format(epochMs: ms) == fmt.string(from: Date(timeIntervalSince1970: TimeInterval(secs)))
    }
    let r = try Normalizer.normalize(version: 1, raw: Array("Content-Type: text/plain\r\n\r\nx\r\n".utf8), receivedAtMs: Self.at + 999)
    #expect(r.emailDate == "2026-08-01T00:00:00Z" && r.dateSource == .received)
  }

  // MARK: text collapsing

  @Test("collapsed text has no CR, tab, NBSP, double space, blank or padded line, and is idempotent on text with no &")
  func collapse() throws {
    let text = Gen.string("ab \t\u{A0}\r\n\u{FEFF}\u{0B}ع&;lt", max: 30)
    try forAll(text, count: 1_000) { s in
      let once = try Normalizer.normalizeText(version: 1, text: s)
      let lines = once.components(separatedBy: "\n")
      if once.contains("\r") || once.contains("\t") || once.contains("\u{A0}") || once.contains("  ") {
        throw Mismatch(description: "unwanted whitespace in \(once.debugDescription)")
      }
      if !once.isEmpty, lines.contains(where: { $0.isEmpty || NormText.trimExplicit($0) != $0 }) {
        throw Mismatch(description: "a blank or padded line in \(once.debugDescription)")
      }
      if !s.contains("&"), try Normalizer.normalizeText(version: 1, text: once) != once {
        throw Mismatch(description: "not idempotent: \(once.debugDescription)")
      }
      return true
    }
    // Entities decode in one pass that never rescans.
    #expect(try Normalizer.normalizeText(version: 1, text: "&amp;lt; &amp;amp; &copy; &#39;&quot;&nbsp;x") == "&lt; &amp; &copy; '\" x")
  }

  // MARK: multipart depth

  static func nested(_ depth: Int, leaf: String) -> [UInt8] {
    var s = "From: Synthetic <alerts@example.invalid>\r\nSubject: Nested\r\nMIME-Version: 1.0\r\n"
    s += "Content-Type: multipart/mixed; boundary=\"n-0-x\"\r\n\r\n"
    for i in 0..<(depth - 1) { s += "--n-\(i)-x\r\nContent-Type: multipart/mixed; boundary=\"n-\(i + 1)-x\"\r\n\r\n" }
    s += "--n-\(depth - 1)-x\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n\(leaf)\r\n--n-\(depth - 1)-x--"
    for i in (0..<(depth - 1)).reversed() { s += "\r\n--n-\(i)-x--" }
    return Array((s + "\r\n").utf8)
  }

  @Test("nested multipart reads its leaf at any depth up to the cap and is refused past it, however deep")
  func multipartDepth() throws {
    let cap = Normalizer.maxMultipartDepth
    for depth in Array(1...(cap + 2)) + [5_000] {
      let raw = Self.nested(depth, leaf: "deep leaf")
      if depth <= cap {
        let r = try Normalizer.normalize(version: 1, raw: raw, receivedAtMs: 0)
        #expect(r.text == "deep leaf" && r.partUsed == .plain, "depth \(depth)")
      } else {
        #expect(throws: NormalizeError.tooDeep, "depth \(depth)") { try Normalizer.normalize(version: 1, raw: raw, receivedAtMs: 0) }
      }
    }
  }
}
