import HasalaDesign
import HasalaModels
import SwiftUI

/// Adding an investment: bring holdings in from a broker, or choose a kind and fill in its form.
struct AddInvestmentSheet: View {
  let app: AppModel
  @State private var model: HoldingFormModel
  @State private var page: InvestmentsViewModel
  @State private var path: [Step] = []
  @State private var asking = false
  @Environment(\.dismiss) private var dismiss

  enum Step: Hashable {
    case form(HoldingKind)
    case connect
  }

  init(app: AppModel) {
    self.app = app
    _model = State(initialValue: HoldingFormModel(app: app))
    _page = State(initialValue: InvestmentsViewModel(app: app))
  }

  var body: some View {
    NavigationStack(path: $path) {
      chooser
        .navigationDestination(for: Step.self) { step in
          switch step {
          case .form: HoldingFormPage(model: model) { dismiss() }
          case .connect: ConnectBrokerSheet(app: app, closeID: nil) { dismiss() }
          }
        }
    }
    // One guard for the whole sheet, so typed work is asked about from any of its pages. While the broker
    // page connects, the sheet stays up: what comes of it is said there.
    .discardGuard(
      model.isDirty, locked: path.last == .connect && app.brokers?.sync.isSyncing == true,
      title: InvestmentsDiscard.newItem, asking: $asking
    ) { dismiss() }
  }

  private func choose(_ kind: HoldingKind) {
    model.start(kind)
    path.append(.form(kind))
  }

  private var chooser: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        if page.offersBroker {
          RecurringField("Bring it in") {
            RecurringCard { brokerRow }
          }
        }
        RecurringField("Add it yourself", footer: "Hasala only tracks these. It never trades or moves money.") {
          RecurringCard {
            InvestmentChoiceRow(
              title: "Listed share or fund", detail: "DFM, ADX, Nasdaq Dubai, NYSE, NASDAQ", id: "investments.add.listed"
            ) {
              choose(.listed)
            } plate: {
              HuePlate(hue: .sky, icon: .trendUp, square: true)
            }
            HDivider(inset: .disc68)
            InvestmentChoiceRow(title: "Startup", detail: "A SAFE or a convertible note", id: "investments.add.startup") {
              choose(.startup)
            } plate: {
              HoldingPlate("S", hue: .peach)
            }
            HDivider(inset: .disc68)
            InvestmentChoiceRow(
              title: "Private company", detail: "Shares through a broker, an SPV or a fund",
              id: "investments.add.private"
            ) {
              choose(.privateCompany)
            } plate: {
              HoldingPlate("P", hue: .lilac)
            }
            HDivider(inset: .disc68)
            InvestmentChoiceRow(
              title: "Something else", detail: "Property share, gold, crypto, a private loan",
              id: "investments.add.other"
            ) {
              choose(.other)
            } plate: {
              HuePlate(icon: .add, square: true)
            }
          }
        }
      }
      .padding(.horizontal, HSpacing.insetPage)
      .padding(.top, 8)
      .padding(.bottom, 24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(HColor.sheetSurfaceLarge)
    .navigationTitle("Add an investment")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      SheetCloseButton(identifier: "investments.add.close") {
        DiscardGuard.close(isDirty: model.isDirty, asking: $asking) { dismiss() }
      }
    }
  }

  /// The broker row: an offer to connect, or the connection there is and how fresh it is.
  private var brokerRow: some View {
    let connection = page.snapshot.connections.first
    let connected = page.sync?.isConnected == true || connection != nil
    let title = connected ? (connection?.label ?? BrokerCopy.name) : "Connect \(BrokerCopy.name)"
    return InvestmentChoiceRow(
      title: title, detail: Self.brokerLine(connected: connected, failed: page.sync?.failure != nil, line: connection?.line),
      id: "investments.add.broker"
    ) {
      path.append(.connect)
    } plate: {
      HoldingPlate(BrokerCopy.plate, hue: .mint)
    }
  }

  static func brokerLine(connected: Bool, failed: Bool, line: String?) -> String {
    guard connected else { return "Holdings and prices, refreshed every day" }
    if failed { return "Couldn't sync. Open it to see why." }
    guard let line, let first = line.first else { return "Connected" }
    return "Connected · " + first.lowercased() + line.dropFirst()
  }
}

/// The form for one holding: a new one of the chosen kind, or the facts of one there already is.
struct HoldingFormPage: View {
  @Bindable var model: HoldingFormModel
  /// Nil on a pushed page.
  var closeID: String?
  let done: () -> Void

  var body: some View {
    InvestmentForm(title: model.title, closeID: closeID, isDirty: model.isDirty) {
      InvestmentField("Name") {
        InvestmentTextField(
          placeholder: model.namePlaceholder, text: $model.fields.name, label: "Name", id: "investments.form.name")
      }
      if model.kind == .listed {
        InvestmentField("Symbol (optional)") {
          InvestmentTextField(
            placeholder: "EMAAR", text: $model.fields.symbol, label: "Symbol, optional", id: "investments.form.symbol",
            capitalization: .characters)
        }
      }
      if model.asksInstrument { instrument }
      basics
      if model.asksUnits {
        InvestmentField(model.unitsRequired ? model.unitsLabel : "\(model.unitsLabel) (optional)") {
          InvestmentFigureField(
            text: $model.fields.units, placeholder: "0", tail: model.noun.many, kind: .figure,
            label: model.unitsLabel, id: "investments.form.units")
        }
      }
      if !model.isEditing {
        InvestmentField(model.paidLabel, note: "In total, with any fees.") {
          InvestmentFigureField(
            text: $model.fields.putIn, lead: model.fields.currency,
            label: "\(model.paidLabel), in \(model.fields.currency)", id: "investments.form.putIn")
        }
      }
      if model.convertsLater {
        InvestmentField("Valuation cap (optional)") {
          InvestmentFigureField(
            text: $model.fields.cap, placeholder: "0", lead: model.fields.currency,
            label: "Valuation cap, in \(model.fields.currency), optional", id: "investments.form.cap")
        }
        InvestmentField("Discount (optional)") {
          InvestmentFigureField(
            text: $model.fields.discount, placeholder: "0", tail: "%", kind: .percent,
            label: "Discount, percent, optional", id: "investments.form.discount")
        }
      }
      if !model.isEditing { now }
      InvestmentField("\(model.placeLabel) (optional)") {
        InvestmentTextField(
          placeholder: model.placePlaceholder, text: $model.fields.place, label: "\(model.placeLabel), optional",
          id: "investments.form.place")
      }
      InvestmentField("Note (optional)") {
        InvestmentTextField(
          placeholder: "Anything worth remembering", text: $model.fields.note, label: "Note, optional",
          id: "investments.form.note", capitalization: .sentences, multiline: true)
      }
    } dock: {
      // Next to the button, so what it is waiting for shows while typing.
      if let missing = model.missing {
        InvestmentMissingLine(text: missing, id: "investments.form.missing")
      }
      Button(model.isEditing ? "Save" : "Add") {
        if model.save() { done() }
      }
      .buttonStyle(.pill(.primary, fill: true))
      .pillHeight()
      .disabled(!model.canSave)
      .accessibilityIdentifier("investments.form.save")
    }
    .hHaptic(.selection, trigger: model.fields.instrument)
  }

  // MARK: Sections

  private var instrument: some View {
    RecurringField("What you hold") {
      RecurringCard {
        let options = HoldingFormModel.instruments(model.kind)
        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
          if index > 0 { RecurringDivider() }
          let words = Self.words(option, kind: model.kind)
          RecurringChoiceRow(
            title: words.title, detail: words.detail, selected: model.fields.instrument == option,
            id: "investments.form.instrument.\(option?.rawValue ?? "none")"
          ) {
            model.fields.instrument = option
          }
        }
      }
    }
  }

  static func words(_ instrument: HoldingInstrument?, kind: HoldingKind) -> (title: String, detail: String) {
    switch instrument {
    case .safe: ("SAFE", "It turns into shares at a priced round")
    case .note: ("Convertible note", "A loan that turns into shares")
    case .shares: ("Shares", kind == .startup ? "You hold shares already" : "Bought directly or through a broker")
    case .fund: ("A fund or an SPV", "You hold units of what holds the shares")
    case .other, nil: ("Something else", "Anything that is none of these")
    }
  }

  /// The market, the currency and the day it began. Once added, the currency stays and the day is its
  /// first entry's.
  private var basics: some View {
    RecurringCard {
      if model.kind == .listed {
        RecurringRow(icon: .trendUp, title: "Market") {
          Menu {
            Picker("Market", selection: Binding(get: { model.fields.market }, set: { model.choose(market: $0) })) {
              ForEach(model.markets, id: \.self) { code in Text(ListedMarket.title(code: code)).tag(code) }
            }
          } label: {
            HStack(spacing: 4) {
              Text(ListedMarket.title(code: model.fields.market)).foregroundStyle(HColor.textLink)
              HIconView(.chevronDown, size: 14, color: HColor.textLink)
            }
            .frame(minHeight: HSpacing.targetMinimum)
            .contentShape(Rectangle())
          }
          .accessibilityLabel("Market, \(ListedMarket.title(code: model.fields.market))")
          .accessibilityIdentifier("investments.form.market")
        }
      }
      if model.kind == .listed { HDivider(inset: .text16) }
      if model.isEditing {
        InvestmentCurrencyRow(
          currency: .constant(model.fields.currency), options: [], id: "investments.form.currency", fixed: true)
      } else {
        InvestmentCurrencyRow(
          currency: $model.fields.currency, options: model.currencies, id: "investments.form.currency")
        HDivider(inset: .text16)
        InvestmentDateRow(
          title: model.dateLabel, date: $model.fields.boughtOn, latest: model.today, id: "investments.form.date")
      }
    }
  }

  /// What it is worth today: a price once there are units, else the whole value.
  @ViewBuilder private var now: some View {
    if model.hasUnits {
      InvestmentField(
        "Price now (optional)",
        note: model.worthLine ?? "For one \(model.noun.one). Leave it empty to keep it at cost."
      ) {
        InvestmentFigureField(
          text: $model.fields.price, lead: model.fields.currency, kind: .figure,
          label: "Price now for one \(model.noun.one), in \(model.fields.currency), optional",
          id: "investments.form.price")
      }
    } else {
      InvestmentField(
        "Worth now (optional)",
        note: model.convertsLater
          ? "Leave it empty until a funding round sets a price." : "Leave it empty to keep it at cost."
      ) {
        InvestmentFigureField(
          text: $model.fields.worth, lead: model.fields.currency,
          label: "Worth now, in \(model.fields.currency), optional", id: "investments.form.worth")
      }
    }
  }
}

/// Editing the facts of a holding you track yourself.
struct EditHoldingSheet: View {
  @State private var model: HoldingFormModel?
  @Environment(\.dismiss) private var dismiss

  init(app: AppModel, holding: HoldingID) {
    _model = State(initialValue: HoldingFormModel(app: app, editing: holding))
  }

  var body: some View {
    if let model {
      HoldingFormPage(model: model, closeID: "holding.edit.close") { dismiss() }
    } else {
      GoneSheet(closeID: "holding.edit.close")
    }
  }
}

/// A sheet opened for a holding that is no longer there, or for something it no longer offers.
struct GoneSheet: View {
  let closeID: String
  var gone = HoldingGone()
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollView { gone.padding(.top, 24) }
      .background(HColor.sheetSurfaceLarge)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { SheetCloseButton(identifier: closeID) { dismiss() } }
  }
}
