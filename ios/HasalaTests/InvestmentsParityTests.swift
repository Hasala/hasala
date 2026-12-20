import CoreDomain
import CorePrimitives
import CoreTime
import Foundation
import HasalaMocks
import HasalaModels
import Testing

@testable import Hasala

// Contract 11.7: the Kit refuses what the op author refuses. The same names, places, notes, dates and
// statements go to the Kit's refusals and to `OpAuthor`, handed over the way the live author hands them
// over, and the two verdicts agree. Every company here is made up.
@MainActor
@Suite("Investments parity")
struct InvestmentsParityTests {
  /// MayaLedger.now, 10 Oct 2026 at 13:40 in the UAE, so the author's tomorrow is the Kit's.
  static let nowMs: Int64 = 1_791_625_200_000
  static let today = MayaLedger.now.date

  /// True when the op author writes it: every step and the build go through.
  static func writes(_ body: (inout OpAuthor) throws(AuthorError) -> Void) -> Bool {
    var a = OpAuthor(AuthorContext(writerID: "ios-w", nowMs: nowMs, ownLastMs: nil, maxAuthored: [:], random: SystemRandom()))
    do {
      try body(&a)
      _ = try a.build()
      return true
    } catch {
      return false
    }
  }

  /// The holding as the live author hands it over: the Kit's tidied facts.
  static func authorTakes(_ facts: HoldingFacts) -> Bool {
    guard let draft = LedgerEditAuthor.holdingDraft(facts.normalized, active: true) else { return false }
    return writes { a throws(AuthorError) in try a.setHolding(id: "hd_parity", draft) }
  }

  /// The holding as it was typed, for the author to tidy itself.
  static func authorTakesTyped(_ facts: HoldingFacts) -> Bool {
    guard let draft = LedgerEditAuthor.holdingDraft(facts, active: true) else { return false }
    return writes { a throws(AuthorError) in try a.setHolding(id: "hd_parity", draft) }
  }

  static func authorTakes(_ entry: HoldingEventDraft) -> Bool {
    guard let draft = LedgerEditAuthor.eventDraft("hd_parity", entry) else { return false }
    return writes { a throws(AuthorError) in try a.setHoldingEvent(id: "he_parity", draft) }
  }

  /// The holding and its first buy, written together as `addHolding` writes them.
  static func authorTakes(_ draft: HoldingDraft) -> Bool {
    guard let holding = LedgerEditAuthor.holdingDraft(draft.facts.normalized, active: true),
      let buy = LedgerEditAuthor.eventDraft(
        "hd_parity", HoldingEventDraft(on: draft.boughtOn, kind: .buy, unitsMicro: draft.unitsMicro, amountMinor: draft.putInMinor))
    else { return false }
    return writes { a throws(AuthorError) in
      try a.setHolding(id: "hd_parity", holding)
      try a.setHoldingEvent(id: "he_parity", buy)
    }
  }

  static func kitTakes(_ statement: BrokerStatement) -> Bool {
    var s = InvestmentsState.empty
    do throws(ActionError) {
      try InvestmentsEdit.apply(.importBrokerStatement(statement), to: &s, today: today) { _ in "unused" }
      return true
    } catch {
      return false
    }
  }

  static func authorTakes(_ statement: BrokerStatement) -> Bool {
    guard let draft = BrokerStatementFit.draft(statement) else { return false }
    return writes { a throws(AuthorError) in try a.setBrokerStatement(draft) }
  }

  // MARK: Names and places

  /// What was typed, and whether a name can carry it.
  static let texts: [(what: String, text: String, takes: Bool)] = [
    ("plain", "Atlas Robotics", true),
    ("spaces at either end", "  Atlas Robotics \u{A0}", true),
    ("a tab and a line feed at either end", "\tAtlas Robotics\n", true),
    ("a tab inside", "Atlas\tRobotics", false),
    ("a carriage return inside", "Atlas\rRobotics", false),
    ("a line feed inside", "Atlas\nRobotics", false),
    ("CR LF inside", "Atlas\r\nRobotics", false),
    ("a bell", "Atlas\u{7}Robotics", false),
    ("a delete", "Atlas\u{7F}Robotics", false),
    ("a bidi override", "Atlas \u{202E}Robotics", false),
    ("a bidi isolate", "\u{2067}Atlas Robotics\u{2069}", false),
    ("a line separator", "Atlas\u{2028}Robotics", false),
    ("a byte order mark", "\u{FEFF}Atlas Robotics", false),
    ("a right-to-left mark", "Atlas\u{200F} Robotics", true),
    ("a zero-width space", "Atlas\u{200B}Robotics", true),
    ("Arabic", "أطلس للروبوتات", true),
    ("64 accents typed apart", String(repeating: "e\u{301}", count: 64), true),
    ("64 characters", String(repeating: "a", count: 64), true),
    ("65 characters", String(repeating: "a", count: 65), false),
    ("64 emoji", String(repeating: "\u{1F680}", count: 64), true),
    ("65 emoji", String(repeating: "\u{1F680}", count: 65), false),
    ("nothing", "", false),
    ("only spaces", " \u{3000}\t", false),
  ]

  @Test func namesAndPlaces() {
    for (what, text, takes) in Self.texts {
      let named = HoldingFacts(name: text, kind: .startup, currency: "USD", instrument: .safe)
      #expect((named.refusal == nil) == takes, "name: \(what)")
      #expect(Self.authorTakes(named) == takes, "name: \(what)")
      #expect(Self.authorTakesTyped(named) == takes, "name as typed: \(what)")

      // A place with nothing left in it is no place.
      let place = takes || UserText.normalize(text).isEmpty
      let placed = HoldingFacts(name: "Atlas Robotics", kind: .startup, currency: "USD", place: text, instrument: .safe)
      #expect((placed.refusal == nil) == place, "place: \(what)")
      #expect(Self.authorTakes(placed) == place, "place: \(what)")
      #expect(Self.authorTakesTyped(placed) == place, "place as typed: \(what)")
    }
  }

  @Test func codesAndFigures() {
    let listed = HoldingFacts(name: "Atlas Robotics", kind: .listed, currency: "AED", symbol: "ATLS", market: "DFM", instrument: .shares)
    var cases: [(String, HoldingFacts, Bool)] = []
    func add(_ what: String, _ takes: Bool, _ change: (inout HoldingFacts) -> Void) {
      var f = listed
      change(&f)
      cases.append((what, f, takes))
    }
    add("as typed", true) { _ in }
    add("small letters", true) {
      $0.currency = " aed"
      $0.symbol = "atls "
      $0.market = "nasdaq  dubai"
    }
    add("a market with a tab", true) { $0.market = "NASDAQ\tDUBAI" }
    add("a symbol with a sign", false) { $0.symbol = "ATLS!" }
    add("a symbol of 17", false) { $0.symbol = String(repeating: "A", count: 17) }
    add("a market of 17", false) { $0.market = String(repeating: "M", count: 17) }
    add("a currency of two letters", false) { $0.currency = "AE" }
    add("a currency that is not ASCII", false) { $0.currency = "ÄED" }
    add("a cap on shares, which is dropped", true) { $0.capMinor = 5_00 }
    add("a SAFE's cap", true) {
      $0 = HoldingFacts(name: "Atlas Robotics", kind: .startup, currency: "USD", instrument: .safe, capMinor: 0, discountBP: 10_000)
    }
    add("a negative cap", false) {
      $0 = HoldingFacts(name: "Atlas Robotics", kind: .startup, currency: "USD", instrument: .safe, capMinor: -1)
    }
    add("a discount over 100%", false) {
      $0 = HoldingFacts(name: "Atlas Robotics", kind: .startup, currency: "USD", instrument: .note, discountBP: 10_001)
    }
    for (what, facts, takes) in cases {
      #expect((facts.refusal == nil) == takes, "\(what)")
      #expect(Self.authorTakes(facts) == takes, "\(what)")
    }
  }

  // MARK: Notes

  static let notes: [(what: String, note: String?, takes: Bool)] = [
    ("none", nil, true),
    ("plain", "Seed round", true),
    ("lines", "Seed round\nLed by Fig Tree Angels", true),
    ("CR LF lines", "Seed round\r\nLed by Fig Tree Angels\r\n", true),
    ("a CR at the end", "Seed round\r", true),
    ("a CR on its own", "Seed round\rLed by Fig Tree Angels", false),
    ("a tab", "Seed\tround", false),
    ("a bidi override", "Seed \u{202E}round", false),
    ("only white space", "  \r\n ", true),
    ("280 bytes", String(repeating: "a", count: 280), true),
    ("281 bytes", String(repeating: "a", count: 281), false),
    ("280 bytes of Arabic", String(repeating: "ب", count: 140), true),
    ("282 bytes of Arabic", String(repeating: "ب", count: 141), false),
    ("280 bytes once CR LF is a line feed", String(repeating: "a\r\n", count: 140), true),
  ]

  @Test func notesOnAHoldingAndAnEntry() {
    for (what, note, takes) in Self.notes {
      let facts = HoldingFacts(name: "Atlas Robotics", kind: .startup, currency: "USD", instrument: .safe, note: note)
      #expect((facts.refusal == nil) == takes, "holding note: \(what)")
      #expect(Self.authorTakes(facts) == takes, "holding note: \(what)")
      let entry = HoldingEventDraft(on: Self.today, kind: .writeoff, note: note)
      #expect((entry.refusal == nil) == takes, "entry note: \(what)")
      #expect(Self.authorTakes(entry) == takes, "entry note: \(what)")
    }
  }

  // MARK: Dates

  @Test func theDaysAnEntryCanCarry() {
    let days: [(LocalDate, Bool)] = [
      (LocalDate(1899, 12, 31), false), (LocalDate(1900, 1, 1), true), (LocalDate(1999, 12, 31), true),
      (LocalDate(2099, 12, 31), true), (LocalDate(2100, 1, 1), false),
    ]
    let facts = HoldingFacts(name: "Atlas Robotics", kind: .privateCompany, currency: "USD")
    for (day, takes) in days {
      let entry = HoldingEventDraft(on: day, kind: .buy, amountMinor: 500_00)
      #expect((entry.refusal == nil) == takes, "entry on \(day)")
      #expect(Self.authorTakes(entry) == takes, "entry on \(day)")
      let draft = HoldingDraft(facts: facts, boughtOn: day, putInMinor: 500_00)
      #expect((draft.refusal == nil) == takes, "holding bought on \(day)")
      #expect(Self.authorTakes(draft) == takes, "holding bought on \(day)")
    }
  }

  /// The op takes any day to 2099; a day after today is the phone's to refuse, on both paths.
  @Test func aDayAfterTodayIsRefusedOnBothPaths() async throws {
    typealias Rig = LiveInvestmentsTests
    let l = try await Rig.live()
    try await Rig.pin(l, .addHolding(Rig.safe))
    let id = try #require(l.investments.holdings.first?.id)
    let tomorrow = Self.today.adding(days: 1)
    let before = try l.pending().count

    let entry = HoldingEventDraft(on: tomorrow, kind: .buy, amountMinor: 500_00)
    #expect(entry.refusal == nil && Self.authorTakes(entry))
    #expect(entry.refusal(today: Self.today) == .refused(InvestmentsEdit.dateRefused))
    #expect(throws: ActionError.refused(InvestmentsEdit.dateRefused)) { try l.store.apply(.addHoldingEvent(id, entry)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("entry")) {
      try await l.author.author(.addHoldingEvent(id, entry), before: l.store.state, today: Self.today)
    }

    var draft = Rig.shares
    draft.boughtOn = tomorrow
    #expect(draft.refusal == nil && Self.authorTakes(draft))
    #expect(draft.refusal(today: Self.today) == .refused(InvestmentsEdit.dateRefused))
    #expect(throws: ActionError.refused(InvestmentsEdit.dateRefused)) { try l.store.apply(.addHolding(draft)) }
    await #expect(throws: LedgerEditAuthor.Failure.refused("holding")) {
      try await l.author.author(.addHolding(draft), before: l.store.state, today: Self.today)
    }
    #expect(try l.pending().count == before)

    // Today is taken on both.
    try await Rig.pin(l, .addHoldingEvent(id, HoldingEventDraft(on: Self.today, kind: .buy, amountMinor: 500_00)))
    #expect(try l.pending().count == before + 1)
  }

  // MARK: Statements

  static func statement(_ change: (inout BrokerStatement) -> Void) -> BrokerStatement {
    var s = MayaInvestments.statement
    change(&s)
    return s
  }

  static let statements: [(what: String, statement: BrokerStatement, takes: Bool)] = [
    ("as it comes", statement { _ in }, true),
    ("a removal", statement { $0.removed = true; $0.positions = []; $0.cash = [] }, true),
    ("a removal with rows", statement { $0.removed = true }, false),
    ("a key with a space at the start", statement { $0.positions[0].key = " NVDA.NASDAQ" }, false),
    ("a key with a space at the end", statement { $0.positions[0].key = "NVDA.NASDAQ " }, false),
    ("a key with a space inside", statement { $0.positions[0].key = "NVDA NASDAQ" }, true),
    ("a key with a tab", statement { $0.positions[0].key = "NVDA\tNASDAQ" }, false),
    ("a key that is not ASCII", statement { $0.positions[0].key = "NVDÅ.NASDAQ" }, false),
    ("a key of 40 bytes", statement { $0.positions[0].key = String(repeating: "K", count: 40) }, true),
    ("a key of 41 bytes", statement { $0.positions[0].key = String(repeating: "K", count: 41) }, false),
    ("no key", statement { $0.positions[0].key = "" }, false),
    ("the same key twice", statement { $0.positions[1].key = $0.positions[0].key }, false),
    ("keys that differ only in case", statement { $0.positions[1].key = $0.positions[0].key.lowercased() }, true),
    ("a key that looks like cash", statement { $0.positions[0].key = "cash:USD" }, true),
    ("a position currency in small letters", statement { $0.positions[0].currency = "usd" }, false),
    ("a base in small letters", statement { $0.base = "usd" }, false),
    ("a cash currency twice", statement { $0.cash = [BrokerCash(currency: "AED", amountMinor: 1), BrokerCash(currency: "AED", amountMinor: 2)] }, false),
    ("a cash currency of two letters", statement { $0.cash = [BrokerCash(currency: "AE", amountMinor: 1)] }, false),
    ("a negative price", statement { $0.positions[0].priceMicro = -1 }, false),
    ("a short position", statement { $0.positions[0].unitsMicro = -45_000_000; $0.positions[0].costMinor = -5_445_00 }, true),
    ("an asset the op does not know", statement { $0.positions[0].asset = "warrant" }, false),
    ("a broker the op does not know", statement { $0.broker = "IBKR" }, false),
    ("a label with a tab", statement { $0.label = "Interactive\tBrokers" }, false),
    ("a label of spaces", statement { $0.label = "   " }, false),
    ("a label with spaces at either end", statement { $0.label = " Interactive Brokers " }, true),
    ("a connection with a space", statement { $0.connection = "ibkr 1" }, false),
    ("no connection", statement { $0.connection = "" }, false),
    ("an id of 65 characters", statement { $0.id = String(repeating: "s", count: 65) }, false),
    ("a name with a line break", statement { $0.positions[0].name = "Nvidia\nCorporation" }, true),
    ("a name with a bidi override", statement { $0.positions[0].name = "Nvidia\u{202E}" }, true),
    ("a symbol of spaces", statement { $0.positions[0].symbol = "   " }, true),
    ("a symbol of 20 letters", statement { $0.positions[0].symbol = String(repeating: "N", count: 20) }, true),
    ("a market the op cannot carry", statement { $0.positions[0].market = "NASDAQ/GS" }, true),
    ("the first day the op carries", statement { $0.asOf = LocalDate(2000, 1, 1) }, true),
    ("the day before it", statement { $0.asOf = LocalDate(1999, 12, 31) }, false),
    ("tomorrow", statement { $0.asOf = LocalDate(2026, 10, 11) }, true),
    ("the day after tomorrow", statement { $0.asOf = LocalDate(2026, 10, 12) }, false),
    ("61 positions", statement { s in
      s.positions = (1...61).map { i in
        BrokerPosition(
          key: "k\(i)", symbol: "EX\(i)", name: "Example \(i)", asset: "stock", currency: "USD", unitsMicro: 1_000_000,
          priceMicro: 1_000_000, costMinor: 100)
      }
    }, false),
    ("21 cash balances", statement { s in
      s.cash = (0..<21).map { i in BrokerCash(currency: "C" + String(UnicodeScalar(UInt8(65 + i))) + "X", amountMinor: 1) }
    }, false),
  ]

  @Test func statements() {
    for (what, statement, takes) in Self.statements {
      #expect(Self.kitTakes(statement) == takes, "Kit: \(what)")
      #expect(Self.authorTakes(statement) == takes, "author: \(what)")
    }
  }
}
