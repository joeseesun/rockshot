//
//  QuickAccessActionKind.swift
//  Rockshot
//
//  Stable action identifiers for Quick Access card customization.
//

import Foundation

enum QuickAccessActionDisplayStyle: String, Codable {
  case primary
  case corner
}

enum QuickAccessActionSurface: Equatable {
  case overlay
  case contextMenu
}

enum QuickAccessActionSlot: String, CaseIterable, Codable, Hashable, Identifiable {
  case centerTop
  case centerBottom
  case topTrailing
  case topLeading
  case bottomLeading
  case bottomTrailing

  var id: String { rawValue }

  static let centerSlots: [QuickAccessActionSlot] = [
    .centerTop,
    .centerBottom,
  ]

  static let cornerSlots: [QuickAccessActionSlot] = [
    .topTrailing,
    .topLeading,
    .bottomLeading,
    .bottomTrailing,
  ]

  /// 对标 CleanShot X：右上角固定（钉在屏幕上），左上角关闭。
  /// 删除不占角位，留在右键菜单与 ⌘⌫。
  static let defaultAssignments: [QuickAccessActionSlot: QuickAccessActionKind] = [
    .centerTop: .copy,
    .centerBottom: .saveOrOpen,
    .topTrailing: .pinToScreen,
    .topLeading: .dismiss,
    .bottomLeading: .edit,
    .bottomTrailing: .beautify,
  ]

  /// 上一版默认角位。存档与它完全相同，说明用户没改过，迁移到新默认。
  static let legacyDefaultAssignments: [QuickAccessActionSlot: QuickAccessActionKind] = [
    .centerTop: .copy,
    .centerBottom: .saveOrOpen,
    .topTrailing: .dismiss,
    .topLeading: .delete,
    .bottomLeading: .edit,
    .bottomTrailing: .beautify,
  ]

  var isCenterSlot: Bool {
    Self.centerSlots.contains(self)
  }

  var settingsTitle: String {
    switch self {
    case .centerTop:
      return L10n.PreferencesQuickAccess.slotCenterTop
    case .centerBottom:
      return L10n.PreferencesQuickAccess.slotCenterBottom
    case .topTrailing:
      return L10n.PreferencesQuickAccess.slotTopRight
    case .topLeading:
      return L10n.PreferencesQuickAccess.slotTopLeft
    case .bottomLeading:
      return L10n.PreferencesQuickAccess.slotBottomLeft
    case .bottomTrailing:
      return L10n.PreferencesQuickAccess.slotBottomRight
    }
  }
}

enum QuickAccessActionKind: String, CaseIterable, Codable, Hashable, Identifiable {
  case copy
  case saveOrOpen
  case dismiss
  case delete
  case edit
  case uploadToCloud
  case pinToScreen
  case optimize
  case collapseToEdge
  case beautify
  case translate

  var id: String { rawValue }

  static let defaultOrder: [QuickAccessActionKind] = [
    .copy,
    .saveOrOpen,
    .dismiss,
    .delete,
    .edit,
    .uploadToCloud,
    .pinToScreen,
    .optimize,
    .collapseToEdge,
    .beautify,
    .translate,
  ]

  static let defaultEnabledActions = Set(defaultOrder)

  /// Actions that existed before the known-actions list was persisted. A saved
  /// enabled list written back then never had a chance to include later actions,
  /// so those are treated as new (enabled) rather than explicitly disabled.
  static let legacyKnownActions: Set<QuickAccessActionKind> = [
    .copy, .saveOrOpen, .dismiss, .delete, .edit, .uploadToCloud, .pinToScreen,
  ]

  var displayStyle: QuickAccessActionDisplayStyle {
    switch self {
    case .copy, .saveOrOpen:
      return .primary
    case .dismiss, .delete, .edit, .uploadToCloud, .pinToScreen, .optimize, .collapseToEdge, .beautify, .translate:
      return .corner
    }
  }

  var settingsTitle: String {
    switch self {
    case .copy:
      return L10n.Common.copy
    case .saveOrOpen:
      return L10n.PreferencesQuickAccess.saveOrOpenAction
    case .dismiss:
      return L10n.Common.close
    case .delete:
      return L10n.Common.deleteAction
    case .edit:
      return L10n.PreferencesQuickAccess.editAction
    case .uploadToCloud:
      return L10n.AnnotateUI.uploadToCloud
    case .pinToScreen:
      return L10n.PreferencesQuickAccess.pinToScreenAction
    case .optimize:
      return L10n.PreferencesQuickAccess.optimizeAction
    case .collapseToEdge:
      return L10n.QuickAccess.collapseToEdge
    case .beautify:
      return L10n.QuickAccess.beautify
    case .translate:
      return L10n.Translate.quickAccessActionTitle
    }
  }

  var settingsPlacementTitle: String {
    switch displayStyle {
    case .primary:
      return L10n.PreferencesQuickAccess.primaryActionBadge
    case .corner:
      return L10n.PreferencesQuickAccess.cornerActionBadge
    }
  }

  var isContextMenuDestructiveGroup: Bool {
    switch self {
    case .dismiss, .delete:
      return true
    case .copy, .saveOrOpen, .edit, .uploadToCloud, .pinToScreen, .optimize, .collapseToEdge, .beautify, .translate:
      return false
    }
  }

  static func contextMenuOrder(from actions: [QuickAccessActionKind]) -> [QuickAccessActionKind] {
    let regularActions = actions.filter { !$0.isContextMenuDestructiveGroup }
    let destructiveActions = actions.filter { $0.isContextMenuDestructiveGroup }
    return regularActions + destructiveActions
  }

  var systemImage: String {
    switch self {
    case .copy:
      return "doc.on.doc"
    case .saveOrOpen:
      return "square.and.arrow.down"
    case .dismiss:
      return "xmark"
    case .delete:
      return "trash"
    case .edit:
      // 单根铅笔在 10pt 圆钮里太细。方框加笔更饱满，且是 macOS「编辑」的通用符号。
      return "square.and.pencil"
    case .uploadToCloud:
      return "icloud.and.arrow.up"
    case .pinToScreen:
      return "pin"
    case .optimize:
      return "lucide.sliders-horizontal"
    case .collapseToEdge:
      return "arrow.right.to.line"
    case .beautify:
      // 与编辑器「美化」按钮同一枚相框图标：外框是背景，里面是图。
      return "lucide.image-framed"
    case .translate:
      return "translate"
    }
  }
}
