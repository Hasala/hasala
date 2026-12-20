public struct MoneyPhrase: Sendable, Hashable, Codable, ExpressibleByStringLiteral {
  public enum Part: Sendable, Hashable, Codable {
    case text(String)
    case money(Money, style: MoneyStyle, hiddenGlyphs: Int)
    case signedMoney(Money, style: MoneyStyle, hiddenGlyphs: Int)
    /// A figure that gives an amount away, a share count or a unit price: shown as it is, and as dots when
    /// amounts are hidden.
    case figure(String, hiddenGlyphs: Int)
  }

  public var parts: [Part]

  public init(_ parts: [Part]) { self.parts = parts }
  public init(stringLiteral value: String) { self.parts = [.text(value)] }

  public func rendered(hidden: Bool) -> String {
    parts.enumerated().map { i, part in
      switch part {
      case .text(let s):
        // Hidden, an amount owed shows no sign either, as `MoneyText` draws it.
        guard hidden, i + 1 < parts.count, case .money(let m, _, _) = parts[i + 1] else { return s }
        return Self.unsigned(s, before: m) ?? s
      case .money(let m, let style, let glyphs):
        return hidden ? MoneyFormat.hidden(count: glyphs) : MoneyFormat.string(m, style: style)
      case .signedMoney(let m, let style, let glyphs):
        if hidden { return MoneyFormat.hidden(count: glyphs) }
        let sign = m.minor < 0 ? "\u{2212}" : "+"
        return sign + MoneyFormat.string(m, style: style)
      case .figure(let s, let glyphs):
        return hidden ? MoneyFormat.hidden(count: glyphs) : s
      }
    }.joined()
  }

  public func spoken(hidden: Bool) -> String {
    var out: [String] = []
    for (i, part) in parts.enumerated() {
      switch part {
      case .text(let s):
        guard i + 1 < parts.count else { out.append(s); continue }
        switch parts[i + 1] {
        case .money(let m, _, _), .signedMoney(let m, _, _):
          let unit = m.currency + " "
          if s.hasSuffix("+") || s.hasSuffix("-") {
            out.append(s)
          } else {
            // The amount says its own currency. A minus before it is said, and left out when hidden.
            var said = s.hasSuffix(unit) ? String(s.dropLast(unit.count)) : s
            if said.hasSuffix("\u{2212}") {
              said.removeLast()
              if !hidden { said += "minus " }
            }
            out.append(said)
          }
        case .text, .figure:
          out.append(s)
        }
      case .money(let m, let style, _):
        out.append(hidden ? MoneyFormat.hiddenSpoken : MoneyFormat.spoken(m, style: style))
      case .signedMoney(let m, let style, _):
        out.append(hidden ? MoneyFormat.hiddenSpoken : MoneyFormat.spoken(m, style: style, sign: .signed))
      case .figure(let s, _):
        out.append(hidden ? MoneyFormat.hiddenSpoken : s)
      }
    }
    return out.joined()
  }

  /// `text` without the minus that leads the amount after it, keeping the currency code: "You put in −USD "
  /// becomes "You put in USD ". Nil when there is no such minus.
  static func unsigned(_ text: String, before m: Money) -> String? {
    let unit = m.currency + " "
    let coded = text.hasSuffix(unit)
    let core = coded ? String(text.dropLast(unit.count)) : text
    guard core.hasSuffix("\u{2212}") else { return nil }
    return String(core.dropLast()) + (coded ? unit : "")
  }
}

public extension MoneyPhrase.Part {
  static func amount(_ m: Money, _ style: MoneyStyle = .exact, hidden glyphs: Int = 4) -> Self {
    .money(m, style: style, hiddenGlyphs: glyphs)
  }
}
