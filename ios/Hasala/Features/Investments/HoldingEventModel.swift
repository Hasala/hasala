import Foundation
import HasalaModels
import Observation

/// What an event sheet holds as typed. Figures stay text until they are read exactly.
nonisolated struct HoldingEventFields: Equatable {
  /// What was paid or received, or the whole value when the holding has no units.
  var amount = ""
  var units = ""
  /// The price of one unit.
  var price = ""
  var note = ""
  var date: Date
}

/// Recording something that happened to a holding you track yourself: a new price or value, more bought,
/// some sold, a conversion, a payout or a write-off. Every figure is parsed with the fixed-point helpers.
///
/// What can be recorded follows the holding's state (contract 11.5), as its page lists it: one that counts
/// units is bought and sold in units, one that holds money in amounts, a sold one can only be bought
/// again, and one paid out or written off takes nothing more.
@MainActor
@Observable
final class HoldingEventModel {
  private let app: AppModel
  let holding: HoldingID
  let kind: HoldingEventKind
  /// The holding as it stood when the sheet opened.
  let position: HoldingPosition
  /// The words of what opened the sheet: "Bought more", "Update price", "Bought again".
  let title: String
  /// True when the sheet asks how many units: a buy or a sale on a holding that counts them, a conversion.
  let asksUnits: Bool
  /// An update asks the price of one unit; else the whole value.
  private let byPrice: Bool
  var fields: HoldingEventFields
  private var opened: HoldingEventFields
  private var saved = false

  /// Nil when the holding is gone, a broker syncs it, or this cannot be recorded on it as it stands.
  init?(app: AppModel, holding: HoldingID, kind: HoldingEventKind) {
    let snapshot = InvestmentsEngine.snapshot(app.store.state, now: app.store.now)
    guard let detail = snapshot.detail(holding), detail.isManual else { return nil }
    let position = detail.position
    var fresh = HoldingEventFields(date: ProjectDates.date(app.store.now.date))
    if kind == .mark {
      guard let update = detail.update else { return nil }
      title = update.title
      byPrice = update.byPrice
      asksUnits = false
      // The field starts where the holding stands, so saving it as it is records a check.
      if update.byPrice {
        fresh.price = update.priceMicro.map { FixedPoint.draft(micro: $0) } ?? ""
      } else {
        fresh.amount = InvestmentInput.amountDraft(update.valueMinor)
      }
    } else {
      guard let action = detail.actions.first(where: { $0.kind == kind }) else { return nil }
      title = action.title
      byPrice = false
      asksUnits = action.asksUnits
    }
    self.app = app
    self.holding = holding
    self.kind = kind
    self.position = position
    fields = fresh
    opened = fresh
  }

  // MARK: What the sheet asks

  var name: String { position.facts.name }
  var currency: String { position.currency }
  var noun: (one: String, many: String) { InvestmentsCopy.noun(position.facts.kind) }
  /// Bought and sold in units, or checked by the price of one: the figures and their words are in units.
  var byUnits: Bool { kind == .mark ? byPrice : asksUnits }
  var isDirty: Bool { fields != opened }
  var today: Date { ProjectDates.date(app.store.now.date) }

  /// A purchase can be as old as 1900. Nothing else can come before the holding began.
  var earliest: Date {
    let first = InvestmentsEdit.firstEventDate
    guard kind != .buy, let bought = position.firstBought, bought > first else { return ProjectDates.date(first) }
    return ProjectDates.date(bought)
  }
  var asksAmount: Bool {
    switch kind {
    case .buy, .sell, .payout: true
    case .mark: !byUnits
    case .convert, .writeoff: false
    }
  }
  var asksPrice: Bool { kind == .convert || (kind == .mark && byUnits) }

  var unitsLabel: String {
    switch kind {
    case .buy: "\(InvestmentsCopy.capitalised(noun.many)) bought"
    case .sell: "\(InvestmentsCopy.capitalised(noun.many)) sold"
    default: "\(InvestmentsCopy.capitalised(noun.many)) you got"
    }
  }

  /// "You hold 1,200 shares."
  var unitsNote: String? {
    kind == .sell && byUnits ? "You hold \(InvestmentsCopy.units(position.unitsMicro, noun: noun))." : nil
  }

  var amountLabel: String {
    switch kind {
    case .buy: byUnits ? "You paid" : "You put in"
    case .sell: byUnits ? "You got" : "You got back"
    case .mark: "Worth now"
    default: "You got"
    }
  }

  /// Under the figures of a buy or a sale: what it does to the price, else what the amount is.
  var amountNote: String? {
    switch kind {
    case .buy: byUnits ? (tradeLine ?? perUnitLine ?? "In total, with any fees.") : "It adds to what you put in."
    case .sell: byUnits ? (tradeLine ?? perUnitLine ?? "In total, after any fees.") : "It comes off what you put in."
    case .mark: "What the whole holding is worth today."
    case .payout: "Everything that came back, in total."
    case .convert, .writeoff: nil
    }
  }

  var priceLabel: String { kind == .convert ? "Price of a \(noun.one) (optional)" : "Price now" }

  var priceNote: String {
    if let worthLine { return worthLine }
    return kind == .convert ? "From the priced round. Leave it empty to keep it at cost." : "For one \(noun.one)."
  }

  var dateLabel: String {
    switch kind {
    case .buy: byUnits ? "Bought on" : "Put in on"
    case .sell: byUnits ? "Sold on" : "Taken out on"
    case .mark: "As of"
    case .convert: "Converted on"
    case .payout: "Paid out on"
    case .writeoff: "Written off on"
    }
  }

  var saveTitle: String {
    switch kind {
    case .buy: "Add"
    case .writeoff: "Write it off"
    default: "Save"
    }
  }

  /// What closing does, for a payout and a write-off.
  var closingLine: String? {
    switch kind {
    case .payout: "This closes \(name). It moves to Closed with what you made or lost."
    case .writeoff:
      "This closes \(name) at nothing. The \(InvestmentsCopy.amount(position.costMinor, currency)) you put in counts as lost."
    default: nil
    }
  }

  // MARK: Figures, read exactly

  var units: Int64? { InvestmentInput.micro(fields.units) }
  var amount: Int64? { InvestmentInput.minor(fields.amount) }
  var price: Int64? { InvestmentInput.micro(fields.price) }

  private func typed(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

  /// What the buy or the sale typed does to the price: "Sets all 1,100 shares at AED 1.00", "Sells all 100
  /// shares. It moves to Closed." Nil while it sets none.
  var tradeLine: String? {
    guard kind == .buy || kind == .sell else { return nil }
    return position.tradeLine(kind, unitsMicro: asksUnits ? units : nil, amountMinor: amount)
  }

  /// "USD 125.80 a share", from what was paid or received for the units typed.
  var perUnitLine: String? {
    guard asksUnits, let units, units > 0, let amount, amount > 0,
      let each = FixedPoint.priceMicro(amountMinor: amount, unitsMicro: units)
    else { return nil }
    return "\(currency) \(FixedPoint.priceText(micro: each)) a \(noun.one)"
  }

  /// "45 shares are worth USD 7,560.00", from the price typed.
  var worthLine: String? {
    guard asksPrice, typed(fields.price), let price else { return nil }
    let held = kind == .convert ? units : position.unitsMicro
    guard let held, held > 0 else { return nil }
    let worth = FixedPoint.worthMinor(unitsMicro: held, priceMicro: price)
    let verb = held == FixedPoint.microPerOne ? "is" : "are"
    return "\(InvestmentsCopy.units(held, noun: noun)) \(verb) worth \(InvestmentsCopy.amount(worth, currency))"
  }

  /// The entry as typed, before anything checks it.
  private var candidate: HoldingEventDraft {
    let on = ProjectDates.local(fields.date)
    switch kind {
    case .buy, .sell:
      return HoldingEventDraft(
        on: on, kind: kind, unitsMicro: asksUnits ? units : nil, amountMinor: amount, note: fields.note)
    case .mark:
      return byUnits
        ? HoldingEventDraft(on: on, kind: .mark, priceMicro: price, note: fields.note)
        : HoldingEventDraft(on: on, kind: .mark, valueMinor: amount, note: fields.note)
    case .convert:
      return HoldingEventDraft(
        on: on, kind: .convert, unitsMicro: units, priceMicro: typed(fields.price) ? price : nil, note: fields.note)
    case .payout:
      return HoldingEventDraft(on: on, kind: .payout, amountMinor: amount, note: fields.note)
    case .writeoff:
      return HoldingEventDraft(on: on, kind: .writeoff, note: fields.note)
    }
  }

  /// The first thing still to fix, in words for the sheet. Nil when it can be saved.
  var missing: String? {
    switch kind {
    case .buy:
      if asksUnits, (units ?? 0) <= 0 { return "Enter how many \(noun.many) you bought" }
      guard let amount else { return byUnits ? "Enter what you paid" : "Enter what you put in" }
      if !byUnits, amount == 0 { return "Enter what you put in" }
    case .sell:
      if asksUnits {
        guard let units, units > 0 else { return "Enter how many \(noun.many) you sold" }
        if units > position.unitsMicro {
          return "You hold \(InvestmentsCopy.units(position.unitsMicro, noun: noun)), so enter that or fewer"
        }
      }
      guard let amount else { return byUnits ? "Enter what you got" : "Enter what you got back" }
      if !byUnits, amount == 0 { return "Enter what you got back" }
    case .mark:
      if byUnits {
        if price == nil { return "Enter the price of one \(noun.one)" }
      } else if amount == nil {
        return "Enter what it is worth now"
      }
    case .convert:
      if (units ?? 0) <= 0 { return "Enter how many \(noun.many) you got" }
      if typed(fields.price), price == nil { return "Enter the price of one \(noun.one)" }
    case .payout:
      if amount == nil { return "Enter what you got" }
    case .writeoff:
      break
    }
    let day = app.store.now.date
    if let refusal = candidate.refusal(today: day) { return AppModel.message(for: refusal) }
    // What the holding as it stands cannot take, in the words the store would refuse it with.
    var trial = app.store.state.investments
    do throws(ActionError) {
      try InvestmentsEdit.apply(.addHoldingEvent(holding, candidate), to: &trial, today: day) { _ in "trial" }
    } catch {
      return AppModel.message(for: error)
    }
    return nil
  }

  /// The entry as it would be saved. Nil until every figure reads and nothing refuses it.
  var draft: HoldingEventDraft? { missing == nil ? candidate : nil }

  @discardableResult
  func save() -> Bool {
    guard !saved, let draft else { return false }
    saved = app.perform(.addHoldingEvent(holding, draft))
    return saved
  }
}
