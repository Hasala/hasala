import Foundation
import HasalaModels
import HasalaSpec
import Testing

/// The Home canvas layout, as plain state: an ordered list of widgets, each at most once.
///
/// - A widget that picks something (a category, a project, a goal) needs a pick of that
///   kind; any other widget takes none. Its identity is its kind and its pick.
/// - Adding puts a new, valid widget at the end. Removing takes one out.
/// - Moving to a place clamps the place to the list; moving by a step must stay inside it.
///   A move that ends where it started is refused.
/// - Changing a pick keeps the widget's place, and is refused when the new pick is of the
///   wrong kind or names a widget already on the canvas.
struct LayoutSpec: Spec {
  struct Widget: Hashable, CustomStringConvertible {
    var kind: HomeWidgetKind
    var pick: HomeWidgetConfig?
    var id: String { pick.map { "\(kind.rawValue).\($0.value)" } ?? kind.rawValue }
    var description: String { id }

    var isValid: Bool {
      switch (kind, pick) {
      case (.categoryWatch, .category?), (.project, .project?), (.goal, .goal?): true
      case (.categoryWatch, _), (.project, _), (.goal, _): false
      default: pick == nil
      }
    }
  }

  var widgets: [Widget] = []

  enum Action: Hashable, CustomStringConvertible {
    case add(Widget), remove(String), moveTo(String, Int), moveBy(String, Int), pick(String, HomeWidgetConfig)
    var description: String {
      switch self {
      case .add(let w): "add(\(w))"
      case .remove(let id): "remove(\(id))"
      case .moveTo(let id, let i): "move(\(id), to: \(i))"
      case .moveBy(let id, let n): "move(\(id), by: \(n))"
      case .pick(let id, let c): "pick(\(id), \(c.kind).\(c.value))"
      }
    }
  }

  static let offered: [Widget] = [
    Widget(kind: .budgetPace), Widget(kind: .today), Widget(kind: .categoryWatch, pick: .category("a")),
    Widget(kind: .categoryWatch, pick: .category("b")), Widget(kind: .goal, pick: .goal("g")),
    Widget(kind: .categoryWatch), Widget(kind: .budgetPace, pick: .category("a")), Widget(kind: .project, pick: .category("a")),
  ]
  static let ids = ["budgetPace", "today", "categoryWatch.a", "categoryWatch.b", "goal.g"]
  static let picks: [HomeWidgetConfig] = [.category("a"), .category("c"), .goal("g"), .goal("h"), .project("p")]

  var actions: [Action] {
    Self.offered.map(Action.add) + Self.ids.flatMap { id in
      [.remove(id), .moveTo(id, 0), .moveTo(id, 99), .moveBy(id, -1), .moveBy(id, 1), .moveBy(id, 0)]
        + Self.picks.map { .pick(id, $0) }
    }
  }

  mutating func apply(_ action: Action) -> Bool {
    func index(_ id: String) -> Int? { widgets.firstIndex { $0.id == id } }
    func move(_ i: Int, to place: Int) -> Bool {
      let target = min(max(place, 0), widgets.count - 1)
      guard target != i else { return false }
      widgets.insert(widgets.remove(at: i), at: target)
      return true
    }
    switch action {
    case .add(let w):
      guard w.isValid, index(w.id) == nil else { return false }
      widgets.append(w)
    case .remove(let id):
      guard let i = index(id) else { return false }
      widgets.remove(at: i)
    case .moveTo(let id, let place):
      guard let i = index(id) else { return false }
      return move(i, to: place)
    case .moveBy(let id, let step):
      guard let i = index(id), widgets.indices.contains(i + step) else { return false }
      return move(i, to: i + step)
    case .pick(let id, let pick):
      guard let i = index(id) else { return false }
      var w = widgets[i]
      w.pick = pick
      guard w.isValid, w.id == id || index(w.id) == nil else { return false }
      widgets[i] = w
    }
    return true
  }
}

@Suite("Spec · Home layout")
struct HomeLayoutSpec {
  /// Every sequence of edits up to four long does to the real layout what the spec says,
  /// and leaves a layout that reads back from JSON as itself.
  @Test func layoutEditsFollowTheSpec() throws {
    let twin = Twin<LayoutSpec, HomeLayout>(
      make: { HomeLayout() },
      apply: { layout, action in
        switch action {
        case .add(let w): layout.add(HomeLayout.Entry(w.kind, config: w.pick))
        case .remove(let id): layout.remove(id)
        case .moveTo(let id, let place): layout.move(id, to: place)
        case .moveBy(let id, let step): layout.move(id, by: step)
        case .pick(let id, let pick): layout.configure(id, pick)
        }
      },
      differences: { layout, spec in
        var out: [String] = []
        if layout.ids != spec.widgets.map(\.id) { out.append("ids \(layout.ids) ≠ \(spec.widgets.map(\.id))") }
        if !layout.entries.allSatisfy(\.isValid) { out.append("an invalid entry") }
        for kind in HomeWidgetKind.allCases where !kind.configurable && layout.isOnHome(kind) != spec.widgets.contains(where: { $0.kind == kind }) {
          out.append("isOnHome(\(kind))")
        }
        if let data = try? JSONEncoder().encode(layout), (try? JSONDecoder().decode(HomeLayout.self, from: data)) != layout {
          out.append("does not read back from JSON")
        }
        return out
      })
    try explore(from: LayoutSpec(), twin, depth: 4)
  }
}
