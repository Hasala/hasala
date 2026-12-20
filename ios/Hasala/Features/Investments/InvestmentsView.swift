import HasalaDesign
import HasalaModels
import SwiftUI

/// Investments: what everything is worth today against what went in, where it is, and each holding.
struct InvestmentsView: View {
  @Bindable var app: AppModel
  @State private var model: InvestmentsViewModel
  @Environment(\.inProfileSheet) private var inProfileSheet

  init(app: AppModel) {
    self.app = app
    _model = State(initialValue: InvestmentsViewModel(app: app))
  }

  private var snap: InvestmentsSnapshot { model.snapshot }

  var body: some View {
    PushedPage(app: app, title: "Investments", wash: snap.isEmpty ? .onTrack : HWash(verdict: snap.total.wash)) {
      if snap.isEmpty {
        empty
      } else {
        hero
        if model.showsSplit, let split = model.split { whereItIs(split) }
        if !snap.groups.isEmpty { holdings }
        if !snap.closed.isEmpty { closed }
        addButton.padding(.horizontal, HSpacing.insetPage)
      }
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button(action: add) {
          HIconView(.add, size: HSpacing.iconGlass, color: HColor.iconGlass, strokeWidth: 2.3)
        }
        .accessibilityLabel("Add an investment")
        .accessibilityIdentifier("investments.add.toolbar")
      }
    }
    .hHaptic(.selection, trigger: model.splitKind)
  }

  // MARK: Actions

  private func add() { app.router.presentInvestments(.addInvestment, inProfileSheet: inProfileSheet) }

  private func open(_ holding: HoldingID) { app.router.openHolding(holding, inProfileSheet: inProfileSheet) }

  private func act(_ action: InvestmentsPageNote.Action) {
    switch action {
    case .holding(let id): open(id)
    case .retry: Task { await model.retrySync() }
    case .fixBroker: app.router.presentInvestments(.connectBroker, inProfileSheet: inProfileSheet)
    }
  }

  // MARK: Empty

  private var empty: some View {
    VStack(spacing: 20) {
      EmptyStateCard(
        icon: .investments, tone: .neutral, title: "No investments yet",
        message: "Add what you hold to see its worth against what you put in.")
      addButton
    }
    .padding(.horizontal, HSpacing.insetPage)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("investments.empty")
  }

  private var addButton: some View {
    Button("Add an investment", action: add)
      .buttonStyle(.pill(.onGrouped, fill: true))
      .pillHeight()
      .accessibilityIdentifier("investments.add")
  }

  // MARK: Hero

  private var hero: some View {
    VStack(alignment: .leading, spacing: 8) {
      WorthHero(
        overline: "Worth today", summary: snap.total, putInLine: snap.putInLine, showsBar: snap.total.hasPutIn,
        hidden: model.hidden, id: "investments")
      if let mark = snap.mark, let line = mark.line {
        NotCountedLine(mark, line: line, id: "investments.notCounted", inProfileSheet: inProfileSheet, app: app)
      }
      if let note = model.note {
        InvestmentNoteRow(
          text: note.text, icon: note.icon, marked: note.marked, trailing: trailing(note), id: "investments.note"
        ) {
          act(note.action)
        }
      }
      if let line = model.leftOutLine {
        InvestmentNoteRow(text: line, icon: .info, trailing: .none, id: "investments.leftOut")
      }
    }
    .padding(.top, 4)
    .padding(.horizontal, HSpacing.insetPage)
  }

  private func trailing(_ note: InvestmentsPageNote) -> InvestmentNoteRow.Trailing {
    switch note.action {
    case .holding, .fixBroker: .chevron
    case .retry: model.isSyncing ? .busy : .link("Try again")
    }
  }

  // MARK: Where it is

  private func whereItIs(_ split: InvestmentSplit) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HSectionHeader("Where it is")
      VStack(alignment: .leading, spacing: 14) {
        HSegmentedControl(InvestmentSplitKind.allCases, selection: $model.splitKind) { $0.title }
        VStack(alignment: .leading, spacing: 8) {
          HasalaDesign.SplitBar(split.parts.map {
            HasalaDesign.SplitBar.Segment(id: $0.id, weight: $0.weight, kind: $0.swatch.barKind)
          })
          FigurePhrase(snap.splitCaption, hidden: model.hidden, type: .footnote, words: HColor.textSecondary)
            .accessibilityIdentifier("investments.split.caption")
        }
        VStack(spacing: 0) {
          ForEach(split.parts) { part in
            SplitLegendRow(
              kind: part.swatch.barKind, name: part.name, note: part.note, value: MoneyFormat.string(part.value),
              share: part.share, hidden: model.hidden, spoken: part.spoken(hidden: model.hidden))
              .accessibilityIdentifier("investments.split.\(part.id)")
          }
        }
      }
      .padding(HSpacing.insetCard)
      .frame(maxWidth: .infinity, alignment: .leading)
      .listCard()
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("investments.split")
    }
    .padding(.horizontal, HSpacing.insetPage)
  }

  // MARK: Holdings

  private var holdings: some View {
    VStack(alignment: .leading, spacing: 16) {
      HSectionHeader("Holdings", subtitle: snap.freshness)
      ForEach(snap.groups) { group in
        VStack(alignment: .leading, spacing: 8) {
          OverlineHeader(group.label) {
            // A group that adds nothing to the total shows no figure: the line under it says why.
            if !(group.total.isZero && group.mark != nil) {
              QuietTotal(phrase: group.totalPhrase, hidden: model.hidden)
            }
          }
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(.isStaticText)
          .accessibilityIdentifier("investments.group.\(group.kind.rawValue)")
          HListCard {
            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
              if index > 0 { HDivider() }
              Button { open(row.id) } label: { row.view(hidden: model.hidden) }
                .buttonStyle(HRowPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("investments.row.\(row.id)")
            }
          }
          if let caption = group.mark?.caption {
            Text(InvestmentsCopy.capitalised(caption) + ", so left out of the total.")
              .hType(.footnote).foregroundStyle(HColor.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.horizontal, 4)
          }
        }
      }
    }
    .padding(.horizontal, HSpacing.insetPage)
  }

  // MARK: Closed

  private var closed: some View {
    VStack(alignment: .leading, spacing: 8) {
      OverlineHeader("Closed")
      HListCard {
        ForEach(Array(snap.closed.enumerated()), id: \.element.id) { index, row in
          if index > 0 { HDivider() }
          Button { open(row.id) } label: {
            HasalaDesign.HoldingRow(
              plate: row.plate, hue: row.hue, name: row.name, detail: row.detail, worth: "",
              chip: ChangeChip(row.resultText.rendered(hidden: model.hidden), tone: row.tone.chip),
              hidden: model.hidden, spoken: row.spoken(hidden: model.hidden))
          }
          .buttonStyle(HRowPressStyle())
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(.isButton)
          .accessibilityIdentifier("investments.closed.\(row.id)")
        }
      }
    }
    .padding(.horizontal, HSpacing.insetPage)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("investments.closed")
  }
}

/// A group's total beside its header: small and grey, so the rows under it lead. It keeps its sign.
struct QuietTotal: View {
  let phrase: MoneyPhrase
  let hidden: Bool

  static let figure = HFigure(
    size: HFontSize.footnote, leading: HLeading.footnote, weight: .medium, textStyle: .footnote, tabular: true)

  var body: some View {
    Text(verbatim: phrase.rendered(hidden: hidden))
      .hFigure(Self.figure)
      .foregroundStyle(HColor.textSecondary)
      .accessibilityLabel(hidden ? MoneyFormat.hiddenSpoken : "Total " + phrase.spoken(hidden: false))
  }
}
