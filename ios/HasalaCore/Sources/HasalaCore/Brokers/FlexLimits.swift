import Foundation

// How much of an answer from Interactive Brokers is read at most, so that a broken or hostile
// answer cannot hold the phone's memory or its time.
enum FlexLimits {
  /// The most a body may hold. A Last Business Day report is kilobytes, a few MiB for a very large
  /// account; this is far above both.
  static let maxBodyBytes = 16 << 20

  /// The most one tag may hold, from its "<" to its ">". A row with every field ticked is a few
  /// KiB. XMLParser checks the attributes of one element against each other, which takes time that
  /// grows with the square of their number, so a longer tag is refused before anything is parsed.
  static let maxTagBytes = 16 << 10

  /// Whether `data` keeps to both limits. A comment, a CDATA section or a processing instruction
  /// is not a tag and is not measured; a quoted attribute value may hold a ">" and still counts in
  /// its tag. UTF-16 is read in its own code units, measured in bytes; any other encoding a report
  /// may use keeps "<", ">" and quotes as single ASCII bytes. What is not well formed is left for
  /// the parser to refuse.
  static func fits(_ data: Data, maxBytes: Int = maxBodyBytes, maxTag: Int = maxTagBytes) -> Bool {
    guard data.count <= maxBytes else { return false }
    return data.withUnsafeBytes { tagsFit($0, maxTag: maxTag) }
  }

  private static func tagsFit(_ b: UnsafeRawBufferPointer, maxTag: Int) -> Bool {
    let n = b.count
    // The width of a code unit, its byte order, and where the text starts.
    var width = 1
    var bigEndian = false
    var i = 0
    if n >= 2, b[0] == 0xfe, b[1] == 0xff {
      (width, bigEndian, i) = (2, true, 2)
    } else if n >= 2, b[0] == 0xff, b[1] == 0xfe {
      (width, bigEndian, i) = (2, false, 2)
    } else if n >= 2, b[0] == 0x00, b[1] == 0x3c {
      (width, bigEndian) = (2, true)
    } else if n >= 2, b[0] == 0x3c, b[1] == 0x00 {
      (width, bigEndian) = (2, false)
    }
    func unit(_ at: Int) -> UInt16 {
      width == 1 ? UInt16(b[at]) : bigEndian ? UInt16(b[at]) << 8 | UInt16(b[at + 1]) : UInt16(b[at + 1]) << 8 | UInt16(b[at])
    }
    // Whether the ASCII text `s` stands at `at`.
    func starts(_ s: StaticString, at: Int) -> Bool {
      let count = s.utf8CodeUnitCount
      guard at + count * width <= n else { return false }
      for k in 0..<count where unit(at + k * width) != UInt16(s.utf8Start[k]) { return false }
      return true
    }
    // Where the text after the next `end` starts; the end of the data when there is none.
    func after(_ end: StaticString, from: Int) -> Int {
      var j = from
      while j + width <= n {
        if starts(end, at: j) { return j + end.utf8CodeUnitCount * width }
        j += width
      }
      return n
    }

    var open = -1  // where the tag being read starts; -1 outside a tag
    var quote: UInt16 = 0
    while i + width <= n {
      let c = unit(i)
      if open < 0 {
        if c == 0x3c {
          if starts("<!--", at: i) {
            i = after("-->", from: i + 4 * width)
            continue
          }
          if starts("<![CDATA[", at: i) {
            i = after("]]>", from: i + 9 * width)
            continue
          }
          if starts("<?", at: i) {
            i = after("?>", from: i + 2 * width)
            continue
          }
          open = i
          quote = 0
        }
      } else {
        if i + width - open > maxTag { return false }
        if quote != 0 {
          if c == quote { quote = 0 }
        } else if c == 0x22 || c == 0x27 {
          quote = c
        } else if c == 0x3e {
          open = -1
        }
      }
      i += width
    }
    return true
  }
}
