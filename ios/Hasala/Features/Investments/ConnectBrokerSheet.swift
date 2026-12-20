import HasalaDesign
import HasalaModels
import SwiftUI

/// Interactive Brokers: connect it with a Flex Query ID and a token, or look after the connection there is.
///
/// The token field is a secure field. What is typed in it is never shown, never logged, and dropped when
/// the sheet closes.
struct ConnectBrokerSheet: View {
  /// Nil on a pushed page.
  var closeID: String?
  /// Closes the sheet this is in. Nil when it is the sheet's first page, which dismisses itself.
  var done: (() -> Void)?
  @State private var model: ConnectBrokerModel
  @State private var confirmRemove = false
  @State private var connects = 0
  @FocusState private var focus: Field?
  @Environment(\.dismiss) private var dismiss

  private enum Field: Hashable { case query, token }

  init(app: AppModel, closeID: String?, done: (() -> Void)? = nil) {
    self.closeID = closeID
    self.done = done
    _model = State(initialValue: ConnectBrokerModel(app: app))
  }

  var body: some View {
    // While it connects the sheet stays: the fetch runs on, and what comes of it is said here.
    InvestmentForm(title: BrokerCopy.name, closeID: closeID, busy: model.isConnecting) {
      intro
      if model.hasConnection { status }
      if model.asksForValues {
        steps
        fields
      }
      if let failure = model.shownFailure {
        FieldErrorLine(text: failure.message(model.name), warning: !failure.stops)
          .accessibilityIdentifier("investments.connect.error")
      }
    } dock: {
      if model.asksForValues {
        Button("Connect") { connect() }
          .buttonStyle(.pill(.primary, fill: true, loading: model.isConnecting))
          .pillHeight()
          .disabled(!model.canConnect)
          .accessibilityIdentifier("investments.connect.submit")
      } else {
        Button("Refresh now") { Task { await model.refresh() } }
          .buttonStyle(.pill(.onGrouped, fill: true, loading: model.sync.isSyncing))
          .pillHeight()
          .disabled(model.isBusy)
          .accessibilityIdentifier("investments.connect.refresh")
      }
      if let waiting = model.waitingLine {
        Text(waiting)
          .hType(.footnote).foregroundStyle(HColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity)
          .multilineTextAlignment(.center)
          .accessibilityIdentifier("investments.connect.waiting")
      }
      if model.hasConnection { remove }
    }
    .alert(model.removeTitle, isPresented: $confirmRemove) {
      Button("Remove", role: .destructive) { removeConnection() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(model.removeMessage)
    }
    .hHaptic(.success, trigger: connects)
    // Nothing typed here outlives the sheet.
    .onDisappear { model.clear() }
  }

  private func close() {
    if let done { done() } else { dismiss() }
  }

  private func connect() {
    focus = nil
    Task {
      guard await model.connect() else { return }
      connects += 1
      close()
    }
  }

  private func removeConnection() {
    Task {
      if await model.remove() { close() }
    }
  }

  // MARK: Parts

  private var intro: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Read-only, by design").hType(.section).foregroundStyle(HColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      Text("Hasala reads a daily report you switch on. It can't trade or move money.")
        .hType(.callout).foregroundStyle(HColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityIdentifier("investments.connect.intro")
  }

  private var status: some View {
    VStack(alignment: .leading, spacing: 8) {
      InlineStatus(tone: tone, text: model.statusLine, size: .regular)
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("investments.connect.status")
      let rows = facts
      if !rows.isEmpty {
        HoldingFactRows(rows: rows)
      }
      if let leftOut = model.leftOutLine {
        Text(leftOut)
          .hType(.footnote).foregroundStyle(HColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
          .accessibilityIdentifier("investments.connect.leftOut")
      }
      if model.status == .elsewhere {
        Text("This iPhone has no token for these. Paste both values to refresh them here.")
          .hType(.footnote).foregroundStyle(HColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 4)
      }
    }
  }

  private var tone: InlineStatus.Tone {
    switch model.status {
    case .connected: .success
    case .failed: model.sync.failure?.stops == true ? .error : .warning
    case .elsewhere, nil: .neutral
    }
  }

  private var facts: [FactLine] {
    [
      model.lastSynced.map { FactLine("Last synced", $0) },
      model.pricesAsOf.map { FactLine("Prices as of", $0) },
      model.holdingsLine.map { FactLine("Synced", $0) },
    ].compactMap { $0 }
  }

  private var steps: some View {
    HListCard {
      BrokerStep(number: 1, title: Self.steps[0].title, detail: Self.steps[0].detail)
      HDivider(inset: .disc68)
      BrokerStep(number: 2, title: Self.steps[1].title, detail: Self.steps[1].detail)
      HDivider(inset: .disc68)
      BrokerStep(number: 3, title: Self.steps[2].title, detail: Self.steps[2].detail)
    }
    .accessibilityIdentifier("investments.connect.steps")
  }

  /// Setting the broker up, in its own words. The query asks for every field of the two sections Hasala
  /// reads, and only the currency of the account: the holder's name, address and email stay out of it.
  static let steps: [(title: String, detail: String)] = [
    (
      "Make an Activity Flex Query",
      "Client Portal \u{203A} Performance & Reports \u{203A} Flex Queries. Add Open Positions and Cash Report with every field, and Account Information with its currency only. Keep XML, Last Business Day and the date format."
    ),
    ("Switch on the Flex Web Service", "On the same page. Pick the longest expiry, then copy the token."),
    ("Paste both below", "Hasala checks them straight away."),
  ]

  private var fields: some View {
    VStack(alignment: .leading, spacing: 20) {
      InvestmentField("Query ID") {
        TextField("", text: $model.queryID, prompt: .fieldPrompt("123456"))
          .hFigure(.unit)
          .foregroundStyle(HColor.fieldText)
          .tint(HColor.actionAccent)
          .keyboardType(.numberPad)
          .focused($focus, equals: .query)
          .accessibilityLabel("Query ID")
          .accessibilityIdentifier("investments.connect.query")
          .onChange(of: model.queryID) { _, new in
            let kept = ConnectBrokerModel.queryID(new)
            if kept != new { model.queryID = kept }
          }
          .investmentFieldBox(focused: focus == .query)
          .contentShape(Rectangle())
          .onTapGesture { focus = .query }
          .revealsWhenFocused("investments.connect.query", focused: focus == .query)
      }
      InvestmentField("Token", note: "Kept in this iPhone's Keychain. Sent only to Interactive Brokers, never synced.") {
        SecureField("", text: $model.token, prompt: .fieldPrompt("Paste the token"))
          .hType(.body)
          .foregroundStyle(HColor.fieldText)
          .tint(HColor.actionAccent)
          // Not a password: no saved password is offered here, and what is typed is not offered for saving.
          .textContentType(.oneTimeCode)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.done)
          .focused($focus, equals: .token)
          .accessibilityLabel("Token")
          .accessibilityIdentifier("investments.connect.token")
          .investmentFieldBox(focused: focus == .token)
          .contentShape(Rectangle())
          .onTapGesture { focus = .token }
          .revealsWhenFocused("investments.connect.token", focused: focus == .token)
      }
    }
  }

  /// What removing does is said in the question it asks, which knows whether this iPhone holds the token.
  private var remove: some View {
    Button("Remove \(model.name)") { confirmRemove = true }
      .buttonStyle(.pill(.destructiveQuiet, fill: true, loading: model.isRemoving))
      .pillHeight()
      .disabled(model.isBusy)
      .accessibilityIdentifier("investments.connect.remove")
      .padding(.top, 4)
  }
}

/// One numbered step of setting the broker up.
private struct BrokerStep: View {
  let number: Int
  let title: String
  let detail: String

  var body: some View {
    HStack(alignment: .top, spacing: HSpacing.listRowGap) {
      Text("\(number)").hFigure(.row).foregroundStyle(HColor.textPrimary)
        .frame(width: HSpacing.listRowLeadingDisc, height: HSpacing.listRowLeadingDisc)
        .background(HColor.surfaceSecondary, in: Circle())
      VStack(alignment: .leading, spacing: 2) {
        Text(title).hType(.rowTitle).foregroundStyle(HColor.listRowTitle)
          .fixedSize(horizontal: false, vertical: true)
        Text(detail).hType(.footnote).foregroundStyle(HColor.listRowSupporting)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, HSpacing.listRowInsetInline)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, minHeight: HSpacing.listRowMinHeightTwoLine, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Step \(number). \(title). \(detail)")
    .accessibilityAddTraits(.isStaticText)
  }
}
