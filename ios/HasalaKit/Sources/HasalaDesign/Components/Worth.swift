import HasalaModels
import SwiftUI

/// Where the parts of a worth bar sit, in hundredths of a percent of its width.
///
/// The track runs from nothing to double what was put in, so the tick for what was put in is always at
/// the middle and a full bar means the money has doubled. Whole numbers only: the ratio comes from money.
struct WorthBarGeometry: Sendable, Hashable {
  /// The whole track.
  static let full = 10_000
  /// What was put in: the middle of the track.
  static let tick = full / 2
  /// Worth equals what was put in, in thousandths.
  static let level = 1_000
  /// The far end of the track: worth is double what was put in.
  static let most = 2 * level
  /// Hundredths of a percent of the track for each thousandth of the ratio.
  static let step = full / most

  /// Worth over what was put in, in thousandths, held to 0...2000.
  let permille: Int

  init(permille: Int) {
    self.permille = min(max(permille, 0), Self.most)
  }

  /// The money still there: from the start, as far as the tick at most.
  var ink: Int { min(permille, Self.level) * Self.step }
  /// What it has gained: from the tick on.
  var gain: Int { max(0, permille - Self.level) * Self.step }
  /// What is missing: from the end of the ink to the tick.
  var gap: Int { max(0, Self.level - permille) * Self.step }
  /// Where the fill stops.
  var end: Int { ink + gain }

  /// `end` as a share of the track, from 0 to 1, for drawing and for the reveal.
  var fill: Double { Double(end) / Double(Self.full) }

  /// What VoiceOver reads as the bar's value.
  var spoken: String {
    let change = permille - Self.level
    guard change != 0 else { return "Level" }
    let size = abs(change)
    let figure = size % 10 == 0 ? "\(size / 10)%" : "\(size / 10).\(size % 10)%"
    if permille >= Self.most { return "Up \(figure) or more" }
    return (change > 0 ? "Up " : "Down ") + figure
  }
}

/// Worth against what was put in, drawn like the pace bars: a track, a fill and a tick.
///
/// The tick is what was put in and never moves. Ink is the money still there, green is the gain past the
/// tick, and a pale red gap is what is missing before it.
public struct WorthBar: View {
  public enum Size: Sendable, Hashable, CaseIterable {
    case hero
    case row

    var bar: CGFloat {
      switch self {
      case .hero: HSpacing.paceBarHeight
      case .row: HSpacing.progressHeight
      }
    }

    var mark: CGFloat {
      switch self {
      case .hero: HSpacing.paceMarkerHeight
      case .row: HSpacing.paceMarkerHeightWidget
      }
    }

    var radius: CGFloat {
      switch self {
      case .hero: HRadius.paceBar
      case .row: 3
      }
    }
  }

  /// What the bar sits on. It picks the track, the tick's halo and the label colour.
  public enum Surface: Sendable, Hashable, CaseIterable {
    case wash
    case card

    var labelInk: HRGBA {
      switch self {
      case .wash: HPalette.textOnWashSecondary
      case .card: HPalette.textSecondary
      }
    }
  }

  static let spokenLabel = "Worth against what you put in"
  static let labelType = HType(size: HFontSize.caption1, leading: 14, weight: .medium,
                               tracking: HTracking.caption1, textStyle: .caption)
  static let labelGap: CGFloat = 2

  let geometry: WorthBarGeometry
  let size: Size
  let surface: Surface
  let label: String?
  let phase: PaceFillPhase?

  /// - Parameters:
  ///   - permille: Worth over what was put in, in thousandths. 1000 is level; it is held to 0...2000.
  ///   - label: A word above the tick, such as "Put in".
  ///   - phase: The reveal, driven by `paceFillSequence` with `WorthBar.fill(permille:)` as its target.
  public init(permille: Int, size: Size = .hero, surface: Surface = .wash, label: String? = nil,
              phase: PaceFillPhase? = nil)
  {
    self.geometry = WorthBarGeometry(permille: permille)
    self.size = size
    self.surface = surface
    self.label = label
    self.phase = phase
  }

  public init(_ ratio: Permille, size: Size = .hero, surface: Surface = .wash, label: String? = nil,
              phase: PaceFillPhase? = nil)
  {
    self.init(permille: ratio.value, size: size, surface: surface, label: label, phase: phase)
  }

  /// How much of the track the fill covers, from 0 to 1: the target for `paceFillSequence`.
  public nonisolated static func fill(permille: Int) -> Double {
    WorthBarGeometry(permille: permille).fill
  }

  public nonisolated static func fill(_ ratio: Permille) -> Double {
    fill(permille: ratio.value)
  }

  public var body: some View {
    let onWash = surface == .wash
    let tickVisible = phase?.tickVisible ?? true
    VStack(spacing: Self.labelGap) {
      if let label, !label.isEmpty {
        Text(label)
          .hType(Self.labelType)
          .foregroundStyle(Color(surface.labelInk))
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .frame(maxWidth: .infinity)
          .opacity(tickVisible ? 1 : 0)
      }
      WorthBarCanvas(
        drawn: phase?.fill ?? geometry.fill, tickVisible: tickVisible, size: size,
        track: PaceBarTick.track(onWash: onWash), halo: PaceBarTick.halo(onWash: onWash))
        .frame(height: size.mark)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.spokenLabel)
    .accessibilityValue(geometry.spoken)
  }
}

struct WorthBarCanvas: View, Animatable {
  /// The money still there.
  nonisolated static let ink = HPalette.textPrimary
  /// The gain past the tick.
  nonisolated static let gain = HPalette.statusSuccessForeground
  /// What is missing before the tick.
  nonisolated static let gap = HPalette.red300
  /// The hatch over the gap when colour alone must not carry it.
  nonisolated static let gapHatch = HPalette.statusErrorForeground

  /// How much of the track is filled, from 0 to 1. Half is level.
  var drawn: Double
  let tickVisible: Bool
  let size: WorthBar.Size
  let track: Color
  let halo: Color
  @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
  @Environment(\.hDifferentiateWithoutColor) private var forcedWithoutColor

  nonisolated var animatableData: Double {
    get { drawn }
    set { drawn = newValue }
  }

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let bar = size.bar
      let radius = size.radius
      let mid = w / 2
      let end = w * min(max(drawn, 0), 1)
      let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
      ZStack(alignment: .leading) {
        shape.fill(track).hContrastEdge(shape).frame(width: w, height: bar)
        ZStack(alignment: .leading) {
          if end < mid {
            Rectangle().fill(Color(Self.gap))
              .overlay {
                if withoutColor || forcedWithoutColor {
                  PatternFill(pattern: .hatch, ink: Color(Self.gapHatch))
                }
              }
              .frame(width: mid - end, height: bar)
              .offset(x: end)
              .opacity(tickVisible ? 1 : 0)
          }
          if end > 0 {
            // The ink ends square where the gain or the gap carries on from it.
            let cut = end > mid || (end < mid && tickVisible)
            UnevenRoundedRectangle(
              topLeadingRadius: radius, bottomLeadingRadius: radius, bottomTrailingRadius: cut ? 0 : radius,
              topTrailingRadius: cut ? 0 : radius, style: .continuous)
              .fill(Color(Self.ink))
              .frame(width: max(bar, min(end, mid)), height: bar)
          }
          if end > mid {
            UnevenRoundedRectangle(
              topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: radius, topTrailingRadius: radius,
              style: .continuous)
              .fill(Color(Self.gain))
              .frame(width: end - mid, height: bar)
              .offset(x: mid)
          }
        }
        .frame(width: w, height: bar, alignment: .leading)
        .clipShape(shape)
        TodayTick(height: size.mark, halo: halo)
          .offset(x: mid - 1)
          .offset(y: tickVisible ? 0 : -HMotion.markerDrop)
          .opacity(tickVisible ? 1 : 0)
      }
      .frame(height: size.mark)
    }
  }
}

/// Dots or a hatch over a fill, so parts can be told apart without colour.
enum FillPattern: Sendable, Hashable {
  case solid, dots, hatch
}

struct PatternFill: View {
  /// White at 70%: light enough to show on the chart colours. It does not show on a pale fill, which
  /// stays plain.
  nonisolated static let lightInk = HPalette.white.withOpacity(0.7)

  let pattern: FillPattern
  var ink: Color = Color(PatternFill.lightInk)

  var body: some View {
    Canvas { context, size in
      // The hatch starts and ends outside the fill, so hold it to the fill's own box.
      context.clip(to: Path(CGRect(origin: .zero, size: size)))
      let shading = GraphicsContext.Shading.color(ink)
      switch pattern {
      case .solid:
        break
      case .dots:
        var y: CGFloat = 2
        while y < size.height {
          var x: CGFloat = 2
          while x < size.width {
            context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: shading)
            x += 4
          }
          y += 4
        }
      case .hatch:
        var path = Path()
        var x = -size.height
        while x < size.width {
          path.move(to: CGPoint(x: x, y: size.height))
          path.addLine(to: CGPoint(x: x + size.height, y: 0))
          x += 4
        }
        context.stroke(path, with: shading, lineWidth: 1.2)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

public extension EnvironmentValues {
  /// Draws the patterns that Differentiate Without Colour asks for, whatever the system setting. For
  /// previews and tests.
  @Entry var hDifferentiateWithoutColor = false
}
