import Foundation
import XCTest

@testable import VimiumNative

@MainActor
final class LaunchAgentTests: XCTestCase {

  func testMakePlistDataProducesValidLaunchAgentDictionary() throws {
    let executable = "/Applications/VimiumNative.app/Contents/MacOS/VimiumNative"
    let data = try LaunchAgentManager.makePlistData(executablePath: executable)
    let raw = try PropertyListSerialization.propertyList(from: data, format: nil)
    let plist = try XCTUnwrap(raw as? [String: Any])

    XCTAssertEqual(plist["Label"] as? String, LaunchAgentManager.label)
    XCTAssertEqual(plist["ProgramArguments"] as? [String], [executable])
    XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
    XCTAssertEqual(plist["ProcessType"] as? String, "Interactive")
    XCTAssertEqual(plist["LimitLoadToSessionType"] as? String, "Aqua")
    let keepAlive = try XCTUnwrap(plist["KeepAlive"] as? [String: Any])
    XCTAssertEqual(keepAlive["SuccessfulExit"] as? Bool, false)
  }

  func testParsePidFromLaunchctlPrintOutput() {
    let sample = """
      gui/501/com.kbeaulieu.vimium-native = {
      \tactive count = 1
      \tstate = running
      \tpid = 42198
      }
      """
    XCTAssertEqual(LaunchAgentManager.parsePid(fromLaunchctlPrint: sample), 42198)
    XCTAssertNil(LaunchAgentManager.parsePid(fromLaunchctlPrint: "state = waiting\n"))
  }

  func testParseArgumentsHandlesForegroundPsnTakeoverAndServiceCommands() {
    XCTAssertEqual(
      AppCommands.parseArguments(["/Applications/VimiumNative.app/Contents/MacOS/VimiumNative"]),
      .foreground(takeoverPid: nil))
    XCTAssertEqual(
      AppCommands.parseArguments(["VimiumNative", "-psn_0_123456"]),
      .foreground(takeoverPid: nil))
    XCTAssertEqual(
      AppCommands.parseArguments(["VimiumNative", "--takeover", "987"]),
      .foreground(takeoverPid: 987))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium-native", "service", "install"]),
      .service(.install))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium-native", "service", "enable"]),
      .service(.install))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium-native", "service", "disable"]),
      .service(.uninstall))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium-native", "service", "status"]),
      .service(.status))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium", "trigger", "copy-hints"]),
      .trigger(.copyHints))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium", "trigger", "nope"]),
      .help(unknown: "trigger nope"))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium", "trigger"]),
      .help(unknown: "trigger"))
    XCTAssertEqual(
      AppCommands.parseArguments(["vimium-native", "unknown"]),
      .help(unknown: "unknown"))
  }

  func testTriggerActionParsesUrlScheme() throws {
    XCTAssertEqual(
      TriggerAction.parse(url: try XCTUnwrap(URL(string: "vimium-native://hints"))), .hints)
    XCTAssertEqual(
      TriggerAction.parse(url: try XCTUnwrap(URL(string: "vimium-native://copy-hints"))),
      .copyHints)
    XCTAssertNil(TriggerAction.parse(url: try XCTUnwrap(URL(string: "vimium-native://nope"))))
    XCTAssertNil(TriggerAction.parse(url: try XCTUnwrap(URL(string: "https://hints"))))
  }
}
