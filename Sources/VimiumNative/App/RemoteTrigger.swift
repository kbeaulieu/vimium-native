import Cocoa
import Foundation

/// Features that can be started from outside of the app, e.g. by a launcher
/// like Raycast, instead of the keyboard shortcut. Reachable through
/// `vimium trigger <name>` and the `vimium-native://<name>` URL.
enum TriggerAction: String, CaseIterable {
  case hints
  case copyHints = "copy-hints"
  case grid
  case scroll

  @MainActor
  var keyMapping: KeyMapping {
    let mappings = AppOptions.shared.keyMappings
    switch self {
    case .hints: return mappings.showHints
    case .copyHints: return mappings.showCopyHints
    case .grid: return mappings.showGrid
    case .scroll: return mappings.startScroll
    }
  }

  static let urlScheme = "vimium-native"

  static func parse(url: URL) -> TriggerAction? {
    guard url.scheme?.lowercased() == urlScheme else { return nil }
    let name = url.host ?? url.pathComponents.first(where: { $0 != "/" }) ?? ""
    return TriggerAction(rawValue: name.lowercased())
  }
}

/// Receives trigger requests in the running instance. Requests come either
/// from `vimium trigger` (distributed notification) or from the URL scheme.
@MainActor
final class RemoteTrigger: NSObject {
  static let shared = RemoteTrigger()
  nonisolated static let notificationName = Notification.Name("\(LaunchAgentManager.label).trigger")

  private var observer: NSObjectProtocol?

  /// Posts a trigger request to the running instance, if there's any.
  nonisolated static func post(_ action: TriggerAction) {
    DistributedNotificationCenter.default().postNotificationName(
      notificationName, object: action.rawValue, userInfo: nil, deliverImmediately: true)
  }

  func start() {
    guard observer == nil else { return }
    observer = DistributedNotificationCenter.default().addObserver(
      forName: Self.notificationName, object: nil, queue: .main
    ) { notification in
      guard let name = notification.object as? String,
        let action = TriggerAction(rawValue: name)
      else { return }
      MainActor.assumeIsolated { Self.shared.run(action) }
    }

    NSAppleEventManager.shared().setEventHandler(
      self,
      andSelector: #selector(handleURL(event:reply:)),
      forEventClass: AEEventClass(kInternetEventClass),
      andEventID: AEEventID(kAEGetURL))
  }

  /// Slightly delayed so the launcher that sent the request has time to hide
  /// its window, otherwise it would be the frontmost app being hinted.
  private func run(_ action: TriggerAction) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
      MainActor.assumeIsolated { AppEventManager.trigger(action.keyMapping) }
    }
  }

  @objc private func handleURL(event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
    guard
      let raw = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
      let url = URL(string: raw),
      let action = TriggerAction.parse(url: url)
    else { return }
    run(action)
  }
}
