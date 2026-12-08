import CoreGraphics
import XCTest

@testable import VimiumNative

final class GridCoordinatesTests: XCTestCase {

  func testQuartzFrameConvertsCocoaScreensAcrossLayouts() {
    let primary = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    let left = CGRect(x: -1352, y: 104, width: 1352, height: 878)
    let right = CGRect(x: 2560, y: 82, width: 1920, height: 1080)
    let above = CGRect(x: 0, y: 1440, width: 1920, height: 1080)

    XCTAssertEqual(EventUtils.quartzFrame(of: primary, primaryScreenFrame: primary), primary)
    XCTAssertEqual(
      EventUtils.quartzFrame(of: left, primaryScreenFrame: primary),
      CGRect(x: -1352, y: 458, width: 1352, height: 878))
    XCTAssertEqual(
      EventUtils.quartzFrame(of: right, primaryScreenFrame: primary),
      CGRect(x: 2560, y: 278, width: 1920, height: 1080))
    XCTAssertEqual(
      EventUtils.quartzFrame(of: above, primaryScreenFrame: primary),
      CGRect(x: 0, y: -1080, width: 1920, height: 1080))
  }

  func testClampKeepsPointInsideTargetQuartzMonitorBounds() {
    let leftQuartz = CGRect(x: -1352, y: 458, width: 1352, height: 878)

    XCTAssertEqual(
      EventUtils.clamp(CGPoint(x: -700, y: 800), toQuartzBounds: leftQuartz),
      CGPoint(x: -700, y: 800))
    XCTAssertEqual(
      EventUtils.clamp(CGPoint(x: -1500, y: 100), toQuartzBounds: leftQuartz),
      CGPoint(x: -1352, y: 458))
    XCTAssertEqual(
      EventUtils.clamp(CGPoint(x: 500, y: 1500), toQuartzBounds: leftQuartz),
      CGPoint(x: -1, y: 1335))
  }
}
