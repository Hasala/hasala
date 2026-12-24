import HasalaDesign
import HasalaModels
import SwiftUI

/// The link to the owner's own dashboard: what goes there, turning it on, sending now, and turning it off,
/// which deletes the copy there. It opens only with an `AppModel.dashboard`, which only the owner's account has.
struct DashboardPage: View {
  let app: AppModel
  let dashboard: any DashboardLinking
  @State private var isTurningOn = false
  /// From the tap until the delete ends. The link is off from the tap on.
  @State private var isTurningOff = false
  /// Why the last try to turn it on failed.
  @State private var refusal: DashboardFailure?

  private var link: DashboardLinkState { dashboard.link }
  private var host: String { dashboard.host }
  private var isBusy: Bool { link.isBusy || isTurningOn || isTurningOff }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        if link.isOn, !isTurningOff {
          lastSend
          sendButton
          turnOffButton
        } else {
          if link.leftBehind || isTurningOff { leftBehind }
          offer
        }
      }
      .padding(.horizontal, HSpacing.sheetPadding)
      .padding(.top, 8)
      .padding(.bottom, 48)
    }
    .background(HColor.sheetSurfaceLarge)
    .navigationTitle(DashboardCopy.title)
    .navigationBarTitleDisplayMode(.inline)
  }

  // MARK: Off

  private var offer: some View {
    VStack(alignment: .leading, spacing: 12) {
      words(DashboardCopy.intro(host))
        .accessibilityIdentifier("dashboard.intro")
      words(DashboardCopy.introDetail)
      problem(refusal ?? (link.leftBehind ? nil : link.failure), warning: false)
      Button("Turn on") { turnOn() }
        .buttonStyle(.pill(.primary, fill: true, loading: isTurningOn))
        .pillHeight()
        .disabled(isBusy)
        .accessibilityIdentifier("dashboard.turnOn")
    }
  }

  /// Off, and the copy is being deleted, or that failed.
  private var leftBehind: some View {
    VStack(alignment: .leading, spacing: 12) {
      words(isTurningOff ? DashboardCopy.deleting(host) : DashboardCopy.leftBehind(host), color: HColor.textPrimary)
        .accessibilityIdentifier("dashboard.leftBehind")
      problem(refusal == nil ? link.failure : nil)
      Button("Delete the copy") { turnOff() }
        .buttonStyle(.pill(.destructiveQuiet, fill: true, loading: isTurningOff))
        .pillHeight()
        .disabled(isBusy)
        .accessibilityIdentifier("dashboard.deleteCopy")
    }
  }

  // MARK: On

  private var lastSend: some View {
    VStack(alignment: .leading, spacing: 8) {
      status
        .padding(.horizontal, 4)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("dashboard.status")
      HListCard {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          HListRow(title: "Last sent", trailing: .value(DashboardCopy.ago(link.lastSent, now: context.date)))
            .accessibilityIdentifier("dashboard.lastSent")
        }
        HDivider(inset: .text16)
        HListRow(title: "Transactions", trailing: .value(MoneyFormat.count(link.sent)))
          .accessibilityIdentifier("dashboard.sent")
        HDivider(inset: .text16)
        HListRow(
          title: "Waiting in Review", supporting: link.waiting > 0 ? .text(DashboardCopy.waitingNote) : nil,
          trailing: .value(MoneyFormat.count(link.waiting))
        )
        .accessibilityIdentifier("dashboard.waiting")
      }
    }
  }

  private var status: InlineStatus {
    link.failure == nil
      ? InlineStatus(tone: .success, text: "On", context: DashboardCopy.sends(host), size: .regular)
      : InlineStatus(tone: .warning, text: DashboardCopy.notSent, size: .regular)
  }

  private var sendButton: some View {
    VStack(alignment: .leading, spacing: 12) {
      problem(link.failure)
      Button("Send now") { sendNow() }
        .buttonStyle(.pill(.onGrouped, fill: true, loading: link.isBusy))
        .pillHeight()
        .disabled(isBusy)
        .accessibilityIdentifier("dashboard.sendNow")
    }
  }

  /// Never disabled: turning off has to work while a send is on its way.
  private var turnOffButton: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(DashboardCopy.turnOffNote(host))
        .hType(.footnote).foregroundStyle(HColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
        .accessibilityIdentifier("dashboard.turnOffNote")
      Button("Turn off") { turnOff() }
        .buttonStyle(.pill(.destructiveQuiet, fill: true))
        .pillHeight()
        .accessibilityHint(DashboardCopy.turnOffNote(host))
        .accessibilityIdentifier("dashboard.turnOff")
    }
  }

  // MARK: Parts

  private func words(_ text: String, color: Color = HColor.textSecondary) -> some View {
    Text(text)
      .hType(.callout).foregroundStyle(color)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 4)
  }

  /// What went wrong and what to do. It leaves during the next try, so VoiceOver says it again if that fails too.
  @ViewBuilder private func problem(_ failure: DashboardFailure?, warning: Bool = true) -> some View {
    if let failure, !isBusy {
      FieldErrorLine(text: failure.message(host: host), warning: warning)
        .padding(.horizontal, 4)
        .accessibilityIdentifier("dashboard.error")
    }
  }

  // MARK: Actions

  private func turnOn() {
    isTurningOn = true
    refusal = nil
    Task {
      do {
        try await dashboard.turnOn()
        app.say(DashboardCopy.sent(link.sent))
      } catch {
        refusal = (error as? DashboardFailure) ?? .dashboardFailed
      }
      isTurningOn = false
    }
  }

  private func sendNow() {
    let earlier = link.lastSent
    Task {
      await dashboard.sendNow()
      // Only if the dashboard took it: it can fail, and turning off or signing out stops it.
      if link.isOn, link.lastSent != earlier { app.say(DashboardCopy.sent(link.sent)) }
    }
  }

  private func turnOff() {
    isTurningOff = true
    refusal = nil
    Task {
      await dashboard.turnOff()
      isTurningOff = false
      // As new only once the dashboard has said that its copy is gone.
      if link == DashboardLinkState() { app.say(DashboardCopy.deleted(host)) }
    }
  }
}

/// The words of the link. `intro` and `introDetail` say what `DashboardExport` sends: change them together.
nonisolated enum DashboardCopy {
  static let title = "Dashboard"
  static let notSent = "Couldn't send"
  static let waitingNote = "Not sent until you sort them"

  static func intro(_ host: String) -> String {
    "When this is on, Hasala sends your sorted transactions to \(host): date, merchant, category, account name and amount."
  }

  static let introDetail =
    "It also sends how many wait in Review or have no exchange rate. Your emails, notes and card numbers are not sent."

  /// After "On".
  static func sends(_ host: String) -> String { "sends to \(host) after changes" }

  static func turnOffNote(_ host: String) -> String { "Turning off also deletes the copy on \(host)." }
  static func deleting(_ host: String) -> String { "Sending is off. Deleting the copy on \(host)." }
  /// "May": an answer that was lost can have been a yes.
  static func leftBehind(_ host: String) -> String { "Sending is off, but \(host) may still have a copy." }

  /// "2 h ago"
  static func ago(_ lastSent: Date?, now: Date) -> String {
    lastSent.map { RelativeTime.ago($0, now: now) } ?? "Not yet"
  }

  static func sent(_ n: Int) -> String { "Sent \(MoneyFormat.count(n)) \(n == 1 ? "transaction" : "transactions")" }
  static func deleted(_ host: String) -> String { "Copy on \(host) deleted" }

  /// The row in Profile: on or off, or what needs a look.
  static func row(_ link: DashboardLinkState) -> (text: String, tone: StatusTone?) {
    if link.leftBehind { return ("Copy not deleted", .warning) }
    guard link.isOn else { return ("Off", nil) }
    return link.failure == nil ? ("On", nil) : (notSent, .warning)
  }
}
