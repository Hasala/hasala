import HasalaModels
import Testing

@testable import HasalaDesign

@Suite("Amount entry")
struct KeypadTests {
  // What any run of keys does is AmountTextSpec; these pin the voice and the region's comma.
  @Test func voiceOverReadsDirhams() {
    #expect(AmountEntry(typing: "48").spoken() == "48 dirhams")
    #expect(AmountEntry(typing: "25000").spoken() == "25,000 dirhams")
    #expect(AmountEntry(typing: "5").spoken(unit: "USD") == "USD 5")
  }

  @Test func aTypedCommaIsThePointWhereTheRegionUsesOne() {
    #expect(AmountEntry(editing: "12,", previous: "12", decimalSeparator: ",").text == "12.")
    #expect(AmountEntry(editing: "12.5", previous: "12.", decimalSeparator: ",").minor == 12_50)
    #expect(AmountEntry(editing: "12,5", previous: "", decimalSeparator: ",").minor == 12_50)
    #expect(AmountEntry(editing: "1,800,", previous: "1,800", decimalSeparator: ",").text == "1800.")
    #expect(AmountEntry(editing: "1,8005", previous: "1,800", decimalSeparator: ",").text == "18005")
  }

  @Test func deletingKeepsThousandsCommasOutOfTheFigure() {
    #expect(AmountEntry(editing: "1,80", previous: "1,800", decimalSeparator: ",").text == "180")
    #expect(AmountEntry(editing: "1,80", previous: "1,800", decimalSeparator: ".").text == "180")
  }

  @Test func aPointRegionIgnoresATypedComma() {
    #expect(AmountEntry(editing: "12,5", previous: "12", decimalSeparator: ".").text == "125")
  }

}
