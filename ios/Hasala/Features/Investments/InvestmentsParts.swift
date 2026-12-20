import HasalaDesign
import HasalaModels
import SwiftUI

// MARK: Routing

extension AppRouter {
  /// Pushes a holding's page on the stack the Investments page is in.
  func openHolding(_ id: HoldingID, inProfileSheet: Bool) {
    if inProfileSheet { profile.append(.holding(id)) } else { home.append(.holding(id)) }
  }

  /// Presents an investments sheet: over the profile sheet when the page is inside it.
  func presentInvestments(_ route: SheetRoute, inProfileSheet: Bool) {
    if inProfileSheet { overProfile = route } else { open(route) }
  }
}

/// The sheets of Investments. Each is a large sheet with its own toast host.
struct InvestmentSheetHost: View {
  let app: AppModel
  let route: SheetRoute

  var body: some View {
    Group {
      switch route {
      case .addInvestment:
        AddInvestmentSheet(app: app)
      case .editHolding(let id):
        NavigationStack { EditHoldingSheet(app: app, holding: id) }
      case .updateHoldingValue(let id):
        NavigationStack { UpdateValueSheet(app: app, holding: id) }
      case .holdingEvent(let id, let kind):
        NavigationStack { HoldingEventSheet(app: app, holding: id, kind: kind) }
      case .connectBroker:
        NavigationStack { ConnectBrokerSheet(app: app, closeID: "investments.connect.close") }
      default:
        EmptyView()
      }
    }
    .overlay(alignment: .bottom) { ToastHost(app: app, placement: .bottom) }
    .planLargeSheet()
  }
}

// MARK: Exact input

/// Typed figures, read exactly. Nothing here goes through floating point.
nonisolated enum InvestmentInput {
  static let maxWholeDigits = 9
  /// The most decimals units and prices carry.
  static let places = 6

  /// What a units or price field keeps of what was typed: Western digits and one point, with at most
  /// `places` digits after it. A comma counts as the point where the keyboard types one, and is dropped
  /// as a grouping mark anywhere else.
  static func figure(
    _ typed: String, places: Int = InvestmentInput.places,
    decimalSeparator: String = Locale.current.decimalSeparator ?? "."
  ) -> String {
    var out = ""
    var whole = 0
    var decimals = -1
    for ch in typed {
      if let digit = MoneyFormat.typedDigit(ch) {
        if decimals >= 0 {
          guard decimals < places else { continue }
          decimals += 1
        } else if out == "0" {
          out = ""
          whole = 1
        } else {
          guard whole < maxWholeDigits else { continue }
          whole += 1
        }
        out.append(String(digit))
      } else if decimals < 0, MoneyFormat.isPoint(ch) || (ch == "," && decimalSeparator == ",") {
        decimals = 0
        out = (out.isEmpty ? "0" : out) + "."
      }
    }
    return out
  }

  /// Units or a price in millionths, from a field `figure` has kept. Nil when empty or not a figure.
  static func micro(_ text: String) -> Int64? {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return nil }
    return FixedPoint.micro(from: trimmed, decimalSeparator: ".")
  }

  /// Money in minor units, from a field the amount filter has kept. Nil when empty, not a figure, or
  /// more than a holding can carry.
  static func minor(_ text: String) -> Int64? {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty, let minor = FixedPoint.minor(from: trimmed, decimalSeparator: "."),
      minor >= 0, minor <= InvestmentsEdit.maxMinor
    else { return nil }
    return minor
  }

  /// A percent with up to two decimals, as basis points: "20" is 2,000. Nil past 100%.
  static func basisPoints(_ text: String) -> Int? {
    guard let hundredths = minor(text), hundredths <= Int64(InvestmentsEdit.maxDiscountBP) else { return nil }
    return Int(hundredths)
  }

  /// "20", "12.5": basis points as a field shows them.
  static func percentDraft(basisPoints: Int) -> String {
    FixedPoint.draft(micro: Int64(basisPoints) * (FixedPoint.microPerOne / 100))
  }

  /// A cap as a field shows it: "8,000,000", with the fils only when there are some.
  static func amountDraft(_ minor: Int64) -> String {
    let whole = MoneyFormat.grouped(UInt64(minor.magnitude / 100))
    let fils = minor.magnitude % 100
    return fils == 0 ? whole : whole + "." + (fils < 10 ? "0" : "") + String(fils)
  }

  /// The currencies a holding can be in: the home one, the dollar, any the ledger has a rate for, then a
  /// few common ones.
  static func currencies(_ state: LedgerState, keeping current: String? = nil) -> [String] {
    var out: [String] = []
    let known = [Money.home, "USD"] + state.rates.map(\.currency).sorted() + ["EUR", "GBP", "SAR", "INR", "CHF"]
    for code in [current].compactMap({ $0 }) + known where ExchangeRates.isCurrencyCode(code) && !out.contains(code) {
      out.append(code)
    }
    return out.sorted { a, b in
      let rank: (String) -> Int = { $0 == Money.home ? 0 : $0 == "USD" ? 1 : 2 }
      return (rank(a), a) < (rank(b), b)
    }
  }
}

nonisolated enum InvestmentsCopy {
  /// "14 Mar 2025"
  static func date(_ d: LocalDate) -> String { "\(d.dayMonth) \(d.year)" }

  /// "45 shares", "1 share", "0.3542 units"
  static func units(_ micro: Int64, noun: (one: String, many: String)) -> String {
    FixedPoint.unitsText(micro: micro) + " " + (micro == FixedPoint.microPerOne ? noun.one : noun.many)
  }

  static func noun(_ kind: HoldingKind) -> (one: String, many: String) {
    switch kind {
    case .listed, .startup, .privateCompany: ("share", "shares")
    case .other, .cash: ("unit", "units")
    }
  }

  static func capitalised(_ text: String) -> String {
    guard let first = text.first else { return text }
    return first.uppercased() + text.dropFirst()
  }

  /// "USD 7,650.00", or "7,650.00" in the home currency.
  static func amount(_ minor: Int64, _ currency: String) -> String {
    (currency == Money.home ? "" : currency + " ") + MoneyFormat.string(minor)
  }
}

// MARK: Hero

/// The top of the page and of a holding's page: worth, what was put in, the worth bar and the verdict.
struct WorthHero: View {
  let overline: String
  let summary: WorthSummary
  /// Nil with nothing open: the page then says "Nothing held now" and puts in nothing.
  let putInLine: MoneyPhrase?
  var showsBar = true
  let hidden: Bool
  /// "investments" or "holding": the prefix of the identifiers.
  let id: String

  @State private var phase = PaceFillPhase()
  @Environment(\.hMotion) private var policy

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(overline).hType(.overline).foregroundStyle(HColor.textOnWashSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      // A worth below zero keeps its sign.
      let shown = phase.figure(summary.worth)
      MoneyText(shown, figure: .hero, unit: .unit, hidden: hidden, hiddenGlyphs: 6, color: HColor.textPrimary,
                unitGap: 6, sign: shown.minor < 0 ? .debt : .none)
        // The figure counts up as it is revealed. VoiceOver reads where it ends.
        .accessibilityLabel(Self.spoken(summary.worth, hidden: hidden))
        .accessibilityIdentifier("\(id).worth")
      if let putInLine {
        FigurePhrase(putInLine, hidden: hidden)
          .accessibilityIdentifier("\(id).putIn")
      }
      VStack(alignment: .leading, spacing: 10) {
        if showsBar {
          // The verdict says the same in words, so VoiceOver skips the bar.
          WorthBar(summary.ratio, label: "Put in", phase: phase).accessibilityHidden(true)
        }
        InvestmentsVerdict(summary, hidden: hidden)
          .opacity(phase.verdictVisible ? 1 : 0)
          .accessibilityAddTraits(.isStaticText)
          .accessibilityIdentifier("\(id).verdict")
      }
      .padding(.top, showsBar ? 10 : 2)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .paceFillSequence($phase, target: WorthBar.fill(summary.ratio), policy: policy)
  }

  /// "AED 189,405.00", "minus AED 367.25", or "Amount hidden".
  nonisolated static func spoken(_ worth: Money, hidden: Bool) -> String {
    hidden ? MoneyFormat.hiddenSpoken : (worth.minor < 0 ? "minus " : "") + "\(worth.currency) \(MoneyFormat.string(worth))"
  }
}

/// A sentence with its amounts in the numeric face and a little heavier, as "You put in 157,232.68".
struct FigurePhrase: View {
  let phrase: MoneyPhrase
  let hidden: Bool
  let type: HType
  let words: Color

  init(_ phrase: MoneyPhrase, hidden: Bool, type: HType = .subheadline, words: Color = HColor.textOnWashSecondary) {
    self.phrase = phrase
    self.hidden = hidden
    self.type = type
    self.words = words
  }

  var body: some View {
    let figure = Font.system(type.textStyle, design: .rounded).weight(.semibold)
    Self.pieces(phrase, hidden: hidden).reduce(Text(verbatim: "")) { line, piece in
      let part = piece.figure
        ? Text(verbatim: piece.text).font(figure).foregroundStyle(HColor.textPrimary)
        : Text(verbatim: piece.text)
      return Text("\(line)\(part)")
    }
    .hType(type)
    .foregroundStyle(words)
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityLabel(phrase.spoken(hidden: hidden))
  }

  /// The words and the figures in turn. A minus and a currency code that lead an amount go with the amount.
  /// Hidden, the minus goes too, as `MoneyText` draws a hidden amount owed.
  nonisolated static func pieces(_ phrase: MoneyPhrase, hidden: Bool) -> [(text: String, figure: Bool)] {
    let minus = "\u{2212}"
    var out: [(text: String, figure: Bool)] = []
    for (i, part) in phrase.parts.enumerated() {
      switch part {
      case .text(var words):
        var lead = ""
        if i + 1 < phrase.parts.count, case .money(let m, _, _) = phrase.parts[i + 1] {
          let code = m.currency + " "
          if words.hasSuffix(code) {
            lead = code
            words.removeLast(code.count)
          }
          if words.hasSuffix(minus) {
            words.removeLast()
            if !hidden { lead = minus + lead }
          }
        }
        if !words.isEmpty { out.append((words, false)) }
        if !lead.isEmpty { out.append((lead, true)) }
      case .money, .signedMoney, .figure:
        out.append((MoneyPhrase([part]).rendered(hidden: hidden), true))
      }
    }
    return out
  }
}

/// The quiet line under the hero: one thing to look at, and where it leads.
struct InvestmentNoteRow: View {
  enum Trailing: Equatable {
    case none
    case chevron
    case link(String)
    case busy
  }

  let text: String
  var icon: HIcon = .clock
  /// Draws the icon on a small plate, the way the line for a holding left out of the total is marked.
  var marked = false
  var trailing: Trailing = .chevron
  let id: String
  var action: (() -> Void)?

  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .subheadline) private var lane: CGFloat = 20

  var body: some View {
    if let action, trailing != .busy {
      Button(action: action) { row }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    } else {
      row
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier(id)
    }
  }

  private var spoken: String {
    switch trailing {
    case .link(let title): "\(text) \(title)"
    case .busy: "\(text) Checking now"
    case .none, .chevron: text
    }
  }

  private var row: some View {
    let stacked = typeSize.isAccessibilitySize
    return HStack(alignment: stacked ? .top : .center, spacing: stacked && marked ? 12 : 8) {
      glyph(stacked: stacked)
        .frame(height: stacked ? lane : nil)
      VStack(alignment: .leading, spacing: 4) {
        Text(text)
          .hType(.subheadline)
          .foregroundStyle(HColor.textOnWashSecondary)
          .fixedSize(horizontal: false, vertical: true)
        if stacked, case .link(let title) = trailing { link(title) }
        if stacked, trailing == .busy { Spinner(size: 16) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if !stacked {
        switch trailing {
        case .none: EmptyView()
        case .chevron: HIconView(.chevronRight, size: 14, color: HColor.iconTertiary, strokeWidth: 2.4)
        case .link(let title): link(title)
        case .busy: Spinner(size: 16)
        }
      }
    }
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, minHeight: HSpacing.targetMinimum, alignment: .leading)
    .contentShape(Rectangle())
  }

  @ViewBuilder
  private func glyph(stacked: Bool) -> some View {
    if marked {
      // The same plate as `NotCountedLine`, so the two read as one family when both show.
      let side: CGFloat = stacked ? 32 : 20
      Circle()
        .fill(Hue.peach.perceptualGradient)
        .frame(width: side, height: side)
        .overlay {
          HIconView(icon, size: stacked ? 18 : 12, color: Hue.peach.ink, strokeWidth: stacked ? 2.2 : 2.4)
        }
        .accessibilityHidden(true)
    } else {
      HIconView(icon, size: 20, color: HColor.textOnWashSecondary)
    }
  }

  private func link(_ title: String) -> some View {
    Text(title).hType(.inlineLink).foregroundStyle(HColor.textOnWashLink).fixedSize()
  }
}

// MARK: Holding rows

extension HoldingRowModel {
  /// The row as the design system draws it.
  @MainActor func view(hidden: Bool) -> HasalaDesign.HoldingRow {
    HasalaDesign.HoldingRow(
      plate: plate, hue: hue, name: name, detail: InvestmentsViewModel.detail(self, hidden: hidden),
      worth: worth.rendered(hidden: false),
      chip: chip.map { ChangeChip($0.text, tone: $0.tone.chip) }, barPermille: showsBar ? ratioPermille : nil,
      hidden: hidden, spoken: spoken(hidden: hidden))
  }
}

extension WorthTone {
  var chip: ChangeChip.Tone {
    switch self {
    case .up: .up
    case .down: .down
    case .level: .neutral
    }
  }
}

extension SplitSwatch {
  var barKind: HasalaDesign.SplitBar.Kind {
    switch self {
    case .group(.usShares): .usShares
    case .group(.uaeShares): .uaeShares
    case .group(.otherShares): .otherShares
    case .group(.startups): .startups
    case .group(.privateCompanies): .privateCompanies
    case .group(.other): .other
    case .group(.cash): .cash
    case .place(let number): .place(number)
    case .market: .market
    case .you: .you
    }
  }
}

// MARK: Facts

/// The small tiles under a holding's hero: "Shares 45", "Price USD 168.00, Friday's close".
struct HoldingFactTiles: View {
  let tiles: [HoldingFact]
  let hidden: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let stacked = typeSize.isAccessibilitySize
    let layout = stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
    layout {
      ForEach(tiles) { tile in
        VStack(alignment: .leading, spacing: 2) {
          Text(tile.label).hType(.footnote).foregroundStyle(HColor.textSecondary)
          Text(tile.value.rendered(hidden: hidden))
            .hFigure(.stat)
            .foregroundStyle(HColor.textPrimary)
            .lineLimit(stacked ? nil : 2)
            .minimumScaleFactor(0.7)
          if let note = tile.note {
            Text(note).hType(.caption1).foregroundStyle(HColor.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(HColor.surfaceOnWash, in: RoundedRectangle(cornerRadius: HRadius.statTile, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tile.spoken(hidden: hidden))
        .accessibilityAddTraits(.isStaticText)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// One line of a card of facts.
nonisolated struct FactLine: Identifiable, Equatable {
  var label: String
  var value: String
  var note: String?
  /// The whole line in words.
  var spoken: String

  var id: String { label }

  init(_ label: String, _ value: String, note: String? = nil) {
    self.label = label
    self.value = value
    self.note = note
    spoken = [label, value, note].compactMap { $0 }.joined(separator: ", ")
  }

  init(_ fact: HoldingFact, hidden: Bool) {
    label = fact.label
    value = fact.value.rendered(hidden: hidden)
    note = fact.note
    spoken = fact.spoken(hidden: hidden)
  }
}

/// A card of facts: the label, a quiet note under it, and the value.
struct HoldingFactRows: View {
  let rows: [FactLine]

  init(rows: [FactLine]) { self.rows = rows }

  init(rows: [HoldingFact], hidden: Bool) { self.rows = rows.map { FactLine($0, hidden: hidden) } }

  var body: some View {
    HListCard {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        if index > 0 { HDivider(inset: .text16) }
        ReflowingRow(spacing: 12) {
          VStack(alignment: .leading, spacing: 0) {
            Text(row.label).hType(.callout).foregroundStyle(HColor.listRowTitle)
            if let note = row.note {
              Text(note).hType(.footnote).foregroundStyle(HColor.listRowSupporting)
            }
          }
        } trailing: {
          HoldingFactValue(text: row.value)
        }
        .padding(.horizontal, HSpacing.listRowInsetInline)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: HSpacing.listRowMinHeight, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(.isStaticText)
      }
    }
  }
}

/// A fact's value: figures in the numeric face, words in the text face, both heavy.
struct HoldingFactValue: View {
  let text: String
  @Environment(\.reflowingRowStacked) private var stacked

  var body: some View {
    Group {
      if text.contains(where: \.isNumber) {
        Text(text).hFigure(.row)
      } else {
        Text(text).hType(.rowTitle.weight(.bold))
      }
    }
    .foregroundStyle(HColor.listRowTitle)
    .multilineTextAlignment(stacked ? .leading : .trailing)
  }
}

// MARK: Choices

/// A row that leads somewhere or starts something: a plate, a title, a quiet line under it.
struct InvestmentChoiceRow<Plate: View>: View {
  let title: String
  let detail: String
  var chevron = true
  let id: String
  let action: () -> Void
  @ViewBuilder let plate: () -> Plate
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    Button(action: action) {
      let stacked = typeSize.isAccessibilitySize
      let layout = stacked
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: HSpacing.listRowGap))
      layout {
        plate().accessibilityHidden(true)
        HStack(spacing: HSpacing.listRowGap) {
          VStack(alignment: .leading, spacing: 2) {
            Text(title).hType(.rowTitle).foregroundStyle(HColor.listRowTitle)
              .fixedSize(horizontal: false, vertical: true)
            Text(detail).hType(.footnote).foregroundStyle(HColor.listRowSupporting)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if chevron { HIconView(.chevronRight, size: HSpacing.iconSmall, color: HColor.listRowChevron) }
        }
      }
      .padding(.horizontal, HSpacing.listRowInsetInline)
      .padding(.vertical, HSpacing.listRowInsetBlock)
      .frame(maxWidth: .infinity, minHeight: HSpacing.listRowMinHeightTwoLine, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title), \(detail)")
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier(id)
  }
}

// MARK: Forms

/// The shell of an investments form: a scrolling column, the button docked under it, a close button
/// when it is the first page of its sheet, and a question before typed work is thrown away.
struct InvestmentForm<Content: View, Dock: View>: View {
  let title: String
  /// Nil on a pushed page: it has its back button, and the sheet that pushed it guards the work.
  var closeID: String?
  var isDirty = false
  var discardTitle = InvestmentsDiscard.changes
  /// Work is under way that must not be cut off (connecting a broker): the page cannot be closed, swiped
  /// away or gone back from until it ends.
  var busy = false
  @ViewBuilder let content: () -> Content
  @ViewBuilder let dock: () -> Dock
  @State private var asking = false
  @State private var keyboardUp = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize

  /// The keyboard's own Done bar floats over what sits just above the keyboard, and the room kept clear of
  /// the keyboard leaves it out on the first field and counts it on the next. Scrolling with the fields, the
  /// button can always be brought clear of it with this much room.
  static var keyboardBar: CGFloat { 68 }

  /// The button stays at the bottom, as in Add transaction, and rides up with the keyboard so it can be
  /// tapped while typing; under it, the form's own Done puts the keyboard away. Neither moves between
  /// fields, as they would around the keyboard's own Done bar. At the accessibility text sizes the button
  /// scrolls with the fields instead, under the keyboard's own Done bar: docked, it would take too much of
  /// the screen.
  private var docked: Bool { !typeSize.isAccessibilitySize }

  /// The form's Done comes and goes in step with the keyboard's own slide, so the button rides up with it
  /// instead of jumping ahead.
  static func alongKeyboard(_ note: Notification) -> Animation {
    let seconds = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
    return .smooth(duration: max(seconds, 0.01))
  }

  var body: some View {
    let page = ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          content()
          if !docked {
            VStack(spacing: 8) { dock() }.padding(.top, 4)
          }
        }
        .padding(.horizontal, HSpacing.insetPage)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollEdgeEffectStyle(.soft, for: .bottom)
      // Scrolling with the fields, the button can always be brought clear of the Done bar.
      .safeAreaPadding(.bottom, keyboardUp && !docked ? Self.keyboardBar : 0)
      .safeAreaBar(edge: .bottom) {
        if docked {
          VStack(spacing: 8) {
            dock()
            if keyboardUp {
              InvestmentKeyboardDone()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(.opacity)
            }
          }
          .padding(.horizontal, HSpacing.insetPage)
          .padding(.top, 12)
          .padding(.bottom, keyboardUp ? 8 : 16)
          .background(HColor.sheetSurfaceLarge.ignoresSafeArea(edges: .bottom))
        }
      }
      .environment(\.investmentReveal, InvestmentReveal { id in
        // After the keyboard and the padding have settled, scroll the least that shows the field whole.
        Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(350))
          withAnimation(.snappy) { proxy.scrollTo(id) }
        }
      })
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
      withAnimation(Self.alongKeyboard(note)) { keyboardUp = true }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
      withAnimation(Self.alongKeyboard(note)) { keyboardUp = false }
    }
    .scrollDismissesKeyboard(.interactively)
    .background(HColor.sheetSurfaceLarge)
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let closeID {
        SheetCloseButton(identifier: closeID, disabled: busy) {
          DiscardGuard.close(isDirty: isDirty, asking: $asking) { dismiss() }
        }
      }
      if !docked {
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Done") { InvestmentKeyboard.dismiss() }
        }
      }
    }
    .navigationBarBackButtonHidden(busy)
    if closeID != nil {
      page.discardGuard(isDirty, locked: busy, title: discardTitle, asking: $asking) { dismiss() }
    } else {
      page
    }
  }
}

/// Asks the form around a field to scroll it into view once it has the keyboard.
struct InvestmentReveal {
  let action: @MainActor (String) -> Void

  @MainActor func callAsFunction(_ id: String) { action(id) }
}

extension EnvironmentValues {
  @Entry var investmentReveal = InvestmentReveal { _ in }
  /// The labelled field around a field, scrolled into view whole in its place: what is typed is answered
  /// in the line under the box ("500 shares are worth 3,625.00"), which must not sit under the button.
  @Entry var investmentRevealArea: String? = nil
}

private struct RevealsWhenFocused: ViewModifier {
  let id: String
  let focused: Bool
  @Environment(\.investmentReveal) private var reveal
  @Environment(\.investmentRevealArea) private var area

  func body(content: Content) -> some View {
    content.id(id).onChange(of: focused) { _, now in if now { reveal(area ?? id) } }
  }
}

extension View {
  /// Scrolls the field into view, clear of the keyboard and the docked button, when it gets the keyboard;
  /// in a labelled field, with its label and the line under it.
  func revealsWhenFocused(_ id: String, focused: Bool) -> some View {
    modifier(RevealsWhenFocused(id: id, focused: focused))
  }
}

enum InvestmentsDiscard {
  static let newItem = "Discard this investment?"
  static let changes = "Discard these changes?"
}

@MainActor
enum InvestmentKeyboard {
  static func dismiss() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
  }
}

/// Puts the keyboard away: the form's own Done, on glass under the docked button, where the keyboard's
/// Done bar would float.
struct InvestmentKeyboardDone: View {
  var body: some View {
    Button { InvestmentKeyboard.dismiss() } label: {
      Text("Done")
        .hType(.body)
        .foregroundStyle(HColor.actionAccent)
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .hGlass(in: Capsule())
    .accessibilityIdentifier("investments.keyboard.done")
  }
}

/// A labelled field: the label above a white box, and a note or what is wrong under it.
struct InvestmentField<Content: View>: View {
  let label: String
  var note: String?
  var error: String?
  @ViewBuilder let content: () -> Content
  /// What scrolls into view when the field gets the keyboard: the label, the box and the line under it.
  @State private var area = "investments.field.\(UUID().uuidString)"

  init(_ label: String, note: String? = nil, error: String? = nil, @ViewBuilder content: @escaping () -> Content) {
    self.label = label
    self.note = note
    self.error = error
    self.content = content
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      // The field says its own name to VoiceOver.
      Text(label).hType(.subheadline.weight(.semibold)).foregroundStyle(HColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
      content()
        .environment(\.investmentRevealArea, area)
      if let error {
        FieldErrorLine(text: error)
      } else if let note {
        Text(note).hType(.footnote).foregroundStyle(HColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    // Scrolled into view with room under it, so the line under the box clears the fade at the edge of the
    // button's bar; the room is taken back at once and moves nothing around it.
    .padding(.bottom, Self.room)
    .id(area)
    .padding(.bottom, -Self.room)
  }

  private static var room: CGFloat { 16 }
}

extension View {
  /// The white box a field sits in, with the ring that says it has the keyboard.
  func investmentFieldBox(focused: Bool, error: Bool = false) -> some View {
    padding(.horizontal, HSpacing.fieldInsetInline)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: HSpacing.fieldMinHeight, alignment: .leading)
      .background(HColor.fieldSurfaceOnGrouped, in: RoundedRectangle(cornerRadius: HRadius.field, style: .continuous))
      .hContrastEdge(RoundedRectangle(cornerRadius: HRadius.field, style: .continuous))
      .overlay { FieldRing(color: error ? HColor.fieldError : focused ? HColor.fieldFocus : .clear) }
  }
}

/// Words: a name, a place or a symbol on one line that wraps as it grows, or a note that can hold line breaks.
struct InvestmentTextField: View {
  let placeholder: String
  @Binding var text: String
  let label: String
  let id: String
  var capitalization: TextInputAutocapitalization = .words
  /// A note takes line breaks. Anything else stays one line: Return puts the keyboard away instead.
  var multiline = false
  @FocusState private var focused: Bool

  var body: some View {
    TextField("", text: multiline ? $text : oneLine, prompt: .fieldPrompt(placeholder), axis: .vertical)
      .lineLimit(multiline ? 1...6 : 1...3)
      .submitLabel(multiline ? .return : .done)
      .hType(.body)
      .foregroundStyle(HColor.fieldText)
      .tint(HColor.actionAccent)
      .textInputAutocapitalization(capitalization)
      .autocorrectionDisabled()
      .focused($focused)
      .accessibilityLabel(label)
      .accessibilityIdentifier(id)
      .investmentFieldBox(focused: focused)
      .contentShape(Rectangle())
      .onTapGesture { focused = true }
      .revealsWhenFocused(id, focused: focused)
  }

  /// A field that wraps takes Return as a line break; here it ends the typing, and a pasted break is a space.
  private var oneLine: Binding<String> {
    Binding(
      get: { text },
      set: { typed in
        let returned = typed.last?.isNewline == true && text.last?.isNewline != true
        text = Self.oneLine(typed)
        if returned { focused = false }
      })
  }

  static func oneLine(_ typed: String) -> String {
    var line = Substring(typed)
    while line.last?.isNewline == true { line.removeLast() }
    return String(line.map { $0.isNewline ? " " : $0 })
  }
}

/// A typed figure: money with two decimals, or units and prices with up to six. What is typed is kept
/// exact; anything that is not part of a figure is dropped as it is typed.
struct InvestmentFigureField: View {
  enum Kind: Equatable {
    case money
    case figure
    case percent
  }

  @Binding var text: String
  var placeholder = "0.00"
  /// The currency before the figure: "USD".
  var lead: String?
  /// The unit after it: "shares", "%".
  var tail: String?
  var kind: Kind = .money
  let label: String
  let id: String
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 8) {
      if let lead {
        Text(lead).hFigure(.unit).foregroundStyle(HColor.textSecondary).accessibilityHidden(true)
      }
      TextField("", text: $text, prompt: .fieldPrompt(placeholder))
        .hFigure(.unit)
        .foregroundStyle(HColor.fieldText)
        .tint(HColor.actionAccent)
        .keyboardType(.decimalPad)
        .focused($focused)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .onChange(of: text) { old, new in
          let shown = Self.shown(new, after: old, kind: kind)
          if shown != new { text = shown }
        }
      if let tail {
        Text(tail).hType(.body).foregroundStyle(HColor.textSecondary).accessibilityHidden(true)
      }
    }
    .investmentFieldBox(focused: focused)
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
    .revealsWhenFocused(id, focused: focused)
  }

  static func shown(
    _ typed: String, after previous: String, kind: Kind,
    decimalSeparator: String = Locale.current.decimalSeparator ?? "."
  ) -> String {
    switch kind {
    case .money: PlanAmountField.shown(typed, after: previous, decimalSeparator: decimalSeparator)
    case .figure: InvestmentInput.figure(typed, decimalSeparator: decimalSeparator)
    case .percent: InvestmentInput.figure(typed, places: 2, decimalSeparator: decimalSeparator)
    }
  }
}

/// A row with a date picker: "Bought on", "Signed on", "As of".
struct InvestmentDateRow: View {
  let title: String
  @Binding var date: Date
  /// The first day that can be picked: the day the holding began, else 1 Jan 1900, the first day an entry
  /// can carry (contract 11.2).
  var earliest: Date = InvestmentDateRow.firstDay
  /// The last day that can be picked: today.
  let latest: Date
  let id: String

  static var firstDay: Date { ProjectDates.date(InvestmentsEdit.firstEventDate) }

  var body: some View {
    RecurringRow(icon: .calendar, title: title) {
      DatePicker(title, selection: $date, in: min(earliest, latest)...latest, displayedComponents: .date)
        .labelsHidden()
        .environment(\.timeZone, ProjectDates.calendar.timeZone)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
  }
}

/// A row with a menu of currencies.
struct InvestmentCurrencyRow: View {
  @Binding var currency: String
  let options: [String]
  let id: String
  /// A holding keeps its currency once it has entries: shown, not offered.
  var fixed = false

  var body: some View {
    RecurringRow(icon: .globe, title: "Currency") {
      if fixed {
        Text(currency).foregroundStyle(HColor.textSecondary)
          .frame(minHeight: HSpacing.targetMinimum)
          .accessibilityLabel("Currency, \(currency)")
          .accessibilityHint("It stays as it was added.")
          .accessibilityIdentifier(id)
      } else {
        menu
      }
    }
  }

  private var menu: some View {
    Group {
      Menu {
        Picker("Currency", selection: $currency) {
          ForEach(options, id: \.self) { code in Text(code).tag(code) }
        }
      } label: {
        HStack(spacing: 4) {
          Text(currency).foregroundStyle(HColor.textLink)
          HIconView(.chevronDown, size: 14, color: HColor.textLink)
        }
        .frame(minHeight: HSpacing.targetMinimum)
        .contentShape(Rectangle())
      }
      .accessibilityLabel("Currency, \(currency)")
      .accessibilityIdentifier(id)
    }
  }
}

/// The one line that says what a form still needs, or why it was refused.
struct InvestmentMissingLine: View {
  let text: String
  let id: String

  var body: some View {
    // Centred over the button it explains, like the connect sheet's waiting line.
    Text(text).hType(.footnote).foregroundStyle(HColor.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 4)
      .accessibilityIdentifier(id)
  }
}

/// Shown where a holding used to be, or where something can no longer be recorded on it.
struct HoldingGone: View {
  var title = "This holding is gone"
  var message = "It was removed."

  var body: some View {
    EmptyStateCard(icon: .investments, tone: .neutral, title: title, message: message)
      .padding(.horizontal, HSpacing.insetPage)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("holding.gone")
  }
}
