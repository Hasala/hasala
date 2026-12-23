import UIKit

/// The time iOS gives an app that has left the screen to finish one thing: about half a minute. iOS closes an
/// app that keeps it longer, so it ends by itself at the last moment.
final class BackgroundTime {
  private var id = UIBackgroundTaskIdentifier.invalid

  init(_ name: String) {
    id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
  }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}
