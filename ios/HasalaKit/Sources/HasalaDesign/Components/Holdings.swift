import HasalaModels
import SwiftUI

/// A small badge for a change: up, down or level. The arrow and the spoken word say it as well as the colour.
public struct ChangeChip: View {
  public enum Tone: Sendable, Hashable, CaseIterable {
    case up
    case down
    case neutral

    var ink: HRGBA {
      switch self {
      case .up: HPalette.statusSuccessForeground
      case .down: HPalette.statusErrorForeground
      case .neutral: HPalette.textSecondary
      }
    }

    var surface: HRGBA {
      switch self {
      case .up: HPalette.statusSuccessSurface
      case .down: HPalette.statusErrorSurface
      case .neutral: HPalette.surfaceSecondary
      }
    }

    var arrow: String {
      switch self {
      case .up: "\u{2191} "
      case .down: "\u{2193} "
      case .neutral: ""
      }
    }

    /// The word VoiceOver says in place of the arrow.
    var word: String? {
      switch self {
      case .up: "Up"
      case .down: "Down"
      case .neutral: nil
      }
    }
  }

  static let figure = HFigure(size: 12, leading: 16, weight: .bold, textStyle: .caption, tabular: true)

  let text: String
  let tone: Tone
  @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 22

  /// - Parameter text: "38.8%" for up or down (the chip adds the arrow), or words such as "At cost".
  public init(_ text: String, tone: Tone) {
    self.text = text
    self.tone = tone
  }

  /// What is drawn: the arrow, then the text.
  var shown: String { tone.arrow + text }

  /// The chip in words, for a row that speaks for it: "Up 38.8%", "At cost".
  var spoken: String { tone.word.map { "\($0) \(text)" } ?? text }

  public var body: some View {
    Text(verbatim: shown)
      .hFigure(Self.figure)
      .foregroundStyle(Color(tone.ink))
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 8)
      .frame(minHeight: height)
      .background(Color(tone.surface), in: Capsule())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(tone.word ?? text)
      .accessibilityValue(tone.word == nil ? "" : text)
  }
}

/// The 40 pt plate that leads a holding: one to four letters on the hue of its kind. The hue names a kind
/// of holding, never a status.
public struct HoldingPlate: View {
  let text: String
  let hue: Hue

  public init(_ text: String, hue: Hue) {
    self.text = text
    self.hue = hue
  }

  /// One letter is drawn large; longer marks step down so they fit.
  nonisolated static func points(letters: Int) -> CGFloat {
    letters <= 1 ? 17 : letters <= 3 ? 12 : 11
  }

  public var body: some View {
    let points = Self.points(letters: text.count)
    let mark = Text(verbatim: text)
      .font(.custom(HWeight.bold.interFace, fixedSize: points))
      .tracking(points * 0.02)
      .foregroundStyle(hue.ink)
    RoundedRectangle(cornerRadius: HRadius.control, style: .continuous)
      .fill(hue.perceptualGradient)
      .frame(width: HSpacing.listRowLeadingDisc, height: HSpacing.listRowLeadingDisc)
      .overlay {
        Canvas { context, size in
          let resolved = context.resolve(mark)
          let room = size.width - 6
          let measured = resolved.measure(in: CGSize(width: CGFloat.infinity, height: size.height))
          let scale = measured.width > room ? room / measured.width : 1
          context.translateBy(x: size.width / 2, y: size.height / 2)
          context.scaleBy(x: scale, y: scale)
          context.draw(resolved, at: .zero, anchor: .center)
        }
      }
      .accessibilityHidden(true)
  }
}

/// One holding in a list: its plate, name and worth, a line of facts with the change, and its worth bar.
///
/// The row is one VoiceOver element. Put `HDivider()` between rows in an `HListCard`.
public struct HoldingRow: View {
  static let minHeight: CGFloat = 68
  /// The line of facts is as tall as the chip, so rows with and without one line up.
  static let factsHeight: CGFloat = 22
  static let hiddenGlyphs = 3

  let plate: String
  let hue: Hue
  let name: String
  let detail: String
  let worth: String
  let chip: ChangeChip?
  let barPermille: Int?
  let hidden: Bool
  let spoken: String?
  @Environment(\.dynamicTypeSize) private var typeSize

  /// - Parameters:
  ///   - worth: The worth as it reads when amounts show, such as "27,764.10". Empty leaves it out.
  ///   - barPermille: Worth over what was put in, in thousandths, for the bar. Nil leaves the bar out.
  ///   - hidden: Amounts are hidden: the worth is drawn as dots and spoken as hidden. The change and the
  ///     bar still show.
  ///   - spoken: The whole row in words, when the caller has better ones than the row can make.
  public init(plate: String, hue: Hue, name: String, detail: String, worth: String, chip: ChangeChip? = nil,
              barPermille: Int? = nil, hidden: Bool = false, spoken: String? = nil)
  {
    self.plate = plate
    self.hue = hue
    self.name = name
    self.detail = detail
    self.worth = worth
    self.chip = chip
    self.barPermille = barPermille
    self.hidden = hidden
    self.spoken = spoken
  }

  public var body: some View {
    let stacked = typeSize.isAccessibilitySize
    // Text starts level with the top of the plate. A name on its own sits beside the middle of it.
    let alone = detail.isEmpty && chip == nil && barPermille == nil
    let layout = stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(alignment: alone ? .center : .top, spacing: HSpacing.listRowGap))
    layout {
      HoldingPlate(plate, hue: hue)
      VStack(alignment: .leading, spacing: 2) {
        if stacked {
          VStack(alignment: .leading, spacing: 2) {
            nameText
            if !worth.isEmpty { worthText }
          }
          VStack(alignment: .leading, spacing: 6) {
            if !detail.isEmpty { detailText }
            if let chip { chip }
          }
        } else {
          HStack(alignment: .firstTextBaseline, spacing: 0) {
            nameText
            Spacer(minLength: worth.isEmpty ? 0 : 8)
            if !worth.isEmpty { worthText.fixedSize() }
          }
          if !detail.isEmpty || chip != nil {
            HStack(alignment: .center, spacing: 0) {
              detailText
              Spacer(minLength: 8)
              if let chip { chip }
            }
            .frame(minHeight: Self.factsHeight)
          }
        }
        if let barPermille {
          WorthBar(permille: barPermille, size: .row, surface: .card)
            .padding(.top, 6)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, HSpacing.listRowInsetInline)
    .padding(.vertical, HSpacing.sm)
    .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(spokenLabel)
    .accessibilityValue(spokenValue)
  }

  private var nameText: some View {
    Text(name).hType(.rowTitle).foregroundStyle(HColor.listRowTitle).lineLimitAtDefaultTextSize(2)
  }

  private var detailText: some View {
    Text(detail).hType(.footnote).foregroundStyle(HColor.listRowSupporting).lineLimitAtDefaultTextSize(2)
  }

  /// Drawn the way `MoneyText` draws a row figure, dots and all, from words the caller has already made.
  private var worthText: some View {
    FigureLine(
      unit: nil, digits: hidden ? MoneyFormat.hidden(count: Self.hiddenGlyphs) : worth,
      figure: hidden ? HFigure.row.forHiddenGlyphs() : .row, color: HColor.moneyOut, gap: 0,
      hiddenTracking: hidden ? 2 : nil, numericValue: nil)
      .privacySensitive()
  }

  var spokenLabel: String {
    spoken ?? [name, detail.replacingOccurrences(of: " · ", with: ", ")].filter { !$0.isEmpty }
      .joined(separator: ", ")
  }

  var spokenValue: String {
    guard spoken == nil else { return "" }
    let said = worth.isEmpty ? "" : hidden ? MoneyFormat.hiddenSpoken : worth
    return [said, chip?.spoken ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
  }
}
