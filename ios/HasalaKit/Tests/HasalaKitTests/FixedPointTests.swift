@testable import HasalaModels
import Testing

@Suite("Fixed point for units and prices")
struct FixedPointTests {
  @Test func typedTextBecomesMillionths() {
    #expect(FixedPoint.micro(from: "45") == 45_000_000)
    #expect(FixedPoint.micro(from: "1,200") == 1_200_000_000)
    #expect(FixedPoint.micro(from: "13.45") == 13_450_000)
    #expect(FixedPoint.micro(from: "0.3542") == 354_200)
    #expect(FixedPoint.micro(from: ".5") == 500_000)
    #expect(FixedPoint.micro(from: "5.") == 5_000_000)
    #expect(FixedPoint.micro(from: "0.000001") == 1)
    #expect(FixedPoint.micro(from: "0") == 0)
    #expect(FixedPoint.micro(from: "١٢٫٥") == 12_500_000)
  }

  @Test func textThatIsNotAFigureIsRefused() {
    #expect(FixedPoint.micro(from: "") == nil)
    #expect(FixedPoint.micro(from: ".") == nil)
    #expect(FixedPoint.micro(from: "0.0000001") == nil)
    #expect(FixedPoint.micro(from: "1.2.3") == nil)
    #expect(FixedPoint.micro(from: "-1") == nil)
    #expect(FixedPoint.micro(from: "12 shares") == nil)
    #expect(FixedPoint.micro(from: "1e3") == nil)
    #expect(FixedPoint.micro(from: "9999999999999") == nil)
  }

  @Test func aDecimalCommaIsReadWhereTheLocaleUsesOne() {
    #expect(FixedPoint.micro(from: "13,45", decimalSeparator: ",") == 13_450_000)
    #expect(FixedPoint.micro(from: "0,354200", decimalSeparator: ",") == 354_200)
    #expect(FixedPoint.micro(from: "13,45") == 1_345_000_000)
  }

  @Test func moneyTextUsesTheHouseParser() {
    #expect(FixedPoint.minor(from: "12,240.00") == 12_240_00)
    #expect(FixedPoint.minor(from: "5.5") == 5_50)
    #expect(FixedPoint.minor(from: "5.555") == nil)
    #expect(FixedPoint.minor(from: "12,5", decimalSeparator: ",") == 12_50)
    #expect(FixedPoint.minor(from: "12,240.00") == MoneyFormat.parseMinor("12,240.00"))
  }

  @Test func unitsShowUpToFourDecimalsWithNoTrailingZeros() {
    #expect(FixedPoint.unitsText(micro: 45_000_000) == "45")
    #expect(FixedPoint.unitsText(micro: 1_200_000_000) == "1,200")
    #expect(FixedPoint.unitsText(micro: 354_200) == "0.3542")
    #expect(FixedPoint.unitsText(micro: 1_500_000) == "1.5")
    #expect(FixedPoint.unitsText(micro: 2_050_000) == "2.05")
    #expect(FixedPoint.unitsText(micro: 0) == "0")
  }

  @Test func unitsRoundHalfUpAtTheFifthDecimal() {
    #expect(FixedPoint.unitsText(micro: 354_249) == "0.3542")
    #expect(FixedPoint.unitsText(micro: 354_250) == "0.3543")
    #expect(FixedPoint.unitsText(micro: 999_999_950) == "1,000")
    // Too small for four decimals but not nothing: dust never reads as zero (11.6).
    #expect(FixedPoint.unitsText(micro: 49) == "<0.0001")
    #expect(FixedPoint.unitsText(micro: 50) == "0.0001")
    #expect(FixedPoint.unitsText(micro: 0) == "0")
  }

  @Test func aShortPositionKeepsItsMinusSign() {
    #expect(FixedPoint.unitsText(micro: -5_000_000) == "\u{2212}5")
    #expect(FixedPoint.unitsText(micro: -49) == "<0.0001")
    #expect(FixedPoint.worthMinor(unitsMicro: -5_000_000, priceMicro: 10_000_000) == -50_00)
  }

  @Test func pricesShowTwoDecimalsAndUpToFourUnderOne() {
    #expect(FixedPoint.priceText(micro: 168_000_000) == "168.00")
    #expect(FixedPoint.priceText(micro: 13_450_000) == "13.45")
    #expect(FixedPoint.priceText(micro: 125_800_000) == "125.80")
    #expect(FixedPoint.priceText(micro: 1_234_567_000) == "1,234.57")
    #expect(FixedPoint.priceText(micro: 1_005_000) == "1.01")
    #expect(FixedPoint.priceText(micro: 1_004_999) == "1.00")
    #expect(FixedPoint.priceText(micro: 354_200) == "0.3542")
    #expect(FixedPoint.priceText(micro: 500_000) == "0.50")
    #expect(FixedPoint.priceText(micro: 5_000) == "0.005")
    #expect(FixedPoint.priceText(micro: 50) == "0.0001")
    #expect(FixedPoint.priceText(micro: 49) == "<0.0001")
    #expect(FixedPoint.priceText(micro: 999_999) == "1.00")
    #expect(FixedPoint.priceText(micro: 0) == "0.00")
  }

  @Test func worthIsUnitsTimesPriceRoundedHalfUp() {
    #expect(FixedPoint.worthMinor(unitsMicro: 45_000_000, priceMicro: 168_000_000) == 7_560_00)
    #expect(FixedPoint.worthMinor(unitsMicro: 1_200_000_000, priceMicro: 13_450_000) == 16_140_00)
    #expect(FixedPoint.worthMinor(unitsMicro: 1_000_000, priceMicro: 5_000) == 1)
    #expect(FixedPoint.worthMinor(unitsMicro: 1_000_000, priceMicro: 4_999) == 0)
    #expect(FixedPoint.worthMinor(unitsMicro: 333_333, priceMicro: 3_000_001) == 1_00)
    #expect(FixedPoint.worthMinor(unitsMicro: 354_200, priceMicro: 604_000_000) == 213_94)
    #expect(FixedPoint.worthMinor(unitsMicro: 0, priceMicro: 168_000_000) == 0)
  }

  @Test func aLargeProductStaysExact() {
    let million: Int64 = 1_000_000_000_000
    #expect(FixedPoint.worthMinor(unitsMicro: million, priceMicro: million) == 100_000_000_000_000)
    #expect(FixedPoint.worthMinor(unitsMicro: .max, priceMicro: .max) == .max)
  }

  @Test func thePriceOfOneUnitComesFromWhatWasPaid() {
    #expect(FixedPoint.priceMicro(amountMinor: 5_445_00, unitsMicro: 45_000_000) == 121_000_000)
    #expect(FixedPoint.priceMicro(amountMinor: 3_145_00, unitsMicro: 25_000_000) == 125_800_000)
    #expect(FixedPoint.priceMicro(amountMinor: 1_00, unitsMicro: 3_000_000) == 333_333)
    #expect(FixedPoint.priceMicro(amountMinor: 2_00, unitsMicro: 3_000_000) == 666_667)
    #expect(FixedPoint.priceMicro(amountMinor: 5_445_00, unitsMicro: 0) == nil)
  }

  @Test func aFieldStartsFromAPlainFigure() {
    #expect(FixedPoint.draft(micro: 1_200_000_000) == "1200")
    #expect(FixedPoint.draft(micro: 13_450_000) == "13.45")
    #expect(FixedPoint.draft(micro: 354_200) == "0.3542")
    #expect(FixedPoint.draft(micro: 1) == "0.000001")
    #expect(FixedPoint.micro(from: FixedPoint.draft(micro: 13_450_000)) == 13_450_000)
  }
}
