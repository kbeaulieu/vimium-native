import Cocoa
import Foundation

@MainActor
final class AppCommands: NSObject, NSMenuDelegate {
  static let shared = AppCommands()

  let appBin = CommandLine.arguments[0]
  let fs = FileManager.default

  private var lockFd: Int32 = -1
  private var signalSources: [DispatchSourceSignal] = []

  private var statusItem: NSStatusItem?
  private var statusMenuItem: NSMenuItem?
  private var accessibilityMenuItem: NSMenuItem?
  private var inputMonitoringMenuItem: NSMenuItem?
  private var restartMenuItem: NSMenuItem?
  private var permissionSeparatorItem: NSMenuItem?
  private var launchAtLoginItem: NSMenuItem?

  private var missingPermissions: [String] = []
  private var tapFailed = false

  enum ServiceAction: String, Equatable {
    case install
    case uninstall
    case start
    case stop
    case restart
    case status
  }

  enum ParsedCommand: Equatable {
    case foreground(takeoverPid: pid_t?)
    case daemon
    case kill
    case listFonts
    case listLayouts
    case service(ServiceAction)
    case trigger(TriggerAction)
    case help(unknown: String?)
  }

  private override init() {
    super.init()
  }

  static func parseArguments(_ arguments: [String]) -> ParsedCommand {
    let args = arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
    guard let first = args.first else {
      return .foreground(takeoverPid: nil)
    }

    if first == "--takeover" {
      if args.count == 2, let pid = pid_t(args[1]) {
        return .foreground(takeoverPid: pid)
      }
      return .help(unknown: first)
    }

    switch first {
    case "daemon":
      return .daemon
    case "kill":
      return .kill
    case "list-fonts":
      return .listFonts
    case "list-layouts":
      return .listLayouts
    case "help", "--help", "-h":
      return .help(unknown: nil)
    case "service":
      guard args.count >= 2 else { return .help(unknown: "service") }
      let sub = args[1]
      if sub == "enable" { return .service(.install) }
      if sub == "disable" { return .service(.uninstall) }
      guard let action = ServiceAction(rawValue: sub) else {
        return .help(unknown: "service \(sub)")
      }
      return .service(action)
    case "trigger":
      guard args.count == 2 else { return .help(unknown: "trigger") }
      guard let action = TriggerAction(rawValue: args[1]) else {
        return .help(unknown: "trigger \(args[1])")
      }
      return .trigger(action)
    default:
      return .help(unknown: first)
    }
  }

  func getConfigNeeded() -> Bool {
    switch Self.parseArguments(CommandLine.arguments) {
    case .foreground, .daemon:
      return true
    default:
      return false
    }
  }

  private func daemonize() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = [appBin]
    p.standardOutput = nil
    p.standardError = nil
    do {
      try p.run()
      print("Started in daemon mode, PID: \(p.processIdentifier)")
    } catch let error {
      print("Failed with error \(error), terminating...")
      p.terminate()
    }
  }

  private func listFonts() {
    for font in NSFontManager.shared.availableFontFamilies {
      if let members = NSFontManager.shared.availableMembers(ofFontFamily: font) {
        for member in members {
          print(member[0])
        }
      }
    }
  }

  private func listLayouts() {
    for src in InputSourceUtils.getAllInputSources() {
      print(InputSourceUtils.getInputSourceId(src: src))
    }
  }

  private func exitAfter(_ after: () -> Void) {
    after()
    exit(0)
  }

  private func killRunning() -> Bool {
    let currentPid = getpid()
    guard let currentPath = ProcessUtils.getPath(pid: currentPid) else {
      print("Impossible case: couldn't resolve exec file path")
      return false
    }
    var killedSomePid = false
    for pid in ProcessUtils.findProcesses(path: currentPath) {
      if pid != currentPid {
        killedSomePid = true
        kill(pid, SIGKILL)
      }
    }

    return killedSomePid
  }

  private func acquireInstanceLock(takeoverPid: pid_t?) -> Bool {
    if let takeoverPid {
      let deadline = Date().addingTimeInterval(5.0)
      while Date() < deadline && kill(takeoverPid, 0) == 0 {
        usleep(50_000)
      }
    }

    let cachesDir = fs.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Caches", isDirectory: true)
    try? fs.createDirectory(at: cachesDir, withIntermediateDirectories: true)
    let lockPath = cachesDir.appendingPathComponent("\(LaunchAgentManager.label).lock").path

    let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
    guard fd >= 0 else { return true }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

    let maxAttempts = takeoverPid != nil ? 40 : 6
    for attempt in 0..<maxAttempts {
      if flock(fd, LOCK_EX | LOCK_NB) == 0 {
        lockFd = fd
        return true
      }
      if errno != EWOULDBLOCK || attempt == maxAttempts - 1 {
        break
      }
      usleep(50_000)
    }

    close(fd)
    return false
  }

  private func installSignalHandlers() {
    for sig in [SIGTERM, SIGINT] {
      signal(sig, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
      source.setEventHandler {
        MainActor.assumeIsolated {
          if NSApp.isRunning {
            NSApp.terminate(nil)
          } else {
            AppEventManager.stop()
            exit(0)
          }
        }
      }
      source.resume()
      signalSources.append(source)
    }
  }

  @objc private func editConfig() {
    let path = AppOptions.shared.getConfigPath().path
    if !fs.fileExists(atPath: path) {
      do {
        try AppOptions.shared.createDefaultConfig(path: path)
      } catch {
        print("Failed to create default config at '\(path)': \(error)")
        return
      }
    }
    NSWorkspace.shared.open(URL(fileURLWithPath: path))
  }

  @objc private func toggleLaunchAtLogin() {
    do {
      if LaunchAgentManager.isPlistInstalled {
        try LaunchAgentManager.disableFromMenuBar()
      } else {
        try LaunchAgentManager.enableFromMenuBar()
      }
    } catch {
      print("Failed to toggle Launch at Login: \(error.localizedDescription)")
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = "Launch at Login"
      alert.informativeText = error.localizedDescription
      alert.runModal()
    }
  }

  @objc private func openAccessibilitySettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func openInputMonitoringSettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func restartApp() {
    do {
      try LaunchAgentManager.relaunchCurrentApp()
    } catch {
      print("Failed to restart VimiumNative: \(error.localizedDescription)")
    }
  }

  func updatePermissionState(missing: [String], tapFailed: Bool) {
    self.missingPermissions = missing
    self.tapFailed = tapFailed
    applyMenuState()
  }

  func menuWillOpen(_ menu: NSMenu) {
    launchAtLoginItem?.state = LaunchAgentManager.isPlistInstalled ? .on : .off
    applyMenuState()
  }

  private func applyMenuState() {
    let hasIssue = !missingPermissions.isEmpty || tapFailed
    statusItem?.button?.title = hasIssue ? "𝑽𝑰!" : "𝑽𝑰"
    statusItem?.button?.toolTip =
      hasIssue ? "VimiumNative: Permissions required" : "VimiumNative"

    if !missingPermissions.isEmpty {
      statusMenuItem?.title = "Missing: \(missingPermissions.joined(separator: ", "))"
      statusMenuItem?.isHidden = false
      accessibilityMenuItem?.isHidden = !missingPermissions.contains("Accessibility")
      inputMonitoringMenuItem?.isHidden = !missingPermissions.contains("Input Monitoring")
      restartMenuItem?.isHidden = false
      permissionSeparatorItem?.isHidden = false
    } else if tapFailed {
      statusMenuItem?.title = "Event tap inactive — restart required"
      statusMenuItem?.isHidden = false
      accessibilityMenuItem?.isHidden = true
      inputMonitoringMenuItem?.isHidden = true
      restartMenuItem?.isHidden = false
      permissionSeparatorItem?.isHidden = false
    } else {
      statusMenuItem?.isHidden = true
      accessibilityMenuItem?.isHidden = true
      inputMonitoringMenuItem?.isHidden = true
      restartMenuItem?.isHidden = true
      permissionSeparatorItem?.isHidden = true
    }

    launchAtLoginItem?.state = LaunchAgentManager.isPlistInstalled ? .on : .off
  }

  private func setupAndRun(takeoverPid: pid_t?) {
    guard acquireInstanceLock(takeoverPid: takeoverPid) else {
      print("VimiumNative is already running.")
      exit(0)
    }

    installSignalHandlers()

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    if AppOptions.shared.showMenuItem {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      item.button?.title = "𝑽𝑰"

      let menu = NSMenu()
      menu.delegate = self

      let statusEntry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
      statusEntry.isEnabled = false
      statusEntry.isHidden = true
      menu.addItem(statusEntry)
      statusMenuItem = statusEntry

      let axItem = NSMenuItem(
        title: "Open Accessibility Settings…",
        action: #selector(openAccessibilitySettings),
        keyEquivalent: ""
      )
      axItem.target = self
      axItem.isHidden = true
      menu.addItem(axItem)
      accessibilityMenuItem = axItem

      let inputItem = NSMenuItem(
        title: "Open Input Monitoring Settings…",
        action: #selector(openInputMonitoringSettings),
        keyEquivalent: ""
      )
      inputItem.target = self
      inputItem.isHidden = true
      menu.addItem(inputItem)
      inputMonitoringMenuItem = inputItem

      let restartItem = NSMenuItem(
        title: "Restart VimiumNative",
        action: #selector(restartApp),
        keyEquivalent: ""
      )
      restartItem.target = self
      restartItem.isHidden = true
      menu.addItem(restartItem)
      restartMenuItem = restartItem

      let permSep = NSMenuItem.separator()
      permSep.isHidden = true
      menu.addItem(permSep)
      permissionSeparatorItem = permSep

      let loginItem = NSMenuItem(
        title: "Launch at Login",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
      )
      loginItem.target = self
      loginItem.state = LaunchAgentManager.isPlistInstalled ? .on : .off
      menu.addItem(loginItem)
      launchAtLoginItem = loginItem

      let editConfgItem = NSMenuItem(
        title: "Edit config",
        action: #selector(editConfig),
        keyEquivalent: ""
      )
      editConfgItem.target = self
      menu.addItem(editConfgItem)

      menu.addItem(NSMenuItem.separator())

      menu.addItem(
        NSMenuItem(
          title: "Quit",
          action: #selector(NSApp.terminate),
          keyEquivalent: ""
        )
      )

      item.menu = menu
      statusItem = item
      applyMenuState()
    }
    app.run()
  }

  private func runServiceAction(_ action: ServiceAction) {
    do {
      switch action {
      case .install:
        try LaunchAgentManager.install()
        print("Installed and started LaunchAgent at '\(LaunchAgentManager.plistURL.path)'")
      case .uninstall:
        try LaunchAgentManager.uninstall()
        print("Uninstalled LaunchAgent '\(LaunchAgentManager.label)'")
      case .start:
        try LaunchAgentManager.start()
        print("Started LaunchAgent '\(LaunchAgentManager.label)'")
      case .stop:
        try LaunchAgentManager.stop()
        print("Stopped LaunchAgent '\(LaunchAgentManager.label)'")
      case .restart:
        try LaunchAgentManager.restart()
        print("Restarted LaunchAgent '\(LaunchAgentManager.label)'")
      case .status:
        print(LaunchAgentManager.statusSummary())
      }
      exit(0)
    } catch {
      fputs("Error: \(error.localizedDescription)\n", stderr)
      exit(1)
    }
  }

  private func showHelp(entered: String?) {
    let header = entered.map { "\n  What do you mean by '\($0)'?\n" } ?? ""
    let actions = TriggerAction.allCases.map { "vimium trigger \($0.rawValue)" }
      .joined(separator: "\n      ")
    let links = TriggerAction.allCases.map { "\(TriggerAction.urlScheme)://\($0.rawValue)" }
      .joined(separator: "\n      ")
    print(
      """
      \(header)
        Usage:

            vimium daemon - Run in daemon mode (or restart LaunchAgent if installed)
            vimium kill - Stop running daemon / LaunchAgent
            vimium service install - Install and start LaunchAgent at login
            vimium service uninstall - Unload and remove LaunchAgent
            vimium service start - Start installed LaunchAgent
            vimium service stop - Stop running LaunchAgent for this session
            vimium service restart - Restart installed LaunchAgent
            vimium service status - Show LaunchAgent status and log paths
            vimium trigger <action> - Start a feature in the running instance without its key binding
            vimium list-fonts - List available fonts on the system
            vimium list-layouts - List available keyboard layouts on the system
            vimium - Run in foreground

        Trigger actions (usable from launchers like Raycast):

            \(actions)

        Deep links (need the app bundle, VimiumNative has to be running):

            \(links)

      """)
  }

  func run() {
    switch Self.parseArguments(CommandLine.arguments) {
    case .foreground(let takeoverPid):
      setupAndRun(takeoverPid: takeoverPid)
    case .kill:
      exitAfter {
        if LaunchAgentManager.isLoaded() {
          do {
            try LaunchAgentManager.stop()
          } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
          }
        } else if !killRunning() {
          print("Didn't find any daemons")
        }
      }
    case .listLayouts:
      exitAfter(listLayouts)
    case .listFonts:
      exitAfter(listFonts)
    case .daemon:
      exitAfter {
        if LaunchAgentManager.isPlistInstalled {
          do {
            try LaunchAgentManager.restart()
            print("Restarted LaunchAgent '\(LaunchAgentManager.label)'")
          } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
          }
        } else {
          let _ = killRunning()
          daemonize()
        }
      }
    case .service(let action):
      runServiceAction(action)
    case .trigger(let action):
      exitAfter {
        RemoteTrigger.post(action)
        // Gives the notification time to leave the process before exiting
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
      }
    case .help(let unknown):
      showHelp(entered: unknown)
      exit(unknown == nil ? 0 : 1)
    }
  }
}
