import HasalaSpec
import Testing

@testable import HasalaText

/// The text rules, each stated once and checked over generated strings.
///
/// - A named trim removes only its own set's scalars, only at the two edges.
/// - `collapsingGoSpace` is Go's `strings.Fields` joined by one space.
/// - Ordering is by UTF-8 bytes (equal to scalar order), never canonical equivalence: NFC and NFD
///   differ, and so do they as `ExactKey`s.
/// - Runes are Unicode scalars: counting and truncation work on scalars, not characters.
/// - ASCII helpers touch only A-Z / a-z, never Unicode case mapping.
/// - Label (03c §1.6): non-empty, ≤ 64 scalars, ≤ 256 bytes, no forbidden scalar, no edge space,
///   checked in that order. Note: ≤ 500 scalars, ≤ 2000 bytes, no forbidden scalar but LF.
///   Token: 1-32 bytes, a-z first, then a-z, 0-9 or `_`.
@Suite("text spec")
struct TextSpec {
  static let alphabet: [Unicode.Scalar] = [
    "a", "Z", "q", "_", "1", " ", "\t", "\n", "\r", "\u{0B}", "\u{A0}", "\u{85}", "\u{FEFF}", "\u{200B}", "\u{2028}",
    "\u{3000}", "\u{202F}", "\u{200F}", "\u{0}", "\u{7F}", "\u{9F}", "é", "e", "\u{301}", "ب", "😀", "\u{1F1E6}",
    "\u{E000}", "\u{FFFF}", "\u{10000}", "İ", "ı", "Σ", "ß",
  ]

  static func text(max: Int) -> Gen<String> {
    let scalar = Gen.element(of: alphabet)
    let plain = scalar.array(max: max).map { String(String.UnicodeScalarView($0)) }
    // Runs of one scalar to reach the length limits.
    let run = zip(scalar, Gen<Int>.int(0...520), Gen.element(of: ["", "a", " "])).map { s, n, tail in
      String(repeating: String(s), count: n) + tail
    }
    return Gen.oneOf([plain, run])
  }

  nonisolated(unsafe) static let strings = text(max: 12)

  static func trimmedModel(_ s: String, _ set: ScalarSet) -> String {
    let u = Array(s.unicodeScalars)
    guard let a = u.firstIndex(where: { !set.contains($0) }), let b = u.lastIndex(where: { !set.contains($0) }) else {
      return ""
    }
    return String(String.UnicodeScalarView(u[a...b]))
  }

  @Test("each trim removes only its own set, only at the edges; collapse is Fields joined by a space")
  func trims() throws {
    let sets: [(String, ScalarSet)] = [
      ("goSpace", .goSpace), ("asciiSpace", .asciiSpace), ("spaceTab", .spaceTab), ("unwrapTrim", .unwrapTrim),
      ("jsTrim", .jsTrim),
    ]
    // Membership that the trims rely on.
    #expect(!ScalarSet.asciiSpace.contains(0xa0) && ScalarSet.unwrapTrim.contains(0xfeff) && ScalarSet.unwrapTrim.contains(0xa0))
    #expect(ScalarSet.spaceTab.members == [0x09, 0x20] && !ScalarSet.jsTrim.contains(0x85) && ScalarSet.jsTrim.contains(0xfeff))
    #expect(ScalarSet.jsTrim.contains(0x2028) && ScalarSet.jsTrim.contains(0x3000) && ScalarSet.asciiSpace.members.count == 6)
    try forAll(Self.strings, count: 400) { s in
      for (name, set) in sets {
        let got = s.trimming(set)
        guard utf8Equal(got, Self.trimmedModel(s, set)) else { throw SpecFailure("\(name) of \(s.debugDescription)") }
        guard utf8Equal(got.trimming(set), got) else { throw SpecFailure("\(name) not idempotent") }
      }
      guard utf8Equal(s.trimmingGoSpace, s.trimming(.goSpace)) else { throw SpecFailure("trimmingGoSpace") }
      let fields = s.unicodeScalars.split(whereSeparator: { ScalarSet.goSpace.contains($0) })
        .map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
      return utf8Equal(s.collapsingGoSpace, fields) && utf8Equal(fields.collapsingGoSpace, fields)
    }
  }

  @Test("order and equality are by UTF-8 bytes, the same as scalar order")
  func ordering() throws {
    func sign(_ n: Int) -> Int { n.signum() }
    try forAll(zip(Self.strings, Self.strings), count: 500) { a, b in
      let bytes = Array(a.utf8).lexicographicallyPrecedes(Array(b.utf8)) ? -1 : (Array(a.utf8) == Array(b.utf8) ? 0 : 1)
      guard sign(compareUTF8(a, b)) == bytes, sign(compareScalars(a, b)) == bytes,
        sign(compareUTF8(b, a)) == -bytes, utf8Equal(a, b) == (bytes == 0)
      else { throw SpecFailure("compare \(a.debugDescription) \(b.debugDescription)") }
      let (ka, kb) = (ExactKey(a), ExactKey(b))
      return (ka == kb) == (bytes == 0) && (ka != kb || ka.hashValue == kb.hashValue)
    }
    // Canonically equal, byte-different strings stay apart.
    let (nfc, nfd) = ("CAF\u{C9}", "CAFE\u{301}")
    #expect(nfc == nfd && !utf8Equal(nfc, nfd) && compareUTF8(nfc, nfd) != 0)
    #expect(Set([ExactKey(nfc), ExactKey(nfd)]).count == 2)
  }

  @Test("runes are scalars; ASCII helpers map only ASCII letters")
  func runesAndASCII() throws {
    func mapASCII(_ s: String, _ range: ClosedRange<UInt32>, _ delta: Int32) -> String {
      String(String.UnicodeScalarView(s.unicodeScalars.map { range.contains($0.value) ? Unicode.Scalar(UInt32(Int32($0.value) + delta))! : $0 }))
    }
    try forAll(zip(Self.strings, Gen<Int>.int(0...16)), count: 400) { s, n in
      let scalars = Array(s.unicodeScalars)
      guard runeCount(s) == scalars.count,
        utf8Equal(truncateRunes(s, n), String(String.UnicodeScalarView(scalars.prefix(n))))
      else { throw SpecFailure("runes of \(s.debugDescription)") }
      guard utf8Equal(ASCII.lowercased(s), mapASCII(s, 0x41...0x5a, 32)),
        utf8Equal(ASCII.uppercased(s), mapASCII(s, 0x61...0x7a, -32))
      else { throw SpecFailure("ASCII case of \(s.debugDescription)") }
      let decimal = !s.isEmpty && s.utf8.allSatisfy { (0x30...0x39).contains($0) }
      return ASCII.isDecimal(s) == decimal
    }
    #expect(ASCII.isDecimal("0123") && !ASCII.isDecimal("١٢"))
    #expect(ASCII.isLowerHex("00ff", count: 4) && !ASCII.isLowerHex("00FF", count: 4) && !ASCII.isLowerHex("00f", count: 4))
  }

  @Test("Label, Note and Token follow 03c §1.6, checks in order")
  func textRules() throws {
    func label(_ s: String) -> TextViolation? {
      let u = Array(s.unicodeScalars)
      guard let first = u.first, let last = u.last else { return .empty }
      if u.count > 64 { return .tooManyScalars(max: 64) }
      if s.utf8.count > 256 { return .tooManyBytes(max: 256) }
      if let bad = u.first(where: { ScalarSet.forbidden.contains($0) }) { return .forbiddenScalar(bad.value) }
      if ScalarSet.edgeSpace.contains(first) || ScalarSet.edgeSpace.contains(last) { return .edgeSpace }
      return nil
    }
    func note(_ s: String) -> TextViolation? {
      let u = Array(s.unicodeScalars)
      if u.count > 500 { return .tooManyScalars(max: 500) }
      if s.utf8.count > 2000 { return .tooManyBytes(max: 2000) }
      return u.first(where: { $0 != "\n" && ScalarSet.forbidden.contains($0) }).map { .forbiddenScalar($0.value) }
    }
    func token(_ s: String) -> Bool {
      let u = Array(s.utf8)
      return (1...32).contains(u.count) && (0x61...0x7a).contains(u[0])
        && u.allSatisfy { (0x61...0x7a).contains($0) || (0x30...0x39).contains($0) || $0 == 0x5f }
    }
    let tokenish = Gen.oneOf([
      Gen.string("az09_Z-é ", max: 36),
      zip(Gen.element(of: ["a", "z", "_", "0", "Z"]), Gen<Int>.int(30...34)).map { "q" + String(repeating: $0, count: $1) },
    ])
    try forAll(Gen.oneOf([Self.text(max: 40), tokenish]), count: 800) { s in
      guard TextRules.checkLabel(s) == label(s) else { throw SpecFailure("label \(s.debugDescription): \(String(describing: TextRules.checkLabel(s)))") }
      guard TextRules.checkNote(s) == note(s) else { throw SpecFailure("note \(s.debugDescription)") }
      return TextRules.isToken(s) == token(s) && TextRules.isToken(ASCII.lowercased(s)) == token(ASCII.lowercased(s))
    }
    // Edge space is wider than ASCII; LF is a forbidden scalar in a label but not in a note.
    #expect(TextRules.checkLabel(" a") == .edgeSpace && TextRules.checkLabel("a\u{3000}") == .edgeSpace)
    #expect(TextRules.checkLabel("بقالة\u{200F}") == nil && TextRules.checkLabel("a\nb") == .forbiddenScalar(0x0a))
    #expect(TextRules.checkNote("line one\nline two") == nil && TextRules.checkNote("tab\there") == .forbiddenScalar(0x09))
    #expect(TextRules.isToken("c_01ja3s0a2b4c") && TextRules.isToken(String(repeating: "a", count: 32)))
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
