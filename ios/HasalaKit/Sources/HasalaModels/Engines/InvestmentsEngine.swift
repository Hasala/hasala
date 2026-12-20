/// Up, down or level against what was put in. The word always travels with the colour.
public enum WorthTone: String, Sendable, Hashable, Codable, CaseIterable {
  case up, down, level

  /// The wash behind the page: sand when down, never rose.
  public var wash: Verdict { self == .down ? .overPace : .onTrack }
}

/// How a holding you track yourself closed. Sold is not final: a later buy opens it again. A payout and a
/// write-off are final: what comes after them is listed and counts for nothing.
public enum HoldingClose: String, Sendable, Hashable, Codable, CaseIterable {
  case sold, paidOut, writtenOff

  /// "Sold", "Paid out", "Written off"
  public var title: String {
    switch self {
    case .sold: "Sold"
    case .paidOut: "Paid out"
    case .writtenOff: "Written off"
    }
  }

  public var isFinal: Bool { self != .sold }
}

/// How a worth was priced: by a broker statement; by a price you set, your last trade or a value you set; or
/// simply at cost. A closed holding says how and when it closed.
public enum HoldingBasis: Sendable, Hashable {
  case broker(LocalDate)
  case price(LocalDate)
  /// The price of your last buy or sale that carried units and an amount: that amount over those units.
  case trade(LocalDate)
  case value(LocalDate)
  case cost
  case closed(HoldingClose, LocalDate)

  public var isBroker: Bool { if case .broker = self { true } else { false } }
  public var isClosed: Bool { if case .closed = self { true } else { false } }

  public var date: LocalDate? {
    switch self {
    case .broker(let d), .price(let d), .trade(let d), .value(let d), .closed(_, let d): d
    case .cost: nil
    }
  }
}

/// One holding after its events are folded, in its own currency. Broker positions and cash rows take the
/// same shape, so every screen reads one kind of thing.
public struct HoldingPosition: Sendable, Hashable, Identifiable {
  public var id: HoldingID
  public var facts: HoldingFacts
  /// The broker connection it came from. Nil when you track it yourself.
  public var connection: String?
  /// The broker's asset class (`stock`, `fund`, `bond`…). Nil when you track it yourself.
  public var asset: String?
  public var unitsMicro: Int64
  /// What is put in and still there.
  public var costMinor: Int64
  public var worthMinor: Int64
  /// Made or lost on sales, a payout or a write-off.
  public var realisedMinor: Int64
  /// Everything ever put in, sold or not.
  public var boughtMinor: Int64
  /// The price behind the worth: your last price, your last trade's (rounded to show), or the statement's.
  public var priceMicro: Int64?
  public var basis: HoldingBasis
  /// True once a buy or a conversion counted units, and from then on, a sale in full included. A holding
  /// that counts units is bought and sold in units and priced by the unit; one that does not holds money.
  public var countsUnits: Bool
  /// True when a price or a value you set has been the current fact since the holding last opened.
  public var isChecked: Bool
  /// `buy` or `sell` when the worth comes from a trade (`basis` is `.trade`).
  public var tradeKind: HoldingEventKind?
  /// The date of the current fact, else the day it last opened. Once closed, the day it closed.
  public var lastChecked: LocalDate?
  public var firstBought: LocalDate?
  public var buys: Int
  public var order: Int

  public var currency: String { facts.currency }
  public var isManual: Bool { connection == nil }
  public var isClosed: Bool { basis.isClosed }
  /// How it closed. Nil while open.
  public var closedAs: HoldingClose? { if case .closed(let how, _) = basis { how } else { nil } }
  public var worth: Money { Money(minor: worthMinor, currency: currency) }
  public var putIn: Money { Money(minor: costMinor, currency: currency) }
  /// A SAFE or a note that has not turned into shares yet.
  public var awaitsConversion: Bool { facts.instrument?.convertsLater == true && !countsUnits && !isClosed }
  /// Money is in it: something still put in, or a worth above zero.
  var holdsMoney: Bool { costMinor > 0 || worthMinor > 0 }

  /// What a buy or a sale with these figures will do to the price, for the line under the sheet's figures:
  /// "Sets all 1,100 shares at AED 1.00", "Sells all 100 shares. It moves to Closed." Nil when it sets no
  /// price: no units, nothing paid, or a holding that counts no units.
  public func tradeLine(_ kind: HoldingEventKind, unitsMicro units: Int64?, amountMinor amount: Int64?) -> String? {
    guard isManual, closedAs?.isFinal != true, let units, units > 0 else { return nil }
    let noun = InvestmentsText.noun(kind: facts.kind, asset: asset)
    let held = isClosed ? 0 : unitsMicro
    switch kind {
    case .buy:
      guard countsUnits || !holdsMoney, let amount, amount > 0,
        let price = FixedPoint.priceMicro(amountMinor: amount, unitsMicro: units)
      else { return nil }
      let total = held.plus(units)
      let all = InvestmentsText.units(total, noun)
      return (InvestmentsText.isOne(total) ? "Sets your " : "Sets all ") + all + " at "
        + InvestmentsText.price(price, currency)
    case .sell:
      guard countsUnits, held > 0 else { return nil }
      let sold = min(units, held)
      let left = held - sold
      if left == 0 {
        let all = InvestmentsText.units(held, noun)
        return (InvestmentsText.isOne(held) ? "Sells your " : "Sells all ") + all + ". It moves to Closed."
      }
      guard let amount, amount > 0, let price = FixedPoint.priceMicro(amountMinor: amount, unitsMicro: sold) else {
        return nil
      }
      return "Sets the \(InvestmentsText.units(left, noun)) left at \(InvestmentsText.price(price, currency))"
    case .mark, .convert, .payout, .writeoff:
      return nil
    }
  }
}

/// Worth against what was put in, with the words and the bar position ready to draw.
public struct WorthSummary: Sendable, Hashable {
  /// Below zero when more is owed than held. Draw it with its sign (`worthPhrase`).
  public var worth: Money
  public var putIn: Money
  /// Worth less what was put in. Negative when down.
  public var change: Money
  public var tone: WorthTone
  /// "20.5%". Nil when level or with nothing put in.
  public var percentText: String?
  /// Worth over what was put in, in thousandths, from 0 to 2000. 1000 is level: the tick sits there.
  public var ratioPermille: Int
  /// False with nothing put in: there is no tick to measure against.
  public var hasPutIn: Bool
  /// "Up 32,172.32", "Down 1,075.00", "At cost". Level can also read "Cash", the page "Nothing held now", and
  /// a closed holding says "Made 29,380.00", "Lost 5,000.00" or "Broke even".
  public var word: MoneyPhrase
  /// What follows the word: "20.5%", or "no price until a funding round".
  public var fact: MoneyPhrase?

  public var wash: Verdict { tone.wash }
  /// `ratioPermille` as the bar parts take it: 1000 is level, where the tick sits, and 2000 is the far end.
  public var ratio: Permille { Permille(ratioPermille) }
  /// The worth with its sign, "−40,000.00", said "minus 40,000 dirhams".
  public var worthPhrase: MoneyPhrase { InvestmentsText.amount(worth.minor, worth.currency) }

  public func spoken(hidden: Bool) -> String {
    let said = fact.map { ", " + InvestmentsText.spokenPercent($0.rendered(hidden: hidden)) } ?? ""
    return word.spoken(hidden: hidden) + said
  }
}

public struct HoldingChip: Sendable, Hashable {
  public var tone: WorthTone
  /// "38.8%" (the chip adds the arrow), or "At cost" or "Cash" when level.
  public var text: String

  public var spoken: String {
    switch tone {
    case .up: "up " + InvestmentsText.spokenPercent(text)
    case .down: "down " + InvestmentsText.spokenPercent(text)
    case .level: text
    }
  }
}

public struct HoldingRowModel: Sendable, Hashable, Identifiable {
  public var id: HoldingID
  /// The holding's name. A broker's cash goes by where it is held: its group already says "Cash".
  public var name: String
  /// "45 shares · NASDAQ", "SAFE · signed 14 Mar 2025", "60 shares · marked Dec 2025", "Waiting to be invested".
  public var detail: String
  /// `detail` with its share count hidden: "•••• shares · NASDAQ".
  public var hiddenDetail: String
  public var plate: String
  public var hue: Hue
  /// Worth in the home currency, or in its own with the code when there is no rate. It carries its sign.
  public var worth: MoneyPhrase
  public var summary: WorthSummary
  /// Nil for cash.
  public var chip: HoldingChip?
  /// The worth bar is left out for cash, at cost and with nothing put in.
  public var showsBar: Bool
  /// True when its currency has no rate: it is shown but left out of every total.
  public var notCounted: Bool
  public var basis: HoldingBasis

  public var ratioPermille: Int { summary.ratioPermille }
  public var ratio: Permille { summary.ratio }

  public func detail(hidden: Bool) -> String { hidden ? hiddenDetail : detail }

  public func spoken(hidden: Bool) -> String {
    [name, detail(hidden: hidden), worth.spoken(hidden: hidden), chip?.spoken, notCounted ? "not counted" : nil]
      .compactMap { $0 }.joined(separator: ", ")
  }
}

public enum HoldingGroupKind: String, Sendable, Hashable, Codable, CaseIterable {
  case usShares, uaeShares, otherShares, startups, privateCompanies, other, cash

  public var title: String {
    switch self {
    case .usShares: "US shares"
    case .uaeShares: "UAE shares"
    case .otherShares: "Other shares"
    case .startups: "Startups"
    case .privateCompanies: "Private companies"
    case .other: "Other"
    case .cash: "Cash"
    }
  }

  /// The plate hue. It names a kind of holding, never a status.
  public var hue: Hue {
    switch self {
    case .usShares: .sky
    case .uaeShares: .sand
    case .startups: .peach
    case .privateCompanies: .lilac
    case .cash: .mint
    case .otherShares, .other: .other
    }
  }
}

public struct HoldingGroup: Sendable, Hashable, Identifiable {
  public var kind: HoldingGroupKind
  public var title: String
  /// The title, with "· set by you" when no holding in it is priced by a broker.
  public var label: String
  public var setByYou: Bool
  /// In the home currency, below zero when the group owes more than it holds.
  public var total: Money
  public var mark: TotalMark?
  public var rows: [HoldingRowModel]

  public var id: HoldingGroupKind { kind }
  /// The total with its sign: "−367.25".
  public var totalPhrase: MoneyPhrase { InvestmentsText.amount(total.minor, total.currency) }
}

public enum InvestmentSplitKind: String, Sendable, Hashable, Codable, CaseIterable {
  case type, place, pricing

  public var title: String {
    switch self {
    case .type: "Type"
    case .place: "Place"
    case .pricing: "Pricing"
    }
  }
}

/// What colours a part of the split. The view picks the token.
public enum SplitSwatch: Sendable, Hashable {
  case group(HoldingGroupKind)
  /// A place, numbered from the biggest.
  case place(Int)
  case market
  case you
}

public struct InvestmentSplitPart: Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var swatch: SplitSwatch
  /// Holdings in it worth more than nothing, cash aside.
  public var count: Int
  /// The count for the legend: "3", or empty when it is only cash.
  public var note: String
  /// What its holdings worth more than nothing add up to. Anything below zero is owed, not held.
  public var value: Money
  /// A whole percent. The parts of one split add to 100.
  public var percent: Int
  public var share: String
  /// The width of its segment, in any unit.
  public var weight: Int64

  public func spoken(hidden: Bool) -> String {
    let held = count == 0 ? nil : "\(count) holding" + (count == 1 ? "" : "s")
    let worth = hidden ? MoneyFormat.hiddenSpoken : MoneyFormat.spoken(value)
    let part = percent == 0 ? "less than 1 percent" : "\(percent) percent"
    return [name, held, worth, part].compactMap { $0 }.joined(separator: ", ")
  }
}

public struct InvestmentSplit: Sendable, Hashable, Identifiable {
  public var kind: InvestmentSplitKind
  public var title: String
  public var parts: [InvestmentSplitPart]

  public var id: InvestmentSplitKind { kind }
}

/// The one thing that needs a look, under the hero.
public struct InvestmentsNote: Sendable, Hashable {
  public var holding: HoldingID
  public var text: String
}

public struct ClosedHoldingRow: Sendable, Hashable, Identifiable {
  public var id: HoldingID
  public var name: String
  /// "Sold 1 Jun 2026", "Paid out 3 Feb 2027", "Written off 3 Feb 2027".
  public var detail: String
  public var plate: String
  public var hue: Hue
  /// What it made (positive) or lost (negative), all told.
  public var result: Money
  public var tone: WorthTone
  /// "Made 18,362.50", "Lost 36,725.00", "Broke even".
  public var resultText: MoneyPhrase
  public var notCounted: Bool

  public func spoken(hidden: Bool) -> String {
    [name, detail, resultText.spoken(hidden: hidden)].joined(separator: ", ")
  }
}

public struct BrokerConnectionRow: Sendable, Hashable, Identifiable {
  /// The connection id, for `removeBrokerConnection`.
  public var id: String
  public var broker: String
  public var label: String
  public var asOf: LocalDate
  /// "Prices from Friday's close"
  public var line: String
  /// Positions in the statement, cash aside.
  public var holdings: Int
}

public struct InvestmentsSnapshot: Sendable, Hashable {
  /// Nothing to show at all: no holding, open or closed, and no broker connection.
  public var isEmpty: Bool
  /// Every open holding in the home currency. With nothing open the word is "Nothing held now".
  public var total: WorthSummary
  /// "You put in 157,232.68", with its sign. Nil with nothing open.
  public var putInLine: MoneyPhrase?
  /// Holdings left out because their currency has no rate.
  public var mark: TotalMark?
  public var note: InvestmentsNote?
  /// Type, Place, Pricing, in that order. Each is worked out over the holdings worth more than nothing, so
  /// all three add up to the same figure, the one `splitCaption` starts with.
  public var splits: [InvestmentSplit]
  /// "189,405.00 across 8 holdings and cash", and ", after 367.25 owed" when something is below zero.
  public var splitCaption: MoneyPhrase
  /// Open holdings, cash aside.
  public var count: Int
  /// "8 holdings and cash"
  public var countLine: String
  /// "Prices from Friday's close", or "Values set by you" with no broker.
  public var freshness: String
  public var groups: [HoldingGroup]
  public var closed: [ClosedHoldingRow]
  public var connections: [BrokerConnectionRow]
  /// The holding page for every row above, open or closed.
  public var details: [HoldingID: HoldingDetail]

  public func detail(_ id: HoldingID) -> HoldingDetail? { details[id] }

  public func split(_ kind: InvestmentSplitKind) -> InvestmentSplit? { splits.first { $0.kind == kind } }
}

public enum InvestmentsEngine {
  /// A holding you value yourself raises the note once it has gone this long unchecked.
  public static let staleAfterDays = 180

  public static func snapshot(_ s: LedgerState, now: LocalDateTime) -> InvestmentsSnapshot {
    let today = now.date
    let live = s.investments.liveStatements
    let all = folded(s.investments, live: live).map { valued($0, rates: s.rates) }
    let open = all.filter { !$0.position.isClosed }
    let closed = all.filter(\.position.isClosed)

    let worth = s.homeTotal(open.map(\.position.worth))
    let putIn = s.homeTotal(open.map(\.position.putIn))
    var total = summary(worth: worth.minor, putIn: putIn.minor, currency: Money.home)
    if open.isEmpty {
      total.word = MoneyPhrase([.text(InvestmentsText.nothingHeld)])
      total.fact = nil
    }

    let groups = HoldingGroupKind.allCases.compactMap { kind -> HoldingGroup? in
      let members = open.filter { $0.group == kind }.sorted(by: bigger)
      guard !members.isEmpty else { return nil }
      let setByYou = !members.contains { $0.position.basis.isBroker }
      return HoldingGroup(
        kind: kind, title: kind.title, label: setByYou ? "\(kind.title) · set by you" : kind.title,
        setByYou: setByYou, total: s.homeTotal(members.map(\.position.worth)).money, mark: mark(members),
        rows: members.map(row))
    }

    let counted = open.filter(\.counted)
    let holdings = counted.filter { $0.position.facts.kind != .cash }.count
    let cash = counted.contains { $0.position.facts.kind == .cash && $0.position.worthMinor != 0 }
    // The splits and the page's shares are of what is held: every counted worth above zero. Below zero is owed.
    let held = Fils.sum(counted.map(\.held))
    let owed = Fils.sum(counted.compactMap { $0.worthHome.map { min(0, $0) } })
    let newest = live.map(\.asOf).max()

    var details: [HoldingID: HoldingDetail] = [:]
    for v in all { details[v.position.id] = detail(v, total: held, today: today) }

    return InvestmentsSnapshot(
      isEmpty: all.isEmpty && live.isEmpty,
      total: total,
      putInLine: open.isEmpty ? nil : InvestmentsText.amount(putIn.minor, Money.home, lead: "You put in "),
      mark: mark(open),
      note: staleNote(open, today: today),
      splits: [
        split(.type, HoldingGroupKind.allCases.map { kind in
          (kind.rawValue, kind.title, { _ in .group(kind) }, counted.filter { $0.group == kind })
        }),
        split(.place, places(counted)),
        split(.pricing, [
          ("market", InvestmentsText.pricedByMarket, { _ in .market }, counted.filter { $0.position.basis.isBroker }),
          ("you", InvestmentsText.setByYou, { _ in .you }, counted.filter { !$0.position.basis.isBroker }),
        ]),
      ],
      splitCaption: caption(held: held, owed: owed, counted),
      count: holdings,
      countLine: InvestmentsText.count(holdings, cash: cash),
      freshness: InvestmentsText.freshness(newest, today: today),
      groups: groups,
      closed: closed.sorted(by: later).map(closedRow),
      connections: live.map { st in
        BrokerConnectionRow(
          id: st.connection, broker: st.broker, label: st.label, asOf: st.asOf,
          line: InvestmentsText.freshness(st.asOf, today: today), holdings: st.positions.count)
      },
      details: details)
  }

  /// True with anything open to show on Home: a holding of your own that has not closed, or a broker
  /// statement with something in it.
  public static func hasHoldings(_ s: LedgerState) -> Bool {
    let investments = s.investments
    if investments.liveStatements.contains(where: { !$0.positions.isEmpty || !$0.cash.isEmpty }) { return true }
    let events = Dictionary(grouping: investments.events, by: \.holding)
    return investments.holdings.contains { $0.active && !fold($0, events[$0.id] ?? []).position.isClosed }
  }

  /// Every holding there is to show, in its own currency: yours that are still active, then each
  /// connection's live statement.
  public static func positions(_ s: InvestmentsState) -> [HoldingPosition] {
    folded(s, live: s.liveStatements).map(\.position)
  }

  /// One holding you track yourself, folded from its events.
  public static func position(of holding: Holding, events: [HoldingEvent]) -> HoldingPosition {
    fold(holding, events.filter { $0.holding == holding.id }).position
  }

  // MARK: Folding

  struct Folded {
    var position: HoldingPosition
    var timeline: [HoldingTimelineRow]
  }

  static func folded(_ s: InvestmentsState, live: [BrokerStatement]) -> [Folded] {
    let events = Dictionary(grouping: s.events, by: \.holding)
    var out = s.holdings.filter(\.active).map { fold($0, events[$0.id] ?? []) }
    var seen = Set(out.map(\.position.id))
    for statement in live {
      for var f in broker(statement) {
        // The op refuses a repeated key, so this only guards a statement that slipped past it.
        var n = 2
        let base = f.position.id
        while !seen.insert(f.position.id).inserted {
          f.position.id = "\(base)#\(n)"
          n += 1
        }
        out.append(f)
      }
    }
    return out
  }

  /// The one fact a holding you track yourself is priced by, at most, at any time (contract 11.5).
  enum Fact {
    /// A price mark, or a conversion with a price.
    case price(micro: Int64, on: LocalDate)
    /// A buy or a sale with units and an amount above zero: amount over units, kept as that fraction.
    case trade(amount: Int64, units: Int64, on: LocalDate, kind: HoldingEventKind)
    /// A value mark, which then moves with money put in and taken out.
    case value(minor: Int64, on: LocalDate)
  }

  /// What a holding is worth with this fact, `units` held and `cost` still put in.
  static func worth(_ fact: Fact?, units: Int64, cost: Int64) -> Int64 {
    switch fact {
    case .price(let micro, _)? where units > 0: FixedPoint.worthMinor(unitsMicro: units, priceMicro: micro)
    case .trade(let amount, let traded, _, _)? where units > 0 && traded > 0: portion(of: amount, units, in: traded)
    case .value(let minor, _)?: max(0, minor)
    default: cost
    }
  }

  /// Folds a holding's events in (`on`, order, id) order, by the one rule of contract 11.5.
  static func fold(_ h: Holding, _ events: [HoldingEvent]) -> Folded {
    let f = h.facts
    let noun = InvestmentsText.noun(kind: f.kind, asset: nil)
    let sorted = events.filter { !$0.void }.sorted { ($0.on, $0.order, $0.id) < ($1.on, $1.order, $1.id) }

    var units: Int64 = 0
    var cost: Int64 = 0
    var realised: Int64 = 0
    var bought: Int64 = 0
    var countsUnits = false
    var fact: Fact?
    var close: (how: HoldingClose, on: LocalDate)?
    var checked = false
    var openedOn: LocalDate?
    var firstBought: LocalDate?
    var buys = 0
    var rows: [HoldingTimelineRow] = []

    func many(_ micro: Int64, _ hidden: Bool) -> String { InvestmentsText.units(micro, noun, hidden: hidden) }

    func at(_ micro: Int64, _ hidden: Bool) -> String {
      " · \(InvestmentsText.price(micro, f.currency, hidden: hidden)) a \(noun.one)"
    }

    func each(_ amount: Int64, _ units: Int64, _ hidden: Bool) -> String {
      guard amount > 0, let micro = FixedPoint.priceMicro(amountMinor: amount, unitsMicro: units) else { return "" }
      return at(micro, hidden)
    }

    func money(_ minor: Int64?) -> MoneyPhrase? { minor.map { InvestmentsText.amount($0, f.currency) } }

    func markedValue(_ fact: Fact?) -> Int64? { if case .value(let minor, _)? = fact { minor } else { nil } }

    for e in sorted {
      let date = InvestmentsText.date(e.on)
      let given = e.unitsMicro.flatMap { $0 > 0 ? $0 : nil }
      let sold = close?.how == .sold

      // After a payout or a write-off nothing counts, and while sold in full there is nothing to price or
      // convert. Such an entry stays in the list so it can still be taken out.
      guard close?.how.isFinal != true, !(sold && (e.kind == .mark || e.kind == .convert)) else {
        let title = InvestmentsText.plainTitle(e.kind)
        rows.append(HoldingTimelineRow(
          id: e.id, kind: e.kind, title: title, hiddenTitle: title, dateLine: date, hiddenDateLine: date,
          amount: money(e.amountMinor ?? e.valueMinor), note: e.note, canVoid: true, counted: false))
        continue
      }

      var title: (shown: String, hidden: String)
      var line = (shown: date, hidden: date)
      var amount: MoneyPhrase?

      switch e.kind {
      case .buy:
        let paid = e.amountMinor ?? 0
        if sold { close = nil }
        // Units count on a holding that counts them, or one with no money in it yet. Money without units
        // stays money: the Kit refuses to write units there.
        let counts = given != nil && (countsUnits || !(cost > 0 || (markedValue(fact) ?? 0) > 0))
        cost = cost.plus(paid)
        bought = bought.plus(paid)
        if openedOn == nil { openedOn = e.on }
        if buys == 0 { firstBought = e.on }
        if let given, counts {
          units = units.plus(given)
          countsUnits = true
          title = ("Bought " + many(given, false), "Bought " + many(given, true))
          line = (date + each(paid, given, false), date + each(paid, given, true))
        } else {
          let first = f.instrument == .safe ? "Signed the SAFE" : f.instrument == .note ? "Signed the note" : "Bought in"
          let words = buys == 0 ? first : "Put in more"
          title = (words, words)
        }
        if let given, counts, paid > 0 {
          fact = .trade(amount: paid, units: given, on: e.on, kind: .buy)
        } else if case .value(let minor, let on)? = fact {
          fact = .value(minor: minor.plus(paid), on: on)
        }
        buys += 1
        amount = money(paid)

      case .sell:
        let got = e.amountMinor ?? 0
        if sold {
          // Money that came after a sale in full: all of it is made.
          realised = realised.plus(got)
          let words = countsUnits ? InvestmentsText.plainTitle(.sell) : "Took some out"
          title = (words, words)
        } else if let given, countsUnits, units > 0 {
          let out = min(given, units)
          let share = portion(of: cost, out, in: units)
          cost = cost.minus(share)
          realised = realised.plus(got.minus(share))
          if got > 0 {
            fact = .trade(amount: got, units: out, on: e.on, kind: .sell)
          } else if case .value(let minor, let on)? = fact {
            fact = .value(minor: minor.minus(portion(of: minor, out, in: units)), on: on)
          }
          units = units.minus(out)
          title = ("Sold " + many(out, false), "Sold " + many(out, true))
          line = (date + each(got, out, false), date + each(got, out, true))
          if units == 0 { close = (.sold, e.on) }
        } else {
          let share = min(cost, got)
          cost = cost.minus(share)
          realised = realised.plus(got.minus(share))
          if case .value(let minor, let on)? = fact { fact = .value(minor: max(0, minor.minus(got)), on: on) }
          let words = countsUnits ? "Sold some" : "Took some out"
          title = (words, words)
          if !countsUnits, cost == 0, fact == nil || markedValue(fact) == 0 { close = (.sold, e.on) }
        }
        amount = money(got)

      case .mark:
        if let micro = e.priceMicro {
          title = ("Price updated", "Price updated")
          line = (date + at(micro, false), date + at(micro, true))
          // With no units there is nothing for a price to change.
          if units > 0 {
            fact = .price(micro: micro, on: e.on)
            checked = true
            amount = money(FixedPoint.worthMinor(unitsMicro: units, priceMicro: micro))
          }
        } else if let minor = e.valueMinor {
          fact = .value(minor: minor, on: e.on)
          checked = true
          let words = minor == cost ? "Checked, still at cost" : "Value updated"
          title = (words, words)
          amount = money(minor)
        } else {
          title = ("Checked", "Checked")
        }

      case .convert:
        let before = worth(fact, units: units, cost: cost)
        if let given {
          units = given
          countsUnits = true
          title = ("Converted to " + many(given, false), "Converted to " + many(given, true))
        } else {
          title = ("Converted to shares", "Converted to shares")
        }
        if let micro = e.priceMicro {
          fact = .price(micro: micro, on: e.on)
          checked = true
          line = (date + at(micro, false), date + at(micro, true))
          if units > 0 { amount = money(FixedPoint.worthMinor(unitsMicro: units, priceMicro: micro)) }
        } else {
          // The worth is kept: a price or a trade becomes a value of what the holding was worth just before.
          switch fact {
          case .price(_, let on)?, .trade(_, _, let on, _)?: fact = .value(minor: before, on: on)
          case .value?, nil: break
          }
        }

      case .payout:
        let got = e.amountMinor ?? 0
        realised = realised.plus(got.minus(cost))
        cost = 0
        units = 0
        close = (.paidOut, e.on)
        title = ("Paid out", "Paid out")
        amount = money(got)

      case .writeoff:
        realised = realised.minus(cost)
        cost = 0
        units = 0
        close = (.writtenOff, e.on)
        title = ("Written off", "Written off")
      }

      // A close clears the fact: a later buy is priced afresh, never by an old mark.
      if close != nil {
        fact = nil
        checked = false
        openedOn = nil
      }
      rows.append(HoldingTimelineRow(
        id: e.id, kind: e.kind, title: title.shown, hiddenTitle: title.hidden, dateLine: line.shown,
        hiddenDateLine: line.hidden, amount: amount, note: e.note, canVoid: true, counted: true))
    }

    // The only entry an open holding counts goes with the holding: remove the holding instead.
    if close == nil, rows.filter(\.counted).count == 1 {
      for i in rows.indices where rows[i].counted { rows[i].canVoid = false }
    }

    let worthNow: Int64
    let basis: HoldingBasis
    var price: Int64?
    var tradeKind: HoldingEventKind?
    if let close {
      worthNow = 0
      basis = .closed(close.how, close.on)
    } else {
      worthNow = worth(fact, units: units, cost: cost)
      switch fact {
      case .price(let micro, let on)? where units > 0:
        basis = .price(on)
        price = micro
      case .trade(let amount, let traded, let on, let kind)? where units > 0 && traded > 0:
        basis = .trade(on)
        price = FixedPoint.priceMicro(amountMinor: amount, unitsMicro: traded)
        tradeKind = kind
      case .value(_, let on)?:
        basis = .value(on)
      default:
        basis = .cost
      }
    }

    let position = HoldingPosition(
      id: h.id, facts: f, connection: nil, asset: nil, unitsMicro: units, costMinor: cost, worthMinor: worthNow,
      realisedMinor: realised, boughtMinor: bought, priceMicro: price, basis: basis, countsUnits: countsUnits,
      isChecked: checked, tradeKind: tradeKind, lastChecked: basis.date ?? openedOn, firstBought: firstBought,
      buys: buys, order: h.order)
    return Folded(position: position, timeline: rows.reversed())
  }

  /// `cost × sold / held`, rounded half up: the part of the cost that leaves with the units sold.
  static func portion(of cost: Int64, _ sold: Int64, in held: Int64) -> Int64 {
    guard held > 0, sold > 0 else { return 0 }
    let product = Int128(cost) * Int128(sold)
    let rounded = (Int128(product.magnitude) * 2 + Int128(held)) / (Int128(held) * 2)
    return Int64(clamping: product < 0 ? -rounded : rounded)
  }

  /// A live statement's positions and cash as holdings.
  static func broker(_ st: BrokerStatement) -> [Folded] {
    let on = InvestmentsText.date(st.asOf)
    var out: [Folded] = []
    for (i, p) in st.positions.enumerated() {
      let listed = p.asset == "stock" || p.asset == "fund"
      let facts = HoldingFacts(
        name: p.name, kind: listed ? .listed : .other, currency: p.currency, place: st.label, symbol: p.symbol,
        market: p.market, instrument: p.asset == "fund" ? .fund : p.asset == "stock" ? .shares : nil)
      let worth = FixedPoint.worthMinor(unitsMicro: p.unitsMicro, priceMicro: p.priceMicro)
      let noun = InvestmentsText.noun(kind: facts.kind, asset: p.asset)
      let position = HoldingPosition(
        id: "\(st.connection):\(p.key)", facts: facts, connection: st.connection, asset: p.asset,
        unitsMicro: p.unitsMicro, costMinor: p.costMinor, worthMinor: worth, realisedMinor: 0,
        boughtMinor: p.costMinor, priceMicro: p.priceMicro, basis: .broker(st.asOf), countsUnits: true,
        isChecked: false, tradeKind: nil, lastChecked: st.asOf, firstBought: nil, buys: 0, order: i)
      func line(_ hidden: Bool) -> String {
        "\(on) · \(InvestmentsText.units(p.unitsMicro, noun, hidden: hidden)) at "
          + InvestmentsText.price(p.priceMicro, p.currency, hidden: hidden)
      }
      out.append(Folded(
        position: position,
        timeline: [
          HoldingTimelineRow(
            id: "\(st.id):\(p.key)", kind: nil, title: InvestmentsText.lastStatement,
            hiddenTitle: InvestmentsText.lastStatement, dateLine: line(false), hiddenDateLine: line(true),
            amount: InvestmentsText.amount(worth, p.currency), note: nil, canVoid: false, counted: true)
        ]))
    }
    for (i, c) in st.cash.enumerated() {
      let facts = HoldingFacts(name: InvestmentsText.cash, kind: .cash, currency: c.currency, place: st.label)
      let position = HoldingPosition(
        id: "\(st.connection):cash:\(c.currency)", facts: facts, connection: st.connection, asset: nil,
        unitsMicro: 0, costMinor: c.amountMinor, worthMinor: c.amountMinor, realisedMinor: 0,
        boughtMinor: c.amountMinor, priceMicro: nil, basis: .broker(st.asOf), countsUnits: false, isChecked: false,
        tradeKind: nil, lastChecked: st.asOf, firstBought: nil, buys: 0, order: st.positions.count + i)
      out.append(Folded(
        position: position,
        timeline: [
          HoldingTimelineRow(
            id: "\(st.id):cash:\(c.currency)", kind: nil, title: InvestmentsText.lastStatement,
            hiddenTitle: InvestmentsText.lastStatement, dateLine: on, hiddenDateLine: on,
            amount: InvestmentsText.amount(c.amountMinor, c.currency), note: nil, canVoid: false, counted: true)
        ]))
    }
    return out
  }

  // MARK: Home currency

  struct Valued {
    var position: HoldingPosition
    /// In the holding's own currency throughout (contract 10.2).
    var timeline: [HoldingTimelineRow]
    var group: HoldingGroupKind
    /// Nil when the currency has no rate: the holding is shown but left out of every total.
    var worthHome: Int64?
    var putInHome: Int64?
    var rateMicro: Int64?
    var rates: [CurrencyRate]

    var counted: Bool { worthHome != nil && putInHome != nil }
    /// What it adds to the figure the splits share out: its home worth when above zero.
    var held: Int64 { max(0, worthHome ?? 0) }
  }

  static func valued(_ f: Folded, rates: [CurrencyRate]) -> Valued {
    let p = f.position
    let worth = home(p.worthMinor, p.currency, rates)
    let putIn = home(p.costMinor, p.currency, rates)
    let both = worth != nil && putIn != nil
    let rate = p.currency == Money.home ? nil : rates.first { $0.currency == p.currency }?.rateMicro ?? nil
    return Valued(
      position: p, timeline: f.timeline, group: group(p.facts), worthHome: both ? worth : nil,
      putInHome: both ? putIn : nil, rateMicro: rate, rates: rates)
  }

  /// One amount in the home currency, the way `Money.homeTotal` counts it: the home currency as it is,
  /// nothing as nothing, anything else at the current rate, and nil when there is no rate.
  static func home(_ minor: Int64, _ currency: String, _ rates: [CurrencyRate]) -> Int64? {
    let m = Money(minor: minor, currency: currency)
    if let home = Money.homeMinor(of: m) { return home }
    if m.isZero { return 0 }
    return Money.converted(m, rates: rates)
  }

  static func mark(_ members: [Valued]) -> TotalMark? {
    var leftOut: [String: Int] = [:]
    var estimate = false
    for v in members {
      if !v.counted {
        leftOut[v.position.currency, default: 0] += 1
      } else if v.position.currency != Money.home, v.position.worthMinor != 0 || v.position.costMinor != 0 {
        estimate = true
      }
    }
    return estimate || !leftOut.isEmpty ? TotalMark(estimate: estimate, leftOut: leftOut) : nil
  }

  // MARK: Worth against put in

  static func summary(
    worth: Int64, putIn: Int64, currency: String, levelWord: String = "At cost", levelFact: String? = nil,
    closed: Bool = false
  ) -> WorthSummary {
    let change = worth.minus(putIn)
    let tone: WorthTone = change > 0 ? .up : change < 0 ? .down : .level
    let percent = tone == .level ? nil : InvestmentsText.percentTenths(change, of: putIn)
    let size = Int64(clamping: change.magnitude)
    let word: MoneyPhrase
    switch tone {
    case .up: word = InvestmentsText.amount(size, currency, lead: closed ? "Made " : "Up ")
    case .down: word = InvestmentsText.amount(size, currency, lead: closed ? "Lost " : "Down ")
    case .level: word = MoneyPhrase([.text(closed ? "Broke even" : levelWord)])
    }
    let fact = tone == .level ? levelFact : percent
    return WorthSummary(
      worth: Money(minor: worth, currency: currency), putIn: Money(minor: putIn, currency: currency),
      change: Money(minor: change, currency: currency), tone: tone, percentText: percent,
      ratioPermille: ratioPermille(worth: worth, putIn: putIn), hasPutIn: putIn > 0, word: word,
      fact: fact.map { MoneyPhrase([.text($0)]) })
  }

  /// `worth × 1000 / putIn`, rounded half up and held to 0…2000 for the bar. Level with nothing put in.
  static func ratioPermille(worth: Int64, putIn: Int64) -> Int {
    guard putIn > 0 else { return worth > 0 ? 2000 : 1000 }
    guard worth > 0 else { return 0 }
    let ratio = (Int128(worth) * 2000 + Int128(putIn)) / (Int128(putIn) * 2)
    return Int(min(2000, ratio))
  }

  /// A holding's own summary: in the home currency, or in its own when there is no rate.
  static func summary(_ v: Valued) -> WorthSummary {
    let p = v.position
    if p.isClosed {
      let back = p.boughtMinor.plus(p.realisedMinor)
      if let got = home(back, p.currency, v.rates), let paid = home(p.boughtMinor, p.currency, v.rates) {
        return summary(worth: got, putIn: paid, currency: Money.home, closed: true)
      }
      return summary(worth: back, putIn: p.boughtMinor, currency: p.currency, closed: true)
    }
    let word = levelWord(p)
    if let worth = v.worthHome, let putIn = v.putInHome {
      return summary(worth: worth, putIn: putIn, currency: Money.home, levelWord: word, levelFact: levelFact(p))
    }
    return summary(
      worth: p.worthMinor, putIn: p.costMinor, currency: p.currency, levelWord: word, levelFact: levelFact(p))
  }

  /// The word for a holding that is neither up nor down.
  static func levelWord(_ p: HoldingPosition) -> String {
    p.facts.kind == .cash ? InvestmentsText.cash : "At cost"
  }

  /// What follows "At cost" or "Cash" when a holding is level.
  static func levelFact(_ p: HoldingPosition) -> String? {
    if p.facts.kind == .cash { return p.isManual ? nil : cashLine(p) }
    guard p.isManual, !p.isClosed else { return nil }
    if p.awaitsConversion { return "no price until a funding round" }
    guard !p.isChecked else { return nil }
    return p.countsUnits ? "no price set yet" : "no value set yet"
  }

  // MARK: Rows and groups

  static func group(_ f: HoldingFacts) -> HoldingGroupKind {
    switch f.kind {
    case .listed:
      if let market = HoldingFacts.tidy(f.market)?.uppercased() {
        if InvestmentsText.usMarkets.contains(market) { return .usShares }
        if InvestmentsText.uaeMarkets.contains(market) { return .uaeShares }
        return .otherShares
      }
      return f.currency == "USD" ? .usShares : f.currency == Money.home ? .uaeShares : .otherShares
    case .startup: return .startups
    case .privateCompany: return .privateCompanies
    case .other: return .other
    case .cash: return .cash
    }
  }

  /// Home worth, biggest first. A holding with no rate has no home worth and goes last.
  static func bigger(_ a: Valued, _ b: Valued) -> Bool {
    switch (a.worthHome, b.worthHome) {
    case (let x?, let y?) where x != y: return x > y
    case (_?, nil): return true
    case (nil, _?): return false
    default: return (a.position.facts.name, a.position.id) < (b.position.facts.name, b.position.id)
    }
  }

  /// Closed holdings, the latest close first.
  static func later(_ a: Valued, _ b: Valued) -> Bool {
    let x = a.position.basis.date, y = b.position.basis.date
    if let x, let y, x != y { return x > y }
    return (a.position.facts.name, a.position.id) < (b.position.facts.name, b.position.id)
  }

  static func plate(_ p: HoldingPosition) -> String {
    if p.facts.kind == .cash, let place = HoldingFacts.tidy(p.facts.place) { return AccountsEngine.initials(place) }
    return InvestmentsText.initial(p.facts.name)
  }

  static func row(_ v: Valued) -> HoldingRowModel {
    let p = v.position
    let summary = summary(v)
    let cash = p.facts.kind == .cash
    let chip: HoldingChip? = cash ? nil : HoldingChip(
      tone: summary.tone,
      text: summary.tone == .level ? levelWord(p) : summary.percentText ?? (summary.tone == .up ? "Up" : "Down"))
    return HoldingRowModel(
      id: p.id, name: rowName(p), detail: detailLine(p), hiddenDetail: detailLine(p, hidden: true), plate: plate(p),
      hue: v.group.hue,
      worth: v.worthHome.map { InvestmentsText.amount($0, Money.home) } ?? InvestmentsText.amount(p.worthMinor, p.currency),
      summary: summary, chip: chip, showsBar: !cash && summary.tone != .level && summary.hasPutIn,
      notCounted: !v.counted, basis: p.basis)
  }

  static func closedRow(_ v: Valued) -> ClosedHoldingRow {
    let p = v.position
    let summary = summary(v)
    return ClosedHoldingRow(
      id: p.id, name: p.facts.name, detail: closedLine(p), plate: plate(p), hue: v.group.hue, result: summary.change,
      tone: summary.tone, resultText: summary.word, notCounted: summary.worth.currency != Money.home)
  }

  /// "Sold 1 Jun 2026", "Paid out 3 Feb 2027", "Written off 3 Feb 2027".
  static func closedLine(_ p: HoldingPosition) -> String {
    guard case .closed(let how, let on) = p.basis else { return "" }
    return how.title + " " + InvestmentsText.date(on)
  }

  /// A row's title. A broker's cash goes by its place: the group above it already says "Cash".
  static func rowName(_ p: HoldingPosition) -> String {
    if p.facts.kind == .cash, !p.isManual, let place = HoldingFacts.tidy(p.facts.place) { return place }
    return p.facts.name
  }

  /// What a broker's cash is doing, in lower case. Nil when there is none.
  static func cashLine(_ p: HoldingPosition) -> String? {
    p.worthMinor > 0 ? "waiting to be invested" : p.worthMinor < 0 ? "owed to the broker" : nil
  }

  /// The line under a holding's name: what you hold and where, or how it was priced. Hidden, the share
  /// count is dots.
  static func detailLine(_ p: HoldingPosition, hidden: Bool = false) -> String {
    let f = p.facts
    let noun = InvestmentsText.noun(kind: f.kind, asset: p.asset)
    let units = p.unitsMicro != 0 ? InvestmentsText.units(p.unitsMicro, noun, hidden: hidden) : nil
    var parts: [String?]
    if f.kind == .cash {
      // A broker's row is titled with its place, so the line says what the cash is doing there.
      parts =
        p.isManual
        ? [HoldingFacts.tidy(f.place) ?? InvestmentsText.heldByYou, f.currency]
        : [cashLine(p) ?? InvestmentsText.cash, f.currency == Money.home ? nil : f.currency]
    } else if !p.isManual {
      parts = [units, InvestmentsText.market(f.market) ?? InvestmentsText.asset(p.asset) ?? f.symbol]
    } else if p.isClosed {
      parts = [closedLine(p)]
    } else if f.kind == .listed {
      parts = [units, InvestmentsText.market(f.market) ?? HoldingFacts.tidy(f.symbol)]
      if parts.allSatisfy({ $0 == nil }) { parts = [priced(p)] }
    } else if p.awaitsConversion {
      parts = [InvestmentsText.instrument(f.instrument), p.firstBought.map { "signed " + InvestmentsText.date($0) }]
    } else {
      parts = [units ?? InvestmentsText.instrument(f.instrument), priced(p)]
    }
    return InvestmentsText.capitalised(parts.compactMap { $0 }.joined(separator: " · "))
  }

  static func priced(_ p: HoldingPosition) -> String {
    switch p.basis {
    case .price(let d): "marked " + InvestmentsText.month(d)
    case .value(let d): "valued " + InvestmentsText.month(d)
    case .broker(let d): "priced " + InvestmentsText.month(d)
    case .trade(let d):
      // One buy alone is worth what was paid: that is at cost, not a price.
      p.worthMinor == p.costMinor
        ? "at cost" : (p.tradeKind == .sell ? "from your sale " : "from your buy ") + InvestmentsText.month(d)
    case .cost, .closed: "at cost"
    }
  }

  // MARK: Split, note

  typealias SplitInput = (id: String, name: String, swatch: (Int) -> SplitSwatch, members: [Valued])

  /// One split, over what each holding holds above zero: parts with nothing held are left out, and the
  /// parts of every split add up to the same figure.
  static func split(_ kind: InvestmentSplitKind, _ inputs: [SplitInput]) -> InvestmentSplit {
    let valued = inputs.map { input in (input, Fils.sum(input.members.map(\.held))) }.filter { $0.1 > 0 }
    let shares = InvestmentsText.wholeShares(valued.map(\.1))
    let parts = valued.enumerated().map { i, entry -> InvestmentSplitPart in
      let (input, value) = entry
      let count = input.members.filter { $0.position.facts.kind != .cash && $0.held > 0 }.count
      return InvestmentSplitPart(
        id: input.id, name: input.name, swatch: input.swatch(i), count: count,
        note: count == 0 ? "" : MoneyFormat.count(count), value: .aed(value), percent: shares[i],
        // A part holds something, so one that rounds to nothing is under 1%, not 0%.
        share: shares[i] == 0 ? "<1%" : "\(shares[i])%", weight: value)
    }
    return InvestmentSplit(kind: kind, title: kind.title, parts: parts)
  }

  /// Where each holding is held, the biggest place first. With no place it is held by you.
  static func places(_ counted: [Valued]) -> [SplitInput] {
    var order: [String] = []
    var members: [String: [Valued]] = [:]
    for v in counted {
      let place = HoldingFacts.tidy(v.position.facts.place) ?? InvestmentsText.heldByYou
      if members[place] == nil { order.append(place) }
      members[place, default: []].append(v)
    }
    func worth(_ place: String) -> Int64 { Fils.sum((members[place] ?? []).map(\.held)) }
    return order.sorted { worth($0) != worth($1) ? worth($0) > worth($1) : $0 < $1 }.map { place in
      ("place:\(place)", place, { .place($0) }, members[place] ?? [])
    }
  }

  /// What the splits add up to and what makes it: "734.50 across 1 holding", then ", after 367.25 owed"
  /// when something is below zero.
  static func caption(held: Int64, owed: Int64, _ counted: [Valued]) -> MoneyPhrase {
    let positive = counted.filter { $0.held > 0 }
    let holdings = positive.filter { $0.position.facts.kind != .cash }.count
    let cash = positive.contains { $0.position.facts.kind == .cash }
    let tail = holdings == 0 ? (cash ? " in cash" : "") : " across \(InvestmentsText.count(holdings, cash: cash))"
    var parts: [MoneyPhrase.Part] = [.amount(.aed(held))]
    if !tail.isEmpty { parts.append(.text(tail)) }
    if owed < 0 {
      parts += [.text(", after "), .amount(.aed(Int64(clamping: owed.magnitude))), .text(" owed")]
    }
    return MoneyPhrase(parts)
  }

  /// The open holding of your own checked longest ago, once that is more than 180 days back.
  static func staleNote(_ open: [Valued], today: LocalDate) -> InvestmentsNote? {
    let checked = open.compactMap { v -> (date: LocalDate, name: String, id: HoldingID)? in
      guard v.position.isManual, let date = v.position.lastChecked else { return nil }
      return (date, v.position.facts.name, v.position.id)
    }
    guard let oldest = checked.min(by: { ($0.date, $0.name, $0.id) < ($1.date, $1.name, $1.id) }),
      let p = open.first(where: { $0.position.id == oldest.id })?.position
    else { return nil }
    let days = oldest.date.days(until: today)
    guard days > staleAfterDays else { return nil }
    let text =
      p.isChecked
      ? "\(oldest.name) was last checked \(InvestmentsText.ago(days: days))."
      : "\(oldest.name) has no \(p.countsUnits ? "price" : "value") yet."
    return InvestmentsNote(holding: oldest.id, text: text)
  }
}
