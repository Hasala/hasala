import HasalaSpec

/// Writes text that a template-dialect pattern matches, so a spec can build a message from a
/// bundled template and know exactly what the template must read back.
///
/// It understands the subset the bundled templates use: literals and escapes, classes (ranges,
/// negation, escapes), `(?P<name>…)`, `(?:…)`, alternation, `? * + {m} {m,} {m,n}` (lazy too),
/// and `^` `$`. A named group can be filled from `fill` instead of generated; every named
/// group's text is reported back.
struct PatternInstance {
  indirect enum Node {
    case lit(Unicode.Scalar)
    case cls([ClosedRange<UInt32>], negated: Bool)
    case group(name: String?, alts: [[Node]])
    case rep(Node, min: Int, max: Int?)
    case start, end
  }

  let nodes: [Node]

  init(_ pattern: String) {
    var p = Parser(s: Array(pattern.unicodeScalars))
    let alts = p.alternation()
    nodes = alts.count == 1 ? alts[0] : [.group(name: nil, alts: alts)]
  }

  /// The `{m,n}` bounds of a named group that is nothing but a run of ASCII digits.
  func digitRun(_ name: String) -> ClosedRange<Int>? {
    func find(_ ns: [Node]) -> ClosedRange<Int>? {
      for n in ns {
        switch n {
        case .group(let g, let alts):
          if g == name, alts.count == 1, alts[0].count == 1, case .rep(.cls([48...57], false), let lo, let hi) = alts[0][0] {
            return lo...(hi ?? lo + 3)
          }
          for a in alts { if let r = find(a) { return r } }
        case .rep(let x, _, _): if let r = find([x]) { return r }
        default: break
        }
      }
      return nil
    }
    return find(nodes)
  }

  struct Parser {
    let s: [Unicode.Scalar]
    var i = 0

    mutating func alternation() -> [[Node]] {
      var alts: [[Node]] = [[]]
      while i < s.count, s[i] != ")" {
        if s[i] == "|" {
          i += 1
          alts.append([])
          continue
        }
        let atom = self.atom()
        alts[alts.count - 1].append(quantified(atom))
      }
      return alts
    }

    mutating func quantified(_ a: Node) -> Node {
      guard i < s.count else { return a }
      var node = a
      switch s[i] {
      case "?": i += 1; node = .rep(a, min: 0, max: 1)
      case "*": i += 1; node = .rep(a, min: 0, max: nil)
      case "+": i += 1; node = .rep(a, min: 1, max: nil)
      case "{":
        var j = i + 1
        var lo = 0, hi: Int? = nil, sawComma = false, digits = ""
        while j < s.count, s[j] != "}" {
          if s[j] == "," {
            lo = Int(digits) ?? 0
            sawComma = true
            digits = ""
          } else {
            digits.unicodeScalars.append(s[j])
          }
          j += 1
        }
        if sawComma { hi = digits.isEmpty ? nil : Int(digits) } else { lo = Int(digits) ?? 0; hi = lo }
        i = j + 1
        node = .rep(a, min: lo, max: hi)
      default: return a
      }
      if i < s.count, s[i] == "?" { i += 1 }  // lazy: same language
      return node
    }

    static func escaped(_ c: Unicode.Scalar) -> Unicode.Scalar {
      switch c {
      case "n": "\n"
      case "t": "\t"
      case "f": "\u{0C}"
      case "r": "\r"
      default: c
      }
    }

    mutating func atom() -> Node {
      let c = s[i]
      i += 1
      switch c {
      case "\\":
        let e = s[i]
        i += 1
        return .lit(Self.escaped(e))
      case "^": return .start
      case "$": return .end
      case "[":
        var negated = false
        if s[i] == "^" {
          negated = true
          i += 1
        }
        var ranges: [ClosedRange<UInt32>] = []
        var first = true
        while i < s.count, s[i] != "]" || first {
          first = false
          var a = s[i]
          i += 1
          if a == "\\" {
            a = Self.escaped(s[i])
            i += 1
          }
          if i + 1 < s.count, s[i] == "-", s[i + 1] != "]" {
            var b = s[i + 1]
            i += 2
            if b == "\\" {
              b = Self.escaped(s[i])
              i += 1
            }
            ranges.append(a.value...b.value)
          } else {
            ranges.append(a.value...a.value)
          }
        }
        i += 1
        return .cls(ranges, negated: negated)
      case "(":
        var name: String? = nil
        if s[i] == "?" {
          if s[i + 1] == "P" {
            i += 3
            var n = ""
            while s[i] != ">" {
              n.unicodeScalars.append(s[i])
              i += 1
            }
            i += 1
            name = n
          } else {
            i += 2  // (?:
          }
        }
        let alts = alternation()
        i += 1
        return .group(name: name, alts: alts)
      default:
        return .lit(c)
      }
    }
  }

  /// Text the pattern matches. `fill[name]` replaces what a named group would generate (it
  /// must be text the group matches); `swap` writes a whole `[A-Z]{3}` run inside a group of
  /// that name (a currency code). Returns the text and each named group's text (absent groups
  /// are missing).
  func write(
    _ d: inout Draws, caseFold: Bool, fill: [String: String] = [:], swap: [String: String] = [:]
  ) -> (text: String, groups: [String: String]) {
    var out = String.UnicodeScalarView()
    var groups: [String: String] = [:]
    let filler = Array("abcxyzQRS".unicodeScalars)

    func emit(_ n: Node, inGroup: String?) {
      switch n {
      case .lit(let c):
        if caseFold, c.isASCII, c.properties.isAlphabetic, d.draw(1) == 1 {
          out.append(contentsOf: (c.properties.isUppercase ? String(c).lowercased() : String(c).uppercased()).unicodeScalars)
        } else {
          out.append(c)
        }
      case .cls(let ranges, let negated):
        if negated {
          let ok = filler.filter { c in !ranges.contains { $0.contains(c.value) } }
          out.append(ok[Int(d.draw(UInt64(ok.count - 1)))])
        } else {
          // Spaces first: a class of whitespace writes a plain space more often than not.
          let r = ranges[Int(d.draw(UInt64(ranges.count - 1)))]
          let v = r.lowerBound + UInt32(d.draw(UInt64(r.upperBound - r.lowerBound)))
          out.append(Unicode.Scalar(v)!)
        }
      case .group(let name, let alts):
        if let name, let f = fill[name] {
          out.append(contentsOf: f.unicodeScalars)
          groups[name] = f
          return
        }
        // Prefer a branch that is not an anchor: the instance is one whole message.
        let usable = alts.filter { alt in !alt.contains { if case .end = $0 { true } else { false } } }
        let pick = usable.isEmpty ? alts : usable
        let alt = pick[Int(d.draw(UInt64(pick.count - 1)))]
        let before = out.count
        for x in alt { emit(x, inGroup: name ?? inGroup) }
        if let name { groups[name] = String(String.UnicodeScalarView(out.dropFirst(before))) }
      case .rep(let x, let lo, let hi):
        if case .cls(let r, false) = x, lo == 3, hi == 3, r == [65...90], let g = inGroup, let code = swap[g] {
          out.append(contentsOf: code.unicodeScalars)
          return
        }
        let top = min(hi ?? lo + 3, lo + 3)
        let k = lo + Int(d.draw(UInt64(top - lo)))
        for _ in 0..<k { emit(x, inGroup: inGroup) }
      case .start, .end:
        break
      }
    }
    for n in nodes { emit(n, inGroup: nil) }
    return (String(out), groups)
  }
}
