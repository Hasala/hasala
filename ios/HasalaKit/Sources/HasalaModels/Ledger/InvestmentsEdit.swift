import Foundation

/// The seven investment edits as changes to `InvestmentsState`, shared by every store so the mock and the
/// optimistic live patch agree. The checks copy the op author's (contract 11.7), so a draft that passes
/// here can be authored, and the rule of contract 11.5 (`InvestmentsEngine.fold`) can take what it says.
public enum InvestmentsEdit {
  /// What a store mints an id for.
  public enum NewID: Sendable, Hashable { case holding, event }

  public static let maxNameLength = 64
  public static let maxLabelBytes = 256
  public static let maxNoteBytes = 280
  public static let maxCodeBytes = 16
  public static let maxDiscountBP = 10_000
  /// The largest amount the money parser reads: 999,999,999,999.99.
  public static let maxMinor: Int64 = 999_999_999_999_99
  /// The dates an event can carry: the op's range, and never after today.
  public static let firstEventDate = LocalDate(1900, 1, 1)
  public static let lastEventDate = LocalDate(2099, 12, 31)
  /// The dates a statement can carry: the op's range, and never after tomorrow.
  public static let firstStatementDate = LocalDate(2000, 1, 1)
  public static let brokerAssets: Set<String> = ["stock", "fund", "bond", "option", "future", "crypto", "other"]

  public static let nameEmpty = "Give it a name"
  public static let nameTooLong = "Use \(maxNameLength) characters or fewer for the name"
  public static let nameRefused = "Take tabs, line breaks and hidden characters out of the name"
  public static let currencyNeeded = "Choose a currency"
  public static let placeTooLong = "Use \(maxNameLength) characters or fewer for where it is held"
  public static let placeRefused = "Take tabs, line breaks and hidden characters out of where it is held"
  public static let symbolRefused = "A symbol is up to \(maxCodeBytes) letters, digits, dots or dashes"
  public static let marketRefused = "A market is up to \(maxCodeBytes) letters, digits, dots, dashes or spaces"
  public static let capRefused = "Enter the valuation cap"
  public static let discountRefused = "Enter a discount from 0 to 100%"
  public static let noteTooLong = "Make the note shorter"
  public static let noteRefused = "Take tabs and hidden characters out of the note"
  public static let dateRefused = "Choose a date from 1 Jan 1900 to today"
  public static let currencyFixed = "The currency can't be changed. Remove the holding and add it again."
  public static let unitsNotCounted = "This holding isn't counted in units. Leave the units empty."
  public static let boughtUnitsNeeded = "Enter how many you bought"
  public static let soldUnitsNeeded = "Enter how many you sold"
  public static let soldNothingHeld = "Nothing is held now. Record a buy first."
  public static let closedForGood = "This holding is closed. Add it again to record more."
  public static let removeInstead = "Remove the holding instead"
  public static let statementTooLarge =
    "A statement holds up to \(BrokerStatement.maxPositions) holdings and \(BrokerStatement.maxCash) cash balances"
  public static let statementRefused = "The statement couldn't be read. Try connecting again."

  public static func handles(_ edit: LedgerEdit) -> Bool {
    switch edit {
    case .addHolding, .editHolding, .removeHolding, .addHoldingEvent, .voidHoldingEvent, .importBrokerStatement,
      .removeBrokerConnection:
      true
    default:
      false
    }
  }

  /// Applies an investment edit and returns the line for its toast, if it has one. Any other edit is left
  /// alone. `today` dates the mark that `addHolding` adds for a current price or value, and is the last day
  /// an event can carry. `mint` gives a new id each time it is asked.
  @discardableResult
  public static func apply(
    _ edit: LedgerEdit, to s: inout InvestmentsState, today: LocalDate, mint: (NewID) -> String
  ) throws(ActionError) -> String? {
    switch edit {
    case .addHolding(let d):
      if let refusal = d.refusal(today: today) { throw refusal }
      let facts = d.facts.normalized
      let id = mint(.holding)
      s.holdings.append(Holding(id: id, facts: facts, active: true, order: nextOrder(s.holdings.map(\.order))))
      add(HoldingEvent(id: mint(.event), holding: id, on: d.boughtOn, kind: .buy, unitsMicro: d.unitsMicro,
                       amountMinor: d.putInMinor), to: &s)
      // The mark never sorts before the buy it prices.
      let marked = max(today, d.boughtOn)
      if let price = d.nowPriceMicro {
        add(HoldingEvent(id: mint(.event), holding: id, on: marked, kind: .mark, priceMicro: price), to: &s)
      } else if let value = d.nowValueMinor {
        add(HoldingEvent(id: mint(.event), holding: id, on: marked, kind: .mark, valueMinor: value), to: &s)
      }
      return "Added \(facts.name)"
    case .editHolding(let id, let facts):
      guard let i = s.holdings.firstIndex(where: { $0.id == id && $0.active }) else { throw .notFound }
      if let why = facts.refusal { throw .refused(why) }
      let new = facts.normalized
      // Its entries are amounts in the old currency, so a new one would restate them all.
      if new.currency != s.holdings[i].facts.currency, s.events.contains(where: { $0.holding == id && !$0.void }) {
        throw .refused(currencyFixed)
      }
      s.holdings[i].facts = new
      return nil
    case .removeHolding(let id):
      guard let i = s.holdings.firstIndex(where: { $0.id == id && $0.active }) else { throw .notFound }
      s.holdings[i].active = false
      return "Removed \(s.holdings[i].facts.name)"
    case .addHoldingEvent(let id, let d):
      guard let holding = s.holding(id), holding.active else { throw .notFound }
      if let refusal = d.refusal(today: today) { throw refusal }
      let position = InvestmentsEngine.position(of: holding, events: s.events)
      if let why = refusal(d, on: position) { throw .refused(why) }
      add(HoldingEvent(id: mint(.event), holding: id, on: d.on, kind: d.kind, unitsMicro: d.unitsMicro,
                       amountMinor: d.amountMinor, priceMicro: d.priceMicro, valueMinor: d.valueMinor,
                       note: HoldingFacts.tidyNote(d.note)), to: &s)
      return toast(d, holding.facts.name, before: position)
    case .voidHoldingEvent(let id):
      guard let i = s.events.firstIndex(where: { $0.id == id && !$0.void }) else { throw .notFound }
      // The only entry an open holding counts goes with the holding, as its page says.
      if let holding = s.holding(s.events[i].holding), holding.active {
        let row = InvestmentsEngine.fold(holding, s.events.filter { $0.holding == holding.id }).timeline
          .first { $0.id == id }
        if row?.canVoid == false { throw .refused(removeInstead) }
      }
      s.events[i].void = true
      return "Entry removed"
    case .importBrokerStatement(let statement):
      guard !statement.connection.isEmpty else { throw .notFound }
      guard statement.positions.count <= BrokerStatement.maxPositions, statement.cash.count <= BrokerStatement.maxCash
      else { throw .refused(statementTooLarge) }
      guard let kept = fitted(statement, today: today) else { throw .refused(statementRefused) }
      // A removal is final, and an older statement does not replace a newer one (contract 11.3).
      if let held = s.standingStatements.first(where: { $0.connection == kept.connection }) {
        if held.removed { return nil }
        if !kept.removed, kept.asOf < held.asOf { return nil }
      }
      stand(kept, in: &s)
      return nil
    case .removeBrokerConnection(let connection):
      guard var gone = s.liveStatements.first(where: { $0.connection == connection }) else { throw .notFound }
      let label = gone.label
      gone.removed = true
      gone.positions = []
      gone.cash = []
      stand(gone, in: &s)
      return "Removed \(label)"
    default:
      return nil
    }
  }

  /// Why the rule of contract 11.5 cannot take this entry on the holding as it stands. Nil when it can.
  static func refusal(_ d: HoldingEventDraft, on p: HoldingPosition) -> String? {
    if p.closedAs?.isFinal == true { return closedForGood }
    if p.closedAs == .sold, d.kind != .buy { return soldNothingHeld }
    let units = d.unitsMicro != nil
    switch d.kind {
    case .buy:
      if units, !p.countsUnits, p.holdsMoney { return unitsNotCounted }
      if !units, p.countsUnits { return boughtUnitsNeeded }
    case .sell:
      if units, !p.countsUnits { return unitsNotCounted }
      if !units, p.countsUnits { return soldUnitsNeeded }
    case .mark, .convert, .payout, .writeoff:
      break
    }
    return nil
  }

  /// What the toast says, in the words of the action that was taken: a sale of every share sold the
  /// holding, and money taken out of one that counts no shares was not a sale of shares.
  static func toast(_ d: HoldingEventDraft, _ name: String, before p: HoldingPosition) -> String {
    switch d.kind {
    case .buy: "Added to \(name)"
    case .sell:
      if let units = d.unitsMicro { units >= p.unitsMicro ? "Sold \(name)" : "Sold some of \(name)" }
      else { "Took some out of \(name)" }
    case .mark: d.priceMicro != nil ? "Price updated" : "Value updated"
    case .convert: "\(name) converted to shares"
    case .payout: "\(name) paid out"
    case .writeoff: "\(name) written off"
    }
  }

  static func nextOrder(_ taken: [Int]) -> Int { (taken.max() ?? -1) + 1 }

  static func add(_ event: HoldingEvent, to s: inout InvestmentsState) {
    var event = event
    event.order = nextOrder(s.events.map(\.order))
    s.events.append(event)
  }

  /// Keeps one statement for the connection, in the place the connection already had.
  static func stand(_ statement: BrokerStatement, in s: inout InvestmentsState) {
    guard let i = s.statements.firstIndex(where: { $0.connection == statement.connection }) else {
      s.statements.append(statement)
      return
    }
    s.statements.removeAll { $0.connection == statement.connection }
    s.statements.insert(statement, at: min(i, s.statements.count))
  }

  /// The statement as the op author writes it, or nil when the author refuses it (contract 11.3): the
  /// label tidied, each symbol, name and market fitted to what the op carries. It refuses a bad id, broker,
  /// label, date or currency code, a key outside the grammar, a key or a cash currency that comes twice, a
  /// negative price, an unknown asset, a position with nothing to show as its symbol, and rows on a removal.
  static func fitted(_ st: BrokerStatement, today: LocalDate) -> BrokerStatement? {
    guard KitText.isID(st.id), KitText.isID(st.connection), st.broker == "ibkr" else { return nil }
    let label = KitText.normalize(st.label)
    guard KitText.checkLabel(label) == nil else { return nil }
    guard st.asOf >= firstStatementDate, st.asOf <= lastEventDate, st.asOf <= today.adding(days: 1) else { return nil }
    guard ExchangeRates.isCurrencyCode(st.base) else { return nil }
    if st.removed, !(st.positions.isEmpty && st.cash.isEmpty) { return nil }
    var keys = Set<[UInt8]>()
    var positions: [BrokerPosition] = []
    for q in st.positions {
      guard KitText.isBrokerKey(q.key), keys.insert(Array(q.key.utf8)).inserted,
        ExchangeRates.isCurrencyCode(q.currency), q.priceMicro >= 0, brokerAssets.contains(q.asset)
      else { return nil }
      var p = q
      p.symbol = KitText.brokerSymbol(q)
      guard !p.symbol.isEmpty else { return nil }
      p.name = KitText.brokerName(q)
      p.market = KitText.brokerMarket(q)
      positions.append(p)
    }
    var currencies = Set<[UInt8]>()
    for c in st.cash {
      guard ExchangeRates.isCurrencyCode(c.currency), currencies.insert(Array(c.currency.utf8)).inserted else {
        return nil
      }
    }
    var out = st
    out.label = label
    out.positions = positions
    return out
  }

  static func isAmount(_ minor: Int64) -> Bool { minor >= 0 && minor <= maxMinor }

  /// A date the op carries on an event: 1 Jan 1900 to 31 Dec 2099.
  static func isEventDate(_ d: LocalDate) -> Bool { d >= firstEventDate && d <= lastEventDate }
}

public extension HoldingFacts {
  /// The facts as they are stored, tidied the way the op author tidies them: composed, white space trimmed
  /// at either end, codes in ASCII capitals with a market's spaces made one, CR LF in a note made LF, and
  /// nothing kept that the kind cannot have (a symbol and a market are for listed holdings; a cap and a
  /// discount for a SAFE or a note).
  var normalized: HoldingFacts {
    var f = self
    f.name = KitText.normalize(name)
    f.currency = KitText.asciiUppercased(KitText.normalize(currency))
    f.place = Self.tidy(place)
    f.symbol = kind == .listed ? Self.tidy(symbol).map(KitText.asciiUppercased) : nil
    f.market = kind == .listed ? Self.tidy(market).map { KitText.asciiUppercased(KitText.collapsingGoSpace($0)) } : nil
    if instrument?.convertsLater != true {
      f.capMinor = nil
      f.discountBP = nil
    }
    f.note = Self.tidyNote(note)
    return f
  }

  /// Why these facts cannot be saved, in words for the form. Nil when they can.
  var refusal: String? {
    let f = normalized
    switch KitText.checkLabel(f.name) {
    case .empty?: return InvestmentsEdit.nameEmpty
    case .tooLong?: return InvestmentsEdit.nameTooLong
    case .refused?: return InvestmentsEdit.nameRefused
    case nil: break
    }
    guard ExchangeRates.isCurrencyCode(f.currency) else { return InvestmentsEdit.currencyNeeded }
    if let place = f.place {
      switch KitText.checkLabel(place) {
      case .tooLong?: return InvestmentsEdit.placeTooLong
      case .empty?, .refused?: return InvestmentsEdit.placeRefused
      case nil: break
      }
    }
    if let symbol = f.symbol, !KitText.isSymbol(symbol) { return InvestmentsEdit.symbolRefused }
    if let market = f.market, !KitText.isMarket(market) { return InvestmentsEdit.marketRefused }
    if let cap = f.capMinor, cap < 0 || cap > InvestmentsEdit.maxMinor { return InvestmentsEdit.capRefused }
    if let discount = f.discountBP, !(0...InvestmentsEdit.maxDiscountBP).contains(discount) {
      return InvestmentsEdit.discountRefused
    }
    return Self.noteRefusal(f.note)
  }
}

extension HoldingFacts {
  /// Typed text as it is kept: tidied, and nil when nothing is left.
  static func tidy(_ text: String?) -> String? { KitText.typed(text) }

  /// A typed note as it is kept: CR LF made LF, tidied, and nil when nothing is left.
  static func tidyNote(_ text: String?) -> String? {
    KitText.typed(text.map(KitText.unixLines))
  }

  /// Why a tidied note cannot be kept: over 280 bytes, or a scalar the op refuses (a line feed is fine).
  static func noteRefusal(_ note: String?) -> String? {
    guard let note else { return nil }
    if note.utf8.count > InvestmentsEdit.maxNoteBytes { return InvestmentsEdit.noteTooLong }
    switch KitText.checkNote(note) {
    case .tooLong?: return InvestmentsEdit.noteTooLong
    case .empty?, .refused?: return InvestmentsEdit.noteRefused
    case nil: return nil
    }
  }
}

public extension HoldingDraft {
  /// What the op cannot carry: the facts, a date outside 1900 to 2099, or figures the kind cannot have.
  /// `refusal(today:)` also refuses a purchase dated after today.
  var refusal: ActionError? {
    if let why = facts.refusal { return .refused(why) }
    if !InvestmentsEdit.isEventDate(boughtOn) { return .refused(InvestmentsEdit.dateRefused) }
    if !InvestmentsEdit.isAmount(putInMinor) { return .invalidAmount }
    if let units = unitsMicro, units <= 0 { return .invalidAmount }
    if let price = nowPriceMicro, price < 0 || unitsMicro == nil { return .invalidAmount }
    if let value = nowValueMinor, !InvestmentsEdit.isAmount(value) { return .invalidAmount }
    if nowPriceMicro != nil, nowValueMinor != nil { return .invalidAmount }
    return nil
  }

  func refusal(today: LocalDate) -> ActionError? {
    if let r = self.refusal { return r }
    return boughtOn > today ? .refused(InvestmentsEdit.dateRefused) : nil
  }
}

public extension HoldingEventDraft {
  /// What the op cannot carry. Each kind carries exactly the figures the op allows: an amount on a buy, a
  /// sale and a payout; units on a conversion and, if known, on a buy and a sale; one of a price or a value
  /// on a mark. The date is from 1900 to 2099; `refusal(today:)` also refuses a date after today. Whether
  /// the holding can take it as it stands is for `InvestmentsEdit.apply` to say.
  var refusal: ActionError? {
    if let why = HoldingFacts.noteRefusal(HoldingFacts.tidyNote(note)) { return .refused(why) }
    if !InvestmentsEdit.isEventDate(on) { return .refused(InvestmentsEdit.dateRefused) }
    switch kind {
    case .buy, .sell:
      guard let amount = amountMinor, InvestmentsEdit.isAmount(amount) else { return .invalidAmount }
      if let units = unitsMicro, units <= 0 { return .invalidAmount }
      if priceMicro != nil || valueMinor != nil { return .invalidAmount }
    case .mark:
      if unitsMicro != nil || amountMinor != nil { return .invalidAmount }
      switch (priceMicro, valueMinor) {
      case (let price?, nil): if price < 0 { return .invalidAmount }
      case (nil, let value?): if !InvestmentsEdit.isAmount(value) { return .invalidAmount }
      default: return .invalidAmount
      }
    case .convert:
      guard let units = unitsMicro, units > 0 else { return .invalidAmount }
      if let price = priceMicro, price < 0 { return .invalidAmount }
      if amountMinor != nil || valueMinor != nil { return .invalidAmount }
    case .payout:
      guard let amount = amountMinor, InvestmentsEdit.isAmount(amount) else { return .invalidAmount }
      if unitsMicro != nil || priceMicro != nil || valueMinor != nil { return .invalidAmount }
    case .writeoff:
      if unitsMicro != nil || amountMinor != nil || priceMicro != nil || valueMinor != nil { return .invalidAmount }
    }
    return nil
  }

  func refusal(today: LocalDate) -> ActionError? {
    if let r = self.refusal { return r }
    return on > today ? .refused(InvestmentsEdit.dateRefused) : nil
  }
}

/// The op author's text rules (HasalaCore `UserText`, `TextRules`, `ScalarSet`, `Grammar` and
/// `OpAuthor.brokerText`), copied scalar for scalar so the Kit refuses what the author refuses. A test in
/// the app target feeds both the same strings.
enum KitText {
  enum Verdict: Sendable, Hashable { case empty, tooLong, refused }

  static let labelMaxScalars = 64
  static let labelMaxBytes = 256
  static let noteMaxScalars = 500
  static let noteMaxBytes = 2000

  /// Controls, the line and paragraph separators, the bidi controls and the byte order mark.
  static func isForbidden(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x00...0x1F, 0x7F, 0x80...0x9F, 0x2028, 0x2029, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF, 0xFFFE, 0xFFFF:
      true
    default:
      false
    }
  }

  static func isEdgeSpace(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x202F, 0x205F, 0x3000: true
    default: false
    }
  }

  static func isGoSpace(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: true
    default: false
    }
  }

  /// Composed (NFC), with every white space at either end trimmed.
  static func normalize(_ typed: String) -> String {
    let scalars = Array(typed.precomposedStringWithCanonicalMapping.unicodeScalars)
    func edge(_ s: Unicode.Scalar) -> Bool { isEdgeSpace(s) || s.properties.isWhitespace }
    guard let first = scalars.firstIndex(where: { !edge($0) }), let last = scalars.lastIndex(where: { !edge($0) })
    else { return "" }
    var out = String.UnicodeScalarView()
    out.append(contentsOf: scalars[first...last])
    return String(out)
  }

  /// Normalized, and nil when nothing is left.
  static func typed(_ s: String?) -> String? {
    guard let s else { return nil }
    let t = normalize(s)
    return t.isEmpty ? nil : t
  }

  /// CR LF made LF. A CR on its own stays, and is refused.
  static func unixLines(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    var pendingCR = false
    for u in s.unicodeScalars {
      if pendingCR, u.value != 0x0A { out.append("\r") }
      pendingCR = u.value == 0x0D
      if !pendingCR { out.append(u) }
    }
    if pendingCR { out.append("\r") }
    return String(out)
  }

  static func checkLabel(_ s: String) -> Verdict? {
    let scalars = s.unicodeScalars
    guard let first = scalars.first, let last = scalars.last else { return .empty }
    if scalars.count > labelMaxScalars || s.utf8.count > labelMaxBytes { return .tooLong }
    if scalars.contains(where: isForbidden) { return .refused }
    if isEdgeSpace(first) || isEdgeSpace(last) { return .refused }
    return nil
  }

  static func checkNote(_ s: String) -> Verdict? {
    if s.unicodeScalars.count > noteMaxScalars || s.utf8.count > noteMaxBytes { return .tooLong }
    if s.unicodeScalars.contains(where: { $0.value != 0x0A && isForbidden($0) }) { return .refused }
    return nil
  }

  /// a-z made A-Z; everything else as it is.
  static func asciiUppercased(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    for u in s.unicodeScalars {
      if (0x61...0x7A).contains(u.value), let upper = Unicode.Scalar(u.value - 0x20) {
        out.append(upper)
      } else {
        out.append(u)
      }
    }
    return String(out)
  }

  /// Every run of white space made one space, with none at either end.
  static func collapsingGoSpace(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    var pendingSpace = false
    for u in s.unicodeScalars {
      if isGoSpace(u) {
        pendingSpace = !out.isEmpty
        continue
      }
      if pendingSpace {
        out.append(" ")
        pendingSpace = false
      }
      out.append(u)
    }
    return String(out)
  }

  /// A broker's own text fitted to what the op carries: composed, runs of white space made one space,
  /// forbidden scalars dropped, cut to the limits on a scalar boundary, no space at either end.
  static func brokerText(_ s: String, maxScalars: Int, maxBytes: Int) -> String {
    var out = String.UnicodeScalarView()
    var scalars = 0
    var bytes = 0
    var pendingSpace = false
    for u in s.precomposedStringWithCanonicalMapping.unicodeScalars {
      if isGoSpace(u) || u.properties.isWhitespace {
        pendingSpace = scalars > 0
        continue
      }
      if isForbidden(u) { continue }
      let lead = pendingSpace ? 1 : 0
      let width = UTF8.width(u)
      if scalars + lead + 1 > maxScalars || bytes + lead + width > maxBytes { break }
      if pendingSpace { out.append(" ") }
      out.append(u)
      scalars += lead + 1
      bytes += lead + width
      pendingSpace = false
    }
    return String(out)
  }

  /// The broker's symbol fitted to 16 bytes; the key when it has none.
  static func brokerSymbol(_ p: BrokerPosition) -> String {
    let max = InvestmentsEdit.maxCodeBytes
    let symbol = brokerText(p.symbol, maxScalars: max, maxBytes: max)
    return symbol.isEmpty ? brokerText(p.key, maxScalars: max, maxBytes: max) : symbol
  }

  /// The broker's name fitted to a label; its symbol when it has none.
  static func brokerName(_ p: BrokerPosition) -> String {
    let name = brokerText(p.name, maxScalars: labelMaxScalars, maxBytes: labelMaxBytes)
    return name.isEmpty ? brokerSymbol(p) : name
  }

  /// The market in capitals; nil when there is none or the op cannot carry it.
  static func brokerMarket(_ p: BrokerPosition) -> String? {
    guard let m = p.market.map({ asciiUppercased(collapsingGoSpace($0)) }), isMarket(m) else { return nil }
    return m
  }

  /// 1-16 bytes of A-Z, 0-9, dot and hyphen.
  static func isSymbol(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...InvestmentsEdit.maxCodeBytes).contains(u.count) else { return false }
    return u.allSatisfy { isUpper($0) || isDigit($0) || $0 == 0x2E || $0 == 0x2D }
  }

  /// The symbol alphabet and the space, with no space at either end.
  static func isMarket(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...InvestmentsEdit.maxCodeBytes).contains(u.count), u.first != 0x20, u.last != 0x20 else { return false }
    return u.allSatisfy { isUpper($0) || isDigit($0) || $0 == 0x2E || $0 == 0x2D || $0 == 0x20 }
  }

  /// 1-40 bytes of printable ASCII with no space at either end.
  static func isBrokerKey(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...40).contains(u.count), u.first != 0x20, u.last != 0x20 else { return false }
    return u.allSatisfy { $0 >= 0x20 && $0 <= 0x7E }
  }

  /// 1-64 bytes of letters, digits, dot, underscore and hyphen.
  static func isID(_ s: String) -> Bool {
    let u = Array(s.utf8)
    guard (1...64).contains(u.count) else { return false }
    return u.allSatisfy { isUpper($0) || isDigit($0) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }
  }

  static func isUpper(_ b: UInt8) -> Bool { b >= 0x41 && b <= 0x5A }

  static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
}
