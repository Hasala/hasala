import Testing

@testable import CoreBrokers

@Suite("FlexDecimal")
struct FlexDecimalTests {
  @Test(
    "a decimal string becomes a whole number of 10^-scale, exactly",
    arguments: [
      ("0", 6, Int64(0)),
      ("45", 6, 45_000_000),
      ("168.00", 6, 168_000_000),
      ("168.5", 6, 168_500_000),
      ("0.3542", 6, 354_200),
      ("13.45", 6, 13_450_000),
      ("5445", 2, 544_500),
      ("5445.0", 2, 544_500),
      ("1086.64", 2, 108_664),
      ("0.01", 2, 1),
      ("007.50", 2, 750),
      ("12", 0, 12),
      ("0.000001", 6, 1),
      ("9223372036854.775807", 6, Int64.max),
      ("92233720368547758.07", 2, Int64.max),
      ("9223372036854775807", 0, Int64.max),
    ])
  func exact(text: String, scale: Int, want: Int64) {
    #expect(FlexDecimal.parse(text, scale: scale) == want)
  }

  @Test(
    "more digits than the scale holds round half up, a half going away from zero",
    arguments: [
      ("51.730897778", 2, Int64(5173)),
      ("30.702569078", 2, 3070),
      ("1.005", 2, 101),
      ("1.004999999999999999999999", 2, 100),
      ("0.005", 2, 1),
      ("0.0049", 2, 0),
      ("0.0005", 2, 0),
      ("2.5", 0, 3),
      ("2.4999", 0, 2),
      ("0.5", 0, 1),
      ("0.49", 0, 0),
      ("0.12345678", 6, 123_457),
      ("0.0000005", 6, 1),
      ("0.00000049", 6, 0),
      ("0.99999999", 6, 1_000_000),
      ("99.995", 2, 10_000),
      ("0.000000000000000000000000000001", 6, 0),
      ("-1.005", 2, -101),
      ("-0.005", 2, -1),
      ("-0.0049", 2, 0),
      ("-2.5", 0, -3),
      ("-51.730897778", 2, -5173),
    ])
  func halfUp(text: String, scale: Int, want: Int64) {
    #expect(FlexDecimal.parse(text, scale: scale) == want)
  }

  @Test(
    "a sign is read, and minus nothing is nothing",
    arguments: [
      ("-100", 6, Int64(-100_000_000)),
      ("-3440.5", 2, -344_050),
      ("-0.000012", 6, -12),
      ("+7", 2, 700),
      ("-0", 2, 0),
      ("-0.00", 6, 0),
      ("-9223372036854.775808", 6, Int64.min),
    ])
  func signed(text: String, scale: Int, want: Int64) {
    #expect(FlexDecimal.parse(text, scale: scale) == want)
  }

  @Test(
    "white space around a number, a bare point and grouped thousands are read",
    arguments: [
      (" 168.00 ", 6, Int64(168_000_000)),
      ("\t45\n", 6, 45_000_000),
      (".5", 2, 50),
      ("5.", 2, 500),
      ("-.25", 2, -25),
      ("1,234.56", 2, 123_456),
      ("12,345,678", 0, 12_345_678),
      ("-1,000", 2, -100_000),
      ("999,999.999999", 6, 999_999_999_999),
    ])
  func tolerated(text: String, scale: Int, want: Int64) {
    #expect(FlexDecimal.parse(text, scale: scale) == want)
  }

  @Test(
    "a power of ten moves the point",
    arguments: [
      ("1E-7", 6, Int64(0)),
      ("5E-7", 6, 1),
      ("1.2E-5", 6, 12),
      ("1.5E3", 2, 150_000),
      ("1.5e+3", 2, 150_000),
      ("-2.5E-1", 2, -25),
      ("0E0", 2, 0),
      ("0E999", 2, 0),
      ("1E-999", 6, 0),
      ("12345E-2", 2, 12_345),
    ])
  func exponent(text: String, scale: Int, want: Int64) {
    #expect(FlexDecimal.parse(text, scale: scale) == want)
  }

  @Test(
    "blank text is not a number",
    arguments: ["", " ", "   ", "\t", "\n"])
  func blank(text: String) {
    #expect(FlexDecimal.parse(text, scale: 2) == nil)
    #expect(FlexDecimal.micro(text) == nil)
    #expect(FlexDecimal.minor(text) == nil)
  }

  @Test(
    "anything else is refused, never guessed",
    arguments: [
      "abc", "12abc", "abc12", "1.2.3", "1..2", "--1", "+-1", "1-", "-", "+", ".", "-.", "E5", "1E", "1E+", "1E1.5",
      "1E1000", "0x10", "1 000", "1 .5", "- 5", "1,23", "1,2345", "12,34.5", "1234,56", ",123", "1,,234", "1,234,",
      "0,123", "1.234,5", "1.5,000", "N/A", "--", "NaN", "inf", "Infinity", "١٢٣", "１２３", "1٫5", "$5", "5%", "(5)", "5 USD",
      "1_000", "1'000", "½",
    ])
  func garbage(text: String) {
    #expect(FlexDecimal.parse(text, scale: 6) == nil)
    #expect(FlexDecimal.parse(text, scale: 2) == nil)
  }

  @Test("a number that does not fit in Int64 is refused, not wrapped")
  func tooLarge() {
    #expect(FlexDecimal.parse("9223372036854775808", scale: 0) == nil)
    #expect(FlexDecimal.parse("-9223372036854775809", scale: 0) == nil)
    #expect(FlexDecimal.parse("9223372036854.775808", scale: 6) == nil)
    #expect(FlexDecimal.parse("9223372036854.7758075", scale: 6) == nil)
    #expect(FlexDecimal.parse("92233720368547758.075", scale: 2) == nil)
    #expect(FlexDecimal.parse("99999999999999999999999999999999", scale: 2) == nil)
    #expect(FlexDecimal.parse("1E19", scale: 0) == nil)
    #expect(FlexDecimal.parse("1E400", scale: 0) == nil)
    #expect(FlexDecimal.parse(String(repeating: "9", count: 200), scale: 0) == nil)
  }

  @Test("the scale is 0 to 18")
  func scales() {
    #expect(FlexDecimal.parse("1", scale: -1) == nil)
    #expect(FlexDecimal.parse("1", scale: 19) == nil)
    #expect(FlexDecimal.parse("1", scale: 18) == 1_000_000_000_000_000_000)
    #expect(FlexDecimal.parse("0.123456789012345678", scale: 18) == 123_456_789_012_345_678)
    #expect(FlexDecimal.micro("2.5") == 2_500_000)
    #expect(FlexDecimal.minor("2.5") == 250)
    #expect(FlexDecimal.microScale == 6)
    #expect(FlexDecimal.minorScale == 2)
  }

  @Test("the wide form keeps what Int64 cannot, up to the digits asked for")
  func wide() {
    #expect(FlexDecimal.wide("9223372036854775808", scale: 12, maxDigits: 36) == 9_223_372_036_854_775_808_000_000_000_000)
    #expect(FlexDecimal.wide("0.5", scale: 12, maxDigits: 24) == 500_000_000_000)
    #expect(FlexDecimal.wide("1000000000000", scale: 12, maxDigits: 24) == nil)
    #expect(FlexDecimal.wide("999999999999.9999999999995", scale: 12, maxDigits: 24) == 1_000_000_000_000_000_000_000_000)
    #expect(FlexDecimal.wide("-7", scale: 6, maxDigits: 12) == -7_000_000)
    #expect(FlexDecimal.wide("x", scale: 6, maxDigits: 12) == nil)
  }

  @Test("division rounds half up")
  func division() {
    #expect(FlexDecimal.dividedHalfUp(7, by: 2) == 4)
    #expect(FlexDecimal.dividedHalfUp(5, by: 2) == 3)
    #expect(FlexDecimal.dividedHalfUp(5, by: 3) == 2)
    #expect(FlexDecimal.dividedHalfUp(4, by: 3) == 1)
    #expect(FlexDecimal.dividedHalfUp(0, by: 9) == 0)
    #expect(FlexDecimal.dividedHalfUp(9_543_750_000_000_000, by: 10_000_000_000) == 954_375)
  }

  @Test("division cannot overflow, up to the largest Int128 over 1")
  func divisionAtTheLimit() {
    let max = Int128.max
    #expect(FlexDecimal.dividedHalfUp(max, by: 1) == max)
    // Int128.max is odd: half of it is a half, rounded up.
    #expect(FlexDecimal.dividedHalfUp(max, by: 2) == max / 2 + 1)
    #expect(FlexDecimal.dividedHalfUp(max - 1, by: 2) == max / 2)
    #expect(FlexDecimal.dividedHalfUp(max, by: max) == 1)
    #expect(FlexDecimal.dividedHalfUp(max - 1, by: max) == 1)
    // Just under a half and just over one, of the largest denominator.
    #expect(FlexDecimal.dividedHalfUp(max / 2, by: max) == 0)
    #expect(FlexDecimal.dividedHalfUp(max / 2 + 1, by: max) == 1)
    #expect(FlexDecimal.dividedHalfUp(0, by: max) == 0)
    // Two Int64 extremes multiplied, shared over one of them.
    let product = Int128(Int64.max) * Int128(Int64.max)
    #expect(FlexDecimal.dividedHalfUp(2 * product, by: Int128(Int64.max)) == 2 * Int128(Int64.max))
  }

  @Test("a number is its digits and where the point stands")
  func digits() throws {
    let n = try #require(FlexDecimal.Number("-0012.3400"))
    #expect(n.negative && n.digits == [1, 2, 3, 4, 0, 0] && n.point == 2)
    let small = try #require(FlexDecimal.Number("0.00042"))
    #expect(!small.negative && small.digits == [4, 2] && small.point == -3)
    let zero = try #require(FlexDecimal.Number("-0.000"))
    #expect(!zero.negative && zero.digits.isEmpty && zero.point == 0)
  }
}
