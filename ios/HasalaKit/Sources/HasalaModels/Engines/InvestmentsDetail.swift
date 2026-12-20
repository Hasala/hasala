/// A label and its value. In a list the note sits under the label; on a tile it sits under the figure.
public struct HoldingFact: Sendable, Hashable, Identifiable {
  public var label: String
  /// Figures that give the worth away (share counts, prices, amounts) hide with the amounts.
  public var value: MoneyPhrase
  public var note: String?

  public var id: String { label }

  public func spoken(hidden: Bool) -> String {
    [label, value.spoken(hidden: hidden), note].compactMap { $0 }.joined(separator: ", ")
  }
}

public struct HoldingFactSection: Sendable, Hashable, Identifiable {
  /// "The facts", or "The note" for a SAFE or a convertible note.
  public var title: String
  public var rows: [HoldingFact]

  public var id: String { title }
}

/// One line of "What happened", newest first.
public struct HoldingTimelineRow: Sendable, Hashable, Identifiable {
  /// The event id, for `voidHoldingEvent`. A broker row carries its statement's id instead.
  public var id: String
  /// Nil for a broker statement.
  public var kind: HoldingEventKind?
  /// "Bought 25 shares", "Signed the SAFE", "Checked, still at cost".
  public var title: String
  /// `title` with its share count hidden: "Bought •••• shares".
  public var hiddenTitle: String
  /// "3 Sep 2025 · USD 125.80 a share"
  public var dateLine: String
  /// `dateLine` with its price hidden: "3 Sep 2025 · USD •••• a share".
  public var hiddenDateLine: String
  /// What was paid or received, or what the holding was worth at a check, in the holding's own currency
  /// (with its code when that is not the home currency).
  public var amount: MoneyPhrase?
  public var note: String?
  /// False for a broker row, and for the only entry an open holding has: remove the holding instead.
  public var canVoid: Bool
  /// False for an entry that changes nothing: anything after a payout or a write-off, and a price, a value
  /// or a conversion while the holding is sold in full. It is listed, so it can be taken out.
  public var counted: Bool

  public func title(hidden: Bool) -> String { hidden ? hiddenTitle : title }

  public func dateLine(hidden: Bool) -> String { hidden ? hiddenDateLine : dateLine }

  public func spoken(hidden: Bool) -> String {
    [title(hidden: hidden), dateLine(hidden: hidden), amount?.spoken(hidden: hidden), note]
      .compactMap { $0 }.joined(separator: ", ")
  }
}

/// Something that can happen to a holding you track yourself, for the event sheet.
public struct HoldingAction: Sendable, Hashable, Identifiable {
  public var kind: HoldingEventKind
  /// "Bought more", "It converted", "Bought again"
  public var title: String
  /// "Add shares you bought", "Into shares, after a priced round"
  public var detail: String
  /// True: the sheet asks how many units. A buy or a sale on a holding that counts units needs them; a
  /// conversion always does; anything else takes none.
  public var asksUnits: Bool

  public var id: HoldingEventKind { kind }
}

/// What the update sheet asks for, and where its field starts.
public struct HoldingUpdate: Sendable, Hashable {
  /// "Update price" on a holding that counts units, else "Update value".
  public var title: String
  /// True: ask for the price of one unit (`priceMicro`). False: ask for the whole value (`valueMinor`).
  public var byPrice: Bool
  public var currency: String
  /// The price behind the worth now: yours, or your last trade's.
  public var priceMicro: Int64?
  /// The worth now, in the holding's currency.
  public var valueMinor: Int64
}

/// The holding page: the hero for one holding, its facts, what happened, and what can be done.
public struct HoldingDetail: Sendable, Hashable, Identifiable {
  public var id: HoldingID
  public var name: String
  public var plate: String
  public var hue: Hue
  /// "Worth today", "Worth today · set by you", or "Sold 1 Jun 2026", "Paid out 3 Feb 2027" once closed.
  public var overline: String
  /// In the home currency. For a closed holding, worth is what came back and put in is all that went in.
  public var summary: WorthSummary
  /// "You put in USD 10,000.00 on 14 Mar 2025"
  public var putInLine: MoneyPhrase
  /// "You last checked this 7 months ago.", "You haven't set a price yet."
  public var note: String?
  /// Set when the currency has no rate, so the holding is shown in its own currency and left out of totals.
  public var notCountedLine: String?
  /// Bare figures, with the currency and the source in the note: Shares "45" over "NVDA", Price "168.00"
  /// over "USD, Friday's close", You paid "121.00" over "USD a share".
  public var tiles: [HoldingFact]
  public var sections: [HoldingFactSection]
  public var timelineTitle: String
  /// "Synced from Interactive Brokers"
  public var timelineSubtitle: String?
  public var timeline: [HoldingTimelineRow]
  /// Nil for a broker holding and once closed.
  public var update: HoldingUpdate?
  public var actionsTitle: String
  public var actions: [HoldingAction]
  /// The note you wrote on the holding.
  public var userNote: String?
  /// The figures behind the page, in the holding's own currency, for the sheets.
  public var position: HoldingPosition
  public var group: HoldingGroupKind

  public var facts: HoldingFacts { position.facts }
  public var isManual: Bool { position.isManual }
  public var isClosed: Bool { position.isClosed }
  /// Only a holding you track yourself can be edited or removed. A broker's goes with its connection.
  public var canEdit: Bool { position.isManual }
  public var connection: String? { position.connection }
  public var basis: HoldingBasis { position.basis }
}

extension InvestmentsEngine {
  /// `total` is what every holding worth more than nothing adds up to, the figure the splits share out.
  static func detail(_ v: Valued, total: Int64, today: LocalDate) -> HoldingDetail {
    let p = v.position
    let place = HoldingFacts.tidy(p.facts.place)
    return HoldingDetail(
      id: p.id, name: p.facts.name, plate: plate(p), hue: v.group.hue, overline: overline(p), summary: summary(v),
      putInLine: putInLine(v), note: staleLine(p, today: today),
      notCountedLine: v.counted || p.isClosed ? nil : "Not counted. No exchange rate for \(p.currency) yet.",
      tiles: tiles(p, today: today), sections: sections(v, total: total),
      timelineTitle: "What happened",
      timelineSubtitle: p.isManual ? nil : place.map { "Synced from \($0)" },
      timeline: v.timeline, update: update(p), actionsTitle: "When it changes", actions: actions(p),
      userNote: HoldingFacts.tidy(p.facts.note), position: p, group: v.group)
  }

  static func overline(_ p: HoldingPosition) -> String {
    if p.isClosed { return closedLine(p) }
    return p.isManual ? "Worth today · set by you" : "Worth today"
  }

  static func putInLine(_ v: Valued) -> MoneyPhrase {
    let p = v.position
    let lead = "You put in "
    if p.isClosed { return InvestmentsText.amount(p.boughtMinor, p.currency, lead: lead) }
    if p.facts.kind == .cash {
      return MoneyPhrase([.text(HoldingFacts.tidy(p.facts.place).map { "Held at \($0)" } ?? InvestmentsText.heldByYou)])
    }
    if p.isManual {
      let on = p.buys == 1 ? p.firstBought.map { " on " + InvestmentsText.date($0) } ?? "" : ""
      return InvestmentsText.amount(p.costMinor, p.currency, lead: lead, tail: on)
    }
    if let putIn = v.putInHome { return InvestmentsText.amount(putIn, Money.home, lead: lead) }
    return InvestmentsText.amount(p.costMinor, p.currency, lead: lead)
  }

  /// Once a holding of your own has gone more than 180 days without a check: when you last checked it, or
  /// that you never have.
  static func staleLine(_ p: HoldingPosition, today: LocalDate) -> String? {
    guard p.isManual, !p.isClosed, let checked = p.lastChecked else { return nil }
    let days = checked.days(until: today)
    guard days > staleAfterDays else { return nil }
    if p.isChecked { return "You last checked this \(InvestmentsText.ago(days: days))." }
    return "You haven't set a \(p.countsUnits ? "price" : "value") yet."
  }

  static func text(_ s: String) -> MoneyPhrase { MoneyPhrase([.text(s)]) }

  /// A figure that hides with the amounts.
  static func figure(_ s: String) -> MoneyPhrase { MoneyPhrase([.figure(s, hiddenGlyphs: 4)]) }

  static func tiles(_ p: HoldingPosition, today: LocalDate) -> [HoldingFact] {
    guard !p.isClosed, p.unitsMicro != 0, p.facts.kind != .cash else { return [] }
    let noun = InvestmentsText.noun(kind: p.facts.kind, asset: p.asset)
    let ticker = p.isManual ? (p.facts.kind == .listed ? HoldingFacts.tidy(p.facts.symbol) : nil) : HoldingFacts.tidy(p.facts.symbol)
    var out = [
      HoldingFact(
        label: InvestmentsText.capitalised(noun.many), value: figure(FixedPoint.unitsText(micro: p.unitsMicro)),
        note: ticker)
    ]
    if let price = p.priceMicro {
      let source: String? =
        switch p.basis {
        case .broker(let d): InvestmentsText.close(d, today: today)
        case .price(let d): "set " + InvestmentsText.shortDate(d, today: today)
        case .trade(let d):
          (p.tradeKind == .sell ? "your sale on " : "your buy on ") + InvestmentsText.shortDate(d, today: today)
        case .value, .cost, .closed: nil
        }
      out.append(HoldingFact(
        label: "Price", value: figure(FixedPoint.priceText(micro: price)),
        note: source.map { "\(p.currency), \($0)" } ?? p.currency))
    }
    if p.costMinor > 0, p.unitsMicro > 0,
      let paid = FixedPoint.priceMicro(amountMinor: p.costMinor, unitsMicro: p.unitsMicro)
    {
      out.append(HoldingFact(
        label: "You paid", value: figure(FixedPoint.priceText(micro: paid)), note: "\(p.currency) a \(noun.one)"))
    }
    return out
  }

  static func sections(_ v: Valued, total: Int64) -> [HoldingFactSection] {
    let p = v.position
    let f = p.facts
    let foreign = p.currency != Money.home
    var note: [HoldingFact] = []
    var facts: [HoldingFact] = []

    func add(_ rows: inout [HoldingFact], _ label: String, _ value: String?, note: String? = nil) {
      guard let value, !value.isEmpty else { return }
      rows.append(HoldingFact(label: label, value: text(value), note: note))
    }

    // A SAFE or a note that has not turned into shares.
    let isNote = p.isManual && f.instrument?.convertsLater == true && !p.countsUnits
    if isNote {
      add(&note, "Kind", InvestmentsText.instrument(f.instrument))
      if let cap = f.capMinor, cap > 0 {
        note.append(HoldingFact(
          label: "Valuation cap",
          value: MoneyPhrase([.text(p.currency + " "), .amount(Money(minor: cap, currency: p.currency), .compact)]),
          note: nil))
      }
      if let discount = f.discountBP, discount > 0 {
        add(&note, "Discount", InvestmentsText.percent(basisPoints: discount))
      }
      add(&note, "Signed", p.firstBought.map(InvestmentsText.date))
      if let cap = f.capMinor, !p.isClosed {
        add(
          &note, "At the cap, you own about", InvestmentsText.finePercent(p.costMinor, of: cap),
          note: "Before any later dilution")
      }
    }

    add(&facts, "Held at", HoldingFacts.tidy(f.place))
    if f.kind == .listed {
      let listed = [InvestmentsText.market(f.market), HoldingFacts.tidy(f.symbol)].compactMap { $0 }
      add(&facts, "Listed on", listed.joined(separator: " · "))
    } else if !isNote {
      // A SAFE or a note that has converted is shares now, so its paper is where it began.
      let converted = p.isManual && f.instrument?.convertsLater == true
      add(
        &facts, converted ? "Began as" : "Kind",
        p.isManual ? InvestmentsText.instrument(f.instrument) : InvestmentsText.asset(p.asset))
    }
    if f.kind == .cash { add(&facts, "Currency", p.currency) }
    if foreign {
      if p.isClosed {
        facts.append(HoldingFact(
          label: "You got back", value: InvestmentsText.amount(p.boughtMinor.plus(p.realisedMinor), p.currency),
          note: nil))
      } else {
        facts.append(HoldingFact(
          label: InvestmentsText.worthLabel(p.currency), value: InvestmentsText.amount(p.worthMinor, p.currency),
          note: nil))
      }
      if let rate = v.rateMicro {
        add(
          &facts, "Rate used", ExchangeRates.format(rate), note: InvestmentsText.pegNote(p.currency, rateMicro: rate))
      }
    }
    if !p.isClosed, p.realisedMinor != 0 {
      facts.append(HoldingFact(
        label: p.realisedMinor > 0 ? "Made on sales" : "Lost on sales",
        value: InvestmentsText.amount(Int64(clamping: p.realisedMinor.magnitude), p.currency), note: nil))
    }
    if !p.isClosed, let worth = v.worthHome, worth >= 0, total > 0 {
      add(&facts, "Share of your investments", InvestmentsText.percentTenths(worth, of: total))
    }

    return [
      HoldingFactSection(title: "The note", rows: note), HoldingFactSection(title: "The facts", rows: facts),
    ].filter { !$0.rows.isEmpty }
  }

  static func update(_ p: HoldingPosition) -> HoldingUpdate? {
    guard p.isManual, !p.isClosed else { return nil }
    return HoldingUpdate(
      title: p.countsUnits ? "Update price" : "Update value", byPrice: p.countsUnits, currency: p.currency,
      priceMicro: p.priceMicro, valueMinor: p.worthMinor)
  }

  /// What can happen next (contract 11.5): a buy and a sale in units or in money; for a startup, a private
  /// company or something else, a conversion until it counts units, a payout and a write-off. Sold in full,
  /// only a buy; after a payout or a write-off, nothing.
  static func actions(_ p: HoldingPosition) -> [HoldingAction] {
    guard p.isManual else { return [] }
    let kind = p.facts.kind
    let noun = InvestmentsText.noun(kind: kind, asset: nil)
    switch p.closedAs {
    case .paidOut?, .writtenOff?:
      return []
    case .sold?:
      return [
        HoldingAction(
          kind: .buy, title: "Bought again",
          detail: p.countsUnits ? "Add \(noun.many) you bought" : "Add what you put in", asksUnits: p.countsUnits)
      ]
    case nil:
      break
    }
    var out: [HoldingAction] = []
    if p.countsUnits {
      out.append(HoldingAction(kind: .buy, title: "Bought more", detail: "Add \(noun.many) you bought", asksUnits: true))
      out.append(HoldingAction(kind: .sell, title: "Sold some", detail: "Record \(noun.many) you sold", asksUnits: true))
    } else {
      out.append(HoldingAction(kind: .buy, title: "Put in more", detail: "Add to what you put in", asksUnits: false))
      out.append(HoldingAction(
        kind: .sell, title: "Took some out", detail: "Record money that came back", asksUnits: false))
    }
    guard kind == .startup || kind == .privateCompany || kind == .other else { return out }
    let company = kind != .other
    if !p.countsUnits {
      out.append(HoldingAction(
        kind: .convert, title: "It converted",
        detail: company ? "Into shares, after a priced round" : "Into units you can count", asksUnits: true))
    }
    out.append(HoldingAction(
      kind: .payout, title: "It paid out", detail: company ? "The company was sold" : "You got your money back",
      asksUnits: false))
    out.append(HoldingAction(
      kind: .writeoff, title: "Write it off", detail: company ? "The company closed" : "It is worth nothing now",
      asksUnits: false))
    return out
  }
}
