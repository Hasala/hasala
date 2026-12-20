#if DEBUG
import HasalaModels
import SwiftUI

/// Made-up holdings for the catalogue. Qamar Labs and Lumen Data do not exist.
enum InvestmentSample {
  struct Holding: Identifiable {
    let id: String
    let plate: String
    let hue: Hue
    let name: String
    let detail: String
    let worth: String
    let chip: (String, ChangeChip.Tone)?
    let bar: Int?
  }

  struct Part: Identifiable {
    let id: String
    let kind: SplitBar.Kind
    let name: String
    let note: String
    let value: String
    let share: String
    let weight: Int64
  }

  static let holdings: [Holding] = [
    Holding(id: "nvda", plate: "N", hue: .sky, name: "Nvidia", detail: "45 shares · NASDAQ", worth: "27,764.10",
            chip: ("38.8%", .up), bar: 1388),
    Holding(id: "salik", plate: "S", hue: .sand, name: "Salik", detail: "2,500 shares · DFM", worth: "14,050.00",
            chip: ("7.1%", .down), bar: 929),
    Holding(id: "qamar", plate: "Q", hue: .peach, name: "Qamar Labs", detail: "SAFE · signed 14 Mar 2025",
            worth: "36,725.00", chip: ("At cost", .neutral), bar: nil),
    Holding(id: "lumen", plate: "L", hue: .lilac, name: "Lumen Data", detail: "60 shares · marked Dec 2025",
            worth: "33,052.50", chip: ("62.2%", .up), bar: 1622),
    Holding(id: "cash", plate: "IB", hue: .mint, name: "Interactive Brokers", detail: "Waiting to be invested",
            worth: "1,086.64", chip: nil, bar: nil),
  ]

  static let byType: [Part] = [
    Part(id: "us", kind: .usShares, name: "US shares", note: "3", value: "74,830.86", share: "40%",
         weight: 7_483_086),
    Part(id: "uae", kind: .uaeShares, name: "UAE shares", note: "3", value: "43,710.00", share: "23%",
         weight: 4_371_000),
    Part(id: "startups", kind: .startups, name: "Startups", note: "1", value: "36,725.00", share: "19%",
         weight: 3_672_500),
    Part(id: "private", kind: .privateCompanies, name: "Private companies", note: "1", value: "33,052.50",
         share: "17%", weight: 3_305_250),
    Part(id: "cash", kind: .cash, name: "Cash", note: "", value: "1,086.64", share: "1%", weight: 108_664),
  ]

  static let byPricing: [Part] = [
    Part(id: "you", kind: .you, name: "Set by you", note: "5", value: "113,487.50", share: "60%",
         weight: 11_348_750),
    Part(id: "market", kind: .market, name: "Priced by the market", note: "3", value: "75,917.50", share: "40%",
         weight: 7_591_750),
  ]

  /// "Up 32,172.32", with the amount as dots when amounts are hidden.
  static func word(_ word: String, _ amount: Money, hidden: Bool) -> String {
    MoneyPhrase([.text(word + " "), .amount(amount, hidden: 3)]).rendered(hidden: hidden)
  }

  static let everyKind: [SplitBar.Segment] = (SplitBar.Kind.types + [.market, .you]).enumerated().map { index, kind in
    SplitBar.Segment(id: "\(index)", weight: 10, kind: kind)
  }
}

struct InvestmentsPage: View {
  let hidden: Bool
  @State private var phase = PaceFillPhase()
  @State private var replay = 0
  @Environment(\.hMotion) private var motion

  var body: some View {
    Specimen(0, "Worth bar: up, on a wash (with the reveal)") {
      VStack(alignment: .leading, spacing: 10) {
        WorthBar(permille: 1205, label: "Put in", phase: phase)
        VerdictLine(verdict: .onTrack, word: InvestmentSample.word("Up", .aed(32_172_32), hidden: hidden),
                    fact: "20.5%")
          .opacity(phase.verdictVisible ? 1 : 0)
        Button("Replay the reveal") { replay += 1 }.buttonStyle(.pill(.secondary, size: .small))
      }
      .paceFillSequence($phase, target: WorthBar.fill(permille: 1205), policy: motion)
      .id(replay)
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(AmbientWash(.onTrack, height: 200), alignment: .top)
      .clipShape(RoundedRectangle(cornerRadius: HRadius.card))
    }
    Specimen(1, "Down, level, doubled, nothing left") {
      VStack(alignment: .leading, spacing: 14) {
        WorthBar(permille: 929, label: "Put in")
        VerdictLine(verdict: .overBudget, word: InvestmentSample.word("Down", .aed(1_075_00), hidden: hidden),
                    fact: "7.1%")
        WorthBar(permille: 1000)
        VerdictLine(tone: .neutral, word: "At cost")
        WorthBar(permille: 2000)
        WorthBar(permille: 0)
      }
      .padding(16)
      .background(AmbientWash(.overPace, height: 360), alignment: .top)
      .clipShape(RoundedRectangle(cornerRadius: HRadius.card))
    }
    Specimen(2, "Row size, on a card") {
      VStack(alignment: .leading, spacing: 14) {
        ForEach([1388, 1119, 1000, 929, 400], id: \.self) { permille in
          WorthBar(permille: permille, size: .row, surface: .card)
        }
        WorthBar(permille: 1205, size: .hero, surface: .card, label: "Put in")
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .listCard()
    }
    Specimen(3, "Change chips: up, down, level") {
      FlowRow(spacing: 8) {
        ChangeChip("38.8%", tone: .up)
        ChangeChip("7.1%", tone: .down)
        ChangeChip("At cost", tone: .neutral)
        ChangeChip("Sold", tone: .neutral)
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .listCard()
    }
    Specimen(4, "Holding rows") {
      HListCard {
        ForEach(Array(InvestmentSample.holdings.enumerated()), id: \.element.id) { index, holding in
          if index > 0 { HDivider() }
          HoldingRow(plate: holding.plate, hue: holding.hue, name: holding.name, detail: holding.detail,
                     worth: holding.worth, chip: holding.chip.map { ChangeChip($0.0, tone: $0.1) },
                     barPermille: holding.bar, hidden: hidden)
        }
      }
    }
    Specimen(5, "Split bar and legend") {
      VStack(spacing: 12) {
        SplitCard(parts: InvestmentSample.byType, hidden: hidden)
        SplitCard(parts: InvestmentSample.byPricing, hidden: hidden)
      }
    }
    Specimen(6, "Told apart without colour, and with more contrast") {
      VStack(alignment: .leading, spacing: 14) {
        WorthBar(permille: 700, size: .hero, surface: .card)
        SplitBar(InvestmentSample.everyKind)
        VStack(spacing: 0) {
          ForEach(InvestmentSample.byType) { part in
            SplitLegendRow(kind: part.kind, name: part.name, note: part.note, value: part.value, share: part.share,
                           hidden: hidden)
          }
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .listCard()
      .environment(\.hDifferentiateWithoutColor, true)
      .environment(\.hIncreasedContrast, true)
    }
  }
}

private struct SplitCard: View {
  let parts: [InvestmentSample.Part]
  let hidden: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      SplitBar(parts.map { SplitBar.Segment(id: $0.id, weight: $0.weight, kind: $0.kind) })
      VStack(spacing: 0) {
        ForEach(parts) { part in
          SplitLegendRow(kind: part.kind, name: part.name, note: part.note, value: part.value, share: part.share,
                         hidden: hidden)
        }
      }
    }
    .padding(HSpacing.insetCard)
    .frame(maxWidth: .infinity, alignment: .leading)
    .listCard()
  }
}

#Preview("Investments") {
  ComponentCatalog(page: .investments)
}

#Preview("Investments · amounts hidden") {
  InvestmentsPreviewColumn(hidden: true)
}

#Preview("Investments · AX3") {
  ComponentCatalog(page: .investments)
    .environment(\.dynamicTypeSize, .accessibility3)
}

#Preview("Investments · Reduce Motion") {
  ComponentCatalog(page: .investments)
    .hMotionPolicy(forceReduceMotion: true)
}

private struct InvestmentsPreviewColumn: View {
  let hidden: Bool

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 28) { InvestmentsPage(hidden: hidden) }
        .padding(.horizontal, HSpacing.insetPage)
        .padding(.vertical, 20)
    }
    .background(HColor.surfaceSecondary)
  }
}
#endif
