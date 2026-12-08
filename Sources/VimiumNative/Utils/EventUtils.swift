import AppKit
import CoreGraphics
import SwiftUI

class EventUtils {
  static func move(_ target: CGPoint, type: CGEventType = .mouseMoved) {
    let point = normalizePoint(target)
    let event = CGEvent(
      mouseEventSource: nil,
      mouseType: type,
      mouseCursorPosition: point,
      mouseButton: .left
    )
    event?.post(tap: .cghidEventTap)
  }

  static func scroll(deltaY: Int32, deltaX: Int32 = 0, continuous: Bool = false) {
    let event = CGEvent(
      scrollWheelEvent2Source: nil,
      units: .pixel,
      wheelCount: 2,
      wheel1: deltaY,
      wheel2: deltaX,
      wheel3: 0)
    // Marks event as trackpad-like, so apps apply it as is instead of
    // animating each event on their own
    if continuous {
      event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    }
    event?.post(tap: .cghidEventTap)
  }

  static func quartzFrame(of screenFrame: CGRect, primaryScreenFrame: CGRect) -> CGRect {
    return CGRect(
      x: screenFrame.minX,
      y: primaryScreenFrame.maxY - screenFrame.maxY,
      width: screenFrame.width,
      height: screenFrame.height
    )
  }

  static func primaryScreenFrame() -> CGRect? {
    return NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame
      ?? NSScreen.screens.first?.frame
  }

  static func quartzFrame(of screen: NSScreen) -> CGRect {
    guard let primaryFrame = primaryScreenFrame() else {
      return screen.frame
    }
    return quartzFrame(of: screen.frame, primaryScreenFrame: primaryFrame)
  }

  static func activeScreen() -> NSScreen? {
    return NSScreen.main ?? NSScreen.screens.first
  }

  static func screen(forQuartzRect rect: CGRect) -> NSScreen? {
    guard !NSScreen.screens.isEmpty else { return nil }
    var bestScreen: NSScreen?
    var bestArea: CGFloat = 0
    for screen in NSScreen.screens {
      let intersection = quartzFrame(of: screen).intersection(rect)
      if !intersection.isNull {
        let area = intersection.width * intersection.height
        if area > bestArea {
          bestArea = area
          bestScreen = screen
        }
      }
    }
    if let bestScreen {
      return bestScreen
    }
    let center = CGPoint(x: rect.midX, y: rect.midY)
    return NSScreen.screens.first { quartzFrame(of: $0).contains(center) }
  }

  static func clamp(_ point: CGPoint, toQuartzBounds bounds: CGRect) -> CGPoint {
    guard bounds.width > 0, bounds.height > 0 else { return point }
    let maxX = max(bounds.minX, bounds.maxX - 1)
    let maxY = max(bounds.minY, bounds.maxY - 1)
    return CGPoint(
      x: min(max(point.x, bounds.minX), maxX),
      y: min(max(point.y, bounds.minY), maxY)
    )
  }

  static func normalizePoint(_ target: CGPoint, in bounds: CGRect? = nil) -> CGPoint {
    if let bounds {
      return clamp(target, toQuartzBounds: bounds)
    }
    let quartzScreens = NSScreen.screens.map { quartzFrame(of: $0) }
    if quartzScreens.contains(where: { $0.contains(target) }) {
      return target
    }
    if let screen = activeScreen() {
      return clamp(target, toQuartzBounds: quartzFrame(of: screen))
    }
    return target
  }

  private static func postMouse(
    _ type: CGEventType,
    _ button: CGMouseButton,
    _ point: CGPoint,
    _ flags: CGEventFlags = [],
    count: Int = 1
  ) {
    let eventDown = CGEvent(
      mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
      mouseButton: button)
    eventDown?.flags = flags
    eventDown?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
    eventDown?.post(tap: .cghidEventTap)
  }

  static func leftMouseDown(_ point: CGPoint, _ flags: CGEventFlags = [], count: Int = 1) {
    postMouse(.leftMouseDown, .left, point, flags, count: count)
  }

  static func leftMouseUp(_ point: CGPoint, _ flags: CGEventFlags = [], count: Int = 1) {
    postMouse(.leftMouseUp, .left, point, flags, count: count)
  }

  static func leftClick(_ point: CGPoint, _ flags: CGEventFlags = [], count: Int = 1) {
    leftMouseDown(point, flags, count: count)
    leftMouseUp(point, flags, count: count)
  }

  static func rightClick(_ point: CGPoint, _ flags: CGEventFlags = []) {
    postMouse(.rightMouseDown, .right, point, flags)
    postMouse(.rightMouseUp, .right, point, flags)
  }

  static func getEventChar(from event: CGEvent) -> String? {
    var unicodeString = [UniChar](repeating: 0, count: 4)
    var length: Int = 0

    event.keyboardGetUnicodeString(
      maxStringLength: 4, actualStringLength: &length, unicodeString: &unicodeString)

    if length > 0 {
      return String(utf16CodeUnits: unicodeString, count: length)
    }

    return nil
  }
}
