import Testing

@testable import HasalaText

// Trims, collapse, ordering, runes, ASCII helpers and the Label/Note/Token rules are in
// TextSpec.swift.
@Suite("scalar sets")
struct ScalarSetTests {
  @Test("Go's IsSpace has exactly 25 members; NEL in, BOM out")
  func goSpace() {
    #expect(ScalarSet.goSpace.members.count == 25)
    #expect(ScalarSet.goSpace.contains(0x85))
    #expect(!ScalarSet.goSpace.contains(0xfeff))
    #expect(!ScalarSet.goSpace.contains(0x200b))
  }

  @Test("the forbidden set is the fixed 03c §1.6 list")
  func forbidden() {
    for v: UInt32 in [0x00, 0x1f, 0x7f, 0x80, 0x9f, 0x2028, 0x2029, 0x202a, 0x202e, 0x2066, 0x2069, 0xfeff, 0xfffe, 0xffff] {
      #expect(ScalarSet.forbidden.contains(v))
    }
    for v: UInt32 in [0x20, 0x41, 0x200e, 0x200f, 0x061c, 0xa0, 0x202f, 0x206a] {
      #expect(!ScalarSet.forbidden.contains(v))
    }
    #expect(ScalarSet.forbidden.members.count == 32 + 1 + 32 + 2 + 5 + 4 + 3)
  }
}

@Suite("Go case")
struct CompareTests {
  @Test("Go's simple lower case: one scalar per scalar, no Final_Sigma context")
  func goLower() {
    #expect(GoCase.lower("CARREFOUR") == "carrefour")
    #expect(GoCase.lower("\u{130}") == "i")
    #expect(GoCase.lower("ΟΔΟΣ") == "οδοσ")
    #expect(GoCase.lower("مرحبا") == "مرحبا")
  }
}
