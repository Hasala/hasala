import HasalaModels
import SwiftUI

/// How a split bar shares out its width. The shares are worked out in whole numbers, because the weights
/// are money; only the last step, into points, is geometry.
enum SplitBarLayout {
  /// One whole, in millionths.
  static let whole = 1_000_000
  static let height: CGFloat = 12
  /// The room between two segments.
  static let gap: CGFloat = 2
  /// The narrowest a segment is drawn.
  static let minimum: CGFloat = 4

  /// Each weight's share of the total, in millionths. The shares add up to exactly one whole, unless every
  /// weight is nought. A weight below nought counts as nought.
  static func shares(_ weights: [Int64]) -> [Int] {
    let total = weights.reduce(Int128(0)) { $0 + Int128(max(0, $1)) }
    guard total > 0 else { return weights.map { _ in 0 } }
    var shares: [Int] = []
    shares.reserveCapacity(weights.count)
    var running = Int128(0)
    var edge = 0
    for weight in weights {
      running += Int128(max(0, weight))
      let next = Int(running * Int128(whole) / total)
      shares.append(next - edge)
      edge = next
    }
    return shares
  }

  /// The width of each segment in a bar `width` wide. A segment never gets narrower than `minimum`, so a
  /// small part still shows; the others give up the room in proportion.
  static func widths(_ weights: [Int64], in width: CGFloat) -> [CGFloat] {
    let count = weights.count
    guard count > 0 else { return [] }
    let usable = max(0, width - gap * CGFloat(count - 1))
    let even = [CGFloat](repeating: usable / CGFloat(count), count: count)
    let shares = shares(weights)
    var widths = [CGFloat](repeating: 0, count: count)
    var held: Set<Int> = []
    while true {
      let room = usable - minimum * CGFloat(held.count)
      let free = (0..<count).filter { !held.contains($0) }
      let share = free.reduce(0) { $0 + shares[$1] }
      guard room > 0, share > 0 else { return even }
      var grew = false
      for index in free {
        widths[index] = room * CGFloat(shares[index]) / CGFloat(share)
        if widths[index] < minimum {
          held.insert(index)
          grew = true
        }
      }
      if !grew { break }
    }
    for index in held { widths[index] = minimum }
    return widths
  }
}

/// A bar split into parts by weight, 12 pt tall with 2 pt between the parts.
///
/// The bar is hidden from VoiceOver: its legend rows say the same thing with the names and the amounts.
/// Pass `spoken` when it stands alone.
public struct SplitBar: View {
  /// What a part is. The colour names a kind, never a status.
  public enum Kind: Sendable, Hashable {
    case usShares
    case uaeShares
    case otherShares
    case startups
    case privateCompanies
    case other
    case cash
    /// A place, numbered from the biggest, starting at 0.
    case place(Int)
    /// Priced by the market.
    case market
    /// Set by you.
    case you

    /// The kinds a holding can be, in the order the page lists them: five colours, then two greys. Places
    /// take theirs from here in turn, so neighbours never share a colour or a pattern.
    static let types: [Kind] = [.usShares, .uaeShares, .otherShares, .startups, .privateCompanies, .other, .cash]
    /// How many of `types` are colours. The rest are greys.
    static let colours = 5

    var fill: HRGBA {
      switch self {
      case .usShares: HPalette.chartIn
      case .uaeShares: HPalette.chartNeeds
      case .otherShares: HPalette.chartSavings
      case .startups: HPalette.huePeachEnd
      case .privateCompanies: HPalette.chartWants
      case .other: HPalette.neutral400
      case .cash: HPalette.neutral300
      case .place(let number): Self.type(forPlace: number).fill
      case .market: HPalette.textPrimary
      case .you: HPalette.neutral400
      }
    }

    public var color: Color { Color(fill) }

    /// What is drawn over the fill when colour alone must not carry it. The pale fills stay plain: the
    /// pattern is light, and would not show on them.
    var pattern: FillPattern {
      switch self {
      case .usShares, .startups, .cash, .market: .solid
      case .uaeShares, .privateCompanies, .you: .hatch
      case .otherShares, .other: .dots
      case .place(let number): Self.type(forPlace: number).pattern
      }
    }

    /// The biggest five places take the colours. The long tail takes the two greys in turn, so no colour
    /// comes round again for a second place.
    private static func type(forPlace number: Int) -> Kind {
      guard number >= colours else { return types[max(0, number)] }
      return types[colours + (number - colours) % (types.count - colours)]
    }
  }

  public struct Segment: Sendable, Hashable, Identifiable {
    public var id: String
    /// Its share of the whole, in any unit. Nought or less is left out.
    public var weight: Int64
    public var kind: Kind

    public init(id: String, weight: Int64, kind: Kind) {
      self.id = id
      self.weight = weight
      self.kind = kind
    }
  }

  static let spokenLabel = "Split"

  let segments: [Segment]
  let spoken: String?
  @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
  @Environment(\.hDifferentiateWithoutColor) private var forcedWithoutColor

  public init(_ segments: [Segment], spoken: String? = nil) {
    self.segments = segments
    self.spoken = spoken
  }

  public var body: some View {
    let parts = segments.filter { $0.weight > 0 }
    GeometryReader { geo in
      if parts.isEmpty {
        Capsule().fill(HColor.paceTrack)
      } else {
        let widths = SplitBarLayout.widths(parts.map(\.weight), in: geo.size.width)
        HStack(spacing: SplitBarLayout.gap) {
          ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
            Rectangle().fill(part.kind.color)
              .overlay {
                if withoutColor || forcedWithoutColor { PatternFill(pattern: part.kind.pattern) }
              }
              .frame(width: widths[index])
          }
        }
      }
    }
    .frame(height: SplitBarLayout.height)
    .clipShape(Capsule())
    .hContrastEdge(Capsule())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.spokenLabel)
    .accessibilityValue(spoken ?? "")
    .accessibilityHidden(spoken == nil)
  }
}

/// A line of the legend under a split bar: its dot, the name, a quiet note, the amount and the share.
///
/// It is 44 pt tall so it can be a button, and it is one VoiceOver element.
public struct SplitLegendRow: View {
  static let hiddenGlyphs = 4
  static let shareFigure = HFigure(size: HFontSize.footnote, leading: HLeading.footnote, weight: .semibold,
                                   textStyle: .footnote, tabular: true)

  let kind: SplitBar.Kind
  let name: String
  let note: String
  let value: String
  let share: String
  let hidden: Bool
  let spoken: String?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
  @Environment(\.hDifferentiateWithoutColor) private var forcedWithoutColor
  @ScaledMetric(relativeTo: .footnote) private var shareWidth: CGFloat = 36
  @ScaledMetric(relativeTo: .subheadline) private var firstLine: CGFloat = HLeading.subheadline

  /// - Parameters:
  ///   - note: Quiet words after the name, such as "3".
  ///   - value: The amount as it reads when amounts show, such as "74,830.86".
  ///   - share: "40%".
  ///   - hidden: Amounts are hidden: the amount is drawn as dots and spoken as hidden. The share still shows.
  ///   - spoken: The whole row in words, when the caller has better ones than the row can make.
  public init(kind: SplitBar.Kind, name: String, note: String = "", value: String, share: String,
              hidden: Bool = false, spoken: String? = nil)
  {
    self.kind = kind
    self.name = name
    self.note = note
    self.value = value
    self.share = share
    self.hidden = hidden
    self.spoken = spoken
  }

  public var body: some View {
    Group {
      if typeSize.isAccessibilitySize {
        // The amount drops under the name, in line with it, and the rows keep apart.
        HStack(alignment: .top, spacing: 10) {
          dot.frame(height: firstLine)
          VStack(alignment: .leading, spacing: 4) {
            title
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              amount
              shareText
            }
          }
        }
      } else {
        HStack(spacing: 10) {
          dot
          title.frame(maxWidth: .infinity, alignment: .leading)
          amount.fixedSize()
          shareText.frame(minWidth: shareWidth, alignment: .trailing).fixedSize()
        }
      }
    }
    // One line sits inside the 44 pt. This keeps rows apart when a name wraps or the type is large.
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, minHeight: HSpacing.targetMinimum, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(spokenLabel)
    .accessibilityValue(spokenValue)
  }

  private var dot: some View {
    Circle().fill(kind.color)
      .overlay {
        if withoutColor || forcedWithoutColor { PatternFill(pattern: kind.pattern).clipShape(Circle()) }
      }
      .frame(width: 10, height: 10)
  }

  private var title: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      // A long name wraps, to two lines at the usual sizes. The note is a word or a count, and keeps its width.
      Text(name).hType(.subheadline.weight(.semibold)).foregroundStyle(HColor.textPrimary)
        .lineLimitAtDefaultTextSize(2)
        .fixedSize(horizontal: false, vertical: true)
      if !note.isEmpty {
        Text(note).hType(.footnote).foregroundStyle(HColor.textSecondary)
          .lineLimit(1)
          .fixedSize()
      }
    }
  }

  private var amount: some View {
    let dots = hidden && !value.isEmpty
    return FigureLine(
      unit: nil, digits: dots ? MoneyFormat.hidden(count: Self.hiddenGlyphs) : value,
      figure: dots ? HFigure.compact.forHiddenGlyphs() : .compact, color: HColor.textPrimary, gap: 0,
      hiddenTracking: dots ? 2 : nil, numericValue: nil)
      .privacySensitive()
  }

  private var shareText: some View {
    Text(verbatim: share).hFigure(Self.shareFigure).foregroundStyle(HColor.textSecondary).lineLimit(1)
  }

  var spokenLabel: String {
    spoken ?? [name, note].filter { !$0.isEmpty }.joined(separator: ", ")
  }

  var spokenValue: String {
    guard spoken == nil else { return "" }
    let said = value.isEmpty ? "" : hidden ? MoneyFormat.hiddenSpoken : value
    return [said, share].filter { !$0.isEmpty }.joined(separator: ", ")
  }
}
