//
//  OCRResultTextEditor.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit 与 SwiftUI
 * [OUTPUT]: 导出 OCRResultTextEditor（封装 NSScrollView + NSTextView，支持图文选区双向联动、无主菜单场景下的 ⌘A/C/X/V/Z/⇧⌘Z、Esc 关闭与霞鹜文楷/等宽代码排版）
 * [POS]: Features/Capture/OCR 的可编辑文本视图组件，供 OCRResultCardView 承载识别正文并驱动选区感知动作
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Carbon.HIToolbox
import SwiftUI

struct OCRResultTextEditor: NSViewRepresentable {
  @Binding var text: String
  @Binding var selectedRange: NSRange?
  let isCode: Bool
  let requestInitialFocus: Bool
  var onEditorClick: (() -> Void)? = nil

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.borderType = .noBorder
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.scrollerStyle = .overlay

    let textView = OCRResultNSTextView()
    textView.delegate = context.coordinator
    textView.onEditorClick = onEditorClick
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.drawsBackground = false
    textView.backgroundColor = .clear
    textView.isEditable = true
    textView.isSelectable = true
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = true
    textView.usesFindBar = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isAutomaticLinkDetectionEnabled = false
    textView.isContinuousSpellCheckingEnabled = false
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainerInset = NSSize(width: 8, height: 9)
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.lineFragmentPadding = 2

    let font = Self.resolvedFont(for: text, isCode: isCode)
    let paragraphStyle = Self.makeParagraphStyle(isCode: isCode)
    textView.font = font
    textView.defaultParagraphStyle = paragraphStyle
    textView.typingAttributes = [
      .font: font,
      .foregroundColor: NSColor.labelColor,
      .paragraphStyle: paragraphStyle,
    ]
    textView.textColor = .labelColor
    textView.insertionPointColor = .controlAccentColor
    textView.string = text

    scrollView.documentView = textView
    context.coordinator.textView = textView

    if requestInitialFocus {
      context.coordinator.focusWhenReady()
    }
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = scrollView.documentView as? OCRResultNSTextView else { return }

    textView.onEditorClick = onEditorClick
    // A drag on the image can change selection many times per second.
    // Resolve text metrics only when the content or style changes.
    let coordinator = context.coordinator
    coordinator.isApplyingExternalUpdate = true
    defer { coordinator.isApplyingExternalUpdate = false }
    if textView.string != text || coordinator.lastCodeStyle != isCode {
      coordinator.lastCodeStyle = isCode
      let targetFont = Self.resolvedFont(for: text, isCode: isCode)
      let paragraphStyle = Self.makeParagraphStyle(isCode: isCode)
      textView.font = targetFont
      textView.defaultParagraphStyle = paragraphStyle
      textView.typingAttributes = [
        .font: targetFont,
        .foregroundColor: NSColor.labelColor,
        .paragraphStyle: paragraphStyle,
      ]

      let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
      if textView.shouldChangeText(in: fullRange, replacementString: text) {
        textView.replaceCharacters(in: fullRange, with: text)
        textView.didChangeText()
      } else {
        textView.string = text
      }
      textView.textStorage?.addAttributes(
        [
          .font: targetFont,
          .foregroundColor: NSColor.labelColor,
          .paragraphStyle: paragraphStyle,
        ],
        range: NSRange(location: 0, length: (textView.string as NSString).length)
      )
      let end = (textView.string as NSString).length
      textView.setSelectedRange(NSRange(location: end, length: 0))
    }

    if let selectedRange, selectedRange != textView.selectedRange(),
       NSMaxRange(selectedRange) <= (textView.string as NSString).length {
      textView.setSelectedRange(selectedRange)
      textView.scrollRangeToVisible(selectedRange)
    } else if selectedRange == nil, textView.selectedRange().length > 0 {
      textView.setSelectedRange(NSRange(location: textView.selectedRange().location, length: 0))
    }

    if requestInitialFocus && !context.coordinator.hasFocusedOnce {
      context.coordinator.focusWhenReady()
    }
  }

  private static func resolvedFont(for text: String, isCode: Bool) -> NSFont {
    if isCode {
      return NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    }
    if text.unicodeScalars.contains(where: { $0.properties.isIdeographic }),
       let wenKai = NSFont(name: "LXGWWenKaiLite-Medium", size: 14) {
      return wenKai
    }
    return NSFont.systemFont(ofSize: 13.5, weight: .regular)
  }

  private static func makeParagraphStyle(isCode: Bool) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = isCode ? 2.5 : 3.5
    return style
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: OCRResultTextEditor
    weak var textView: OCRResultNSTextView?
    var isApplyingExternalUpdate = false
    var hasFocusedOnce = false
    var lastCodeStyle: Bool

    init(parent: OCRResultTextEditor) {
      self.parent = parent
      lastCodeStyle = parent.isCode
    }

    func focusWhenReady(attempt: Int = 0) {
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.hasFocusedOnce, let textView = self.textView else { return }
        if let window = textView.window {
          if self.parent.selectedRange != nil {
            self.hasFocusedOnce = true
            return
          }
          if window.firstResponder !== textView {
            window.makeFirstResponder(textView)
          }
          if window.firstResponder === textView {
            self.hasFocusedOnce = true
            return
          }
        }
        if attempt < 5 {
          self.focusWhenReady(attempt: attempt + 1)
        }
      }
    }

    func textDidChange(_ notification: Notification) {
      guard !isApplyingExternalUpdate,
            let textView = notification.object as? NSTextView else { return }
      let updated = textView.string
      if parent.text != updated {
        parent.text = updated
      }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard !isApplyingExternalUpdate,
            let textView = notification.object as? NSTextView else { return }
      let range = textView.selectedRange()
      let normalized: NSRange? = range.length > 0 ? range : nil
      if parent.selectedRange != normalized {
        parent.selectedRange = normalized
      }
    }
  }
}

/// Custom NSTextView that ensures standard editing shortcuts work inside a non-activating
/// floating panel even when Rockshot runs in `.accessory` mode without a visible Edit menu,
/// and forwards Escape (`cancelOperation`) to close the OCR result window.
final class OCRResultNSTextView: NSTextView {
  var onEditorClick: (() -> Void)?

  override func mouseDown(with event: NSEvent) {
    onEditorClick?()
    super.mouseDown(with: event)
  }

  override func cancelOperation(_ sender: Any?) {
    window?.cancelOperation(sender)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.type == .keyDown else {
      return super.performKeyEquivalent(with: event)
    }

    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let char = event.charactersIgnoringModifiers?.lowercased()

    if flags == .command {
      switch char {
      case "a":
        selectAll(nil)
        return true
      case "c":
        if selectedRange().length > 0 {
          copy(nil)
          return true
        }
      case "x":
        if selectedRange().length > 0 {
          cut(nil)
          return true
        }
      case "v":
        pasteAsPlainText(nil)
        return true
      case "z":
        if let undoManager, undoManager.canUndo {
          undoManager.undo()
          return true
        }
      default:
        break
      }
    } else if flags == [.command, .shift], char == "z" {
      if let undoManager, undoManager.canRedo {
        undoManager.redo()
        return true
      }
    }

    return super.performKeyEquivalent(with: event)
  }
}
