import HasalaDesign
import HasalaMocks
import HasalaModels
import SwiftUI
import Testing

@testable import Hasala

/// The whole Debug app, built from the same launch arguments a UI test passes, hosted in a window
/// inside the test process. A screen contract opens it on a scenario or a registered screen, reads
/// what accessibility offers (the identifiers and labels a UI test would see) and activates controls
/// the way VoiceOver does. No app launch and no XCUI round trips, so a check takes milliseconds.
///
/// What it cannot do is what needs a real finger or the system: drags, swipes, typing into a field,
/// the keyboard, alerts' buttons, backgrounding the app. Those checks stay in HasalaUITests.
@MainActor
final class HostedApp {
  let graph: MockGraph
  let screen: HostedScreen
  var app: AppModel { graph.app }
  var router: AppRouter { graph.app.router }
  var state: LedgerState { graph.app.store.state }

  /// - Parameters:
  ///   - scenario: `-HasalaScenario`, or nil to take the registered screen's own.
  ///   - id: `-HasalaScreen`, a screen from `ScreenLaunch.registry`.
  ///   - reviewOrder: as `UITestSupport.launch`, oldest first unless told otherwise.
  ///   - content: one screen built from the graph, in place of the whole app.
  init(
    scenario: String? = "maya", screen id: String? = nil, reviewOrder: String? = "oldest", arguments: [String] = [],
    reduceMotion: Bool = true, size: CGSize = CGSize(width: 402, height: 874),
    sourceLocation: SourceLocation = #_sourceLocation,
    content: ((MockGraph) -> AnyView)? = nil
  ) throws {
    var args: [String] = []
    if let scenario { args += ["-HasalaScenario", scenario] }
    if let id { args += ["-HasalaScreen", id] }
    if let reviewOrder { args += ["-HasalaReviewOrder", reviewOrder] }
    args += arguments
    let graph = try #require(MockGraph.fromLaunchArguments(args), "\(args) is not a mock launch", sourceLocation: sourceLocation)
    self.graph = graph
    let root = content?(graph) ?? AnyView(HostedRoot(graph: graph))
    screen = HostedScreen(root.hMotionPolicy(settled: true, forceReduceMotion: reduceMotion), size: size)
  }

  func close() { screen.close() }

  // MARK: Reading

  var elements: [HostedScreen.Element] { screen.elements }
  var ids: Set<String> { Set(screen.elements.map(\.id)) }
  func element(_ id: String) -> HostedScreen.Element? { screen.element(id) }
  func label(_ id: String) -> String? { screen.element(id)?.label }
  func exists(_ id: String) -> Bool { screen.element(id) != nil }
  /// Elements whose identifier starts with the prefix, in reading order.
  func elements(prefix: String) -> [HostedScreen.Element] { screen.elements.filter { $0.id.hasPrefix(prefix) } }
  /// Every label VoiceOver would read, identified or not.
  var words: [String] { screen.everything.map(\.label).filter { !$0.isEmpty } }
  func says(_ text: String) -> Bool { words.contains { $0.contains(text) } }
  func saysExactly(_ text: String) -> Bool { words.contains(text) }

  // MARK: Waiting

  /// Waits until the condition holds or the time is up.
  ///
  /// It sleeps rather than spinning the run loop: the test runs as a main-actor job, so the main
  /// queue (SwiftUI's updates, the screens' tasks) only runs while the test is suspended.
  @discardableResult
  func until(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(40))
    }
    return condition()
  }

  /// Lets the app run for a while.
  func pause(_ seconds: TimeInterval = 0.3) async { try? await Task.sleep(for: .seconds(seconds)) }

  @discardableResult
  func wait(_ id: String, _ timeout: TimeInterval = 5) async -> HostedScreen.Element? {
    var found: HostedScreen.Element?
    await until(timeout) {
      found = screen.element(id)
      return found != nil
    }
    return found
  }

  @discardableResult
  func waitGone(_ id: String, _ timeout: TimeInterval = 5) async -> Bool { await until(timeout) { screen.element(id) == nil } }

  @discardableResult
  func wait(label id: String, _ label: String, _ timeout: TimeInterval = 5) async -> Bool {
    await until(timeout) { screen.element(id)?.label == label }
  }

  @discardableResult
  func wait(text: String, _ timeout: TimeInterval = 5) async -> Bool { await until(timeout) { says(text) } }

  /// Waits for the screen to stop changing: the same elements twice running.
  func settle(_ timeout: TimeInterval = 3) async {
    var last: [HostedScreen.Element] = []
    var still = 0
    await until(timeout) {
      let now = screen.elements
      still = now == last ? still + 1 : 0
      last = now
      return still >= 5
    }
  }

  // MARK: Acting

  /// Waits for the control, then activates it as VoiceOver's double tap would.
  @discardableResult
  func tap(_ id: String, _ timeout: TimeInterval = 5, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    guard await wait(id, timeout) != nil else {
      Issue.record("\(id) is not on screen; on screen: \(ids.sorted().filter { !$0.hasPrefix("_T") })",
                   sourceLocation: sourceLocation)
      return false
    }
    let done = screen.activate(id)
    if !done { Issue.record("\(id) did not respond to activation", sourceLocation: sourceLocation) }
    await pause(0.15)
    return done
  }

  /// Taps and requires that the next screen shows.
  @discardableResult
  func tap(_ id: String, opening next: String, _ timeout: TimeInterval = 5,
           sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    guard await tap(id, sourceLocation: sourceLocation) else { return false }
    if await wait(next, timeout) != nil { return true }
    Issue.record("\(id) did not open \(next)", sourceLocation: sourceLocation)
    return false
  }

  /// Types into a text field as the keyboard would, through the field's own text input, so the
  /// screen's binding and change handlers run. `replacing` clears what is there first.
  @discardableResult
  func type(_ id: String, _ text: String, replacing: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    guard await wait(id) != nil, let object = screen.object(id), let field = Self.textInput(in: object) else {
      Issue.record("\(id) is not a text field on screen", sourceLocation: sourceLocation)
      return false
    }
    _ = field.becomeFirstResponder()
    await pause(0.1)
    if replacing, let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) {
      field.replace(all, withText: "")
    }
    field.insertText(text)
    await pause(0.15)
    return true
  }

  /// Ends editing, as Done on the keyboard's toolbar does.
  func endEditing() async {
    screen.window.endEditing(true)
    await pause(0.15)
  }

  private static func textInput(in object: NSObject) -> (UIView & UITextInput)? {
    if let field = object as? UITextField { return field }
    if let view = object as? UITextView { return view }
    guard let view = object as? UIView else { return nil }
    for sub in view.subviews { if let hit = textInput(in: sub) { return hit } }
    return nil
  }

  /// The tab bar, as MainView's selection binding does it: Add opens the sheet, the shown tab pops to root.
  func show(_ tab: AppTab) async {
    if tab == .add {
      router.open(.addTransaction)
    } else if router.tab == tab {
      router.popToRoot(tab)
    } else {
      router.tab = tab
    }
    await pause(0.3)
  }

  /// What the toast says, title then subtitle. The toast lives in its own window, so it is read
  /// from the app model rather than the screen.
  var toast: String? { app.toast.map { ([$0.title] + ($0.subtitle.map { [$0] } ?? [])).joined(separator: " · ") } }
}

/// RootView's mock branch, without the shield window or the launch-argument motion policy.
private struct HostedRoot: View {
  let graph: MockGraph

  var body: some View {
    AccountRootView(session: graph.session, onboarding: graph.onboarding, setupFacts: graph.setupFacts) {
      MainView(app: graph.app)
    }
    .accessibilityHidden(graph.syncHalt.halt != nil)
    .overlay {
      if let halt = graph.syncHalt.halt {
        SyncHaltWall(halt: halt, retrying: graph.syncHalt.retrying, tryAgain: graph.syncHalt.tryAgain)
      }
    }
    .environment(graph.lock)
    // A hosted window is not a SwiftUI scene, so nothing sets the phase; the app's is active.
    .environment(\.scenePhase, .active)
    .tint(HColor.actionAccent)
  }
}
