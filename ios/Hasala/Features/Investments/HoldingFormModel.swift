import Foundation
import HasalaModels
import Observation

/// The markets the form offers by name. Any other is left unset, and the holding is grouped by its currency.
nonisolated enum ListedMarket: String, CaseIterable, Identifiable, Sendable {
  case dfm, adx, nasdaqDubai, nyse, nasdaq

  var id: String { rawValue }

  /// The code kept on the holding.
  var code: String {
    switch self {
    case .dfm: "DFM"
    case .adx: "ADX"
    case .nasdaqDubai: "NASDAQ DUBAI"
    case .nyse: "NYSE"
    case .nasdaq: "NASDAQ"
    }
  }

  var title: String { self == .nasdaqDubai ? "Nasdaq Dubai" : code }

  /// What its shares are priced in.
  var currency: String {
    switch self {
    case .dfm, .adx: Money.home
    case .nasdaqDubai, .nyse, .nasdaq: "USD"
    }
  }

  static func title(code: String?) -> String {
    guard let code, !code.isEmpty else { return "Another market" }
    return allCases.first { $0.code == code }?.title ?? code
  }
}

/// What the holding form holds as typed. Figures stay text until they are read exactly.
nonisolated struct HoldingFormFields: Equatable {
  var name = ""
  var symbol = ""
  /// A market code, or nil for another market.
  var market: String?
  var instrument: HoldingInstrument?
  var place = ""
  var currency = Money.home
  var putIn = ""
  var units = ""
  /// The price of one unit now. Asked once units are typed.
  var price = ""
  /// What the whole holding is worth now. Asked when there are no units.
  var worth = ""
  var cap = ""
  var discount = ""
  var note = ""
  var boughtOn: Date
}

/// Adding a holding you track yourself, or editing the facts of one. Every figure is parsed with the
/// fixed-point helpers; nothing goes through floating point.
@MainActor
@Observable
final class HoldingFormModel {
  private let app: AppModel
  /// Nil while adding.
  let editing: HoldingID?
  private(set) var kind: HoldingKind
  var fields: HoldingFormFields
  private var opened: HoldingFormFields
  private var saved = false

  /// A new holding. `start` sets its kind once one is chosen.
  init(app: AppModel) {
    self.app = app
    editing = nil
    kind = .listed
    let fresh = HoldingFormFields(
      market: ListedMarket.dfm.code, instrument: .shares, boughtOn: ProjectDates.date(app.store.now.date))
    fields = fresh
    opened = fresh
  }

  /// The facts of a holding there already is. Nil when it is gone or a broker syncs it.
  init?(app: AppModel, editing id: HoldingID) {
    guard let holding = app.store.state.investments.holding(id), holding.active else { return nil }
    self.app = app
    editing = id
    let f = holding.facts
    kind = f.kind
    let fresh = HoldingFormFields(
      name: f.name, symbol: f.symbol ?? "", market: f.market, instrument: f.instrument, place: f.place ?? "",
      currency: f.currency, cap: f.capMinor.map(InvestmentInput.amountDraft) ?? "",
      discount: f.discountBP.map(InvestmentInput.percentDraft) ?? "", note: f.note ?? "",
      boughtOn: ProjectDates.date(app.store.now.date))
    fields = fresh
    opened = fresh
  }

  // MARK: Kind

  /// Chooses the kind of a new holding. What was typed stays; the kind's own defaults apply only to a
  /// form nobody has typed in yet.
  func start(_ kind: HoldingKind) {
    guard editing == nil else { return }
    let untouched = !isDirty
    let options = Self.instruments(kind)
    self.kind = kind
    if untouched || !options.contains(where: { $0 == fields.instrument }) {
      fields.instrument = options.first ?? nil
    }
    if untouched {
      fields.currency = Self.defaultCurrency(kind, market: fields.market)
      opened = fields
    }
  }

  /// What a holding of this kind can be. One choice (or none) is not asked.
  static func instruments(_ kind: HoldingKind) -> [HoldingInstrument?] {
    switch kind {
    case .listed: [.shares]
    case .startup: [.safe, .note, .shares]
    case .privateCompany: [.shares, .fund]
    case .other, .cash: [nil]
    }
  }

  static func defaultCurrency(_ kind: HoldingKind, market: String?) -> String {
    switch kind {
    case .listed: ListedMarket.allCases.first { $0.code == market }?.currency ?? Money.home
    case .startup, .privateCompany: "USD"
    case .other, .cash: Money.home
    }
  }

  /// Picks a market, and the currency its shares are priced in.
  func choose(market: String?) {
    fields.market = market
    if editing == nil, let known = ListedMarket.allCases.first(where: { $0.code == market }) {
      fields.currency = known.currency
    }
  }

  // MARK: What the form shows

  var isEditing: Bool { editing != nil }
  var isDirty: Bool { fields != opened }
  var today: Date { ProjectDates.date(app.store.now.date) }
  var currencies: [String] { InvestmentInput.currencies(app.store.state, keeping: fields.currency) }
  /// The markets the menu lists: the named ones, the holding's own if it is another, then "Another market".
  var markets: [String?] {
    var out: [String?] = ListedMarket.allCases.map(\.code)
    if let own = fields.market, !own.isEmpty, !out.contains(own) { out.append(own) }
    return out + [nil]
  }

  var title: String {
    if isEditing { return "Edit investment" }
    switch kind {
    case .listed: return "Listed share or fund"
    case .startup: return "Startup"
    case .privateCompany: return "Private company"
    case .other, .cash: return "Something else"
    }
  }

  /// A SAFE or a note: it has a cap and a discount, and no shares yet.
  var convertsLater: Bool { kind == .startup && fields.instrument?.convertsLater == true }
  var asksInstrument: Bool { Self.instruments(kind).count > 1 }
  var asksUnits: Bool { !isEditing && !convertsLater }
  var unitsRequired: Bool { kind == .listed }
  /// The engine's word for one unit of this kind, so the form and the page agree.
  var noun: (one: String, many: String) { InvestmentsCopy.noun(kind) }

  var namePlaceholder: String {
    switch kind {
    case .listed: "Emaar Properties"
    case .startup: "The company's name"
    case .privateCompany: "The company's name"
    case .other, .cash: "Gold, a flat share, a loan"
    }
  }

  var placeLabel: String { kind == .privateCompany ? "Held through" : "Held at" }
  var placePlaceholder: String {
    switch kind {
    case .listed: "Your broker"
    case .startup: "A syndicate or a platform"
    case .privateCompany: "A broker, an SPV or a fund"
    case .other, .cash: "A vault, a platform, a person"
    }
  }

  var unitsLabel: String { InvestmentsCopy.capitalised(noun.many) }
  var paidLabel: String { kind == .listed || kind == .privateCompany ? "You paid" : "You put in" }
  var dateLabel: String { convertsLater ? "Signed on" : "Bought on" }

  // MARK: Figures, read exactly

  var units: Int64? { asksUnits ? InvestmentInput.micro(fields.units) : nil }
  var hasUnits: Bool { (units ?? 0) > 0 }
  var putIn: Int64? { InvestmentInput.minor(fields.putIn) }
  var price: Int64? { InvestmentInput.micro(fields.price) }
  var worth: Int64? { InvestmentInput.minor(fields.worth) }
  var cap: Int64? { InvestmentInput.minor(fields.cap) }
  var discount: Int? { InvestmentInput.basisPoints(fields.discount) }

  private func typed(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

  var facts: HoldingFacts {
    HoldingFacts(
      name: fields.name, kind: kind, currency: fields.currency, place: fields.place,
      symbol: kind == .listed ? fields.symbol : nil, market: kind == .listed ? fields.market : nil,
      instrument: fields.instrument, capMinor: convertsLater ? cap : nil, discountBP: convertsLater ? discount : nil,
      note: fields.note)
  }

  /// The holding as it would be added. Nil until every figure reads and nothing refuses it.
  var draft: HoldingDraft? {
    guard !isEditing, missing == nil, let putIn else { return nil }
    let units = hasUnits ? units : nil
    let d = HoldingDraft(
      facts: facts, boughtOn: ProjectDates.local(fields.boughtOn), putInMinor: putIn, unitsMicro: units,
      nowPriceMicro: units != nil && typed(fields.price) ? price : nil,
      nowValueMinor: units == nil && typed(fields.worth) ? worth : nil)
    return d.refusal(today: app.store.now.date) == nil ? d : nil
  }

  /// The first thing still to fix, in words for the form. Nil when it can be saved.
  var missing: String? {
    if fields.name.trimmingCharacters(in: .whitespaces).isEmpty { return InvestmentsEdit.nameEmpty }
    if !isEditing {
      if asksUnits, typed(fields.units) || unitsRequired, !hasUnits { return "Enter how many \(noun.many) you hold" }
      if putIn == nil { return kind == .listed || kind == .privateCompany ? "Enter what you paid" : "Enter what you put in" }
    }
    if convertsLater {
      if typed(fields.cap), cap == nil { return InvestmentsEdit.capRefused }
      if typed(fields.discount), discount == nil { return InvestmentsEdit.discountRefused }
    }
    if !isEditing {
      if hasUnits, typed(fields.price), price == nil { return "Enter the price of one \(noun.one)" }
      if !hasUnits, typed(fields.worth), worth == nil { return "Enter what it is worth now" }
    }
    return facts.refusal
  }

  var canSave: Bool { isEditing ? missing == nil && isDirty : draft != nil }

  /// What the typed price makes the holding worth: "1,200 shares are worth 16,140.00".
  var worthLine: String? {
    guard hasUnits, let units, let price, typed(fields.price) else { return nil }
    let worth = FixedPoint.worthMinor(unitsMicro: units, priceMicro: price)
    let verb = units == FixedPoint.microPerOne ? "is" : "are"
    return "\(InvestmentsCopy.units(units, noun: noun)) \(verb) worth \(InvestmentsCopy.amount(worth, fields.currency))"
  }

  // MARK: Save

  @discardableResult
  func save() -> Bool {
    guard !saved else { return false }
    if let editing {
      guard missing == nil else { return false }
      if let why = app.refusal(applying: .editHolding(editing, facts)) {
        app.say(why, icon: .info)
        return false
      }
      app.say("Investment saved")
      saved = true
      return true
    }
    guard let draft else { return false }
    saved = app.perform(.addHolding(draft))
    return saved
  }
}
