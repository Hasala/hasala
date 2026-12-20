import HasalaSpec
import HasalaText
import Testing

@testable import CoreCategorize

/// How spellings of one merchant share a group key (`MerchantGroup.key`):
///
/// - A subject with no letter or digit has no key (""); every other key is `d:` (a dictionary entry's
///   display name), `e:` (an entry with none) or `n:` (a cleaned name), at most 256 scalars.
/// - Case and runs of spacing never change a key.
/// - The dictionary wins, in matcher order: when an entry hits, the key is that entry's.
/// - Otherwise the name: noise (legal forms, country codes, tokens with a digit) is dropped only from
///   the end, never from the middle or when it is all there is; `www.` and `.com` are dropped.
/// - A payment facilitator before a star (PAYPAL *, SQ *, DLO*, …) gives way to the merchant after
///   it, so two merchants behind one facilitator never share a key; any other star drops what follows.
/// - A cleaned name keys to itself.
@Suite("Spec: merchant group keys")
struct MerchantGroupSpec {
  static let dictionary = try! MerchantDictionary.bundled().get()
  static let groups = MerchantGroup(dictionary: dictionary)
  static let plain = MerchantGroup(dictionary: .empty)

  static let words = ["qasr", "corner", "store", "zen", "garden", "blue", "ocean", "cafe", "homeware", "studio", "al", "noor", "مطعم", "السلام"]
  static let noise = ["llc", "l.l.c", "inc", "ltd", "fze", "fzco", "trdg", "est", "ae", "uae", "us", "1234", "0042", "x9"]
  static let facilitators = ["paypal", "sq", "sp", "dlo", "dlocal", "payu", "google", "pp"]

  /// A name of one to three plain words, the last never noise.
  nonisolated(unsafe) static let name = zip(Gen.element(of: words), Gen.element(of: words).array(max: 2)).map { ([$0] + $1).joined(separator: " ") }

  /// Some case and spacing applied to a string: upper, title or lower case, and spaces doubled or tabbed.
  static func respelled(_ s: String, _ how: Int) -> String {
    var out = [s.uppercased(), s.capitalized, s.lowercased()][how % 3]
    if how % 2 == 0 { out = out.replacingOccurrences(of: " ", with: "  ") }
    if how % 5 == 0 { out = " \t" + out.replacingOccurrences(of: " ", with: "\t") + "  " }
    return out
  }

  struct Wrong: Error, CustomStringConvertible { let description: String }

  @Test("every key is empty, d:, e: or n:, at most 256 scalars, empty exactly when there is no letter or digit, and blind to case and spacing")
  func shape() throws {
    let raw = Gen.string("abcXYZ019 *-.\t/مطع٧", max: 40)
    try forAll(zip(Gen.oneOf([raw, raw.map { String(repeating: $0 + " ", count: 30) }]), Gen.int(0...29)), count: 500) { s, how in
      let k = Self.groups.key(raw: s)
      let alnum = s.unicodeScalars.contains(where: Matcher.isAlnum)
      guard k.isEmpty == !alnum else { throw Wrong(description: "\(s): key \(k)") }
      guard k.isEmpty || ["d:", "e:", "n:"].contains(String(k.prefix(2))) else { throw Wrong(description: "\(s): prefix of \(k)") }
      guard k.unicodeScalars.count <= MerchantGroup.maxKeyRunes else { throw Wrong(description: "\(s): \(k.unicodeScalars.count) scalars") }
      guard Self.groups.key(raw: Self.respelled(s, how)) == k else { throw Wrong(description: "\(s) respelled \(Self.respelled(s, how)): \(Self.groups.key(raw: Self.respelled(s, how))) want \(k)") }
      return true
    }
  }

  @Test("a dictionary hit keys by its entry, in matcher order")
  func dictionaryWins() throws {
    let entries = Self.dictionary.entries
    let prepared = Matcher.prepare(rules: [], entries: entries)
    try forAll(zip(Gen.int(0...(entries.count - 1)), Self.name, Gen.int(0...3)), count: 300) { i, n, at in
      let e = entries[i]
      let s = [e.pattern, n + " " + e.pattern, e.pattern + " " + n, "paypal *" + e.pattern][at]
      let k = Self.groups.key(raw: s)
      guard let hit = Matcher.firstHit(s, prepared) else { return true }
      let display = hit.display.map(Canon.canonical) ?? ""
      let want = display.isEmpty ? "e:\(hit.match.rawValue):\(hit.pattern)" : "d:" + display
      guard k == want else { throw Wrong(description: "\(s): \(k) want \(want)") }
      return true
    }
  }

  @Test("names: noise goes only from the end, a facilitator gives way to the merchant, another star drops what follows")
  func names() throws {
    let gen = zip(zip(Self.name, Self.name, Gen.element(of: Self.noise).array(max: 3)), Gen.element(of: Self.facilitators), Gen.int(0...29))
    try forAll(gen, count: 500) { names, facilitator, how in
      let (n, m, tail) = names
      let key = { Self.plain.key(raw: Self.respelled($0, how)) }
      let own = key(n)
      guard own == "n:" + n else { throw Wrong(description: "\(n) keys to \(own)") }
      guard key((n + " " + tail.joined(separator: " ")).trimmingCharacters(in: .whitespaces)) == own else { throw Wrong(description: "\(n) + \(tail)") }
      if let middle = tail.first, !middle.contains(where: \.isNumber) {
        guard key("\(n) \(middle) \(m)") == "n:\(n) \(middle) \(m)" else { throw Wrong(description: "noise in the middle of \(n) \(middle) \(m)") }
      }
      guard key("\(facilitator) *\(m)") == "n:" + m, key("\(facilitator)*\(m) \(tail.joined(separator: " "))") == "n:" + m else {
        throw Wrong(description: "\(facilitator) *\(m): \(key("\(facilitator) *\(m)"))")
      }
      guard (key("\(facilitator) *\(n)") == key("\(facilitator) *\(m)")) == (n == m) else { throw Wrong(description: "\(facilitator) puts \(n) and \(m) together") }
      if !Self.facilitators.contains(String(n.split(separator: " ")[0])) {
        guard key("\(n)*\(m)") == own, key("\(n) *ref 123") == own else { throw Wrong(description: "\(n)*\(m): \(key("\(n)*\(m)"))") }
      }
      return true
    }
  }

  @Test(
    "real-world spellings",
    arguments: [
      ("TAILSCALE INC", "n:tailscale"), ("TAILSCALE.COM 4155550100 US", "n:tailscale"), ("PADDLE.NET* TAILSCALE", "n:tailscale"),
      ("AL NOOR TRADING LLC", "n:al noor trading"), ("AL NOOR PHARMACY", "n:al noor pharmacy"), ("Al Noor Trading L.L.C.", "n:al noor trading"),
      ("PAYPAL *", "n:paypal"), ("PAYPAL *GOOGLE *DUOLINGO", "n:duolingo"), ("SQ *BLUE BOTTLE CAFE 12", "n:blue bottle cafe"),
      ("AMZN Mktp US*2K1AB3CD4", "n:amzn mktp"), ("PAYPAL *1PASSWORD", "n:1password"), ("PAYPAL *500PX", "n:500px"),
      ("GOOGLE*ADS1234567890", "n:ads1234567890"), ("SQ *CAFE21", "n:cafe21"), ("PAYPAL *TAILSCALE*ABC123", "n:tailscale"),
      ("TST CAFE ONE*ONLINE", "n:tst cafe one online"), ("*TAILSCALE", "n:tailscale"), ("**", ""), ("-7", "n:7"), ("\u{2014}", ""),
      ("CAFE NERO 0042 DUBAI AE", "n:cafe nero 0042 dubai"), ("7-ELEVEN 1234", "n:7-eleven"), ("123456", "n:123456"),
      ("www.tailscale.com", "n:tailscale"), ("INC", "n:inc"), ("US", "n:us"), ("مطعم السلام 12", "n:مطعم السلام"),
      ("ALPHA LIMITED EDITION BOOKS", "n:alpha limited edition books"), ("PAYPAL *NETFLIX", "d:netflix"), ("NETFLIX.COM", "d:netflix"),
      ("CAREEM RIDE", "d:careem"), ("CAREEM FOOD 12", "d:careem food"), ("طلبات", "d:talabat"),
      ("BLUE OCEAN TRDG EST", "n:blue ocean"), ("ZEN INC GARDEN", "n:zen inc garden"), ("ZEN GARDEN LLC 1234 AE", "n:zen garden"),
      ("SP * HOMEWARE STUDIO", "n:homeware studio"), ("GOOGLE *DUOLINGO", "n:duolingo"), ("DLO*TAILSCALE", "n:tailscale"),
      ("DLOCAL *FIGMA", "n:figma"), ("PAYU*HOMEWARE STUDIO", "n:homeware studio"), ("SOME SHOP*REF 123", "n:some shop"),
      ("AMZN MKTP US*9Z8YX7W", "n:amzn mktp"), ("GOOGLE*GSUITE1234", "n:gsuite1234"), ("PAYPAL *FIGMA*X12", "n:figma"),
      ("TST CAFE TWO*ONLINE", "n:tst cafe two online"), ("-", ""), ("*", ""), (".", ""), (" - ", ""), ("*-*", ""), ("", ""), (" \t ", ""),
    ])
  func spellings(raw: String, key: String) {
    #expect(Self.groups.key(raw: raw) == key)
  }

  @Test("other edges: rules never change keys, an entry with no display keys by its pattern, NFC and NFD stay apart")
  func edges() {
    let rule = RuleInput(id: "r1", patterns: ["careem"], match: "contains", category: "dining", priority: 10)
    #expect(Categorizer(rules: [rule], dictionary: Self.dictionary, categories: BuiltinCategories()).decide(merchantRaw: "CAREEM RIDE", direction: .debit).category == "dining")
    #expect(Self.groups.key(raw: "CAREEM RIDE") == "d:careem")
    let bare = MerchantDictionary(bundle: "2026.01.01-1", entries: [DictEntry(pattern: "tailscale", match: "contains", category: "subscriptions")], defects: [])
    #expect(MerchantGroup(dictionary: bare).key(raw: "TAILSCALE INC") == "e:contains:tailscale")
    #expect(!utf8Equal(Self.groups.key(raw: "CAF\u{00C9} BLEU"), Self.groups.key(raw: "CAFE\u{0301} BLEU")))
    #expect(Self.plain.key(raw: "TAILSCALE INC") == "n:tailscale")
    #expect(Self.groups.key(raw: String(repeating: "abcdefgh ", count: 60)).unicodeScalars.count == MerchantGroup.maxKeyRunes)
    #expect(Self.groups.key(raw: "SP AMAZING STORE*REF") != Self.groups.key(raw: "SP OTHER STORE*REF"))
    #expect(Self.groups.key(raw: "GOOGLE PLAY*WEB") != Self.groups.key(raw: "GOOGLE CLOUD*WEB"))
    let hit = Matcher.firstHit("CAREEM FOOD 12", Matcher.prepare(rules: [], entries: Self.dictionary.entries))
    #expect(hit?.display == "Careem Food")
  }

  @Test("each display name of the bundled dictionary has one category")
  func displayNamesHaveOneCategory() {
    var categories: [ExactKey: String] = [:]
    for e in Self.dictionary.entries {
      let k = ExactKey(Canon.canonical(e.display ?? ""))
      if let c = categories[k] {
        #expect(utf8Equal(c, e.category), "\(k.value): \(c) and \(e.category)")
      } else {
        categories[k] = e.category
      }
    }
    #expect(!categories.keys.contains(ExactKey("")))
  }
}
