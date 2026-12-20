import HasalaDesign
import HasalaModels
import SwiftUI

/// A new price or value for a holding you track yourself. Saving it as it stands records a check.
struct UpdateValueSheet: View {
  @State private var model: HoldingEventModel?
  @Environment(\.dismiss) private var dismiss

  init(app: AppModel, holding: HoldingID) {
    _model = State(initialValue: HoldingEventModel(app: app, holding: holding, kind: .mark))
  }

  var body: some View {
    if let model {
      HoldingEventForm(model: model, closeID: "holding.update.close") { dismiss() }
    } else {
      GoneSheet(closeID: "holding.update.close", gone: HoldingEventSheet.unavailable)
    }
  }
}

/// Something that happened to a holding you track yourself: bought more, sold some, it converted, it paid
/// out, or it is written off.
struct HoldingEventSheet: View {
  @State private var model: HoldingEventModel?
  @Environment(\.dismiss) private var dismiss

  static let unavailable = HoldingGone(
    title: "This can't be recorded now", message: "The holding has changed. Open it again to see what it offers.")

  init(app: AppModel, holding: HoldingID, kind: HoldingEventKind) {
    _model = State(initialValue: HoldingEventModel(app: app, holding: holding, kind: kind))
  }

  var body: some View {
    if let model {
      HoldingEventForm(model: model, closeID: "holding.event.close") { dismiss() }
    } else {
      GoneSheet(closeID: "holding.event.close", gone: Self.unavailable)
    }
  }
}

/// The one form behind both sheets. It asks only for what its kind of entry carries.
struct HoldingEventForm: View {
  @Bindable var model: HoldingEventModel
  let closeID: String
  let done: () -> Void

  var body: some View {
    InvestmentForm(title: model.title, closeID: closeID, isDirty: model.isDirty) {
      if let line = model.closingLine {
        Text(line).hType(.callout).foregroundStyle(HColor.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("holding.event.closing")
      }
      if model.asksUnits {
        InvestmentField(model.unitsLabel, note: model.unitsNote) {
          InvestmentFigureField(
            text: $model.fields.units, placeholder: "0", tail: model.noun.many, kind: .figure,
            label: model.unitsLabel, id: "holding.event.units")
        }
      }
      if model.asksAmount {
        InvestmentField(model.amountLabel, note: model.amountNote) {
          InvestmentFigureField(
            text: $model.fields.amount, lead: model.currency, label: "\(model.amountLabel), in \(model.currency)",
            id: "holding.event.amount")
        }
      }
      if model.asksPrice {
        InvestmentField(model.priceLabel, note: model.priceNote) {
          InvestmentFigureField(
            text: $model.fields.price, lead: model.currency, kind: .figure,
            label: "\(model.priceLabel), in \(model.currency)", id: "holding.event.price")
        }
      }
      RecurringCard {
        InvestmentDateRow(
          title: model.dateLabel, date: $model.fields.date, earliest: model.earliest, latest: model.today,
          id: "holding.event.date")
      }
      InvestmentField("Note (optional)") {
        InvestmentTextField(
          placeholder: "Anything worth remembering", text: $model.fields.note, label: "Note, optional",
          id: "holding.event.note", capitalization: .sentences, multiline: true)
      }
    } dock: {
      // Next to the button, so what it is waiting for shows while typing.
      if let missing = model.missing {
        InvestmentMissingLine(text: missing, id: "holding.event.missing")
      } else if model.kind == .writeoff || model.kind == .payout {
        InvestmentMissingLine(text: "Remove the entry later to open the holding again.", id: "holding.event.undo")
      }
      Button(model.saveTitle) {
        if model.save() { done() }
      }
      .buttonStyle(.pill(model.kind == .writeoff ? .destructive : .primary, fill: true))
      .pillHeight()
      .disabled(model.draft == nil)
      .accessibilityIdentifier("holding.event.save")
    }
  }
}
