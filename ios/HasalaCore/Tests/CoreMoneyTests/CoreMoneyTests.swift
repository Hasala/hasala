import Testing

@testable import CoreMoney

// The grammar, arithmetic, apportioning and draft rules are in MoneySpec.swift.

@Suite("currency table and display words")
struct CurrencyTests {
  @Test("CurrencyCode is three upper-case ASCII letters; exponents follow table v1")
  func currency() {
    #expect(CurrencyCode("AED") != nil && CurrencyCode("aed") == nil && CurrencyCode("AE") == nil)
    #expect(CurrencyCode("AEDX") == nil && CurrencyCode("ÄED") == nil)
    #expect(MinorExponent.v1(.aed) == 2)
    #expect(MinorExponent.v1(CurrencyCode("KWD")!) == 3)
    #expect(MinorExponent.v1(CurrencyCode("JPY")!) == 0)
    #expect(MinorExponent.v1(CurrencyCode("XYZ")!) == 2)
    for code in ["AED", "KWD", "JPY"] {
      #expect(MoneyFormat.exponentRange.contains(MinorExponent.v1(CurrencyCode(code)!)))
    }
  }

  @Test("formatMoney and signedMinor")
  func formatMoney() {
    #expect(MoneyFormat.formatMinor(.min) == "\u{2212}92,233,720,368,547,758.08")
    #expect(MoneyFormat.formatMoney(123_456, currency: "AED") == "AED 1,234.56")
    #expect(MoneyFormat.formatMoney(123_456, currency: "") == "1,234.56")
    #expect(MoneyFormat.signedMinor(.debit, 2450) == ("\u{2212}24.50", .out))
    #expect(MoneyFormat.signedMinor(.credit, 500_000) == ("+5,000.00", .in))
    #expect(MoneyFormat.signedMinor(.unparsed, 0) == ("\u{2014}", .none))
  }
}
