import Foundation
import Testing

@testable import CoreBrokers

private func fits(_ text: String, maxBytes: Int = 1 << 20, maxTag: Int = 16) -> Bool {
  FlexLimits.fits(Data(text.utf8), maxBytes: maxBytes, maxTag: maxTag)
}

@Suite("FlexLimits")
struct FlexLimitsTests {
  @Test("a body is measured in bytes, up to the limit and no further")
  func bodySize() {
    #expect(FlexLimits.fits(Data(count: 100), maxBytes: 100, maxTag: 16))
    #expect(!FlexLimits.fits(Data(count: 101), maxBytes: 100, maxTag: 16))
    #expect(FlexLimits.fits(Data(), maxBytes: 0, maxTag: 16))
    // The size is checked before anything is read.
    #expect(!FlexLimits.fits(Data(count: FlexLimits.maxBodyBytes + 1)))
  }

  @Test("a tag is measured from its \"<\" to its \">\", both counted")
  func tagSize() {
    // 16 bytes: <a b="1234567"/>
    #expect(fits("<a b=\"1234567\"/>"))
    #expect(!fits("<a b=\"12345678\"/>"))
    #expect(fits("<r>" + String(repeating: "<a b=\"1234567\"/>", count: 100) + "</r>"))
    // Text between tags is no tag, however long.
    #expect(fits("<r>" + String(repeating: "x", count: 1000) + "</r>"))
    #expect(fits(String(repeating: ">", count: 100) + "<r>\"'</r>"))
    // A tag that never ends is measured to the end of the data.
    #expect(fits("<a b=\"1234"))
    #expect(!fits("<a b=\"12345678901234567890"))
  }

  @Test("a quote holds a \">\" inside its tag; outside a tag a quote is text")
  func quotes() {
    #expect(!fits("<a b=\"1>2>3>4>5>6\"/>"))
    #expect(!fits("<a b='1>2>3>4>5>6'/>"))
    // One kind of quote inside the other is text.
    #expect(!fits("<a b='\"1>2>3>4>5'/>"))
    #expect(fits("<r>it's \"x\"</r><a/>"))
  }

  @Test("comments, CDATA sections and processing instructions are not tags")
  func notTags() {
    let long = String(repeating: "y", count: 100)
    #expect(fits("<r><!--\(long) <a b=\"\(long)\"> --></r>"))
    #expect(fits("<r><![CDATA[\(long)>\(long)]]></r>"))
    #expect(fits("<?xml version=\"1.0\" note=\"\(long)\"?><r/>"))
    // What follows one is measured again.
    #expect(!fits("<!-- x --><a b=\"\(long)\"/>"))
    #expect(!fits("<![CDATA[x]]><a b=\"\(long)\"/>"))
    // A comment that never ends runs to the end of the data.
    #expect(fits("<r><!--\(long)"))
    // A document type is a tag, and so is each of its declarations.
    #expect(!fits("<!DOCTYPE r [<!ENTITY e \"\(long)\">]><r/>", maxTag: 64))
    #expect(fits("<!DOCTYPE r><r/>"))
  }

  @Test("UTF-16 is read in code units, with or without a byte order mark")
  func utf16() {
    func data(_ text: String, bigEndian: Bool, mark: Bool) -> Data {
      var bytes: [UInt8] = mark ? (bigEndian ? [0xfe, 0xff] : [0xff, 0xfe]) : []
      for unit in text.utf16 { bytes += bigEndian ? [UInt8(unit >> 8), UInt8(unit & 0xff)] : [UInt8(unit & 0xff), UInt8(unit >> 8)] }
      return Data(bytes)
    }
    for (bigEndian, mark) in [(false, true), (true, true), (false, false), (true, false)] {
      // 8 units are 16 bytes.
      #expect(FlexLimits.fits(data("<a b=\"123\"/>", bigEndian: bigEndian, mark: mark), maxTag: 24))
      #expect(!FlexLimits.fits(data("<a b=\"12345678\"/>", bigEndian: bigEndian, mark: mark), maxTag: 24))
      #expect(FlexLimits.fits(data("<r><!--\(String(repeating: "z", count: 50))--></r>", bigEndian: bigEndian, mark: mark), maxTag: 24))
      // U+223E is the bytes 0x22 and 0x3E: neither a quote nor a ">" when read as one unit.
      #expect(!FlexLimits.fits(data("<a b=\"\u{223E}\u{223E}\u{223E}\u{223E}\u{223E}\u{223E}\"/>", bigEndian: bigEndian, mark: mark), maxTag: 24))
    }
    // An odd byte at the end is not read.
    #expect(FlexLimits.fits(Data([0xff, 0xfe, 0x3c, 0x00, 0x61]), maxTag: 24))
  }
}
