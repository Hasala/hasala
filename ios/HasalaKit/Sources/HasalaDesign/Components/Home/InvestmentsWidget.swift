import HasalaModels
import SwiftUI
import WidgetKit

/// Investments on Home: what they are worth, a small worth bar and the verdict. One card, full width.
public struct InvestmentsWidgetView: View {
  let model: InvestmentsWidget
  let hidden: Bool
  @Environment(\.showsWidgetContainerBackground) private var showsBackground

  public init(_ model: InvestmentsWidget, hidden: Bool) {
    self.model = model
    self.hidden = hidden
  }

  public var body: some View {
    let summary = model.summary
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Text("Investments").hType(.headline).foregroundStyle(WidgetInk.primary(showsBackground))
          .frame(maxWidth: .infinity, alignment: .leading)
        HIconView(.chevronRight, size: HSpacing.iconSmall, color: HColor.listRowChevron)
      }
      // Below zero when a loan is bigger than what is held: it reads with its minus.
      MoneyText(summary.worth, figure: .widgetSmall, unit: .widgetUnit, hidden: hidden, hiddenGlyphs: 6,
                hiddenDots: 22, color: WidgetInk.primary(showsBackground),
                unitColor: WidgetInk.primary(showsBackground), unitGap: 4,
                sign: summary.worth.minor < 0 ? .debt : .none)
        .privacySensitive()
        .widgetAccentable()
      if summary.hasPutIn {
        WorthBar(summary.ratio, size: .row, surface: .card)
      }
      VStack(alignment: .leading, spacing: 2) {
        InvestmentsVerdict(summary, hidden: hidden, size: .hero, onWash: false)
        if let caption = model.mark?.caption {
          Text(caption).hType(.footnote).foregroundStyle(WidgetInk.secondary(showsBackground))
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .widgetChrome(HColor.widgetSurface, padding: EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(model.spoken(hidden: hidden))
  }
}

/// The verdict under a worth: green "Up", status red "Down", or a grey level word such as "At cost".
/// The dot and the colour never carry it alone: the word says which way.
public struct InvestmentsVerdict: View {
  let summary: WorthSummary
  let hidden: Bool
  let size: VerdictLine.Size
  let onWash: Bool

  public init(_ summary: WorthSummary, hidden: Bool, size: VerdictLine.Size = .hero, onWash: Bool = true) {
    self.summary = summary
    self.hidden = hidden
    self.size = size
    self.onWash = onWash
  }

  public var body: some View {
    let word = summary.word.rendered(hidden: hidden)
    switch summary.tone {
    case .up:
      VerdictLine(verdict: .onTrack, word: word, fact: summary.fact, hidden: hidden, size: size, onWash: onWash)
    case .down:
      VerdictLine(verdict: .overBudget, word: word, fact: summary.fact, hidden: hidden, size: size, onWash: onWash)
    case .level:
      VerdictLine(tone: .neutral, word: word, fact: summary.fact, hidden: hidden, size: size, onWash: onWash)
    }
  }
}
