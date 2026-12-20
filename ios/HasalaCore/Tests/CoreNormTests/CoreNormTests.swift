import Foundation
import Testing

@testable import CoreNorm

// Most normalizer rules are stated as properties in NormSpec.swift. What stays here is data
// (the charset tables and labels), the HTML and forward-unwrapping layouts no generator
// covers, and the linear-time guards.

private func bytes(_ b: UInt8...) -> [UInt8] { b }
private func utf8(_ s: String) -> [UInt8] { Array(s.utf8) }
private func cps(_ s: String) -> [UInt32] { s.unicodeScalars.map(\.value) }
private let at: Int64 = 1_785_542_400_000

@Suite("stage 2: charset resolution")
struct CharsetTests {
  @Test("windows-1256, the corpus's only legacy charset, decodes from the table")
  func windows1256() throws {
    guard case .singleByte(let t) = Charset.classify("windows-1256") else {
      Issue.record("windows-1256 is not a single-byte table")
      return
    }
    #expect(Charset.decodeSingleByte(table: t, bytes(0xc7, 0xe1, 0xda, 0xd1, 0xc8, 0xed)) == "العربي")
    #expect(Charset.classify("WINDOWS-1256") == .singleByte(t))
  }

  @Test("iso-8859-1 is true Latin-1, and iso8859-1 (no hyphen) is windows-1252")
  func latin1() {
    guard case .singleByte(let l) = Charset.classify("iso-8859-1"),
      case .singleByte(let w) = Charset.classify("iso8859-1")
    else {
      Issue.record("labels did not resolve to tables")
      return
    }
    #expect(cps(Charset.decodeSingleByte(table: l, [0x80])) == [0x80])
    #expect(Charset.decodeSingleByte(table: w, [0x80]) == "€")
  }

  @Test("utf-8 and us-ascii pass through; unknown labels are unresolved; multi-byte is refused")
  func kinds() throws {
    #expect(Charset.classify("utf-8") == .passthrough)
    #expect(Charset.classify("US-ASCII") == .passthrough)
    #expect(Charset.classify("x-nope") == .unresolved)
    #expect(Charset.classify("never-heard-of-it") == .unresolved)
    #expect(Charset.classify("utf-16") == .unsupported)
    #expect(Charset.classify("shift_jis") == .unsupported)
    #expect(Charset.classify("utf\u{2010}8") == .unresolved)
    let raw = utf8("From: a@b.c\r\nContent-Type: text/plain; charset=utf-16\r\n\r\nhi\r\n")
    #expect(throws: NormalizeError.unsupportedCharset("utf-16")) {
      try Normalizer.normalize(version: 1, raw: raw, receivedAtMs: at)
    }
  }
}

@Suite("headers, HTML and forwards")
struct LayoutTests {
  @Test("Content-Type: a trailing semicolon is tolerated; what Go rejects yields nil")
  func mediaType() throws {
    let mt = try #require(try MIME.parseMediaType(utf8("text/html; charset=utf-8;")))
    #expect(mt.type == utf8("text/html"))
    #expect(mt.params == ["charset": "utf-8"])
    #expect(try MIME.parseMediaType(utf8("text/html (html); charset=utf-8")) == nil)
    let cont = try #require(try MIME.parseMediaType(utf8("text/plain; name*0=\"ab\"; name*1=cd; title*=utf-8''x%41y")))
    #expect(cont.params["name"] == "abcd")
    #expect(cont.params["title"] == "xAy")
    #expect(try MIME.parseMediaType(utf8("text/plain; a=1; a=2")) == nil)
  }

  @Test("script and style blocks, block tags and the generic tag rule")
  func html() throws {
    let raw = utf8(
      "Content-Type: text/html\r\n\r\nA<SCRIPT type=x>bad</Script>B<style>x</STYLE>C<br>D<br/>E</p>F<a href=1>G</a>H<>I")
    #expect(try Normalizer.normalize(version: 1, raw: raw, receivedAtMs: at).text == "A B C\nD\nE\nF\nG\nH<>I")
  }

  @Test("forward unwrapping: a marker alone still sets forwarded; both header layouts recover")
  func unwrap() {
    let f = Unwrap.unwrapForward(from: "outer@x.y", subject: "Fwd: Subj", body: "Begin forwarded message:\n> From: inner@a.b\n> body")
    #expect(f.found)
    #expect(f.from == "outer@x.y")
    #expect(f.subject == "Subj")
    #expect(f.body == "Begin forwarded message:\n> From: inner@a.b\n> body")
    let gmail = Unwrap.unwrapForward(
      from: "o@x.y", subject: "Fwd: S", body: "---------- Forwarded message ---------\nFrom: i@a.b\nSubject: Inner\n\nBODY")
    #expect(gmail.from == "i@a.b")
    #expect(gmail.subject == "Inner")
    #expect(gmail.body == "BODY")
    let apple = Unwrap.unwrapForward(
      from: "o@x.y", subject: "Fwd: S", body: "Begin forwarded message:\nFrom:\ni@a.b\nSubject:\nInner\n\nBODY")
    #expect(apple.from == "i@a.b")
    #expect(apple.subject == "Inner")
    #expect(apple.body == "BODY")
    let cr = Unwrap.unwrapForward(from: "o@x.y", subject: "S", body: "Begin forwarded message:\nFrom: i@a\rb\nBODY")
    #expect(cr.from == "o@x.y")
  }

  @Test("invalid UTF-8 in a header becomes U+FFFD; text is always valid UTF-8")
  func invalidHeaderBytes() throws {
    let word = Data([0x41, 0xc3, 0x28, 0x42]).base64EncodedString()
    let raw1 = utf8("From: a@b.c\r\nSubject: =?utf-8?B?\(word)?=\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nbody\r\n")
    #expect(cps(try Normalizer.normalize(version: 1, raw: raw1, receivedAtMs: at).subject) == [0x41, 0xfffd, 0x28, 0x42])
    let raw2 = utf8("From: a@b.c\r\nSubject: A") + [0xff] + utf8("B\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nbody\r\n")
    #expect(cps(try Normalizer.normalize(version: 1, raw: raw2, receivedAtMs: at).subject) == [0x41, 0xfffd, 0x42])
    let raw3 = utf8("From: a@b.c\r\nSubject: مرحبا DIB\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nbody\r\n")
    #expect(try Normalizer.normalize(version: 1, raw: raw3, receivedAtMs: at).subject == "مرحبا DIB")
    let raw4 = utf8("From: a@b.c\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nA") + [0xff] + utf8("B\r\n")
    #expect(cps(try Normalizer.normalize(version: 1, raw: raw4, receivedAtMs: at).text) == [0x41, 0xfffd, 0x42])
  }
}

@Suite("linear time")
struct LinearTimeTests {
  @Test("hostile HTML stays linear: unclosed tags and script openers")
  func hostileHTML() throws {
    let unclosed = String(repeating: "<script ", count: 40_000) + String(repeating: "<", count: 200_000)
    let raw = utf8("Content-Type: text/html\r\n\r\n" + unclosed)
    let start = ContinuousClock.now
    _ = try Normalizer.normalize(version: 1, raw: raw, receivedAtMs: at)
    #expect(ContinuousClock.now - start < .seconds(5))
  }

  @Test("hostile plain text and headers stay linear: many short lines, many failing words")
  func hostileLinear() throws {
    let lines = utf8("Content-Type: text/plain\r\n\r\n" + String(repeating: "x\n", count: 500_000))
    var start = ContinuousClock.now
    let text = try Normalizer.normalize(version: 1, raw: lines, receivedAtMs: at).text
    #expect(ContinuousClock.now - start < .seconds(5))
    #expect(text.utf8.count == 999_999)
    let words = utf8(String(repeating: "=?utf-8?B?", count: 250_000))
    start = ContinuousClock.now
    let decoded = try MIME.decodeWords(words)
    #expect(ContinuousClock.now - start < .seconds(5))
    #expect(decoded.utf8.count == words.count)
  }

  @Test(
    "long headers of many encoded words decode fast",
    arguments: [
      "=?utf-8?Q?a?= ", "=?utf-8?X?", "=?utf-8?Q?=41", "=?utf-8?B?QUJD", "=?=?", "=?utf-8?B?", "=?a?b?c",
    ])
  func longHeader(_ unit: String) throws {
    var s = ""
    while s.utf8.count < 100_000 { s += unit }
    let raw = utf8(s + "?=")
    let elapsed = try ContinuousClock().measure { _ = try MIME.decodeWords(raw) }
    #expect(elapsed < .seconds(1), "\(unit) took \(elapsed)")
  }
}

@Suite("CharsetTables.swift is current")
struct CharsetTablesFreshnessTests {
  static func tsSource() throws -> String {
    var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    while dir.path != "/" {
      let f = dir.appendingPathComponent("conformance/normalizer/charset-tables.ts")
      if FileManager.default.fileExists(atPath: f.path) { return try String(contentsOf: f, encoding: .utf8) }
      dir.deleteLastPathComponent()
    }
    throw CocoaError(.fileNoSuchFile)
  }

  static func block(_ lines: [String], _ name: String) -> [String] {
    guard let start = lines.firstIndex(where: { $0.hasPrefix("const \(name):") }) else { return [] }
    var out: [String] = []
    for l in lines[(start + 1)...] {
      if l == "];" || l == "};" { break }
      out.append(l)
    }
    return out
  }

  static func decodeLiteral(_ line: String) -> [UInt16] {
    var s = Substring(line.trimmingCharacters(in: .whitespaces))
    if s.hasSuffix(",") { s = s.dropLast() }
    s = s.dropFirst().dropLast()
    var out: [UInt16] = []
    var i = s.unicodeScalars.startIndex
    let u = s.unicodeScalars
    while i < u.endIndex {
      let c = u[i]
      i = u.index(after: i)
      if c != "\\" {
        out.append(UInt16(c.value))
        continue
      }
      let e = u[i]
      i = u.index(after: i)
      switch e {
      case "t": out.append(9)
      case "n": out.append(10)
      case "r": out.append(13)
      case "u":
        precondition(u[i] == "{")
        i = u.index(after: i)
        var hex = ""
        while u[i] != "}" {
          hex.unicodeScalars.append(u[i])
          i = u.index(after: i)
        }
        i = u.index(after: i)
        out.append(UInt16(hex, radix: 16)!)
      default: out.append(UInt16(e.value))
      }
    }
    return out
  }

  static func labels(_ lines: [String]) -> [String: Int] {
    var out: [String: Int] = [:]
    for l in lines {
      let parts = l.trimmingCharacters(in: .whitespaces).split(separator: "\"")
      guard parts.count == 2, let n = Int(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: ":, "))) else {
        continue
      }
      out[String(parts[0])] = n
    }
    return out
  }

  static func list(_ lines: [String]) -> Set<String> {
    Set(lines.compactMap { l in
      let parts = l.trimmingCharacters(in: .whitespaces).split(separator: "\"", omittingEmptySubsequences: false)
      return parts.count >= 3 ? String(parts[1]) : nil
    })
  }

  @Test("tables, label maps and label lists equal the TypeScript twin's")
  func fresh() throws {
    let lines = try Self.tsSource().components(separatedBy: "\n")
    let tables = Self.block(lines, "TABLES").map(Self.decodeLiteral)
    #expect(tables.count == CharsetTables.tables.count)
    #expect(tables == CharsetTables.tables)
    #expect(Self.labels(Self.block(lines, "SINGLE_BYTE")) == CharsetTables.singleByte)
    #expect(Self.labels(Self.block(lines, "WORD_SINGLE_BYTE")) == CharsetTables.wordSingleByte)
    #expect(Self.list(Self.block(lines, "UNSUPPORTED")) == CharsetTables.unsupported)
    #expect(Self.list(Self.block(lines, "PASSTHROUGH")) == CharsetTables.passthrough)
    #expect(Self.list(Self.block(lines, "UNRESOLVED")) == CharsetTables.unresolved)
    #expect(Self.list(Self.block(lines, "WORD_UNSUPPORTED")) == CharsetTables.wordUnsupported)
    #expect(Self.list(Self.block(lines, "WORD_PASSTHROUGH")) == CharsetTables.wordPassthrough)
  }
}

