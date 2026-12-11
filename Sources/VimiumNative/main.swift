import Cocoa
import SwiftUI

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
  private var permissionTimer: Timer?

  override init() {
    super.init()
    AppEventManager.add(FzFindListener())
    AppEventManager.add(GridListener())
  }

  // Registered before launch finishes so a URL that launched the app isn't lost
  func applicationWillFinishLaunching(_ notification: Notification) {
    RemoteTrigger.shared.start()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    attemptStartListening(prompt: true)
  }

  private func attemptStartListening(prompt: Bool) {
    let missing = missingPermissions(prompt: prompt)
    if !missing.isEmpty {
      if prompt {
        printPermissionHint(missing)
      }
      AppCommands.shared.updatePermissionState(missing: missing, tapFailed: false)
      schedulePermissionPoll()
      return
    }

    if AppEventManager.listen() {
      permissionTimer?.invalidate()
      permissionTimer = nil
      AppCommands.shared.updatePermissionState(missing: [], tapFailed: false)
      print("Listening to trigger key")
      return
    }

    if prompt {
      printPermissionHint(
        ["Accessibility", "Input Monitoring"], reason: "Failed to create event tap.")
    }
    AppCommands.shared.updatePermissionState(missing: [], tapFailed: true)
    schedulePermissionPoll()
  }

  private func schedulePermissionPoll() {
    guard permissionTimer == nil else { return }
    permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.attemptStartListening(prompt: false)
      }
    }
  }

  /// Returns names of the missing permissions required for the event tap.
  /// `.defaultTap` (able to swallow events) requires Accessibility,
  /// receiving key events from other apps requires Input Monitoring.
  /// When `prompt` is true macOS shows its permission dialogs and adds
  /// the runner app to the respective lists in System Settings.
  private func missingPermissions(prompt: Bool = false) -> [String] {
    var missing: [String] = []
    // Raw value of `kAXTrustedCheckOptionPrompt`, the global isn't concurrency-safe
    let axOptions = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
    if !AXIsProcessTrustedWithOptions(axOptions) {
      missing.append("Accessibility")
    }
    if !CGPreflightListenEventAccess() {
      if prompt {
        CGRequestListenEventAccess()
      }
      missing.append("Input Monitoring")
    }
    return missing
  }

  private func printPermissionHint(_ permissions: [String], reason: String? = nil) {
    let list = permissions.joined(separator: ", ")
    let targetDescription =
      LaunchAgentManager.isAppBundle
      ? Bundle.main.bundleURL.lastPathComponent
      : "the 'runner' aka your terminal client e.g. iTerm2"
    print(
      """

        \(reason ?? "Missing permissions: \(list).") Waiting for permissions...

        You must allow \(list) permission to \(targetDescription).
        For each of: \(list)

          1. Go to Settings -> Privacy & Security -> <Permission>
          2. Press "+" (or toggle the entry if it's already listed)
          3. Add \(targetDescription)
          4. Restart VimiumNative if Input Monitoring was just enabled

      """)
  }

  func applicationWillTerminate(_ notification: Notification) {
    permissionTimer?.invalidate()
    permissionTimer = nil
    AppEventManager.stop()
  }
}

setvbuf(stdout, nil, _IOLBF, 0)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(NSApplication.ActivationPolicy.accessory)
AppCommands.shared.run()
