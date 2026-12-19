import HasalaDesign
import HasalaModels
import SwiftUI

/// The Review tab is the deck itself: the cards to swipe, or its empty state when nothing
/// waits. The list of waiting payments lives in Activity (the "To sort" filter).
struct ReviewTabView: View {
  @Bindable var app: AppModel
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(AccountSession.self) private var session: AccountSession?
  @State private var deck: ReviewViewModel?
  @State private var onScreen = false
  @State private var cloudSortAnswered = false
  @State private var askingCloudSort = false
  @State private var cloudSortChoice: (() -> Void)?
  @State private var pastingText = false

  init(app: AppModel) {
    self.app = app
  }

  var body: some View {
    NavigationStack(path: Bindable(app.router).review) {
      Group {
        if let deck {
          ReviewDeckView(app: app, model: deck, above: above, below: below)
        } else {
          HColor.surfaceSecondary.ignoresSafeArea()
        }
      }
      .navigationTitle("Review")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        MainHeader(
          barTitle: "Review",
          amountsHidden: app.amountsHidden,
          unread: app.bellCount,
          avatarInitial: app.avatarInitial,
          avatarEmail: app.avatarEmail,
          onToggleAmounts: { app.toggleAmountsHidden() },
          onSearch: { app.router.open(.search) },
          onNotifications: { app.router.open(.notifications) },
          onProfile: { app.showingProfile = true }
        )
      }
      .navigationDestination(for: ReviewRoute.self) { route in
        switch route {
        case .unreadMail: UnreadMailView(app: app)
        case .unreadTexts: UnreadTextsView(app: app)
        }
      }
    }
    .onAppear {
      onScreen = true
      deal()
      #if HASALA_MOCKS
        if BankTextsLaunch.takeOpenPaste() { pastingText = true }
      #endif
      takePasteRequest()
    }
    .onDisappear { onScreen = false }
    .onChange(of: app.router.reviewRequest) { _, request in
      // A request made while another tab shows is taken when this one appears.
      if onScreen, request != nil { deal() }
    }
    .onChange(of: app.reviewCards.count) {
      app.cloudSort?.countsChanged()
      deck?.refill()
    }
    .onChange(of: app.router.pasteBankText) { _, _ in takePasteRequest() }
    .sheet(isPresented: $pastingText) {
      if let lane = app.bankTexts {
        PasteBankTextSheet(lane: lane, hidden: app.amountsHidden) { app.say("Added to Review") }
      }
    }
    .sheet(isPresented: $askingCloudSort, onDismiss: {
      let choice = cloudSortChoice
      cloudSortChoice = nil
      choice?()
    }) {
      CloudConsentSheet(
        content: .sortTheRest,
        turnOn: {
          cloudSortChoice = turnOnCloudSort
          askingCloudSort = false
        },
        notNow: {
          cloudSortChoice = cloudSortNotNow
          askingCloudSort = false
        })
    }
  }

  /// Every visit deals a fresh deck, so the stack always holds what waits now. A request
  /// (Home, a widget, a notification) says where it starts.
  private func deal() {
    if let request = app.router.reviewRequest {
      app.router.reviewRequest = nil
      deck = request.session(for: app)
    } else {
      app.reviewOpened()
      deck = ReviewViewModel(app: app)
    }
  }

  private func takePasteRequest() {
    guard app.router.pasteBankText else { return }
    app.router.pasteBankText = false
    if app.offersBankTextPaste { pastingText = true }
  }

  private var asksCloudSort: Bool {
    guard !cloudSortAnswered, let session else { return false }
    return Self.asksCloudSort(session.services.cloudSort, reviewAccount: session.reviewAccount,
                              toSort: app.reviewCards.count)
  }

  static func asksCloudSort(_ cloud: CloudSortOffering?, reviewAccount: Bool, toSort: Int) -> Bool {
    guard toSort > 0, !reviewAccount, let cloud else { return false }
    return cloud.isOffered && !cloud.answered
  }

  private func turnOnCloudSort() {
    session?.services.cloudSort?.turnOn()
    cloudSortAnswered = true
    app.say("Cloudflare AI is on. It sorts while Hasala is open.", icon: .cloud)
  }

  private func cloudSortNotNow() {
    session?.services.cloudSort?.notNow()
    cloudSortAnswered = true
  }

  private var slot: SortSlot? {
    SortSlot.of(SortSlot.Facts(asks: asksCloudSort, status: app.cloudSort?.status, importing: app.mailbox?.importing))
  }

  /// The one row above the stack. The stack needs the height, so only the first that applies shows;
  /// the More menu and the empty state hold the rest.
  private var above: AnyView? {
    switch slot {
    case .ask?: return AnyView(askRow)
    case .importing(let mail)?: return AnyView(importingRow(mail, queued: true))
    case nil: break
    }
    let doors = ReviewDoors(app: app)
    if doors.unreadMail > 0 { return AnyView(unreadMailRow(doors)) }
    if doors.unreadTexts > 0 { return AnyView(unreadTextsRow(doors)) }
    return nil
  }

  private var below: AnyView? {
    let doors = ReviewDoors(app: app)
    var importing: MailImport?
    if case .importing(let mail)? = slot { importing = mail }
    guard importing != nil || doors.any else { return nil }
    return AnyView(
      VStack(spacing: 12) {
        if let importing { importingRow(importing, queued: false) }
        if doors.unreadMail > 0 { unreadMailRow(doors) }
        if doors.unreadTexts > 0 { unreadTextsRow(doors) }
        if doors.pastes { pasteTextRow(doors) }
      })
  }

  private var askRow: some View {
    Button { askingCloudSort = true } label: {
      row(CloudConsentContent.sortTheRest.title, detail: "Off unless you turn it on",
          icon: .cloud, tint: HColor.actionAccent, surface: HColor.reviewSuggestionSurface)
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier("review.cloudSort")
  }

  private func importingRow(_ mail: MailImport, queued: Bool) -> some View {
    row(SortSlot.importingTitle(mail), detail: SortSlot.importingLine(mail, queued: queued),
        icon: .envelope, tint: HColor.actionAccent, surface: HColor.reviewSuggestionSurface,
        trailing: mail.busy ? .spinner : .none)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(SortSlot.importingSpoken(mail, queued: queued))
      .accessibilityAddTraits(.updatesFrequently)
      .accessibilityIdentifier("review.slot.importing")
  }

  private func unreadMailRow(_ doors: ReviewDoors) -> some View {
    let adds = app.store.state.unreadMail.isEmpty
    return Button { doors.openUnreadMail() } label: {
      row(Self.unreadableLine(doors.unreadMail),
          detail: adds ? Self.unreadableDetail : "Add each one by hand or dismiss it", icon: .envelope)
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint(adds ? "Opens Add a transaction" : "")
    .accessibilityIdentifier("review.tab.unreadable")
  }

  private func unreadTextsRow(_ doors: ReviewDoors) -> some View {
    Button { doors.openUnreadTexts() } label: {
      row(ReviewEngine.unreadTextLine(doors.unreadTexts),
          detail: app.offersBankTextPaste ? Self.unreadTextsDetail : "Add each one by hand or dismiss it", icon: .chat)
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier("review.tab.unreadTexts")
  }

  private func pasteTextRow(_ doors: ReviewDoors) -> some View {
    Button { doors.paste() } label: {
      row("Paste a bank text", detail: BankTexts.pasteDetail(usesTexts: app.usesBankTexts),
          icon: .paper, tint: HColor.actionAccent, surface: HColor.actionAccentSubtle)
    }
    .buttonStyle(HRowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier("review.tab.pasteText")
  }

  static let unreadableDetail = "Add it yourself from your bank app"

  static let unreadTextsDetail = "Paste each again, or add it yourself"

  static func unreadableLine(_ n: Int) -> String { ReviewEngine.unreadLine(n) }

  private enum RowTrailing { case chevron, spinner, none }

  private func row(
    _ title: String, detail: String, icon: HIcon,
    tint: Color = HColor.statusWarningForeground, surface: Color = HColor.statusWarningSurface,
    trailing: RowTrailing = .chevron
  ) -> some View {
    let disc = Circle().fill(surface).frame(width: 32, height: 32)
      .overlay { HIconView(icon, size: 16, color: tint, strokeWidth: 2) }
      .accessibilityHidden(true)
    let text = VStack(alignment: .leading, spacing: 0) {
      Text(title)
        .hType(.subheadline.weight(.semibold)).foregroundStyle(HColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
      Text(detail)
        .hType(HType(size: 13, leading: 16, weight: .regular, textStyle: .footnote))
        .foregroundStyle(HColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    return Group {
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 12) {
            disc
            Spacer(minLength: 0)
            if trailing == .spinner { Spinner(size: 20, track: HColor.feedbackProgressTrack) }
          }
          text
        }
      } else {
        HStack(spacing: 12) {
          disc
          text
          switch trailing {
          case .chevron: HIconView(.chevronRight, size: HSpacing.iconSmall, color: HColor.iconSecondary)
          case .spinner: Spinner(size: 20, track: HColor.feedbackProgressTrack)
          case .none: EmptyView()
          }
        }
      }
    }
    .padding(.vertical, 14)
    .padding(.horizontal, 16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: HRadius.widget, style: .continuous)
        .fill(HColor.widgetSurface)
        .hElevation(.nearFar)
    }
    .contentShape(Rectangle())
  }
}

/// The ways out of the deck to what Review also holds: mail and texts Hasala couldn't
/// read, and pasting a bank text. The rows and the deck's More menu share them.
@MainActor
struct ReviewDoors {
  let app: AppModel

  var unreadMail: Int { ReviewEngine.unreadCount(app.store.state) }
  var unreadTexts: Int { app.store.state.unreadTexts.count }
  var pastes: Bool { app.offersBankTextPaste }
  var any: Bool { pastes || unreadMail > 0 || unreadTexts > 0 }

  func paste() { app.router.pasteBankText = true }

  func openUnreadMail() {
    if app.store.state.unreadMail.isEmpty {
      app.router.open(.addTransaction)
    } else {
      app.router.review.append(.unreadMail)
    }
  }

  func openUnreadTexts() { app.router.review.append(.unreadTexts) }
}
