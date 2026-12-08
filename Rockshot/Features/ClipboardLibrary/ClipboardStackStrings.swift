//
//  ClipboardStackStrings.swift
//  Rockshot
//
//  [INPUT]: L10n.string / L10n.format；Resources/Localization/Features/ClipboardLibrary.xcstrings 的 stack / ai / search 键
//  [OUTPUT]: L10n.ClipboardLibrary 的粘贴栈、AI 复制、智能搜索占位文案扩展
//  [POS]: 粘贴栈胶囊、AI 优化复制与智能搜索令牌的文案入口。
//         以 extension 追加到 L10n.ClipboardLibrary，不改共享的 L10n 文件；键仍归 clipboard-library. 前缀分片。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

extension L10n.ClipboardLibrary {
  static let stackTitle = L10n.string("clipboard-library.stack.title", defaultValue: "Paste Stack", comment: "Floating paste queue title")
  static let stackAdd = L10n.string("clipboard-library.stack.add", defaultValue: "Add to Paste Stack", comment: "Context menu / selection bar")
  static func stackAdded(_ v0: Int) -> String {
    L10n.format("clipboard-library.stack.added", defaultValue: "Added %d to Paste Stack", comment: "Toast after queueing clips", v0)
  }
  static let stackCollect = L10n.string("clipboard-library.stack.collect", defaultValue: "Live Collect", comment: "Toggle that auto-queues new copies")
  static let stackCollectTip = L10n.string("clipboard-library.stack.collect-tip", defaultValue: "New copies and screenshots join the stack automatically", comment: "Tooltip")
  static let stackCollectingEmpty = L10n.string("clipboard-library.stack.collecting-empty", defaultValue: "Collecting. Copy something or take a screenshot.", comment: "Empty state in the pill")
  static let stackPasteNext = L10n.string("clipboard-library.stack.paste-next", defaultValue: "Paste Next", comment: "Pill button")
  static let stackCopyNext = L10n.string("clipboard-library.stack.copy-next", defaultValue: "Copy Next", comment: "Pill button when Accessibility is not granted")
  static let stackSkip = L10n.string("clipboard-library.stack.skip", defaultValue: "Skip", comment: "Pill button")
  static let stackClear = L10n.string("clipboard-library.stack.clear", defaultValue: "Clear", comment: "Pill button")
  static let stackClose = L10n.string("clipboard-library.stack.close", defaultValue: "Close Paste Stack", comment: "Pill tooltip")
  static let stackOrderFIFO = L10n.string("clipboard-library.stack.order-fifo", defaultValue: "In Order", comment: "Order toggle (first in, first out)")
  static let stackOrderLIFO = L10n.string("clipboard-library.stack.order-lifo", defaultValue: "Reverse", comment: "Order toggle (last in, first out)")
  static let stackOrderTip = L10n.string("clipboard-library.stack.order-tip", defaultValue: "Switch paste order: first-in-first-out or last-in-first-out", comment: "Tooltip")
  static let stackHintArmed = L10n.string("clipboard-library.stack.hint-armed", defaultValue: "Ready. Press ⌘V in any app.", comment: "Pill hint when armed")
  static let stackHintManual = L10n.string("clipboard-library.stack.hint-manual", defaultValue: "Copied. Press ⌘V to paste.", comment: "Pill hint after a manual copy")
  static let stackHintNeedsAccess = L10n.string("clipboard-library.stack.hint-needs-access", defaultValue: "Allow Accessibility for one-tap paste", comment: "Pill hint without Accessibility")
  static let stackHintAllow = L10n.string("clipboard-library.stack.hint-allow", defaultValue: "Allow", comment: "Pill hint button")
  static let stackNextLabel = L10n.string("clipboard-library.stack.next-label", defaultValue: "Next", comment: "Label above the next item preview")
  static let aiCopyImage = L10n.string("clipboard-library.ai.copy-image", defaultValue: "Copy as AI-Optimized Image (≤1568px)", comment: "Context menu for images")
  static let aiCopyMarkdown = L10n.string("clipboard-library.ai.copy-markdown", defaultValue: "Copy as Markdown", comment: "Context menu")
  static func aiImageCopied(_ v0: Int, _ v1: Int) -> String {
    L10n.format("clipboard-library.ai.image-copied", defaultValue: "AI image copied · %d × %d", comment: "Toast with pixel size", v0, v1)
  }
  static let aiMarkdownCopied = L10n.string("clipboard-library.ai.markdown-copied", defaultValue: "Markdown copied", comment: "Toast")
  static let aiCopyFailed = L10n.string("clipboard-library.ai.copy-failed", defaultValue: "Couldn’t copy this item", comment: "Toast")
  static let searchPlaceholderSmart = L10n.string("clipboard-library.search.placeholder-smart", defaultValue: "Search text, images, files…", comment: "Search field placeholder")
}
