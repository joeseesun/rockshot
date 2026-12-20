//
//  AXElementInspector.swift
//  Rockshot
//
//  Filter + coordinate-flip helpers used by SmartElementQueryService.
//  Walks the AX snapshot parent chain to find a "meaningful" element
//  and converts AX top-left global rects into AppKit bottom-left.
//

import AppKit
import Foundation

enum AXElementInspector {

  /// Roles that produce a "good capture target". Narrowest interactive first.
  static let acceptableRoles: Set<String> = [
    "AXButton", "AXLink", "AXCheckBox", "AXRadioButton",
    "AXTextField", "AXTextArea", "AXPopUpButton", "AXMenuItem",
    "AXImage", "AXCell", "AXStaticText", "AXGroup",
    "AXScrollArea", "AXSheet", "AXWebArea", "AXMenu",
    "AXMenuBar", "AXSplitGroup", "AXTable", "AXOutline",
    "AXRow", "AXColumn", "AXToolbar",
    // Website specific roles
    "AXHeading", "AXParagraph", "AXList", "AXForm", "AXGrid",
    "AXDocument", "AXLandmark", "AXRegion", "AXBlockQuote",
    "AXComboBox", "AXSlider", "AXDisclosureTriangle", "AXTabGroup"
  ]

  /// Roles to reject outright — too coarse or non-renderable.
  static let rejectedRoles: Set<String> = [
    "AXApplication", "AXSystemWide", "AXUnknown",
  ]

  static let minSide: CGFloat = 12
  static let maxParentDepth = 25
  static let windowFillThreshold: CGFloat = 0.95

  /// Walks up the parent chain until it finds an element matching the
  /// acceptable-role / reasonable-size criteria. Returns nil if no
  /// suitable candidate is found within `maxParentDepth` levels.
  static func findMeaningful(_ snapshot: AXElementSnapshot) -> AXElementSnapshot? {
    var current: AXElementSnapshot? = snapshot
    var depth = 0
    while let candidate = current, depth < maxParentDepth {
      if isMeaningful(candidate, atDepth: depth) {
        DiagnosticLogger.shared.log(.debug, .capture, "findMeaningful: accepted element at depth \(depth)", context: ["role": candidate.role ?? "nil"])
        return candidate
      }
      current = candidate.parent
      depth += 1
    }
    if depth >= maxParentDepth {
      DiagnosticLogger.shared.log(.debug, .capture, "findMeaningful: reached maxParentDepth without success")
    }
    return nil
  }

  static func isMeaningful(_ snapshot: AXElementSnapshot, atDepth depth: Int = 0) -> Bool {
    guard let role = snapshot.role else {
      DiagnosticLogger.shared.log(.debug, .capture, "isMeaningful(depth: \(depth)): false (role is nil)")
      return false
    }
    
    if rejectedRoles.contains(role) {
      DiagnosticLogger.shared.log(.debug, .capture, "isMeaningful(depth: \(depth)): false (rejected role)", context: ["role": role])
      return false
    }
    
    if !acceptableRoles.contains(role) {
      DiagnosticLogger.shared.log(.debug, .capture, "isMeaningful(depth: \(depth)): false (role not in acceptableRoles)", context: ["role": role])
      return false
    }
    
    let size = snapshot.size
    guard size.width >= minSide, size.height >= minSide else {
      DiagnosticLogger.shared.log(.debug, .capture, "isMeaningful(depth: \(depth)): false (size too small)", context: ["role": role, "size": "\(size.width)x\(size.height)"])
      return false
    }
    
    if let windowSize = snapshot.containingWindowSize, windowSize.width > 0, windowSize.height > 0 {
      let areaRatio = (size.width * size.height) / (windowSize.width * windowSize.height)
      if areaRatio > windowFillThreshold {
        DiagnosticLogger.shared.log(.debug, .capture, "isMeaningful(depth: \(depth)): false (window ratio > \(windowFillThreshold))", context: ["role": role, "ratio": "\(areaRatio)"])
        return false
      }
    }
    
    return true
  }

  /// Flips an AX top-left rect into AppKit bottom-left global coordinates
  /// using the active displays. Uses CoreGraphics display APIs so it stays
  /// thread-safe when invoked off-main on `SmartElementQueryService`'s query queue.
  static func screenRect(forTopLeftRect axRect: CGRect) -> CGRect? {
    let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
    let displayFrames = activeAppKitDisplayFrames(primaryDisplayHeight: primaryHeight)
    return screenRect(
      forTopLeftRect: axRect,
      primaryDisplayHeight: primaryHeight,
      screenFrames: displayFrames
    )
  }

  nonisolated static func screenRect(
    forTopLeftRect axRect: CGRect,
    primaryDisplayHeight: CGFloat,
    screenFrames: [CGRect]
  ) -> CGRect? {
    guard primaryDisplayHeight > 0, !screenFrames.isEmpty else { return nil }
    let flippedProbe = CGRect(
      x: axRect.origin.x,
      y: primaryDisplayHeight - axRect.maxY,
      width: axRect.width,
      height: axRect.height
    )
    let matchesDisplay = screenFrames.contains { $0.intersects(flippedProbe) || $0.contains(flippedProbe.origin) }
    guard matchesDisplay else { return nil }
    return flippedProbe.integral
  }

  nonisolated private static func activeAppKitDisplayFrames(primaryDisplayHeight: CGFloat) -> [CGRect] {
    var displayCount: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
      return []
    }
    var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
    guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
      return []
    }
    return displayIDs.prefix(Int(displayCount)).map { displayID in
      let quartzBounds = CGDisplayBounds(displayID)
      return CGRect(
        x: quartzBounds.origin.x,
        y: primaryDisplayHeight - quartzBounds.maxY,
        width: quartzBounds.width,
        height: quartzBounds.height
      )
    }
  }
}
