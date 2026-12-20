import Foundation
import HasalaMocks
import HasalaModels
import HasalaSpec
import HasalaWidgetData
import Testing

@testable import Hasala

/// Where the app is: the tab, each tab's pushed pages, the sheet and the pages inside it.
///
/// This is the specification of navigation. `RouterRefinementTests` drives the real router
/// (and the app model's link handling) with every short sequence of these actions and
/// requires the two to agree, and checks the rules below in every state reached.
///
/// Rules:
/// - The tab bar never rests on Add: tapping it opens the add sheet instead.
/// - Tapping the tab already shown goes back to its root; other tabs keep their pages.
/// - Back undoes the last push exactly. A sheet never changes the tab or its pages.
/// - Opening a sheet over a sheet closes the first and shows the second once it is gone,
///   with the second's own pages. Closing a sheet clears the pages that were inside it.
/// - A widget link closes every sheet and lands on one screen; a link to something that
///   no longer exists lands on the list it would have been in.
struct RouterSpec: Spec {
  /// Pages a check pushes, one per tab, so stacks stay comparable. Two deep is enough to
  /// tell "back one" from "back to root".
  static let maxDepth = 2
  static let tabs: [AppTab] = [.home, .projects, .review, .activity, .add]
  static let sheets: [(SheetRoute, [ProfileRoute])] = [
    (.notifications, []), (.profile, [.bankAlerts]), (.profile, []), (.transaction("carrefour"), []), (.search, []),
  ]

  enum Action: Hashable, CustomStringConvertible {
    case tap(AppTab)
    case push
    case back
    case open(SheetRoute, [ProfileRoute])
    /// The person swipes the sheet away.
    case dismiss
    /// Search's "see all" and the like: a filtered Activity.
    case showActivity
    case link(WidgetLink)

    var description: String {
      switch self {
      case .tap(let t): "tap(\(t))"
      case .push: "push"
      case .back: "back"
      case .open(let s, let p): p.isEmpty ? "open(\(s.id))" : "open(\(s.id), \(p))"
      case .dismiss: "dismiss"
      case .showActivity: "showActivity"
      case .link(let l): "link(\(l.url.path)\(l.url.query.map { "?\($0)" } ?? ""))"
      }
    }
  }

  var tab: AppTab = .home
  /// Pushed pages per tab, as how many of that tab's page were pushed. Each tab pushes one
  /// kind of page here, so a count says everything.
  var depth: [AppTab: Int] = [:]
  var sheet: SheetRoute?
  var profile: [ProfileRoute] = []
  /// What a link that names something can find: ids the ledger holds.
  let categories: Set<CategoryID>
  let projects: Set<ProjectID>
  let reviewWaiting: Bool

  static let links: [WidgetLink] = [
    .home, .plan, .bills, .accounts, .review, .activity, .category("dining"), .category("gone"),
    .project("japan"), .project("gone"), .goal("emergency"),
  ]

  var actions: [Action] {
    Self.tabs.map { .tap($0) } + [.push, .back, .dismiss, .showActivity] + Self.sheets.map { .open($0.0, $0.1) }
      + Self.links.map { .link($0) }
  }

  func pages(_ t: AppTab) -> Int { depth[t] ?? 0 }

  @discardableResult
  mutating func apply(_ action: Action) -> Bool {
    switch action {
    case .tap(.add):
      guard sheet == nil else { return false }
      open(.addTransaction, [])
    case .tap:
      guard sheet == nil else { return false }
      if case .tap(let t) = action { if t == tab { depth[t] = nil } else { tab = t } }
    case .push:
      guard sheet == nil, pages(tab) < Self.maxDepth else { return false }
      depth[tab] = pages(tab) + 1
    case .back:
      guard sheet == nil, pages(tab) > 0 else { return false }
      depth[tab] = pages(tab) == 1 ? nil : pages(tab) - 1
    case .open(let s, let p):
      open(s, p)
    case .dismiss:
      guard sheet != nil else { return false }
      sheet = nil
      profile = []
    case .showActivity:
      tab = .activity
      depth[.activity] = nil
      if sheet == .search || sheet == .profile {
        sheet = nil
        profile = []
      }
    case .link(let l):
      sheet = nil
      profile = []
      follow(l)
    }
    return true
  }

  private mutating func open(_ s: SheetRoute, _ p: [ProfileRoute]) {
    // Over a sheet, the first closes and the new one comes up once it is gone.
    sheet = s
    profile = s == .profile ? p : []
  }

  /// The one screen each link lands on.
  private mutating func follow(_ l: WidgetLink) {
    switch l {
    case .home:
      tab = .home
      depth[.home] = nil
    case .bills:
      tab = .home
      depth[.home] = 1
    case .accounts:
      tab = .home
      depth[.home] = BuildSurface.showsUnfinished ? 1 : nil
    case .review:
      tab = .review
      // With cards waiting, the deck starts over from the tab's root.
      if reviewWaiting { depth[.review] = nil }
    case .activity:
      tab = .activity
      depth[.activity] = nil
    case .plan, .goal:
      openPlan(nil)
    case .category(let id):
      openPlan(categories.contains(id) ? id : nil)
    case .project(let id):
      tab = .projects
      // The projects list is the tab's root; a project is one page in.
      depth[.projects] = projects.contains(id) ? 1 : nil
    }
  }

  /// Without the Plan tab, the plan opens in the profile sheet.
  private mutating func openPlan(_ category: CategoryID?) {
    sheet = .profile
    profile = [.plan] + (category.map { [.category($0)] } ?? [])
  }
}

@MainActor
@Suite("Navigation · refines its spec")
struct RouterRefinementTests {
  /// The real router, driven the way the app drives it.
  final class Real {
    let app = AppModel(store: InMemoryLedger())
    var router: AppRouter { app.router }

    /// What each tab pushes in a check, and how the real stack reads as a count.
    func push() {
      switch router.tab {
      case .home: router.home.append(router.home.isEmpty ? .bills : .bill("axa"))
      case .projects: router.projects.append(.project("japan"))
      case .plan: router.plan.append(.category("dining"))
      case .activity: router.activity.append(.bill("axa"))
      case .review: router.review.append(.unreadMail)
      case .add: break
      }
    }

    func pages(_ t: AppTab) -> Int {
      switch t {
      case .home: router.home.count
      case .projects: router.projects.count
      case .plan: router.plan.count
      case .activity: router.activity.count
      case .review: router.review.count
      case .add: 0
      }
    }

    func back() {
      switch router.tab {
      case .home: router.home.removeLast()
      case .projects: router.projects.removeLast()
      case .plan: router.plan.removeLast()
      case .activity: router.activity.removeLast()
      case .review: router.review.removeLast()
      case .add: break
      }
    }

    /// SwiftUI calls `sheetDismissed` once a sheet has gone, whoever closed it.
    func settle(_ wasShowing: SheetRoute?) {
      if wasShowing != nil, router.sheet != wasShowing { router.sheetDismissed() }
    }

    func apply(_ action: RouterSpec.Action) -> Bool {
      let showing = router.sheet
      switch action {
      case .tap(let t):
        // The tab bar is behind any sheet. Then MainView's tab selection binding.
        guard router.sheet == nil else { return false }
        if t == .add {
          router.open(.addTransaction)
        } else if t == router.tab {
          router.popToRoot(t)
        } else {
          router.tab = t
        }
      case .push:
        guard router.sheet == nil, pages(router.tab) < RouterSpec.maxDepth else { return false }
        push()
      case .back:
        guard router.sheet == nil, pages(router.tab) > 0 else { return false }
        back()
      case .open(let s, let p):
        router.open(s, profile: p)
      case .dismiss:
        guard router.sheet != nil else { return false }
        router.sheet = nil
      case .showActivity:
        router.showActivity(TxnFilter(category: "dining"))
      case .link(let l):
        app.open(l)
      }
      settle(showing)
      return true
    }

    func differences(from spec: RouterSpec) -> [String] {
      var out: [String] = []
      if router.tab != spec.tab { out.append("tab \(router.tab) ≠ \(spec.tab)") }
      for t in RouterSpec.tabs where pages(t) != spec.pages(t) {
        out.append("\(t) has \(pages(t)) pages, spec says \(spec.pages(t))")
      }
      if router.sheet != spec.sheet { out.append("sheet \(String(describing: router.sheet)) ≠ \(String(describing: spec.sheet))") }
      if router.profile != spec.profile { out.append("profile pages \(router.profile) ≠ \(spec.profile)") }
      out += invariants()
      return out
    }

    /// What holds in every state, whatever the spec says.
    func invariants() -> [String] {
      var out: [String] = []
      if router.tab == .add { out.append("the tab bar rests on Add") }
      if router.nextSheet != nil { out.append("a sheet is still queued after the last one closed") }
      if !router.profile.isEmpty, router.sheet != .profile { out.append("profile pages \(router.profile) with no profile sheet") }
      if router.overProfile != nil, router.sheet != .profile { out.append("a sheet over the profile with no profile sheet") }
      let s = app.store.state
      for page in router.profile {
        if case .category(let id) = page, s.category(id) == nil { out.append("a page for a category that is not there: \(id)") }
      }
      for page in router.projects {
        if case .project(let id) = page, s.project(id) == nil { out.append("a page for a project that is not there: \(id)") }
      }
      return out
    }
  }

  static func start() -> RouterSpec {
    let s = InMemoryLedger().state
    return RouterSpec(
      categories: Set(s.categories.map(\.id)), projects: Set(s.projects.map(\.id)), reviewWaiting: true)
  }

  static let twin = Twin<RouterSpec, Real>(
    make: { Real() }, apply: { $0.apply($1) }, differences: { $0.differences(from: $1) })

  @Test func everyReachableStateAgrees() throws {
    let coverage = try explore(from: Self.start(), Self.twin, depth: 6)
    print("router: \(coverage)")
  }

  @Test func everyShortSequenceAndLongWalksAgree() throws {
    try explore(from: Self.start(), Self.twin, depth: 3, remember: false)
    try walk(from: Self.start(), Self.twin, walks: 150, steps: 40)
  }

  /// Back undoes a push exactly, and a sheet opened and swiped away leaves the tabs as they were.
  @Test func backAndDismissReturnExactly() throws {
    let gen = Gen<RouterSpec.Action>.element(of: Self.start().actions).array(max: 10)
    try forAll(gen, count: 300) { trail in
      let real = Real()
      for a in trail { _ = real.apply(a) }
      let tabs = RouterSpec.tabs.map(real.pages)
      let tab = real.router.tab
      if real.router.sheet == nil, real.pages(tab) < RouterSpec.maxDepth {
        _ = real.apply(.push)
        _ = real.apply(.back)
        guard RouterSpec.tabs.map(real.pages) == tabs, real.router.tab == tab else { throw SpecIssue("push then back moved") }
      }
      if real.router.sheet == nil {
        _ = real.apply(.open(.notifications, []))
        _ = real.apply(.dismiss)
        guard RouterSpec.tabs.map(real.pages) == tabs, real.router.tab == tab, real.router.sheet == nil else {
          throw SpecIssue("a sheet opened and closed moved the tabs")
        }
      }
      return true
    }
  }
}

/// Every link a widget can make opens the app on a screen, and the app reads back the link
/// it made. Arbitrary text is either refused or read as a link that writes itself the same way.
@MainActor
@Suite("Widget links · every link is total and reads back")
struct WidgetLinkSpecTests {
  static let id = Gen<String>.string("abc-09_ éش/?&=#%", max: 12)
  static let link: Gen<WidgetLink> = .oneOf([
    .element(of: [.home, .plan, .bills, .accounts, .review, .activity]),
    id.map { .category($0) }, id.map { .project($0) }, id.map { .goal($0) },
  ])

  @Test func everyLinkReadsBackAsItself() throws {
    try forAll(Self.link, count: 500) { link in
      // An empty id cannot name anything, so its link is refused rather than misread.
      if case .category("") = link { return WidgetLink(url: link.url) == nil }
      if case .project("") = link { return WidgetLink(url: link.url) == nil }
      if case .goal("") = link { return WidgetLink(url: link.url) == nil }
      return WidgetLink(url: link.url) == link
    }
  }

  @Test func anyTextIsRefusedOrReadsBackTheSameWay() throws {
    let path = Gen<String>.element(of: ["/home", "/plan", "/category", "/project", "/goal", "/bills", "/nope", "", "/"])
    let text = zip(Gen<String>.element(of: ["hasala://widget", "hasala://other", "https://hasala.app", "hasala:widget"]),
                   path, Gen<String>.element(of: ["", "?id=dining", "?id=", "?x=1", "?id=a&id=b", "?id=%20"]))
    try forAll(text, count: 400) { (scheme, path, query) in
      guard let url = URL(string: scheme + path + query) else { return true }
      guard let link = WidgetLink(url: url) else { return true }
      return WidgetLink(url: link.url) == link
    }
  }

  /// Following any link lands on one screen with nothing in front of it, and every page it
  /// shows names something the ledger holds.
  @Test func followingAnyLinkLandsOnAValidScreen() throws {
    try forAll(zip(Gen<RouterSpec.Action>.element(of: RouterRefinementTests.start().actions).array(max: 6), Self.link), count: 300) {
      (before, link) in
      let real = RouterRefinementTests.Real()
      for a in before { _ = real.apply(a) }
      real.app.open(link)
      real.router.sheetDismissed()
      if let wrong = real.invariants().first { throw SpecIssue("\(link): \(wrong)") }
      if real.router.reviewRequest != nil, real.router.tab != .review { throw SpecIssue("\(link): a review request off the Review tab") }
      switch real.router.sheet {
      case nil: return true
      case .profile?: return real.router.profile.first == .plan
      default: throw SpecIssue("\(link) left \(String(describing: real.router.sheet)) in front")
      }
    }
  }
}
