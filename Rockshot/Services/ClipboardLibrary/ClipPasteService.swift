//
//  ClipPasteService.swift
//  Rockshot
//
//  [INPUT]: ClipPayloadStore（原样写回）；ClipboardHelper（截图/媒体/纯文本写剪贴板）；
//           ClipLibraryStore（使用计数）；CoreGraphics 的 CGEvent（模拟 ⌘V）；AXIsProcessTrusted
//  [OUTPUT]: ClipPasteService（copy / copyPlainText / copyTransformed / paste / postCommandV / canPostKeystrokes / requestAccessibility）；
//           ClipAIExport.swift 以 extension 追加 copyAIOptimizedImage / copyMarkdown
//  [POS]: 面板里“复制 / 粘贴”动作的唯一出口。面板只描述意图，写剪贴板与模拟按键都在这里。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
enum ClipPasteService {
  /// 隐藏面板后等待焦点回到原 App 再发 ⌘V。
  static let pasteDelay: TimeInterval = 0.08

  // ============================================================
  // MARK: - Copy
  // ============================================================

  /// 原样复制（保留富文本、图片、文件等全部表示）。
  @discardableResult
  static func copy(_ item: ClipFeedItem) -> Bool {
    switch item {
    case .clip(let record):
      if ClipLibraryStore.shared.payloads.write(id: record.id) {
        ClipLibraryStore.shared.markUsed(id: record.id)
        return true
      }
      // 载荷文件缺失时按数据库记录兜底写回剪贴板，避免点击文本/文件卡片无反应且无反馈。
      if let plain = ClipLibraryStore.shared.fullPlainText(for: record.id) ?? record.plainText, !plain.isEmpty {
        _ = ClipboardHelper.copyText(plain, skipClipboardLibrary: true)
        ClipLibraryStore.shared.markUsed(id: record.id)
        return true
      }
      let existingFiles = record.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
      if !existingFiles.isEmpty {
        ClipboardHelper.copyFileURLs(existingFiles, skipClipboardLibrary: true)
        ClipLibraryStore.shared.markUsed(id: record.id)
        return true
      }
      return false
    case .capture(let record, _, _, _):
      guard record.fileExists else { return false }
      switch record.captureType {
      case .screenshot:
        ClipboardHelper.copyImage(from: record.fileURL, skipClipboardLibrary: true)
      case .gif, .video:
        ClipboardHelper.copyMediaFile(from: record.fileURL, skipClipboardLibrary: true)
      }
      return true
    }
  }

  /// 只复制纯文本。截图复制识别出的文字。
  @discardableResult
  static func copyPlainText(_ item: ClipFeedItem) -> Bool {
    guard let text = plainText(of: item), !text.isEmpty else { return false }
    ClipboardHelper.copyText(text, skipClipboardLibrary: true)
    if case .clip(let record) = item { ClipLibraryStore.shared.markUsed(id: record.id) }
    return true
  }

  @discardableResult
  static func copyTransformed(_ item: ClipFeedItem, transform: ClipTextTransform) -> Bool {
    guard let text = plainText(of: item), let result = transform.apply(text) else { return false }
    ClipboardHelper.copyText(result, skipClipboardLibrary: true)
    return true
  }

  static func plainText(of item: ClipFeedItem) -> String? {
    switch item {
    case .clip(let record):
      return ClipLibraryStore.shared.fullPlainText(for: record.id)
        ?? record.plainText
        ?? record.ocrText
        ?? record.filePaths
    case .capture(_, let text, _, _):
      return text
    }
  }

  // ============================================================
  // MARK: - Paste
  // ============================================================

  /// 复制后向前台 App 发送 ⌘V。没有辅助功能权限时只复制，并请求权限。
  /// 调用方负责先隐藏面板（面板是 non-activating，前台 App 不会变）。
  static func paste(_ item: ClipFeedItem, plainText: Bool = false) {
    let copied = plainText ? copyPlainText(item) : copy(item)
    guard copied else { return }
    guard AXIsProcessTrusted() else {
      requestAccessibility()
      AppToastManager.shared.show(
        message: L10n.ClipboardLibrary.copiedNeedsAccessibility,
        style: .warning,
        duration: 2.4,
        variant: .compact
      )
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + pasteDelay) {
      postCommandV()
    }
  }

  /// 向前台 App 发送 ⌘V。粘贴栈的「粘贴下一项」直接调用，不经过面板隐藏的等待。
  static func postCommandV() {
    let source = CGEventSource(stateID: .combinedSessionState)
    let key = CGKeyCode(kVK_ANSI_V)
    let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
    let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
    down?.flags = .maskCommand
    up?.flags = .maskCommand
    down?.post(tap: .cgAnnotatedSessionEventTap)
    up?.post(tap: .cgAnnotatedSessionEventTap)
  }

  /// 是否已有辅助功能权限。只读，不弹窗。
  static var canPostKeystrokes: Bool { AXIsProcessTrusted() }

  /// 弹出系统辅助功能授权询问。只在用户明确点击授权入口时调用。
  static func requestAccessibility() {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
  }
}
