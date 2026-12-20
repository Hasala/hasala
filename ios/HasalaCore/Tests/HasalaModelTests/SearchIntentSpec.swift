import CoreCategorize
import Foundation
import HasalaSpec
import Testing

@testable import HasalaModel

/// How a model's reply becomes a search intent (before grounding in the query's words).
///
/// - Amounts are dirhams written plainly: optional AED/aed/Dhs/dhs/DHS, grouping commas, at most
///   nine whole digits and two decimals; they become integer fils. Anything else is no amount.
/// - Merchants: the listed merchants the reply names, matched case-insensitively and trimmed, in
///   the vocabulary's spelling; when it names none of them, the names as typed (trimmed, at least
///   two characters). Either way without case-insensitive repeats.
/// - A category is kept only as a known id or name, and becomes the id.
/// - A minimum above the maximum is swapped.
/// - A period needing a month (1-12) or a day count (1-366) without a valid one is dropped to any;
///   month and year go only with a month, days only with a day count.
/// - The vocabulary keeps the first spelling of each merchant, up to its limit.
@Suite("search intent spec")
struct SearchIntentSpec {
  static let vocabulary = SearchVocabulary(
    today: "Saturday 10 October 2026",
    categories: [.init(id: "groceries", name: "Groceries"), .init(id: "dining", name: "Dining")],
    merchants: ["Carrefour", "Starbucks", "Common Grounds", "carrefour"])

  struct Amount { let text: String; let fils: Int64? }

  nonisolated(unsafe) static let amount: Gen<Amount> = Gen.oneOf([
    zip(zip(Gen.oneOf([Gen<Int64>.int(0...999_999_999), Gen<Int64>.int(0...3)]), Gen<Int>.int(0...2), Gen<Int64>.int(0...99)), zip(Gen.element(of: ["", "AED", "AED ", "aed", "Dhs ", "dhs", "DHS "]), Gen.bool, Gen.element(of: ["", " "])))
      .map { n, style in
        let (whole, decimals, cents) = n
        let (prefix, grouped, pad) = style
        let plain = Array(String(whole))
        let digits = grouped
          ? String(plain.enumerated().flatMap { k, c in k > 0 && (plain.count - k) % 3 == 0 ? [",", c] : [c] }) : String(plain)
        let fraction = decimals == 0 ? "" : decimals == 1 ? ".\(cents % 10)" : "." + (cents < 10 ? "0\(cents)" : "\(cents)")
        let fils = whole * 100 + (decimals == 0 ? 0 : decimals == 1 ? (cents % 10) * 10 : cents)
        return Amount(text: pad + prefix + digits + fraction + pad, fils: fils)
      },
    Gen.element(of: ["12.505", "-5", "1e3", "", "٥٠", "9999999999", "1.", ".5", "12.3.4", "AED", "five", "1 000"]).map { Amount(text: $0, fils: nil) },
  ])

  @Test("amounts become fils exactly, and anything else is no amount")
  func amounts() throws {
    try forAll(Self.amount, count: 400) { a in
      SearchQueryParser.fils(a.text) == a.fils
    }
  }

  @Test("merchants, category, amounts and periods follow the reply only as far as they are valid")
  func intents() throws {
    let merchant = Gen.oneOf([
      Gen.element(of: ["Carrefour", "CARREFOUR", " starbucks ", "Common Grounds", "common grounds"]),
      Gen.element(of: ["coffee", " Waitrose ", "x", "waitrose", "Zuma", ""]),
    ])
    let reply = zip(
      zip(merchant.array(max: 5), Gen.element(of: [nil, "dining", "Groceries", "DINING", "coffee"]), zip(Self.amount.optional(), Self.amount.optional())),
      zip(Gen.element(of: SearchPeriod.allCases), Gen<Int>.int(-1...14).optional(), Gen<Int>.int(1990...2110).optional()),
      Gen<Int>.int(-1...400).optional()
    ).map { a, b, days in
      let (merchants, category, amounts) = a
      let (period, month, year) = b
      return SearchModelReply(
        merchants: merchants, category: category, minimumAmount: amounts.0?.text, maximumAmount: amounts.1?.text,
        period: period, month: month, year: year, days: days)
    }
    try forAll(reply, count: 400) { r in
      let i = SearchQueryParser.intent(r, vocabulary: Self.vocabulary)
      func dedupe(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0.lowercased()).inserted }
      }
      let trimmed = r.merchants.map { $0.trimmingCharacters(in: .whitespaces) }
      let listed = trimmed.compactMap { m in Self.vocabulary.merchants.first { $0.lowercased() == m.lowercased() } }
      let merchants = dedupe(listed.isEmpty ? trimmed.filter { $0.count >= 2 } : listed)
      guard i.merchants == merchants else { throw SpecFailure("merchants \(i.merchants), want \(merchants)") }

      let category = r.category.flatMap { c in
        Self.vocabulary.categories.first { $0.id == c || $0.name.lowercased() == c.lowercased() }?.id
      }
      guard i.category == category else { throw SpecFailure("category \(String(describing: i.category))") }

      let bounds = [r.minimumAmount.flatMap(SearchQueryParser.fils), r.maximumAmount.flatMap(SearchQueryParser.fils)]
      let ordered = bounds[0] != nil && bounds[1] != nil && bounds[0]! > bounds[1]! ? [bounds[1], bounds[0]] : bounds
      guard [i.minimumFils, i.maximumFils] == ordered else { throw SpecFailure("bounds \(bounds)") }

      let month = r.month.flatMap { (1...12).contains($0) ? $0 : nil }
      let days = r.days.flatMap { (1...366).contains($0) ? $0 : nil }
      let period: SearchPeriod = (r.period == .month && month == nil) || (r.period == .lastDays && days == nil) ? .any : r.period
      let year = r.year.flatMap { (2000...2100).contains($0) ? $0 : nil }
      return i.period == period && i.month == (period == .month ? month : nil)
        && i.year == (period == .month ? year : nil) && i.days == (period == .lastDays ? days : nil)
    }
  }

  @Test("the vocabulary keeps the first spelling of each merchant, up to its limit")
  func vocabularyMerchants() throws {
    let names = Gen.element(of: ["Carrefour", "carrefour", "Zuma", "ZUMA", "Noon", "m"]).array(max: 10)
    try forAll(zip(names, Gen<Int>.int(0...200)), count: 200) { list, extra in
      let all = list + (0..<extra).map { "m\($0)" }
      var seen = Set<String>()
      let want = Array(all.filter { seen.insert($0.lowercased()).inserted }.prefix(SearchVocabulary.merchantLimit))
      return SearchVocabulary(today: "", categories: [], merchants: all).merchants == want
    }
  }
}

struct SpecFailure: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}
