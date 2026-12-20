import HasalaSpec
import Testing

@testable import CoreJSON

/// The JSON rules, each stated once and checked over generated documents.
///
/// - Writing then parsing gives the value back: strings byte for byte (escapes, controls,
///   U+2028, astral scalars, NFC and NFD kept apart), number literals as written, members in order.
/// - JSON whitespace (space, tab, LF, CR) between tokens changes nothing.
/// - The JavaScript writer is canonical: writing what it wrote parses and writes the same text.
/// - JavaScript key order: array-index keys (canonical decimals up to 2^32 − 2) first, ascending,
///   then the other keys in insertion order. `.insertion` keeps insertion order.
/// - `sortingKeysByUTF8` sorts every object, at every depth, by UTF-8 bytes, and is idempotent.
/// - Malformed input is refused with a JSONParseError, never a crash: any text the parser accepts
///   is a value that round-trips. RFC 8259's grammar is enforced (the `refused` list).
@Suite("json spec")
struct JSONSpec {
  static let literal = JSONWriter(numbers: .literal, keyOrder: .insertion)
  static let js = JSONWriter()

  nonisolated(unsafe) static let strings = Gen.string("aZ0 é\u{301}\"\\/\n\t\u{01}\u{1F}\u{7F}\u{80}\u{2028}\u{2029}\u{FEFF}<>&😀ي", max: 8)
  nonisolated(unsafe) static let keys = Gen.oneOf([
    Gen.element(of: ["0", "1", "2", "10", "01", "-1", "4294967294", "4294967295", "a", "b", "é", "e\u{301}", ""]), strings,
  ])
  nonisolated(unsafe) static let numbers: Gen<JSONNumber> = Gen.oneOf([
    Gen<Int64>.int(Int64.min...Int64.max).map { JSONNumber($0) },
    Gen.element(of: [
      "0", "-0", "1.0", "1e0", "1E+2", "-12.5e-3", "9007199254740993", "123456789012345678901234567890", "1e400",
      "5e-324", "0.1",
    ]).map { JSONNumber(literal: $0)! },
  ])

  static func value(depth: Int) -> Gen<JSONValue> {
    let leaf = Gen.oneOf([
      Gen.always(JSONValue.null), Gen.bool.map(JSONValue.bool), numbers.map(JSONValue.number), strings.map(JSONValue.string),
    ])
    guard depth > 0 else { return leaf }
    let inner = value(depth: depth - 1)
    return Gen.oneOf([
      leaf, inner.array(max: 4).map(JSONValue.array),
      zip(keys, inner).array(max: 5).map { .object(JSONObject($0)) },
    ])
  }

  nonisolated(unsafe) static let documents = value(depth: 3)

  /// Writes with generated JSON whitespace around every token.
  static func spaced(_ v: JSONValue, _ ws: inout [String].Iterator) -> String {
    func w() -> String { ws.next() ?? "" }
    switch v {
    case .array(let a): return "[" + w() + a.map { w() + spaced($0, &ws) + w() }.joined(separator: ",") + w() + "]"
    case .object(let o):
      let members = o.members.map { m -> String in
        var q: [UInt8] = []
        JSONWriter.quote(m.key, into: &q)
        return w() + String(decoding: q, as: UTF8.self) + w() + ":" + w() + spaced(m.value, &ws) + w()
      }
      return "{" + members.joined(separator: ",") + w() + "}"
    default: return w() + literal.string(v) + w()
    }
  }

  @Test("write then parse gives the value back, whatever JSON whitespace surrounds the tokens")
  func roundTrip() throws {
    let space = Gen.element(of: ["", " ", "\t", "\n", "\r", " \r\n\t"]).array(max: 40)
    try forAll(zip(Self.documents, space), count: 400) { v, ws in
      guard try JSONParser.parse(text: Self.literal.string(v)) == v else { throw SpecFailure("literal round trip") }
      var it = ws.makeIterator()
      let text = Self.spaced(v, &it)
      guard try JSONParser.parse(text: text) == v else { throw SpecFailure("spaced \(text.debugDescription)") }
      return try JSONParser.parse(Array(text.utf8), refuseLoneSurrogates: true) == v
    }
  }

  /// An array index, as JavaScript reads a key: the canonical decimal of a number in 0…2^32 − 2.
  static func arrayIndex(_ key: String) -> UInt64? {
    guard let n = UInt64(key), String(n) == key, n <= 4_294_967_294 else { return nil }
    return n
  }

  @Test("the JavaScript writer is canonical, and keys go indices first, then insertion order")
  func javascript() throws {
    try forAll(Self.documents, count: 400) { v in
      let once = Self.js.string(v)
      guard Self.js.string(try JSONParser.parse(text: once)) == once else { throw SpecFailure("not stable: \(once)") }
      guard case .object(let o) = v else { return true }
      let written = try JSONParser.parse(text: Self.literal.string(.object(o)))
      let order = try JSONParser.parse(text: once).objectValue!.keys
      let indexed = o.keys.compactMap { k in Self.arrayIndex(k).map { ($0, k) } }.sorted { $0.0 < $1.0 }.map(\.1)
      let want = indexed + o.keys.filter { Self.arrayIndex($0) == nil }
      guard order.map({ Array($0.utf8) }) == want.map({ Array($0.utf8) }) else { throw SpecFailure("order \(order)") }
      return written.objectValue!.keys.map { Array($0.utf8) } == o.keys.map { Array($0.utf8) }
    }
    // The index keys: canonical decimals in 0…2^32 − 2.
    for (key, index) in [("0", UInt32(0)), ("4294967294", 4_294_967_294), ("01", nil), ("4294967295", nil), ("-1", nil), ("", nil)]
    {
      #expect(JSONWriter.arrayIndex(key) == index, "\(key)")
    }
  }

  @Test("sortingKeysByUTF8 sorts every object at every depth, keeps the members, and is idempotent")
  func sortedKeys() throws {
    func check(_ v: JSONValue, against original: JSONValue) -> Bool {
      switch (v, original) {
      case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { check($0, against: $1) }
      case (.object(let a), .object(let b)):
        let keys = a.keys.map { Array($0.utf8) }
        return keys == keys.sorted { $0.lexicographicallyPrecedes($1) } && a.count == b.count
          && a.members.allSatisfy { m in b[m.key].map { check(m.value, against: $0) } ?? false }
      default: return v == original
      }
    }
    try forAll(Self.documents, count: 300) { v in
      let sorted = v.sortingKeysByUTF8()
      return check(sorted, against: v) && sorted.sortingKeysByUTF8() == sorted
    }
  }

  static let refused = [
    "", " ", "01", "1.", ".5", "+1", "-", "1e", "1e+", "0x10", "NaN", "Infinity", "-Infinity", "tru", "nul",
    "[1,]", "{\"a\":1,}", "{'a':1}", "{a:1}", "[1 2]", "{\"a\" 1}", "\"abc", "\"\\x\"", "\"\\u12\"",
    "\"\\uZZZZ\"", "\"a\u{01}b\"", "\"a\nb\"", "[1]]", "{} {}", "// c\n1", "\u{A0}1", "\u{0B}1", "\u{0C}1",
    "\u{FEFF}1", "[\"\\uD800\\uZZZZ\"]",
  ]

  @Test("malformed input is a JSONParseError, never a crash; whatever is accepted round-trips")
  func malformed() throws {
    for text in Self.refused {
      #expect(throws: JSONParseError.self, "\(text.debugDescription)") { try JSONParser.parse(text: text) }
    }
    let edit = zip(Gen<Int>.int(0...400), Gen<Int>.int(0...2), Gen.element(of: Array("{}[],:\"\\ 0-.eE+tnu\u{01}\u{FF}")))
    try forAll(zip(Self.documents, edit.array(max: 3)), count: 500) { v, edits in
      var bytes = Array(Self.literal.string(v).utf8)
      for (at, kind, c) in edits {
        let i = bytes.isEmpty ? 0 : at % bytes.count
        let b = Array(String(c).utf8)
        switch kind {
        case 0 where !bytes.isEmpty: bytes.remove(at: i)
        case 1: bytes.insert(contentsOf: b, at: i)
        default: if !bytes.isEmpty { bytes.replaceSubrange(i...i, with: b) }
        }
      }
      guard let parsed = try? JSONParser.parse(bytes) else { return true }
      return try JSONParser.parse(text: Self.literal.string(parsed)) == parsed
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
