import CoreGraphics
import HasalaModels
import SwiftUI
import Testing

@testable import HasalaDesign

/// A view drawn on white in light mode, for reading its pixels.
@MainActor
private struct Shot {
  let scale: Int
  let width: Int
  let height: Int
  private let bytes: [UInt8]

  init(_ view: some View, scale: Int = 1) throws {
    let renderer = ImageRenderer(content: view.background(Color.white).environment(\.colorScheme, .light))
    renderer.scale = CGFloat(scale)
    let image = try #require(renderer.cgImage)
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    try #require(drawn)
    self.scale = scale
    self.width = width
    self.height = height
    self.bytes = bytes
  }

  /// Width and height in points.
  var size: CGSize { CGSize(width: width / scale, height: height / scale) }

  /// The colour `x` points from the left, on a row of pixels counted from the top.
  func color(x: CGFloat, row: Int) -> HRGBA {
    let column = min(max(Int(x * CGFloat(scale)), 0), width - 1)
    let i = (min(max(row, 0), height - 1) * width + column) * 4
    return HRGBA(bytes[i], bytes[i + 1], bytes[i + 2], 1)
  }

  /// The colour `x` points from the left, half way down.
  func middle(_ x: CGFloat) -> HRGBA { color(x: x, row: height / 2) }

  /// Whether two pictures are the same. The first time the renderer draws a line of text, a few of its
  /// soft-edged pixels come out one level away from every later drawing, so a difference that small is
  /// still the same picture. Anything really drawn or left out is off by far more.
  func sameAs(_ other: Shot) -> Bool {
    guard width == other.width, height == other.height else { return false }
    if bytes == other.bytes { return true }
    return bytes.withUnsafeBufferPointer { mine in
      other.bytes.withUnsafeBufferPointer { theirs in
        for i in 0..<mine.count where abs(Int(mine[i]) - Int(theirs[i])) > 3 { return false }
        return true
      }
    }
  }

  /// Whether any pixel between two x positions is a colour. Every row is searched, or the `rows` given,
  /// counted in pixels from the top.
  func has(_ token: HRGBA, from: CGFloat, to: CGFloat, rows: Range<Int>? = nil) -> Bool {
    let first = min(max(Int(from * CGFloat(scale)), 0), width - 1)
    let last = min(max(Int(to * CGFloat(scale)), first), width - 1)
    for row in (rows ?? 0..<height).clamped(to: 0..<height) {
      for column in first...last {
        let i = (row * width + column) * 4
        if HRGBA(bytes[i], bytes[i + 1], bytes[i + 2], 1).matches(token) { return true }
      }
    }
    return false
  }

  private func pixel(_ row: Int, _ column: Int) -> HRGBA {
    let i = (row * width + column) * 4
    return HRGBA(bytes[i], bytes[i + 1], bytes[i + 2], 1)
  }

  /// The rows of pixels, first to last, with a match between two x positions. Nil when there is none.
  private func rows(from: CGFloat, to: CGFloat, where match: (HRGBA) -> Bool) -> ClosedRange<Int>? {
    let first = min(max(Int(from * CGFloat(scale)), 0), width - 1)
    let last = min(max(Int(to * CGFloat(scale)), first), width - 1)
    var found: ClosedRange<Int>?
    for row in 0..<height where (first...last).contains(where: { match(pixel(row, $0)) }) {
      found = (found?.lowerBound ?? row)...row
    }
    return found
  }

  /// The rows of pixels, first to last, that hold a colour between two x positions.
  func rows(of token: HRGBA, from: CGFloat, to: CGFloat) -> ClosedRange<Int>? {
    rows(from: from, to: to) { $0.matches(token) }
  }

  /// The rows of pixels, first to last, with anything drawn on the white between two x positions.
  func inkRows(from: CGFloat, to: CGFloat) -> ClosedRange<Int>? {
    rows(from: from, to: to) { !$0.isNear(HPalette.white, tolerance: 24) }
  }

  /// The first stretch, at least `points` wide, with none of a colour in it, looking right from `after`.
  /// Both ends are in points.
  func clear(of token: HRGBA, after: CGFloat, atLeast points: CGFloat) -> ClosedRange<CGFloat>? {
    var start: Int?
    for column in Int(after * CGFloat(scale))..<width {
      let taken = (0..<height).contains { pixel($0, column).matches(token) }
      if !taken {
        start = start ?? column
        continue
      }
      if let from = start, column - from >= Int(points * CGFloat(scale)) {
        return CGFloat(from) / CGFloat(scale)...CGFloat(column) / CGFloat(scale)
      }
      start = nil
    }
    guard let from = start, width - from >= Int(points * CGFloat(scale)) else { return nil }
    return CGFloat(from) / CGFloat(scale)...CGFloat(width) / CGFloat(scale)
  }
}

private extension HRGBA {
  /// The same token once drawn. The renderer gives the exact colour; this leaves a little room for colour
  /// management, and stays well under the 15 between the two tracks.
  func matches(_ other: HRGBA) -> Bool { isNear(other, tolerance: 6) }
}

// MARK: - Worth bar

@Suite("Worth bar geometry")
struct WorthBarGeometryTests {
  @Test func theTickSitsAtHalf() {
    #expect(WorthBarGeometry.full == 10_000)
    #expect(WorthBarGeometry.tick * 2 == WorthBarGeometry.full)
    #expect(WorthBarGeometry(permille: 1000).end == WorthBarGeometry.tick)
    #expect(WorthBarGeometry(permille: 1000).fill == 0.5)
  }

  @Test func aGainOf205PermilleFills6025Percent() {
    let bar = WorthBarGeometry(permille: 1205)
    #expect(bar.ink == 5_000)
    #expect(bar.gain == 1_025)
    #expect(bar.gap == 0)
    #expect(bar.end == 6_025)
    #expect(bar.fill == 0.6025)
    #expect(WorthBar.fill(permille: 1205) == 0.6025)
    #expect(WorthBar.fill(Permille(1205)) == 0.6025)
  }

  @Test func aLossOf71PermilleLeavesAGapOf355Percent() {
    let bar = WorthBarGeometry(permille: 929)
    #expect(bar.ink == 4_645)
    #expect(bar.gap == 355)
    #expect(bar.gain == 0)
    #expect(bar.end == 4_645)
    #expect(bar.fill == 0.4645)
    #expect(WorthBar.fill(permille: 929) == 0.4645)
  }

  @Test func levelStopsAtTheTickWithNoGainAndNoGap() {
    let bar = WorthBarGeometry(permille: 1000)
    #expect(bar.ink == WorthBarGeometry.tick)
    #expect(bar.gain == 0)
    #expect(bar.gap == 0)
  }

  @Test func theRatioIsHeldBetweenNothingAndDouble() {
    let full = WorthBarGeometry(permille: 2000)
    #expect(full.end == WorthBarGeometry.full)
    #expect(full.gain == WorthBarGeometry.tick)
    #expect(full.fill == 1)
    for over in [2001, 2500, 20_000, Int.max] {
      #expect(WorthBarGeometry(permille: over) == full)
      #expect(WorthBar.fill(permille: over) == 1)
    }
    let empty = WorthBarGeometry(permille: 0)
    #expect(empty.ink == 0)
    #expect(empty.gap == WorthBarGeometry.tick)
    #expect(empty.end == 0)
    for under in [-1, -1000, Int.min] {
      #expect(WorthBarGeometry(permille: under) == empty)
      #expect(WorthBar.fill(permille: under) == 0)
    }
  }

  @Test func thePartsAlwaysAddUp() {
    var last = -1
    for permille in 0...2000 {
      let bar = WorthBarGeometry(permille: permille)
      #expect(bar.end == permille * 5)
      #expect(bar.ink + bar.gap == WorthBarGeometry.tick)
      #expect(bar.ink + bar.gain == bar.end)
      #expect(bar.gain == 0 || bar.gap == 0)
      #expect((bar.gain > 0) == (permille > 1000))
      #expect((bar.gap > 0) == (permille < 1000))
      #expect(bar.end > last)
      #expect(bar.end <= WorthBarGeometry.full)
      last = bar.end
    }
  }

  @Test(arguments: [
    (1205, "Up 20.5%"), (929, "Down 7.1%"), (1000, "Level"), (1100, "Up 10%"), (1001, "Up 0.1%"),
    (999, "Down 0.1%"), (500, "Down 50%"), (0, "Down 100%"), (-40, "Down 100%"), (1999, "Up 99.9%"),
    (2000, "Up 100% or more"), (2600, "Up 100% or more"),
  ])
  func itSaysTheChange(permille: Int, spoken: String) {
    #expect(WorthBarGeometry(permille: permille).spoken == spoken)
  }
}

@MainActor
@Suite("Worth bar")
struct WorthBarTests {
  static let width: CGFloat = 200
  static let cardTrack = HPalette.paceTrack.over(HPalette.white)
  static let washTrack = HPalette.progressTrackOnHue.over(HPalette.white)

  func bar(_ permille: Int, size: WorthBar.Size = .hero, surface: WorthBar.Surface = .card,
           phase: PaceFillPhase? = nil) -> some View
  {
    WorthBar(permille: permille, size: size, surface: surface, phase: phase).frame(width: Self.width)
  }

  @Test func theHelperReadsRowsFromTheTop() throws {
    let shot = try Shot(VStack(spacing: 0) {
      Color(HPalette.textPrimary).frame(width: 10, height: 4)
      Color.white.frame(width: 10, height: 4)
    })
    #expect(shot.size == CGSize(width: 10, height: 8))
    #expect(shot.color(x: 5, row: 0).matches(HPalette.textPrimary))
    #expect(shot.color(x: 5, row: 7).matches(HPalette.white))
  }

  @Test func theSizesMatchTheDrawings() throws {
    #expect(WorthBar.Size.hero.bar == 8)
    #expect(WorthBar.Size.hero.mark == 16)
    #expect(WorthBar.Size.hero.radius == 4)
    #expect(WorthBar.Size.row.bar == 6)
    #expect(WorthBar.Size.row.mark == 12)
    #expect(WorthBar.Size.row.radius == 3)
    #expect(try Shot(bar(1205)).size == CGSize(width: 200, height: 16))
    #expect(try Shot(bar(1205, size: .row)).size == CGSize(width: 200, height: 12))
  }

  @Test func theBarTakesTheContractTokens() {
    #expect(PaceBarTick.track(onWash: true) == HColor.progressTrackOnHue)
    #expect(PaceBarTick.track(onWash: false) == HColor.paceTrack)
    #expect(PaceBarTick.halo(onWash: true) == HColor.white.opacity(0.85))
    #expect(PaceBarTick.halo(onWash: false) == HColor.surfacePrimary)
    #expect(WorthBarCanvas.ink == HPalette.textPrimary)
    #expect(WorthBarCanvas.gain == HPalette.statusSuccessForeground)
    #expect(WorthBarCanvas.gap == HPalette.red300)
    #expect(WorthBar.Surface.wash.labelInk == HPalette.textOnWashSecondary)
    #expect(WorthBar.Surface.card.labelInk == HPalette.textSecondary)
  }

  @Test func aGainIsInkToTheTickThenGreen() throws {
    let shot = try Shot(bar(1205))
    #expect(shot.middle(50).matches(WorthBarCanvas.ink))
    #expect(shot.middle(96).matches(WorthBarCanvas.ink))
    // The gain runs from the tick, at 100, to 60.25% of the track, at 120.5.
    #expect(shot.middle(104).matches(WorthBarCanvas.gain))
    #expect(shot.middle(118).matches(WorthBarCanvas.gain))
    #expect(shot.middle(124).matches(Self.cardTrack))
    #expect(shot.middle(190).matches(Self.cardTrack))
    #expect(!shot.has(WorthBarCanvas.gap, from: 0, to: 200))
  }

  @Test func aLossLeavesAPaleRedGapBeforeTheTick() throws {
    let shot = try Shot(bar(929))
    // The ink stops at 46.45% of the track, at 92.9, and the gap runs on to the tick.
    #expect(shot.middle(50).matches(WorthBarCanvas.ink))
    #expect(shot.middle(91).matches(WorthBarCanvas.ink))
    #expect(shot.middle(95).matches(WorthBarCanvas.gap))
    #expect(shot.middle(104).matches(Self.cardTrack))
    #expect(!shot.has(WorthBarCanvas.gain, from: 0, to: 200))
  }

  @Test func levelHasNeitherGainNorGap() throws {
    let shot = try Shot(bar(1000))
    #expect(shot.middle(96).matches(WorthBarCanvas.ink))
    #expect(shot.middle(104).matches(Self.cardTrack))
    #expect(!shot.has(WorthBarCanvas.gain, from: 0, to: 200))
    #expect(!shot.has(WorthBarCanvas.gap, from: 0, to: 200))
  }

  @Test func nothingLeftIsAllGapAndAShredOfWorthStillShows() throws {
    let empty = try Shot(bar(0))
    #expect(empty.middle(50).matches(WorthBarCanvas.gap))
    #expect(!empty.has(WorthBarCanvas.ink, from: 0, to: 96))

    // The ink is never narrower than the bar is tall.
    let shred = try Shot(bar(1))
    #expect(shred.middle(3).matches(WorthBarCanvas.ink))
    #expect(shred.middle(6).matches(WorthBarCanvas.ink))
    #expect(shred.middle(12).matches(WorthBarCanvas.gap))
  }

  @Test func doubleOrMoreFillsTheWholeTrack() throws {
    for permille in [2000, 2400] {
      let shot = try Shot(bar(permille))
      #expect(shot.middle(96).matches(WorthBarCanvas.ink))
      #expect(shot.middle(104).matches(WorthBarCanvas.gain))
      #expect(shot.middle(196).matches(WorthBarCanvas.gain))
    }
  }

  @Test func theTickStandsAtTheMiddleOnItsHalo() throws {
    let shot = try Shot(bar(1205))
    // The tick is 2 pt wide and as tall as the mark, so it shows above and below the 8 pt bar.
    for row in [1, shot.height - 2] {
      #expect(shot.color(x: 99, row: row).matches(HPalette.paceMarker))
      #expect(shot.color(x: 100, row: row).matches(HPalette.paceMarker))
      #expect(shot.color(x: 90, row: row).matches(HPalette.white))
      #expect(shot.color(x: 110, row: row).matches(HPalette.white))
    }
    // The halo parts the tick from the ink and from the gain.
    #expect(shot.middle(98).matches(HPalette.surfacePrimary))
    #expect(shot.middle(101).matches(HPalette.surfacePrimary))
  }

  @Test func theTickAndTheGapWaitForTheFill() throws {
    let phase = PaceFillPhase(fill: 0.3, tickVisible: false, verdictVisible: false)
    let shot = try Shot(bar(929, phase: phase))
    #expect(shot.middle(30).matches(WorthBarCanvas.ink))
    #expect(shot.middle(70).matches(Self.cardTrack))
    #expect(shot.middle(99).matches(Self.cardTrack))
    #expect(shot.color(x: 99, row: 1).matches(HPalette.white))
    #expect(!shot.has(WorthBarCanvas.gap, from: 0, to: 200))

    let unstarted = try Shot(bar(1205, phase: PaceFillPhase()))
    #expect(!unstarted.has(WorthBarCanvas.ink, from: 0, to: 200))
    #expect(!unstarted.has(WorthBarCanvas.gain, from: 0, to: 200))

    let settled = try Shot(bar(929, phase: .settled(WorthBar.fill(permille: 929))))
    #expect(settled.middle(95).matches(WorthBarCanvas.gap))
    #expect(settled.color(x: 99, row: 1).matches(HPalette.paceMarker))
  }

  @Test func theHaloFollowsTheSurface() throws {
    // On a card the halo is the card's own white. On a wash it is see-through, so the fill shows faintly.
    #expect(try Shot(bar(1205, surface: .card)).middle(98).matches(HPalette.surfacePrimary))
    let veil = HPalette.white.withOpacity(0.85)
    let wash = try Shot(bar(1205, surface: .wash))
    #expect(wash.middle(98).matches(veil.over(WorthBarCanvas.ink)))
    #expect(wash.middle(101).matches(veil.over(WorthBarCanvas.gain)))
    #expect(!veil.over(WorthBarCanvas.ink).matches(HPalette.surfacePrimary))
  }

  @Test func theInkEndsSquareWhereTheGapCarriesOn() throws {
    // At three pixels to the point the 8 pt bar is rows 12 to 35 of the 16 pt mark.
    let down = try Shot(bar(929), scale: 3)
    for row in [12, 35] {
      // 0.6 pt before the ink stops at 92.9: a round end would have left the corner bare.
      #expect(down.color(x: 92.3, row: row).matches(WorthBarCanvas.ink))
    }
    // While the fill is still growing, with no gap or tick yet, the end is round.
    let growing = try Shot(bar(929, phase: PaceFillPhase(fill: 0.3, tickVisible: false, verdictVisible: false)),
                           scale: 3)
    #expect(growing.color(x: 59.4, row: 24).matches(WorthBarCanvas.ink))
    for row in [12, 35] {
      #expect(growing.color(x: 59.4, row: row).matches(Self.cardTrack))
    }
  }

  @Test func theLabelWaitsForTheTick() throws {
    func labelled(_ phase: PaceFillPhase?) throws -> Shot {
      try Shot(WorthBar(permille: 1205, surface: .card, label: "Put in", phase: phase).frame(width: Self.width),
               scale: 3)
    }
    // The label's letters sit in the top 12 pt, which is 36 rows at three pixels to the point. Only those
    // rows are searched: lower down, the soft edge of the bar's ink can pass for the label's grey.
    let band = 0..<36
    let ink = WorthBar.Surface.card.labelInk
    #expect(try labelled(nil).has(ink, from: 80, to: 120, rows: band))
    #expect(try labelled(.settled(WorthBar.fill(permille: 1205))).has(ink, from: 80, to: 120, rows: band))
    let waiting = try labelled(PaceFillPhase(fill: 0.3, tickVisible: false, verdictVisible: false))
    #expect(!waiting.has(ink, from: 0, to: 200, rows: band))
    // It keeps its room while it waits, so nothing moves when it arrives.
    #expect(try waiting.size == labelled(nil).size)
    // It is centred over the tick, and nowhere else.
    #expect(!(try labelled(nil).has(ink, from: 0, to: 70, rows: band)))
    #expect(!(try labelled(nil).has(ink, from: 130, to: 200, rows: band)))
  }

  private struct Reveal: View {
    let policy: MotionPolicy
    @State private var phase = PaceFillPhase()

    var body: some View {
      WorthBar(permille: 1205, surface: .card, phase: phase)
        .frame(width: WorthBarTests.width)
        .paceFillSequence($phase, target: WorthBar.fill(permille: 1205), policy: policy)
    }
  }

  /// A still picture cannot tell a reveal from a jump, so this does not prove Reduce Motion. It proves the
  /// bar and `paceFillSequence` agree on the target: the reveal ends on the same bar as no reveal at all.
  @Test(arguments: [MotionPolicy(reduceMotion: true), MotionPolicy(settled: true), MotionPolicy()])
  func theRevealEndsOnTheSettledBar(policy: MotionPolicy) throws {
    let shot = try Shot(Reveal(policy: policy))
    #expect(shot.middle(50).matches(WorthBarCanvas.ink))
    #expect(shot.middle(118).matches(WorthBarCanvas.gain))
    #expect(shot.middle(124).matches(Self.cardTrack))
    #expect(shot.color(x: 99, row: 1).matches(HPalette.paceMarker))
  }

  @Test func theTrackFollowsTheSurface() throws {
    #expect(try Shot(bar(1000, surface: .card)).middle(150).matches(Self.cardTrack))
    #expect(try Shot(bar(1000, surface: .wash)).middle(150).matches(Self.washTrack))
    #expect(!Self.cardTrack.matches(Self.washTrack))
  }

  @Test func theRowSizeDrawsTheSameParts() throws {
    let up = try Shot(bar(1388, size: .row))
    #expect(up.middle(50).matches(WorthBarCanvas.ink))
    #expect(up.middle(120).matches(WorthBarCanvas.gain))
    #expect(up.middle(150).matches(Self.cardTrack))
    #expect(up.color(x: 99, row: 0).matches(HPalette.paceMarker))
    let down = try Shot(bar(929, size: .row))
    #expect(down.middle(95).matches(WorthBarCanvas.gap))
  }

  @Test func aLabelSitsAboveTheBarAndTakesItsOwnRoom() throws {
    let plain = try Shot(bar(1205))
    let labelled = try Shot(WorthBar(permille: 1205, surface: .card, label: "Put in").frame(width: Self.width))
    #expect(labelled.size.height >= plain.size.height + WorthBar.labelGap + 12)
    // The bar itself has not moved: it is the last 16 pt.
    let barMiddle = labelled.height - plain.height / 2
    #expect(labelled.color(x: 50, row: barMiddle).matches(WorthBarCanvas.ink))
    #expect(labelled.color(x: 110, row: barMiddle).matches(WorthBarCanvas.gain))
    // An empty label is no label.
    let empty = try Shot(WorthBar(permille: 1205, surface: .card, label: "").frame(width: Self.width))
    #expect(empty.size == plain.size)
  }

  @Test func theBarMirrorsRightToLeft() throws {
    let shot = try Shot(bar(1205).environment(\.layoutDirection, .rightToLeft))
    #expect(shot.middle(150).matches(WorthBarCanvas.ink))
    #expect(shot.middle(90).matches(WorthBarCanvas.gain))
    #expect(shot.middle(40).matches(Self.cardTrack))
  }

  @Test func theTrackDrawsAnEdgeUnderIncreaseContrast() throws {
    func track(_ increased: Bool) throws -> Shot {
      try Shot(bar(1000).environment(\.hIncreasedContrast, increased), scale: 3)
    }
    #expect(!(try track(false).has(HPalette.borderControl, from: 140, to: 160)))
    #expect(try track(true).has(HPalette.borderControl, from: 140, to: 160))
  }

  @Test func theGapIsHatchedWhenColourMustNotCarryIt() throws {
    func gap(_ withoutColour: Bool) throws -> Shot {
      try Shot(bar(700).environment(\.hDifferentiateWithoutColor, withoutColour), scale: 3)
    }
    // The gap runs from 70 to the tick at 100.
    #expect(!(try gap(false).has(WorthBarCanvas.gapHatch, from: 74, to: 94)))
    let hatched = try gap(true)
    #expect(hatched.has(WorthBarCanvas.gapHatch, from: 74, to: 94))
    #expect(hatched.has(WorthBarCanvas.gap, from: 74, to: 94))
    // The hatch stays inside the gap.
    #expect(!hatched.has(WorthBarCanvas.gapHatch, from: 104, to: 200))
  }

  @Test func bothWaysInBuildTheSameBar() {
    #expect(WorthBar(Permille(1205)).geometry == WorthBar(permille: 1205).geometry)
    #expect(WorthBar(Permille(2600)).geometry == WorthBar(permille: 2000).geometry)
    #expect(WorthBar.spokenLabel == "Worth against what you put in")
    #expect(WorthBar.labelType.size == HFontSize.caption1)
    #expect(WorthBar.labelType.leading == 14)
  }
}

// MARK: - Holding rows

@MainActor
@Suite("Holding rows and change chips")
struct HoldingPartsTests {
  func row(chip: ChangeChip? = ChangeChip("38.8%", tone: .up), bar: Int? = 1388, hidden: Bool = false,
           spoken: String? = nil) -> HoldingRow
  {
    HoldingRow(plate: "N", hue: .sky, name: "Nvidia", detail: "45 shares · NASDAQ", worth: "27,764.10", chip: chip,
               barPermille: bar, hidden: hidden, spoken: spoken)
  }

  @Test func theChipShowsAnArrowAndSaysAWord() {
    let up = ChangeChip("38.8%", tone: .up)
    #expect(up.shown == "\u{2191} 38.8%")
    #expect(up.spoken == "Up 38.8%")
    let down = ChangeChip("7.1%", tone: .down)
    #expect(down.shown == "\u{2193} 7.1%")
    #expect(down.spoken == "Down 7.1%")
    let level = ChangeChip("At cost", tone: .neutral)
    #expect(level.shown == "At cost")
    #expect(level.spoken == "At cost")
  }

  @Test func theChipTakesTheContractTokens() {
    #expect(ChangeChip.Tone.up.ink == HPalette.statusSuccessForeground)
    #expect(ChangeChip.Tone.up.surface == HPalette.statusSuccessSurface)
    #expect(ChangeChip.Tone.down.ink == HPalette.statusErrorForeground)
    #expect(ChangeChip.Tone.down.surface == HPalette.statusErrorSurface)
    #expect(ChangeChip.Tone.neutral.ink == HPalette.textSecondary)
    #expect(ChangeChip.Tone.neutral.surface == HPalette.surfaceSecondary)
    #expect(ChangeChip.figure.size == 12)
    #expect(ChangeChip.figure.leading == 16)
  }

  @Test func theChipIs22PointsTallAndDrawnInItsInk() throws {
    let up = try Shot(ChangeChip("38.8%", tone: .up), scale: 3)
    #expect(up.size.height == 22)
    #expect(up.has(HPalette.statusSuccessForeground, from: 0, to: up.size.width))
    #expect(!up.has(HPalette.statusErrorForeground, from: 0, to: up.size.width))
    #expect(up.middle(4).matches(HPalette.statusSuccessSurface))

    let down = try Shot(ChangeChip("7.1%", tone: .down), scale: 3)
    #expect(down.size.height == 22)
    #expect(down.has(HPalette.statusErrorForeground, from: 0, to: down.size.width))
    #expect(!down.has(HPalette.statusSuccessForeground, from: 0, to: down.size.width))

    let level = try Shot(ChangeChip("At cost", tone: .neutral), scale: 3)
    #expect(level.size.height == 22)
    #expect(level.middle(4).matches(HPalette.surfaceSecondary))
  }

  @Test func thePlateStepsItsLettersDown() throws {
    #expect(HoldingPlate.points(letters: 1) == 17)
    #expect(HoldingPlate.points(letters: 2) == 12)
    #expect(HoldingPlate.points(letters: 3) == 12)
    #expect(HoldingPlate.points(letters: 4) == 11)
    #expect(try Shot(HoldingPlate("N", hue: .sky)).size == CGSize(width: 40, height: 40))
    #expect(try Shot(HoldingPlate("ABCD", hue: .other)).size == CGSize(width: 40, height: 40))
  }

  @Test func theRowSaysItsNameThenItsWorthAndChange() {
    #expect(row().spokenLabel == "Nvidia, 45 shares, NASDAQ")
    #expect(row().spokenValue == "27,764.10, Up 38.8%")
    #expect(row(chip: ChangeChip("7.1%", tone: .down)).spokenValue == "27,764.10, Down 7.1%")
    #expect(row(chip: ChangeChip("At cost", tone: .neutral), bar: nil).spokenValue == "27,764.10, At cost")
    #expect(row(chip: nil, bar: nil).spokenValue == "27,764.10")
  }

  @Test func aHiddenRowSaysTheAmountIsHiddenAndKeepsTheChange() {
    #expect(row(hidden: true).spokenLabel == "Nvidia, 45 shares, NASDAQ")
    #expect(row(hidden: true).spokenValue == "Amount hidden, Up 38.8%")
    #expect(!row(hidden: true).spokenValue.contains("27,764"))
  }

  @Test func aHiddenRowDrawsNothingOfItsWorth() throws {
    func shot(_ worth: String, hidden: Bool) throws -> Shot {
      try Shot(HoldingRow(plate: "N", hue: .sky, name: "Nvidia", detail: "45 shares · NASDAQ", worth: worth,
                          chip: ChangeChip("38.8%", tone: .up), barPermille: 1388, hidden: hidden)
        .frame(width: 362), scale: 2)
    }
    // Shown, two worths make two pictures. Hidden, they make the same one.
    #expect(!(try shot("27,764.10", hidden: false).sameAs(shot("9.99", hidden: false))))
    #expect(try shot("27,764.10", hidden: true).sameAs(shot("9.99", hidden: true)))
    #expect(!(try shot("27,764.10", hidden: true).sameAs(shot("27,764.10", hidden: false))))
    // The change and the bar are not amounts: they stay.
    #expect(try shot("27,764.10", hidden: true).has(WorthBarCanvas.gain, from: 215, to: 255))
    #expect(try shot("27,764.10", hidden: true).has(HPalette.statusSuccessSurface, from: 290, to: 340))
  }

  @Test func aRowWithNoWorthDrawsNoDots() throws {
    func choice(_ hidden: Bool) throws -> Shot {
      try Shot(HoldingRow(plate: "\u{2192}", hue: .other, name: "It converted to shares",
                          detail: "After a priced round", worth: "", hidden: hidden).frame(width: 362), scale: 2)
    }
    #expect(try choice(true).sameAs(choice(false)))
  }

  @Test(arguments: [DynamicTypeSize.large, .accessibility3])
  func everythingTheRowIsGivenIsDrawn(size: DynamicTypeSize) throws {
    func shot(plate: String = "N", hue: Hue = .sky, name: String = "Nvidia", detail: String = "45 shares · NASDAQ",
              worth: String = "27,764.10", chip: String? = "38.8%", bar: Int? = 1388, hidden: Bool = false)
      throws -> Shot
    {
      try Shot(HoldingRow(plate: plate, hue: hue, name: name, detail: detail, worth: worth,
                          chip: chip.map { ChangeChip($0, tone: .up) }, barPermille: bar, hidden: hidden)
        .frame(width: 362).environment(\.dynamicTypeSize, size), scale: 2)
    }
    // The same row draws the same picture, so a picture that changes with a value shows the value is drawn.
    let base = try shot()
    #expect(try base.sameAs(shot()))
    #expect(!(try base.sameAs(shot(plate: "S"))))
    #expect(!(try base.sameAs(shot(hue: .sand))))
    #expect(!(try base.sameAs(shot(name: "Salik"))))
    #expect(!(try base.sameAs(shot(detail: "2,500 shares · DFM"))))
    #expect(!(try base.sameAs(shot(detail: ""))))
    #expect(!(try base.sameAs(shot(worth: "14,050.00"))))
    #expect(!(try base.sameAs(shot(worth: ""))))
    #expect(!(try base.sameAs(shot(chip: "7.1%"))))
    #expect(!(try base.sameAs(shot(chip: nil))))
    #expect(!(try base.sameAs(shot(bar: 929))))
    #expect(!(try base.sameAs(shot(bar: nil))))
    // Hidden, dots stand where the worth was, and everything else is as it was.
    #expect(!(try shot(hidden: true).sameAs(shot(worth: "", hidden: true))))
    #expect(!(try shot(hidden: true).sameAs(shot(chip: "7.1%", hidden: true))))
    #expect(!(try shot(hidden: true).sameAs(shot(bar: 929, hidden: true))))
    #expect(!(try shot(hidden: true).sameAs(shot(detail: "2,500 shares · DFM", hidden: true))))
  }

  @Test func thePlateDrawsItsLettersOnItsHue() throws {
    func plate(_ text: String, _ hue: Hue) throws -> Shot { try Shot(HoldingPlate(text, hue: hue), scale: 3) }
    #expect(try plate("N", .sky).sameAs(plate("N", .sky)))
    #expect(!(try plate("N", .sky).sameAs(plate("S", .sky))))
    #expect(!(try plate("N", .sky).sameAs(plate("N", .sand))))
    #expect(!(try plate("ABCD", .mint).sameAs(plate("ABC", .mint))))
    // Four letters are scaled to fit: nothing is drawn in the 3 pt at either side.
    let wide = try plate("WWWW", .other)
    let bare = try plate("", .other)
    #expect(!wide.sameAs(bare))
    for x in [CGFloat(1), 2, 38, 39] {
      #expect(wide.middle(x).isNear(bare.middle(x), tolerance: 3), "x \(x)")
    }
  }

  @Test func theCallerCanSayTheWholeRow() {
    let said = "Nvidia, 45 shares, NASDAQ, 27,764 dirhams and 10 fils, up 38.8 percent"
    #expect(row(spoken: said).spokenLabel == said)
    #expect(row(spoken: said).spokenValue == "")
  }

  @Test func aRowWithNoWorthSaysNone() {
    let choice = HoldingRow(plate: "\u{2192}", hue: .other, name: "It converted to shares",
                            detail: "After a priced round", worth: "", hidden: true)
    #expect(choice.spokenLabel == "It converted to shares, After a priced round")
    #expect(choice.spokenValue == "")
  }

  @Test func theRowIsAtLeast68PointsTallAndTheBarAddsItsLane() throws {
    let width: CGFloat = 362
    let bare = try Shot(HoldingRow(plate: "N", hue: .sky, name: "Nvidia", detail: "", worth: "").frame(width: width))
    #expect(bare.size == CGSize(width: width, height: HoldingRow.minHeight))
    let plain = try Shot(row(bar: nil).frame(width: width))
    let barred = try Shot(row().frame(width: width))
    #expect(plain.size.height >= HoldingRow.minHeight)
    // 2 pt between the lines, 6 pt above the bar and its 12 pt mark.
    #expect(barred.size.height == plain.size.height + 20)
    // A chip does not make the facts line taller.
    let chipless = try Shot(row(chip: nil, bar: nil).frame(width: width))
    #expect(chipless.size.height == plain.size.height)
  }

  @Test func aNameOnItsOwnSitsBesideTheMiddleOfThePlate() throws {
    // The plate covers 16 to 56 across. The text starts at 68, and the worth, when there is one, ends the row.
    func shot(_ row: HoldingRow) throws -> (shot: Shot, name: CGFloat) {
      let shot = try Shot(row.frame(width: 362), scale: 2)
      let rows = try #require(shot.rows(of: HPalette.listRowTitle, from: 68, to: 200))
      return (shot, CGFloat(rows.lowerBound + rows.upperBound + 1) / 4)
    }
    let alone = try shot(HoldingRow(plate: "N", hue: .sky, name: "Nvidia", detail: "", worth: ""))
    #expect(abs(alone.name - alone.shot.size.height / 2) <= 2)
    let priced = try shot(HoldingRow(plate: "N", hue: .sky, name: "Nvidia", detail: "", worth: "27,764.10"))
    #expect(abs(priced.name - priced.shot.size.height / 2) <= 2)

    // With a line of facts under it, the name and the plate both start at the top, 12 pt down.
    let full = try shot(row(chip: nil, bar: nil))
    #expect(full.name < full.shot.size.height / 2 - 6)
    #expect(!full.shot.color(x: 36, row: 26).matches(HPalette.white))
    #expect(full.shot.color(x: 36, row: 22).matches(HPalette.white))
    let barred = try shot(row())
    #expect(!barred.shot.color(x: 36, row: 26).matches(HPalette.white))
    #expect(barred.shot.color(x: 36, row: 22).matches(HPalette.white))
  }

  @Test func theRowDrawsItsBarUnderTheText() throws {
    let width: CGFloat = 362
    // The text column starts after the 16 pt inset, the 40 pt plate and the 12 pt gap, so the bar runs
    // from 68 to 346 with its tick at 207. The chip, in the same green, sits past 280.
    let shot = try Shot(row().frame(width: width), scale: 2)
    #expect(shot.has(WorthBarCanvas.gain, from: 215, to: 255))
    #expect(shot.has(WorthBarCanvas.ink, from: 80, to: 200))
    #expect(!shot.has(WorthBarCanvas.gain, from: 0, to: 68))
    let plain = try Shot(row(bar: nil).frame(width: width), scale: 2)
    #expect(!plain.has(WorthBarCanvas.gain, from: 215, to: 255))
    let down = try Shot(row(chip: ChangeChip("7.1%", tone: .down), bar: 929).frame(width: width), scale: 2)
    #expect(down.has(WorthBarCanvas.gap, from: 190, to: 204))
  }

  @Test func theRowStacksAtAccessibilitySizes() throws {
    let width: CGFloat = 362
    let usual = try Shot(row().frame(width: width))
    let large = try Shot(row().frame(width: width).environment(\.dynamicTypeSize, .accessibility3))
    #expect(large.size.height > usual.size.height + 40)
    // Stacked, the bar runs the whole width of the row, so its tick moves from 207 to 181.
    #expect(large.has(WorthBarCanvas.gain, from: 185, to: 200))
    #expect(!usual.has(WorthBarCanvas.gain, from: 185, to: 200))
  }
}

// MARK: - Split bar

@Suite("Split bar layout")
struct SplitBarLayoutTests {
  /// Maya's split by type, in fils: US, UAE, startups, private companies, cash.
  static let byType: [Int64] = [7_483_086, 4_371_000, 3_672_500, 3_305_250, 108_664]

  @Test func theMeasuresMatchTheDrawing() {
    #expect(SplitBarLayout.height == 12)
    #expect(SplitBarLayout.gap == 2)
    #expect(SplitBarLayout.minimum == 4)
  }

  @Test func theSharesAddUpToOneWhole() {
    let shares = SplitBarLayout.shares(Self.byType)
    #expect(shares.reduce(0, +) == SplitBarLayout.whole)
    #expect(shares == [395_083, 230_776, 193_896, 174_507, 5_738])
    #expect(SplitBarLayout.shares([1, 1, 1]) == [333_333, 333_333, 333_334])
    #expect(SplitBarLayout.shares([5]) == [1_000_000])
    #expect(SplitBarLayout.shares([]) == [])
  }

  @Test func theSharesDoNotOverflowOrGoBelowNought() {
    let huge = SplitBarLayout.shares([Int64.max, Int64.max, Int64.max, Int64.max])
    #expect(huge == [250_000, 250_000, 250_000, 250_000])
    #expect(SplitBarLayout.shares([Int64.max, 1]) == [999_999, 1])
    #expect(SplitBarLayout.shares([0, 0]) == [0, 0])
    #expect(SplitBarLayout.shares([-5, 5]) == [0, 1_000_000])
    #expect(SplitBarLayout.shares([Int64.min, 3, 1]) == [0, 750_000, 250_000])
  }

  @Test func theSegmentsFillTheBarWithGapsBetween() {
    let widths = SplitBarLayout.widths([1, 1], in: 200)
    #expect(widths == [99, 99])
    let three = SplitBarLayout.widths([2, 1, 1], in: 204)
    #expect(three == [100, 50, 50])
    #expect(SplitBarLayout.widths([7], in: 300) == [300])
    #expect(SplitBarLayout.widths([], in: 300) == [])
  }

  @Test func aSmallPartStillShows() {
    let width: CGFloat = 330
    let widths = SplitBarLayout.widths(Self.byType, in: width)
    #expect(widths.count == 5)
    // Cash is 0.57% of the whole, which would be under 2 pt.
    #expect(widths[4] == SplitBarLayout.minimum)
    #expect(widths.allSatisfy { $0 >= SplitBarLayout.minimum })
    let total = widths.reduce(0, +) + SplitBarLayout.gap * 4
    #expect(abs(total - width) < 0.001)
    // The others give up the room in proportion, so their order holds.
    #expect(widths[0] > widths[1] && widths[1] > widths[2] && widths[2] > widths[3])
    let room = width - SplitBarLayout.gap * 4 - SplitBarLayout.minimum
    let shares = SplitBarLayout.shares(Self.byType)
    let expected = room * CGFloat(shares[0]) / CGFloat(shares[0] + shares[1] + shares[2] + shares[3])
    #expect(abs(widths[0] - expected) < 0.001)
  }

  @Test func severalSmallPartsEachKeepTheMinimum() {
    let widths = SplitBarLayout.widths([1_000, 1, 1, 1], in: 106)
    #expect(widths == [88, 4, 4, 4])
  }

  @Test func withNoRoomTheSegmentsShareWhatThereIs() {
    let crowded = SplitBarLayout.widths([9, 1, 1, 1, 1, 1], in: 22)
    #expect(crowded == [2, 2, 2, 2, 2, 2])
    #expect(SplitBarLayout.widths([1, 1, 1], in: 2) == [0, 0, 0])
    #expect(SplitBarLayout.widths([0, 0], in: 102) == [50, 50])
  }
}

@MainActor
@Suite("Split bar and legend")
struct SplitPartsTests {
  typealias Kind = SplitBar.Kind

  func bar(_ kinds: [Kind], weights: [Int64]? = nil) -> some View {
    let segments = kinds.enumerated().map { index, kind in
      SplitBar.Segment(id: "\(index)", weight: weights?[index] ?? 1, kind: kind)
    }
    return SplitBar(segments).frame(width: 200)
  }

  @Test func theKindsTakeTheContractTokens() {
    #expect(Kind.usShares.fill == HPalette.chartIn)
    #expect(Kind.uaeShares.fill == HPalette.chartNeeds)
    #expect(Kind.startups.fill == HPalette.huePeachEnd)
    #expect(Kind.privateCompanies.fill == HPalette.chartWants)
    #expect(Kind.other.fill == HPalette.neutral400)
    #expect(Kind.cash.fill == HPalette.neutral300)
    #expect(Kind.market.fill == HPalette.textPrimary)
    #expect(Kind.you.fill == HPalette.neutral400)
    // Not in the contract: other shares need a colour of their own next to "Other".
    #expect(Kind.otherShares.fill == HPalette.chartSavings)
    #expect(Kind.usShares.color == HColor.chartIn)
    #expect(Set(Kind.types.map(\.fill)).count == Kind.types.count)
  }

  @Test func placesTakeTheColoursThenTheGreys() {
    #expect(Kind.colours == 5)
    for (index, kind) in Kind.types.enumerated() {
      #expect(Kind.place(index).fill == kind.fill)
      #expect(Kind.place(index).pattern == kind.pattern)
    }
    // Past the five colours the long tail takes the two greys in turn: no colour comes round again.
    for number in 5..<40 {
      let grey = number % 2 == 1 ? Kind.other : Kind.cash
      #expect(Kind.place(number).fill == grey.fill, "place \(number)")
      #expect(Kind.place(number).pattern == grey.pattern, "place \(number)")
    }
    // Neighbours never share a colour or a pattern, however many places there are.
    for number in 0..<40 {
      #expect(Kind.place(number).fill != Kind.place(number + 1).fill, "place \(number)")
      #expect(Kind.place(number).pattern != Kind.place(number + 1).pattern, "place \(number)")
    }
    // A number below nought, or a very large one, still lands on one of them.
    #expect(Kind.place(-1).fill == Kind.usShares.fill)
    #expect(Kind.place(Int.min).fill == Kind.usShares.fill)
    #expect([Kind.other.fill, Kind.cash.fill].contains(Kind.place(Int.max).fill))
  }

  @Test func neighboursNeverShareAPattern() {
    for (a, b) in zip(Kind.types, Kind.types.dropFirst()) {
      #expect(a.pattern != b.pattern, "\(a) and \(b)")
    }
    #expect(Kind.market.pattern != Kind.you.pattern)
  }

  @Test func theBarHasRoundEnds() throws {
    let shot = try Shot(bar([.usShares, .uaeShares]), scale: 3)
    for row in [0, shot.height - 1] {
      #expect(shot.color(x: 0.2, row: row).matches(HPalette.white))
      #expect(shot.color(x: 199.8, row: row).matches(HPalette.white))
      #expect(shot.color(x: 20, row: row).matches(HPalette.chartIn))
      #expect(shot.color(x: 180, row: row).matches(HPalette.chartNeeds))
    }
    #expect(shot.middle(0.5).matches(HPalette.chartIn))
    #expect(shot.middle(199.5).matches(HPalette.chartNeeds))
  }

  @Test func theBarIs12PointsTallAndSharesItsWidth() throws {
    let shot = try Shot(bar([.usShares, .uaeShares]))
    #expect(shot.size == CGSize(width: 200, height: 12))
    #expect(shot.middle(50).matches(HPalette.chartIn))
    #expect(shot.middle(96).matches(HPalette.chartIn))
    // 2 pt of the card shows between the segments.
    #expect(shot.middle(99.5).matches(HPalette.white))
    #expect(shot.middle(104).matches(HPalette.chartNeeds))
    #expect(shot.middle(150).matches(HPalette.chartNeeds))
  }

  @Test func theBarFollowsTheWeights() throws {
    // 148.5 pt and 49.5 pt, with the gap from 148.5 to 150.5.
    let shot = try Shot(bar([.privateCompanies, .startups], weights: [3, 1]))
    #expect(shot.middle(140).matches(HPalette.chartWants))
    #expect(shot.middle(156).matches(HPalette.huePeachEnd))
    #expect(shot.middle(190).matches(HPalette.huePeachEnd))
  }

  @Test func partsWithNoWeightAreLeftOut() throws {
    // Not even the 4 pt a small part gets: the one part with any weight has the whole bar.
    let shot = try Shot(bar([.usShares, .uaeShares, .cash], weights: [0, 5, -2]))
    for x: CGFloat in [2, 10, 100, 190, 197] {
      #expect(shot.middle(x).matches(HPalette.chartNeeds))
    }
  }

  @Test func anEmptySplitIsAnEmptyTrack() throws {
    let track = HPalette.paceTrack.over(HPalette.white)
    #expect(try Shot(bar([])).middle(100).matches(track))
    #expect(try Shot(bar([.usShares], weights: [0])).middle(100).matches(track))
    #expect(try Shot(bar([])).size == CGSize(width: 200, height: 12))
  }

  @Test func theBarMirrorsRightToLeft() throws {
    let shot = try Shot(bar([.usShares, .uaeShares]).environment(\.layoutDirection, .rightToLeft))
    #expect(shot.middle(50).matches(HPalette.chartNeeds))
    #expect(shot.middle(150).matches(HPalette.chartIn))
  }

  @Test func patternsTellThePartsApartWithoutColour() throws {
    func split(_ withoutColour: Bool) throws -> Shot {
      try Shot(bar([.usShares, .uaeShares]).environment(\.hDifferentiateWithoutColor, withoutColour), scale: 3)
    }
    // Looked for clear of the round ends, where the edge of the bar blends into the white behind it.
    let hatch = PatternFill.lightInk.over(HPalette.chartNeeds)
    let plain = try split(false)
    #expect(!plain.has(hatch, from: 104, to: 188))
    let patterned = try split(true)
    #expect(patterned.has(hatch, from: 104, to: 188))
    #expect(patterned.has(HPalette.chartNeeds, from: 104, to: 188))
    // US shares stay plain, and the hatch next door stays out of them.
    #expect(!patterned.has(PatternFill.lightInk.over(HPalette.chartIn), from: 12, to: 96))
    #expect(!patterned.has(hatch, from: 12, to: 96))
  }

  @Test func theBarDrawsAnEdgeUnderIncreaseContrast() throws {
    // Cash and startups are pale: on a white card only the edge marks where they end.
    for kind in [Kind.cash, .startups] {
      func split(_ increased: Bool) throws -> Shot {
        try Shot(bar([kind]).environment(\.hIncreasedContrast, increased), scale: 3)
      }
      #expect(!(try split(false).has(HPalette.borderControl, from: 90, to: 110)))
      #expect(try split(true).has(HPalette.borderControl, from: 90, to: 110))
    }
  }

  func legend(note: String = "3", hidden: Bool = false, spoken: String? = nil) -> SplitLegendRow {
    SplitLegendRow(kind: .usShares, name: "US shares", note: note, value: "74,830.86", share: "40%", hidden: hidden,
                   spoken: spoken)
  }

  @Test func theLegendRowSaysItsNameThenItsAmountAndShare() {
    #expect(legend().spokenLabel == "US shares, 3")
    #expect(legend().spokenValue == "74,830.86, 40%")
    #expect(legend(note: "").spokenLabel == "US shares")
    #expect(legend(hidden: true).spokenValue == "Amount hidden, 40%")
    #expect(legend(hidden: true).spokenLabel == "US shares, 3")
    let said = "US shares, 3 holdings, 74,830 dirhams and 86 fils, 40 percent"
    #expect(legend(spoken: said).spokenLabel == said)
    #expect(legend(spoken: said).spokenValue == "")
  }

  @Test func theLegendRowIsATapTargetWithItsDotInTheKindsColour() throws {
    let shot = try Shot(legend().frame(width: 330), scale: 2)
    #expect(shot.size == CGSize(width: 330, height: HSpacing.targetMinimum))
    #expect(shot.middle(5).matches(HPalette.chartIn))
    #expect(shot.has(HPalette.textPrimary, from: 20, to: 120))
    let cash = SplitLegendRow(kind: .cash, name: "Cash", value: "1,086.64", share: "1%")
    #expect(try Shot(cash.frame(width: 330), scale: 2).middle(5).matches(HPalette.neutral300))
  }

  @Test func aHiddenLegendRowDrawsNothingOfItsAmount() throws {
    func shot(_ value: String, hidden: Bool) throws -> Shot {
      try Shot(SplitLegendRow(kind: .usShares, name: "US shares", note: "3", value: value, share: "40%",
                              hidden: hidden).frame(width: 330), scale: 2)
    }
    #expect(!(try shot("74,830.86", hidden: false).sameAs(shot("1.00", hidden: false))))
    #expect(try shot("74,830.86", hidden: true).sameAs(shot("1.00", hidden: true)))
    #expect(!(try shot("74,830.86", hidden: true).sameAs(shot("74,830.86", hidden: false))))
  }

  @Test func aLongLegendNameWrapsAndItsCountStaysWhole() throws {
    func shot(_ name: String) throws -> Shot {
      try Shot(SplitLegendRow(kind: .place(1), name: name, note: "12", value: "1,243,710.00", share: "23%")
        .frame(width: 330), scale: 2)
    }
    let long = try shot("A place with a long name that has to wrap more than once")
    // Two lines at the usual sizes, however long the name, with 6 pt above and below so the rows keep apart.
    let twoLines = try Shot(Text(verbatim: "One\ntwo").hType(.subheadline.weight(.semibold))).size.height
    #expect(long.size.height == twoLines + 12)
    #expect(long.size.height > HSpacing.targetMinimum)
    #expect(try shot("Held by you").size.height == HSpacing.targetMinimum)

    // Between the name and the amount the count is the only thing drawn: on one line, not a digit a line.
    for picture in [long, try shot("Held by you")] {
      let between = try #require(picture.clear(of: HPalette.textPrimary, after: 20, atLeast: 12))
      let rows = try #require(picture.inkRows(from: between.lowerBound + 3, to: between.upperBound - 3))
      #expect(rows.count >= 6 * picture.scale)
      #expect(rows.count <= 14 * picture.scale)
    }
  }

  @Test(arguments: [DynamicTypeSize.large, .accessibility3])
  func everythingTheLegendRowIsGivenIsDrawn(size: DynamicTypeSize) throws {
    func shot(kind: SplitBar.Kind = .usShares, name: String = "US shares", note: String = "3",
              value: String = "74,830.86", share: String = "40%", hidden: Bool = false) throws -> Shot
    {
      try Shot(SplitLegendRow(kind: kind, name: name, note: note, value: value, share: share, hidden: hidden)
        .frame(width: 330).environment(\.dynamicTypeSize, size), scale: 2)
    }
    let base = try shot()
    #expect(try base.sameAs(shot()))
    #expect(!(try base.sameAs(shot(kind: .uaeShares))))
    #expect(!(try base.sameAs(shot(name: "UAE shares"))))
    #expect(!(try base.sameAs(shot(note: "4"))))
    #expect(!(try base.sameAs(shot(note: ""))))
    #expect(!(try base.sameAs(shot(value: "43,710.00"))))
    #expect(!(try base.sameAs(shot(value: ""))))
    #expect(!(try base.sameAs(shot(share: "23%"))))
    #expect(!(try base.sameAs(shot(share: ""))))
    // Hidden, dots stand where the amount was. The share is not an amount: it still shows.
    #expect(!(try shot(hidden: true).sameAs(shot(value: "", hidden: true))))
    #expect(!(try shot(hidden: true).sameAs(shot(share: "23%", hidden: true))))
    #expect(!(try shot(hidden: true).sameAs(shot(note: "4", hidden: true))))
  }

  @Test func theLegendRowStacksAtAccessibilitySizes() throws {
    let usual = try Shot(legend().frame(width: 330))
    let large = try Shot(legend().frame(width: 330).environment(\.dynamicTypeSize, .accessibility3))
    #expect(large.size.height > usual.size.height)
  }

  @Test func theBarSpeaksOnlyWhenItStandsAlone() {
    #expect(SplitBar.spokenLabel == "Split")
    #expect(SplitBar([]).spoken == nil)
    #expect(SplitBar([], spoken: "US shares 40 percent").spoken == "US shares 40 percent")
  }
}

// MARK: - Contrast

@Suite("Investment part contrast")
struct InvestmentContrastTests {
  typealias Pair = ContrastTests.Pair

  static let card = HPalette.surfacePrimary
  /// The washes the investments page can wear: sky when up or level, sand when down.
  static let washes: [(String, HRGBA)] = [("up", HWash.onTrack), ("down", HWash.overPace)].flatMap { name, wash in
    wash.stops.map { stop in
      ("the \(name) wash at \(Int(stop.location * 100))%", stop.color.over(HPalette.surfaceSecondary))
    }
  }

  static let text: [Pair] = {
    var p: [Pair] = []
    for tone in ChangeChip.Tone.allCases {
      p.append(Pair(name: "\(tone) chip on its surface", text: tone.ink, background: tone.surface))
    }
    p.append(Pair(name: "tick label on a card", text: WorthBar.Surface.card.labelInk, background: card))
    for (name, wash) in washes {
      p.append(Pair(name: "tick label on \(name)", text: WorthBar.Surface.wash.labelInk, background: wash))
    }
    p.append(Pair(name: "holding name on a card", text: HPalette.listRowTitle, background: card))
    p.append(Pair(name: "holding facts on a card", text: HPalette.listRowSupporting, background: card))
    p.append(Pair(name: "holding worth on a card", text: HPalette.moneyOut, background: card))
    p.append(Pair(name: "legend name and amount on a card", text: HPalette.textPrimary, background: card))
    p.append(Pair(name: "legend note and share on a card", text: HPalette.textSecondary, background: card))
    for hue in [Hue.sky, .sand, .peach, .lilac, .mint, .other] {
      p.append(Pair(name: "\(hue) plate letters on its start", text: hue.tokens.ink, background: hue.tokens.start))
      p.append(Pair(name: "\(hue) plate letters on its end", text: hue.tokens.ink, background: hue.tokens.end))
    }
    return p
  }()

  @Test(arguments: text)
  func textIsReadable(_ pair: Pair) {
    let ratio = pair.text.over(pair.background).contrast(with: pair.background)
    #expect(ratio >= 4.5, "\(pair.name): \(String(format: "%.2f", ratio)):1")
  }

  /// The split fills that are too pale to stand out from a white card on their own.
  static let pale: [SplitBar.Kind] = [.startups, .cash]

  static let parts: [Pair] = {
    var p: [Pair] = []
    let cardTrack = HPalette.paceTrack.over(card)
    p.append(Pair(name: "ink on the card track", text: WorthBarCanvas.ink, background: cardTrack))
    p.append(Pair(name: "gain on the card track", text: WorthBarCanvas.gain, background: cardTrack))
    for (name, wash) in washes {
      let track = HPalette.progressTrackOnHue.over(wash)
      p.append(Pair(name: "ink on the track on \(name)", text: WorthBarCanvas.ink, background: track))
      p.append(Pair(name: "gain on the track on \(name)", text: WorthBarCanvas.gain, background: track))
      p.append(Pair(name: "gain on \(name)", text: WorthBarCanvas.gain, background: wash))
    }
    // The gap is pale on purpose. What bounds it is the ink before it and the tick after it.
    p.append(Pair(name: "the gap next to the ink", text: WorthBarCanvas.gap, background: WorthBarCanvas.ink))
    p.append(Pair(name: "the tick next to the gap", text: HPalette.paceMarker, background: WorthBarCanvas.gap))
    p.append(Pair(name: "the hatch on the gap", text: WorthBarCanvas.gapHatch, background: WorthBarCanvas.gap))
    p.append(Pair(name: "the tick on its halo on a card", text: HPalette.paceMarker, background: card))
    let halo = HPalette.white.withOpacity(0.85)
    for (name, fill) in [("ink", WorthBarCanvas.ink), ("gain", WorthBarCanvas.gain), ("gap", WorthBarCanvas.gap)] {
      p.append(Pair(name: "the tick on its halo over the \(name)", text: HPalette.paceMarker,
                    background: halo.over(fill)))
    }
    for kind in SplitBar.Kind.types + [.market, .you] where !pale.contains(kind) {
      p.append(Pair(name: "\(kind) segment on a card", text: kind.fill, background: card))
    }
    return p
  }()

  @Test(arguments: parts)
  func partsAreVisible(_ pair: Pair) {
    let ratio = pair.text.over(pair.background).contrast(with: pair.background)
    #expect(ratio >= 3, "\(pair.name): \(String(format: "%.2f", ratio)):1")
  }

  @Test func thePaleFillsAreTheOnesTheContractNames() {
    #expect(Self.pale.map(\.fill) == [HPalette.huePeachEnd, HPalette.neutral300])
    for kind in Self.pale {
      // Under 3:1 on a card, so the Increase Contrast edge marks them out, and no light pattern goes on them.
      #expect(kind.fill.contrast(with: Self.card) < 3)
      #expect(kind.pattern == .solid)
    }
  }

  @Test func aPatternOnlyGoesWhereItShows() {
    for kind in SplitBar.Kind.types + [.market, .you] where kind.pattern != .solid {
      let ratio = PatternFill.lightInk.over(kind.fill).contrast(with: kind.fill)
      #expect(ratio >= 2, "\(kind): \(String(format: "%.2f", ratio)):1")
    }
  }
}
