import HasalaDesign
import HasalaModels
import SwiftUI

/// One holding: what it is worth against what went in, its facts, what happened to it, and what can be
/// recorded next. A holding a broker syncs is read-only.
struct HoldingDetailView: View {
  @Bindable var app: AppModel
  let holding: HoldingID
  @State private var model: InvestmentsViewModel
  @State private var confirmRemove = false
  @State private var voiding: HoldingTimelineRow?
  @Environment(\.inProfileSheet) private var inProfileSheet
  @Environment(\.dismiss) private var dismiss

  init(app: AppModel, holding: HoldingID) {
    self.app = app
    self.holding = holding
    _model = State(initialValue: InvestmentsViewModel(app: app))
  }

  private var detail: HoldingDetail? { model.snapshot.detail(holding) }

  var body: some View {
    let detail = detail
    PushedPage(
      app: app, title: detail?.name ?? "Investment", wash: detail.map { HWash(verdict: $0.summary.wash) } ?? .onTrack
    ) {
      if let detail {
        page(detail)
      } else {
        HoldingGone()
      }
    }
    .toolbar {
      if let detail, detail.canEdit || model.offersBroker {
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            if detail.canEdit {
              Button { present(.editHolding(holding)) } label: { Label("Edit", systemImage: "pencil") }
                .accessibilityIdentifier("holding.edit")
              Divider()
              Button(role: .destructive) { confirmRemove = true } label: { Label("Remove", systemImage: "trash") }
                .accessibilityIdentifier("holding.remove")
            } else {
              Button { present(.connectBroker) } label: {
                Label("Manage \(Self.place(detail))", systemImage: "arrow.triangle.2.circlepath")
              }
              .accessibilityIdentifier("holding.manageBroker")
            }
          } label: {
            HIconView(.more, size: HSpacing.iconGlass, color: HColor.iconGlass)
          }
          .accessibilityLabel("Manage")
          .accessibilityIdentifier("holding.more")
        }
      }
    }
    .alert("Remove \(detail?.name ?? "this holding")?", isPresented: $confirmRemove) {
      Button("Remove", role: .destructive, action: remove)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("It leaves Investments, along with everything recorded on it.")
    }
    .alert(
      "Remove this entry?",
      isPresented: Binding(get: { voiding != nil }, set: { if !$0 { voiding = nil } }),
      presenting: voiding
    ) { row in
      Button("Remove", role: .destructive) { app.perform(.voidHoldingEvent(row.id)) }
      Button("Cancel", role: .cancel) {}
    } message: { row in
      Text(Self.voidMessage(row, name: detail?.name, hidden: model.hidden))
    }
  }

  // MARK: Actions

  private func present(_ route: SheetRoute) {
    app.router.presentInvestments(route, inProfileSheet: inProfileSheet)
  }

  private func remove() {
    if app.perform(.removeHolding(holding)) { dismiss() }
  }

  /// Where a synced holding comes from.
  static func place(_ detail: HoldingDetail) -> String {
    let place = detail.facts.place?.trimmingCharacters(in: .whitespaces) ?? ""
    return place.isEmpty ? BrokerCopy.name : place
  }

  // MARK: Page

  @ViewBuilder private func page(_ d: HoldingDetail) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      WorthHero(
        overline: d.overline, summary: d.summary, putInLine: d.putInLine,
        showsBar: d.summary.hasPutIn && d.facts.kind != .cash, hidden: model.hidden, id: "holding")
      if let line = d.notCountedLine {
        NotCountedLine(
          TotalMark(leftOut: [d.position.currency: 1]), line: line, id: "holding.notCounted",
          inProfileSheet: inProfileSheet, app: app)
      }
      if let note = d.note {
        InvestmentNoteRow(text: note, trailing: .none, id: "holding.note")
      }
      if let update = d.update {
        Button(update.title) { present(.updateHoldingValue(holding)) }
          .buttonStyle(.pill(.primary, fill: true))
          .pillHeight()
          .padding(.top, 8)
          .accessibilityIdentifier("holding.update")
      }
      if !d.tiles.isEmpty {
        HoldingFactTiles(tiles: d.tiles, hidden: model.hidden).padding(.top, 12)
      }
    }
    .padding(.top, 4)
    .padding(.horizontal, HSpacing.insetPage)

    ForEach(d.sections) { facts in
      section(facts.title) { HoldingFactRows(rows: facts.rows, hidden: model.hidden) }
    }
    if let note = d.userNote {
      section("Your note") {
        Text(note).hType(.callout).foregroundStyle(HColor.listRowTitle)
          .fixedSize(horizontal: false, vertical: true)
          .padding(HSpacing.insetCard)
          .frame(maxWidth: .infinity, alignment: .leading)
          .listCard()
          .accessibilityIdentifier("holding.userNote")
      }
    }
    if !d.timeline.isEmpty {
      section(d.timelineTitle, subtitle: d.timelineSubtitle) {
        timeline(d)
        if let line = Self.footnote(d) {
          Text(line).hType(.footnote).foregroundStyle(HColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("holding.readOnly")
        }
      }
    }
    if !d.actions.isEmpty {
      section(d.actionsTitle) { actions(d) }
    }
  }

  /// What the page says under the list when nothing on it can be changed here. A holding sold in full can
  /// still be bought again, so it needs no word.
  static func footnote(_ d: HoldingDetail) -> String? {
    if !d.isManual { return "Synced holdings are read-only. Change them at \(place(d))." }
    if d.position.closedAs?.isFinal == true { return "This holding is closed. Remove its last entry to open it again." }
    return nil
  }

  /// "Bought 1,200 shares, 2 Mar 2026. Emaar is worked out again without it.", with nothing that tells
  /// what was held while amounts are hidden.
  static func voidMessage(_ row: HoldingTimelineRow, name: String?, hidden: Bool) -> String {
    "\(row.title(hidden: hidden)), \(row.dateLine(hidden: hidden)). \(name ?? "The holding") is worked out again without it."
  }

  private func section(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HSectionHeader(title, subtitle: subtitle)
      content()
    }
    .padding(.horizontal, HSpacing.insetPage)
  }

  // MARK: What happened

  private func timeline(_ d: HoldingDetail) -> some View {
    HListCard {
      ForEach(Array(d.timeline.enumerated()), id: \.element.id) { index, row in
        if index > 0 { HDivider(inset: .text16) }
        if row.canVoid {
          Button { voiding = row } label: { TimelineRow(row: row, hidden: model.hidden) }
            .buttonStyle(HRowPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken(hidden: model.hidden))
            .accessibilityHint("Asks before removing this entry")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("holding.event.\(row.id)")
        } else {
          TimelineRow(row: row, hidden: model.hidden)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken(hidden: model.hidden))
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("holding.event.\(row.id)")
        }
      }
    }
  }

  // MARK: When it changes

  private func actions(_ d: HoldingDetail) -> some View {
    HListCard {
      ForEach(Array(d.actions.enumerated()), id: \.element.id) { index, action in
        if index > 0 { HDivider(inset: .disc68) }
        InvestmentChoiceRow(
          title: action.title, detail: action.detail, chevron: false, id: "holding.action.\(action.kind.rawValue)"
        ) {
          present(.holdingEvent(holding, action.kind))
        } plate: {
          HuePlate(icon: Self.icon(action.kind), square: true)
        }
      }
    }
  }

  static func icon(_ kind: HoldingEventKind) -> HIcon {
    switch kind {
    case .buy: .add
    case .sell: .minus
    case .mark: .pencil
    case .convert: .swap
    case .payout: .cash
    case .writeoff: .close
    }
  }
}

/// One line of "What happened": what it was, when, and the amount.
private struct TimelineRow: View {
  let row: HoldingTimelineRow
  let hidden: Bool

  var body: some View {
    ReflowingRow(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        // Hidden amounts hide the units and the prices in these lines too.
        Text(row.title(hidden: hidden)).hType(.callout)
          .foregroundStyle(row.counted ? HColor.listRowTitle : HColor.listRowSupporting)
        Text(row.dateLine(hidden: hidden)).hType(.footnote).foregroundStyle(HColor.listRowSupporting)
        if let note = row.note {
          Text(note).hType(.footnote).foregroundStyle(HColor.listRowSupporting)
        }
        if !row.counted {
          Text("Not counted: it came after this closed.").hType(.footnote).foregroundStyle(HColor.listRowSupporting)
        }
      }
    } trailing: {
      if let amount = row.amount {
        Text(amount.rendered(hidden: hidden)).hFigure(.row)
          .foregroundStyle(row.counted ? HColor.listRowTitle : HColor.listRowSupporting)
      }
    }
    .padding(.horizontal, HSpacing.listRowInsetInline)
    .padding(.vertical, HSpacing.listRowInsetBlock)
    .frame(maxWidth: .infinity, minHeight: HSpacing.listRowMinHeightTwoLine, alignment: .leading)
    .contentShape(Rectangle())
  }
}
