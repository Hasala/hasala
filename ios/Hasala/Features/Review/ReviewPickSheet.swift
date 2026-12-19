import HasalaDesign
import HasalaModels
import SwiftUI

struct ReviewPickSheet: View {
  let model: any ReviewDeckModel
  let pick: ReviewPick
  let sort: (CategoryID, Bool) -> Void
  let create: (String, Glyph, Bool) -> String?
  var merge: (() -> Void)? = nil

  @State private var alwaysUse = false
  @State private var showsAll = false
  @State private var contentHeight: CGFloat?
  @State private var formOffer: CountsAsOption?
  @State private var saved = false
  @State private var name = ""
  @State private var glyph = CategoryIconGuess.fallback
  @State private var glyphPicked = false
  @State private var refusal: String?
  @FocusState private var nameFocused: Bool
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize

  /// Most used first, the suggestion ahead of them: the first few are tiles, the rest wait under More.
  private var options: [CategoryOption] { model.ranked(for: pick.choice, card: pick.card.id) }
  private static let tileCount = 4
  private var tiled: [CategoryOption] { typeSize.isAccessibilitySize ? [] : Array(options.prefix(Self.tileCount)) }
  private var rest: [CategoryOption] { Array(options.dropFirst(tiled.count)) }
  private var listsRest: Bool { showsAll || tiled.isEmpty || rest.count <= 1 }
  private var newCategory: CountsAsOption? { model.newCategory(for: pick.choice, card: pick.card.id) }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let formOffer {
            form(formOffer)
          } else {
            header
            if let duplicate = pick.card.copyLine, merge != nil { keepsBothNote(duplicate) }
            if !tiled.isEmpty { tiles }
            if !rest.isEmpty {
              if listsRest { list(rest) } else { moreRow }
            }
            if canAlwaysUse { ruleRow }
            if let newCategory { newCategoryRow(newCategory) }
          }
        }
        .padding(.top, 8)
        .padding(.horizontal, HSpacing.insetPage)
        .padding(.bottom, 28)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        .hAnimation(.sheetContent, value: creating)
        .hAnimation(.sheetContent, value: showsAll)
        .id(Self.top)
      }
      .onChange(of: creating) { proxy.scrollTo(Self.top, anchor: .top) }
      .onChange(of: refusal) { _, new in
        if new != nil { proxy.scrollTo(Self.top, anchor: .top) }
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .ignoresSafeArea(.container, edges: typeSize.isAccessibilitySize ? [] : .bottom)
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(contentHeight ?? estimatedHeight)])
    .presentationDragIndicator(.hidden)
    .presentationBackground(HColor.sheetSurface)
    .presentationCornerRadius(HRadius.sheet)
    .onChange(of: name) { _, new in
      if !glyphPicked { glyph = CategoryIconGuess.glyph(for: new) }
      refusal = nil
    }
    .task(id: creating) {
      if creating { nameFocused = true }
    }
  }

  private static let top = "pick.top"

  private var creating: Bool { formOffer != nil }

  private var suggested: CategoryID? { pick.card.suggestion?.id }

  private var canAlwaysUse: Bool { pick.card.canAlwaysUse }

  private var reach: Int { canAlwaysUse ? model.reach(pick.card.id) : 0 }

  private var estimatedHeight: CGFloat {
    let tileRows = CGFloat((tiled.count + 1) / 2)
    let tilesHeight = tileRows * 96 + max(0, tileRows - 1) * 10
    let n: CGFloat = rest.isEmpty ? 0 : (listsRest ? CGFloat(rest.count) : 1)
    let rule: CGFloat = canAlwaysUse ? 20 + 52 : 0
    let note: CGFloat = pick.card.copyLine != nil && merge != nil ? 20 + 52 : 0
    let add: CGFloat = newCategory != nil ? 20 + 56 : 0
    return 8 + 60 + 20 + tilesHeight + (n > 0 ? 20 + 56 * n : 0) + rule + note + add + 28
  }

  @ViewBuilder private var header: some View {
    let close = GlassIconButton(.close, label: "Close") { dismiss() }
      .accessibilityIdentifier("pick.close")
    let title = Text(pick.choice.sheetTitle(isIncome: pick.card.isIncome))
      .hType(.headline.weight(.semibold))
      .foregroundStyle(HColor.textPrimary)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
    if typeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 12) {
        close
        title
      }
      .padding(.top, 12)
    } else {
      HStack {
        close
        Spacer(minLength: 8)
        title.multilineTextAlignment(.center)
        Spacer(minLength: 8)
        Color.clear.frame(width: HSpacing.glassButton, height: HSpacing.glassButton)
      }
      .padding(.top, 12)
    }
  }

  private var tiles: some View {
    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
      ForEach(tiled) { o in
        Button {
          sort(o.id, alwaysUse)
        } label: {
          VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
              CategoryDisc(hue: o.hue, icon: o.glyph.icon)
              Spacer(minLength: 4)
              if suggested == o.id {
                InfoChip(SuggestionSource.chip(pick.card.suggestedBy), style: .suggested)
              }
            }
            Spacer(minLength: 0)
            Text(o.name).hType(.rowTitle).foregroundStyle(HColor.listRowTitle)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
          }
          .padding(14)
          .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
          .background {
            RoundedRectangle(cornerRadius: HRadius.control, style: .continuous)
              .fill(suggested == o.id ? HColor.reviewSuggestionSurface : HColor.fieldSurface)
          }
          .contentShape(RoundedRectangle(cornerRadius: HRadius.control, style: .continuous))
        }
        .buttonStyle(HPressStyle(in: RoundedRectangle(cornerRadius: HRadius.control, style: .continuous)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suggested == o.id ? SuggestionSource.spoken(o.name, pick.card.suggestedBy) : o.name)
        .accessibilityHint("Sorts it now")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("pick.\(o.id)")
      }
    }
  }

  private var moreRow: some View {
    Button { showsAll = true } label: {
      HStack(spacing: 12) {
        HIconView(.chevronDown, size: 22, color: HColor.textSecondary)
          .frame(width: HSpacing.listRowLeadingDisc, height: HSpacing.listRowLeadingDisc)
          .accessibilityHidden(true)
        Text("More").hType(.rowTitle).foregroundStyle(HColor.listRowTitle)
        Spacer(minLength: 8)
        Text(MoneyFormat.count(rest.count)).hType(.footnote).foregroundStyle(HColor.textSecondary)
      }
      .frame(minHeight: 56)
      .contentShape(Rectangle())
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityLabel("More categories, \(MoneyFormat.count(rest.count))")
    .accessibilityIdentifier("pick.more")
  }

  private func list(_ options: [CategoryOption]) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(options.enumerated()), id: \.element.id) { i, o in
        if i > 0 {
          HColor.borderSubtle.frame(height: 1).padding(.leading, 52)
            .opacity(suggested == o.id || suggested == options[i - 1].id ? 0 : 1)
            .accessibilityHidden(true)
        }
        Button {
          sort(o.id, alwaysUse)
        } label: {
          HStack(spacing: 12) {
            CategoryDisc(hue: o.hue, icon: o.glyph.icon)
            let words = typeSize.isAccessibilitySize
              ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
              : AnyLayout(HStackLayout(spacing: 12))
            words {
              Text(o.name).hType(.rowTitle).foregroundStyle(HColor.listRowTitle)
                .fixedSize(horizontal: false, vertical: true)
              if suggested == o.id {
                if typeSize.isAccessibilitySize {
                  Text(SuggestionSource.chip(pick.card.suggestedBy))
                    .hType(.footnote.weight(.semibold))
                    .foregroundStyle(HColor.statusInfoForeground)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                  InfoChip(SuggestionSource.chip(pick.card.suggestedBy), style: .suggested)
                }
              }
            }
            Spacer(minLength: 8)
          }
          .frame(minHeight: 56)
          .contentShape(Rectangle())
        }
        .buttonStyle(HRowPressStyle())
        .background {
          if suggested == o.id {
            RoundedRectangle(cornerRadius: HRadius.control, style: .continuous)
              .fill(HColor.reviewSuggestionSurface)
              .padding(.horizontal, -8)
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suggested == o.id ? SuggestionSource.spoken(o.name, pick.card.suggestedBy) : o.name)
        .accessibilityHint("Sorts it now")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("pick.\(o.id)")
      }
    }
  }

  private var ruleRow: some View {
    VStack(alignment: .leading, spacing: 4) {
      let title = "Always use it for \(Bidi.isolate(pick.card.merchant))"
      if typeSize.isAccessibilitySize {
        Text(title)
          .hType(.subheadline.weight(.medium))
          .foregroundStyle(HColor.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityHidden(true)
        Toggle(title, isOn: $alwaysUse)
          .labelsHidden()
          .tint(HColor.controlSwitchTrackOn)
          .frame(minHeight: 52)
          .accessibilityIdentifier("pick.alwaysUse")
      } else {
        Toggle(isOn: $alwaysUse) {
          Text(title)
            .hType(.subheadline.weight(.medium))
            .foregroundStyle(HColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(HColor.controlSwitchTrackOn)
        .frame(minHeight: 52)
        .accessibilityIdentifier("pick.alwaysUse")
      }
      if alwaysUse, let note = ReviewDone.reachNote(reach) {
        Text(note)
          .hType(.footnote)
          .foregroundStyle(HColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("pick.alwaysUse.reach")
      }
    }
  }

  private func keepsBothNote(_: String) -> some View {
    let instead = pick.card.samePurchase ? "Same purchase instead" : "Merge instead"
    return ReflowingRow(spacing: 12) {
      Text("Sorting keeps both transactions.")
        .hType(.subheadline)
        .foregroundStyle(HColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("pick.keepsBoth")
    } trailing: {
      Button(instead) { merge?() }
        .buttonStyle(.pill(.secondary, size: .small))
        .accessibilityIdentifier("pick.mergeInstead")
    }
    .frame(minHeight: 52)
  }

  private func newCategoryRow(_ offer: CountsAsOption) -> some View {
    Button { openForm(offer) } label: {
      let icon = HIconView(.add, size: 22, color: HColor.listRowAction).accessibilityHidden(true)
      let title = Text("New category").hType(.rowTitle).foregroundStyle(HColor.listRowAction)
        .fixedSize(horizontal: false, vertical: true)
      Group {
        if typeSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 8) {
            icon
            title
          }
          .padding(.vertical, 14)
          .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          HStack(spacing: 12) {
            icon.frame(width: HSpacing.listRowLeadingDisc, height: HSpacing.listRowLeadingDisc)
            title
            Spacer(minLength: 8)
          }
          .frame(minHeight: 56)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityHint("Adds a category and sorts it there")
    .accessibilityIdentifier("pick.newCategory")
  }

  @ViewBuilder private func form(_ offer: CountsAsOption) -> some View {
    formHeader
    CategoryNameIconForm(
      name: $name, glyph: Binding(get: { glyph }, set: { pickGlyph($0) }), hue: offer.bucket.hue,
      ids: CategoryFormIDs(name: "pick.newCategory.name", icon: "pick.newCategory.icon"), fieldSurface: HColor.fieldSurface,
      nameFocus: $nameFocused
    ) {
      if let refusal {
        Text(refusal).hType(.footnote).foregroundStyle(HColor.statusErrorForeground)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
          .accessibilityIdentifier("pick.newCategory.refusal")
      }
    }
    Button("Add category", action: save)
      .buttonStyle(.pill(.primary, fill: true))
      .accessibilityIdentifier("pick.newCategory.save")
  }

  @ViewBuilder private var formHeader: some View {
    let back = GlassIconButton(.back, label: "Back", action: closeForm)
      .accessibilityIdentifier("pick.newCategory.back")
    let title = Text("\(pick.choice.label) · new category")
      .hType(.headline.weight(.semibold))
      .foregroundStyle(HColor.textPrimary)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
      .accessibilityIdentifier("pick.newCategory.title")
    if typeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 12) {
        back
        title
      }
      .padding(.top, 12)
    } else {
      HStack {
        back
        Spacer(minLength: 8)
        title.multilineTextAlignment(.center)
        Spacer(minLength: 8)
        Color.clear.frame(width: HSpacing.glassButton, height: HSpacing.glassButton)
      }
      .padding(.top, 12)
    }
  }

  private func pickGlyph(_ g: Glyph) {
    glyph = g
    glyphPicked = true
  }

  private func openForm(_ offer: CountsAsOption) {
    name = ""
    glyph = CategoryIconGuess.fallback
    glyphPicked = false
    refusal = nil
    formOffer = offer
  }

  private func closeForm() {
    nameFocused = false
    refusal = nil
    formOffer = nil
  }

  private func save() {
    guard !saved else { return }
    guard let why = create(name, glyph, alwaysUse) else {
      saved = true
      return
    }
    refusal = why
    AccessibilityNotification.Announcement(why).post()
  }
}

enum ReviewReasonStyle {
  static let ink = HColor.statusInfoForeground

  static let surface = HColor.reviewSuggestionSurface

  static func icon(_ reason: TxnReviewReason) -> HIcon {
    switch reason {
    case .probableCopy: .envelope
    case .samePurchase: .globe
    case .mayRepeat: .chat
    }
  }

  static let chip = InfoChip.Style.reason
}

struct ReviewReasonSheet: View {
  let reason: TxnReviewReason
  let sort: () -> Void
  let archive: () -> Void
  let merge: () -> Void
  let keepBoth: () -> Void

  @State private var contentHeight: CGFloat?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          header
          ReviewReasonInfo(reason: reason, sort: sort, archive: archive, merge: merge, keepBoth: keepBoth)
        }
        .padding(.top, 8)
        .padding(.horizontal, HSpacing.insetPage)
        .padding(.bottom, 28)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
      }
      .scrollBounceBehavior(.basedOnSize)
      .ignoresSafeArea(.container, edges: typeSize.isAccessibilitySize ? [] : .bottom)
      .background(HColor.sheetSurface)
      .toolbar(.hidden, for: .navigationBar)
    }
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(contentHeight ?? 600)])
    .presentationDragIndicator(.hidden)
    .presentationBackground(HColor.sheetSurface)
    .presentationCornerRadius(HRadius.sheet)
  }

  private var header: some View {
    HStack {
      GlassIconButton(.close, label: "Close") { dismiss() }
        .accessibilityIdentifier("reason.close")
      Spacer(minLength: 8)
      Text("About this alert")
        .hType(.headline.weight(.semibold))
        .foregroundStyle(HColor.textPrimary)
        .multilineTextAlignment(.center)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      Color.clear.frame(width: HSpacing.glassButton, height: HSpacing.glassButton)
    }
    .padding(.top, 12)
  }
}

struct ReviewReasonPage: View {
  let reason: TxnReviewReason
  let sort: () -> Void
  let archive: () -> Void
  let merge: () -> Void
  let keepBoth: () -> Void

  var body: some View {
    ScrollView {
      ReviewReasonInfo(reason: reason, sort: sort, archive: archive, merge: merge, keepBoth: keepBoth)
        .padding(.horizontal, HSpacing.insetPage)
        .padding(.top, 8)
        .padding(.bottom, 40)
    }
    .background(HColor.sheetSurfaceLarge)
    .navigationTitle("About this alert")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct ReviewReasonInfo: View {
  let reason: TxnReviewReason
  let sort: () -> Void
  let archive: () -> Void
  let merge: () -> Void
  let keepBoth: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      hero
      if let line = Self.guidance(reason) {
        Text(line)
          .hType(.subheadline)
          .foregroundStyle(HColor.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, 8)
          .accessibilityIdentifier("reason.guidance")
      }
      actions
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("reason.info")
  }

  private var explanation: String {
    switch reason {
    case .probableCopy:
      "Another alert matches it, minutes apart. This one doesn't count until you choose."
    case .samePurchase:
      "An alert in another currency, then this AED one a few days later, same card. Often one purchase. Both count until you choose."
    case .mayRepeat:
      "This and a bank text may be one payment. Both count until you choose."
    }
  }

  static func mergeDetail(_ reason: TxnReviewReason) -> String? {
    switch reason {
    case .probableCopy: "Same bank, card, amount, merchant. Alerts often reach two inboxes. Merging removes this copy."
    case .samePurchase: "If it's one purchase, the original gets this AED amount; this alert is archived."
    case .mayRepeat: nil
    }
  }

  static func guidance(_ reason: TxnReviewReason) -> String? {
    switch reason {
    case .probableCopy: nil
    case .samePurchase: nil
    case .mayRepeat: "Not sure? Check your bank app."
    }
  }

  @ViewBuilder private var actions: some View {
    switch reason {
    case .probableCopy:
      Button("Merge") { merge() }
        .buttonStyle(.pill(.primary, fill: true))
        .accessibilityIdentifier("reason.merge")
      Button("Keep both") { keepBoth() }
        .buttonStyle(.pill(.secondary, fill: true))
        .accessibilityIdentifier("reason.keepBoth")
    case .samePurchase:
      Button("Same purchase") { merge() }
        .buttonStyle(.pill(.primary, fill: true))
        .accessibilityIdentifier("reason.same")
      Button("Keep both") { keepBoth() }
        .buttonStyle(.pill(.secondary, fill: true))
        .accessibilityIdentifier("reason.keepBoth")
    case .mayRepeat:
      Button("Same payment, archive it") { archive() }
        .buttonStyle(.pill(.primary, fill: true))
        .accessibilityIdentifier("reason.archive")
      Button("Keep both, sort it") { sort() }
        .buttonStyle(.pill(.secondary, fill: true))
        .accessibilityIdentifier("reason.sort")
    }
  }

  private var hero: some View {
    VStack(alignment: .leading, spacing: 12) {
      Circle().fill(ReviewReasonStyle.surface).frame(width: 56, height: 56)
        .overlay {
          HIconView(ReviewReasonStyle.icon(reason), size: 26, color: ReviewReasonStyle.ink, strokeWidth: 1.9)
        }
        .accessibilityHidden(true)
      Text(reason.title)
        .hType(.section)
        .foregroundStyle(HColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      Text(explanation)
        .hType(.subheadline)
        .foregroundStyle(HColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .infoTip(Self.mergeDetail(reason), about: reason == .probableCopy ? "this copy" : "what happens when you merge")
    }
    .padding(.top, 4)
  }
}
