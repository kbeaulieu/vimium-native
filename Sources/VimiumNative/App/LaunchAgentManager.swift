import Cocoa
import Foundation

enum LaunchAgentError: LocalizedError {
  case executableNotFound(String)
  case notInstalled
  case launchctlFailed(command: String, status: Int32, output: String)

  var errorDescription: String? {
    switch self {
    case .executableNotFound(let path):
      return "Executable not found or not executable at '\(path)'."
    case .notInstalled:
      return "LaunchAgent is not installed. Run 'service install' first."
    case .launchctlFailed(let command, let status, let output):
      let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
      let detail = trimmed.isEmpty ? "" : ": \(trimmed)"
      return "launchctl \(command) failed with exit code \(status)\(detail)"
    }
  }
}

enum LaunchAgentManager {
  static let label = "com.kbeaulieu.vimium-native"
  static let appBundleName = "VimiumNative.app"
  static let defaultInstalledExecutable =
    "/Applications/\(appBundleName)/Contents/MacOS/VimiumNative"

  private static var fs: FileManager { FileManager.default }

  static var domainTarget: String {
    "gui/\(getuid())"
  }

  static var serviceTarget: String {
    "\(domainTarget)/\(label)"
  }

  static var plistURL: URL {
    fs.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
      .appendingPathComponent("\(label).plist")
  }

  static var stdoutLogURL: URL {
    fs.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Logs", isDirectory: true)
      .appendingPathComponent("VimiumNative.log")
  }

  static var stderrLogURL: URL {
    fs.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Logs", isDirectory: true)
      .appendingPathComponent("VimiumNative.err.log")
  }

  static var isAppBundle: Bool {
    Bundle.main.bundleURL.pathExtension == "app"
  }

  static var isPlistInstalled: Bool {
    fs.fileExists(atPath: plistURL.path)
  }

  static func resolveExecutablePath(preferred: String? = nil) -> String {
    if let preferred, !preferred.isEmpty {
      return URL(fileURLWithPath: preferred).standardizedFileURL.path
    }
    if isAppBundle, let bundleExec = Bundle.main.executablePath {
      return URL(fileURLWithPath: bundleExec).standardizedFileURL.path
    }
    if fs.isExecutableFile(atPath: defaultInstalledExecutable) {
      return defaultInstalledExecutable
    }
    let userInstalledExecutable = fs.homeDirectoryForCurrentUser
      .appendingPathComponent("Applications/\(appBundleName)/Contents/MacOS/VimiumNative").path
    if fs.isExecutableFile(atPath: userInstalledExecutable) {
      return userInstalledExecutable
    }
    let current = ProcessUtils.getPath(pid: getpid()) ?? CommandLine.arguments[0]
    return URL(fileURLWithPath: current).standardizedFileURL.path
  }

  static func makePlistData(executablePath: String) throws -> Data {
    let plist: [String: Any] = [
      "Label": label,
      "ProgramArguments": [executablePath],
      "RunAtLoad": true,
      "KeepAlive": ["SuccessfulExit": false],
      "ProcessType": "Interactive",
      "LimitLoadToSessionType": "Aqua",
      "StandardOutPath": stdoutLogURL.path,
      "StandardErrorPath": stderrLogURL.path,
    ]
    return try PropertyListSerialization.data(
      fromPropertyList: plist, format: .xml, options: 0)
  }

  static func configuredExecutablePath() -> String? {
    guard let data = try? Data(contentsOf: plistURL),
      let dict =
        try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let args = dict["ProgramArguments"] as? [String]
    else {
      return nil
    }
    return args.first
  }

  static func isLoaded() -> Bool {
    runLaunchctl(["print", serviceTarget]).status == 0
  }

  static func runningManagedPid() -> pid_t? {
    let result = runLaunchctl(["print", serviceTarget])
    guard result.status == 0 else { return nil }
    return parsePid(fromLaunchctlPrint: result.output)
  }

  static func parsePid(fromLaunchctlPrint output: String) -> pid_t? {
    for line in output.components(separatedBy: .newlines) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("pid = "),
        let pid = pid_t(trimmed.dropFirst("pid = ".count))
      {
        return pid
      }
    }
    return nil
  }

  static var isRunningUnderLaunchd: Bool {
    if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label {
      return true
    }
    return runningManagedPid() == getpid()
  }

  static func install(executablePath: String? = nil) throws {
    let targetPath = resolveExecutablePath(preferred: executablePath)
    guard fs.isExecutableFile(atPath: targetPath) else {
      throw LaunchAgentError.executableNotFound(targetPath)
    }

    try writePlist(executablePath: targetPath)

    if isLoaded() {
      _ = runLaunchctl(["bootout", serviceTarget])
      waitUntilUnloaded(timeout: 2.0)
    }

    terminateStandaloneProcesses(executablePath: targetPath)

    let result = runLaunchctl(["bootstrap", domainTarget, plistURL.path])
    if result.status != 0 {
      throw LaunchAgentError.launchctlFailed(
        command: "bootstrap", status: result.status, output: result.output)
    }
  }

  static func uninstall() throws {
    if isLoaded() {
      let result = runLaunchctl(["bootout", serviceTarget])
      waitUntilUnloaded(timeout: 2.0)
      if result.status != 0 && isLoaded() {
        throw LaunchAgentError.launchctlFailed(
          command: "bootout", status: result.status, output: result.output)
      }
    }
    if fs.fileExists(atPath: plistURL.path) {
      try fs.removeItem(at: plistURL)
    }
  }

  static func start() throws {
    guard isPlistInstalled else {
      throw LaunchAgentError.notInstalled
    }
    terminateStandaloneProcesses(executablePath: configuredExecutablePath() ?? resolveExecutablePath())
    if !isLoaded() {
      let result = runLaunchctl(["bootstrap", domainTarget, plistURL.path])
      if result.status != 0 {
        throw LaunchAgentError.launchctlFailed(
          command: "bootstrap", status: result.status, output: result.output)
      }
      return
    }
    let result = runLaunchctl(["kickstart", serviceTarget])
    if result.status != 0 {
      throw LaunchAgentError.launchctlFailed(
        command: "kickstart", status: result.status, output: result.output)
    }
  }

  static func stop() throws {
    guard isLoaded() else { return }
    if let pid = runningManagedPid() {
      kill(pid, SIGTERM)
      waitUntilProcessExits(pid: pid, timeout: 2.0)
    } else {
      let result = runLaunchctl(["kill", "SIGTERM", serviceTarget])
      if result.status != 0 {
        throw LaunchAgentError.launchctlFailed(
          command: "kill", status: result.status, output: result.output)
      }
    }
  }

  static func restart() throws {
    guard isPlistInstalled else {
      throw LaunchAgentError.notInstalled
    }
    terminateStandaloneProcesses(executablePath: configuredExecutablePath() ?? resolveExecutablePath())
    if !isLoaded() {
      try start()
      return
    }
    let result = runLaunchctl(["kickstart", "-k", serviceTarget])
    if result.status != 0 {
      throw LaunchAgentError.launchctlFailed(
        command: "kickstart -k", status: result.status, output: result.output)
    }
  }

  static func statusSummary() -> String {
    let installed = isPlistInstalled
    let loaded = isLoaded()
    let pid = runningManagedPid()
    let target = configuredExecutablePath() ?? resolveExecutablePath()
    return """
      Label:      \(label)
      Plist:      \(plistURL.path) (\(installed ? "installed" : "not installed"))
      Loaded:     \(loaded ? "yes" : "no")
      Running:    \(pid.map { "yes (PID \($0))" } ?? "no")
      Executable: \(target)
      Stdout log: \(stdoutLogURL.path)
      Stderr log: \(stderrLogURL.path)
      """
  }

  @MainActor
  static func enableFromMenuBar() throws {
    let targetPath = resolveExecutablePath()
    guard fs.isExecutableFile(atPath: targetPath) else {
      throw LaunchAgentError.executableNotFound(targetPath)
    }
    try writePlist(executablePath: targetPath)

    if isRunningUnderLaunchd {
      return
    }

    // Hand off the running standalone app cleanly to launchd supervision
    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/bin/sh")
    helper.arguments = [
      "-c",
      """
      while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.05; done
      /bin/launchctl bootout "$2" 2>/dev/null || true
      /bin/launchctl bootstrap "$3" "$4"
      """,
      "sh",
      "\(getpid())",
      serviceTarget,
      domainTarget,
      plistURL.path,
    ]
    helper.standardInput = FileHandle.nullDevice
    helper.standardOutput = FileHandle.nullDevice
    helper.standardError = FileHandle.nullDevice
    try helper.run()
    NSApp.terminate(nil)
  }

  @MainActor
  static func disableFromMenuBar() throws {
    if fs.fileExists(atPath: plistURL.path) {
      try fs.removeItem(at: plistURL)
    }
    guard isLoaded() else { return }

    if isRunningUnderLaunchd && isAppBundle {
      // Spawn an independent LaunchServices instance first so bootout doesn't drop the menu bar app
      let openProcess = Process()
      openProcess.executableURL = URL(fileURLWithPath: "/usr/bin/open")
      openProcess.arguments = [
        "-n",
        Bundle.main.bundleURL.path,
        "--args",
        "--takeover",
        "\(getpid())",
      ]
      openProcess.standardInput = FileHandle.nullDevice
      openProcess.standardOutput = FileHandle.nullDevice
      openProcess.standardError = FileHandle.nullDevice
      try openProcess.run()
      openProcess.waitUntilExit()
      if openProcess.terminationStatus != 0 {
        return
      }
    }

    let result = runLaunchctl(["bootout", serviceTarget])
    if result.status != 0 && isLoaded() {
      throw LaunchAgentError.launchctlFailed(
        command: "bootout", status: result.status, output: result.output)
    }
  }

  @MainActor
  static func relaunchCurrentApp() throws {
    if isRunningUnderLaunchd {
      let result = runLaunchctl(["kickstart", "-k", serviceTarget])
      if result.status != 0 {
        throw LaunchAgentError.launchctlFailed(
          command: "kickstart -k", status: result.status, output: result.output)
      }
      return
    }

    if isAppBundle {
      let openProcess = Process()
      openProcess.executableURL = URL(fileURLWithPath: "/usr/bin/open")
      openProcess.arguments = [
        "-n",
        Bundle.main.bundleURL.path,
        "--args",
        "--takeover",
        "\(getpid())",
      ]
      openProcess.standardInput = FileHandle.nullDevice
      openProcess.standardOutput = FileHandle.nullDevice
      openProcess.standardError = FileHandle.nullDevice
      try openProcess.run()
      openProcess.waitUntilExit()
      NSApp.terminate(nil)
      return
    }

    let execPath = resolveExecutablePath()
    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/bin/sh")
    helper.arguments = [
      "-c",
      """
      while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.05; done
      exec "$2"
      """,
      "sh",
      "\(getpid())",
      execPath,
    ]
    helper.standardInput = FileHandle.nullDevice
    helper.standardOutput = FileHandle.nullDevice
    helper.standardError = FileHandle.nullDevice
    try helper.run()
    NSApp.terminate(nil)
  }

  private static func writePlist(executablePath: String) throws {
    try fs.createDirectory(
      at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fs.createDirectory(
      at: stdoutLogURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = try makePlistData(executablePath: executablePath)
    try data.write(to: plistURL, options: .atomic)
  }

  private static func terminateStandaloneProcesses(executablePath: String) {
    let currentPid = getpid()
    let managedPid = runningManagedPid()
    var pids = Set(ProcessUtils.findProcesses(path: executablePath))
    if let currentPath = ProcessUtils.getPath(pid: currentPid) {
      pids.formUnion(ProcessUtils.findProcesses(path: currentPath))
    }
    for pid in pids where pid != currentPid && pid != managedPid {
      kill(pid, SIGTERM)
      waitUntilProcessExits(pid: pid, timeout: 1.5)
      if kill(pid, 0) == 0 {
        kill(pid, SIGKILL)
      }
    }
  }

  private static func waitUntilUnloaded(timeout: TimeInterval) {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline && isLoaded() {
      usleep(50_000)
    }
  }

  private static func waitUntilProcessExits(pid: pid_t, timeout: TimeInterval) {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline && kill(pid, 0) == 0 {
      usleep(50_000)
    }
  }

  private static func runLaunchctl(_ arguments: [String]) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    process.arguments = arguments

    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe

    do {
      try process.run()
    } catch {
      return (-1, error.localizedDescription)
    }

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(data: data, encoding: .utf8) ?? ""
    return (process.terminationStatus, output)
  }
}
