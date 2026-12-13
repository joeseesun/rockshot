//
//  L10n+OCRResult.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Shared/Localization/L10n.swift 的 string / format 入口；键前缀 ocr. 与 preferences-capture. 由 manifest.json 映射到 Capture.xcstrings
 * [OUTPUT]: 导出 L10n.OCRResult（OCR 分析窗口与识别结果偏好设置的多语言文案）
 * [POS]: Features/Capture/OCR 的本地化入口，独立于主 L10n.swift 避免合并冲突
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation

extension L10n {
  nonisolated enum OCRResult {
    static var windowTitle: String {
      string(
        "ocr.result.window-title",
        defaultValue: "Text Recognition",
        comment: "Title of the floating editable OCR result window"
      )
    }

    static var imagePaneTitle: String {
      string(
        "ocr.result.image-pane-title",
        defaultValue: "Original Screenshot",
        comment: "Heading above the original screenshot in the OCR analysis window"
      )
    }

    static var textPaneTitle: String {
      string(
        "ocr.result.text-pane-title",
        defaultValue: "Recognized Text",
        comment: "Heading above the editable recognized text in the OCR analysis window"
      )
    }

    static var imageSelectionHint: String {
      string(
        "ocr.result.image-selection-hint",
        defaultValue: "Drag on the image to select text",
        comment: "Hint for selecting text directly in the screenshot"
      )
    }

    static var originalSelectionBadge: String {
      string(
        "ocr.result.original-selection-badge",
        defaultValue: "Text Selected in Image",
        comment: "Badge when text is selected in the screenshot"
      )
    }

    static var autoCopiedBadge: String {
      string(
        "ocr.result.auto-copied-badge",
        defaultValue: "Auto-copied",
        comment: "Subtle badge in OCR result window indicating text was automatically copied on arrival"
      )
    }

    static var editedBadge: String {
      string(
        "ocr.result.edited-badge",
        defaultValue: "Edited",
        comment: "Badge in OCR result window indicating unsaved user edits"
      )
    }

    static var restoreOriginal: String {
      string(
        "ocr.result.restore-original",
        defaultValue: "Restore Original",
        comment: "Button in OCR result window to revert edits back to recognized text"
      )
    }

    static var restoreOriginalTip: String {
      string(
        "ocr.result.restore-original-tip",
        defaultValue: "Revert edits back to the original recognized text",
        comment: "Tooltip for Restore Original button in OCR result window"
      )
    }

    static func selectionCountBadge(selected: Int, total: Int) -> String {
      format(
        "ocr.result.selection-count-badge",
        defaultValue: "Selected %1$d / %2$d",
        comment: "Badge showing selected character count out of total characters in OCR result window",
        selected,
        total
      )
    }

    static var translateAction: String {
      string(
        "ocr.result.translate-action",
        defaultValue: "Translate",
        comment: "Button in OCR result window to hand off recognized text to the translation card"
      )
    }

    static var translateSelectionAction: String {
      string(
        "ocr.result.translate-selection-action",
        defaultValue: "Translate Selection",
        comment: "Button in OCR result window when a text range is selected to translate only the selection"
      )
    }

    static var translateTip: String {
      string(
        "ocr.result.translate-tip",
        defaultValue: "Translate in-place (⌘T)",
        comment: "Tooltip for Translate button in OCR result window"
      )
    }

    static var copyAction: String {
      string(
        "ocr.result.copy-action",
        defaultValue: "Copy",
        comment: "Primary copy button in OCR result window"
      )
    }

    static var copySelectionAction: String {
      string(
        "ocr.result.copy-selection-action",
        defaultValue: "Copy Selection",
        comment: "Primary copy button in OCR result window when a text range is selected"
      )
    }

    static var copiedFeedback: String {
      string(
        "ocr.result.copied-feedback",
        defaultValue: "Copied",
        comment: "Inline confirmation text shown on the Copy button after copying in pinned OCR result window"
      )
    }

    static var copyTip: String {
      string(
        "ocr.result.copy-tip",
        defaultValue: "Copy text (⌘↩)",
        comment: "Tooltip for primary Copy button in OCR result window"
      )
    }

    static var copySelectionTip: String {
      string(
        "ocr.result.copy-selection-tip",
        defaultValue: "Copy selected text (⌘↩)",
        comment: "Tooltip for Copy Selection button in OCR result window"
      )
    }

    static var footerUnsavedHint: String {
      string(
        "ocr.result.footer-unsaved-hint",
        defaultValue: "Unsaved edits stay open",
        comment: "Footer hint in OCR result window explaining that outside clicks will not discard edited text"
      )
    }

    static var settingsTip: String {
      string(
        "ocr.result.settings-tip",
        defaultValue: "Text recognition settings",
        comment: "Tooltip for Settings gear button in OCR result window"
      )
    }

    static var resnipTip: String {
      string(
        "ocr.result.resnip-tip",
        defaultValue: "Capture text again (⌘R)",
        comment: "Tooltip for Resnip button in OCR result window"
      )
    }

    // MARK: - Preferences

    static var deliverySection: String {
      string(
        "preferences-capture.ocr-delivery-section",
        defaultValue: "Recognition Results",
        comment: "Section title in Capture > OCR preferences for post-OCR delivery behavior"
      )
    }

    static var afterActionTitle: String {
      string(
        "preferences-capture.ocr-after-action-title",
        defaultValue: "After Recognition",
        comment: "Setting row title for choosing automatic copying or the analysis window after OCR"
      )
    }

    static var afterActionDescription: String {
      string(
        "preferences-capture.ocr-after-action-description",
        defaultValue: "In the analysis window, select text in the screenshot on the left and edit the recognized text "
          + "on the right. Hold ⌥ (Option) when you release the mouse to switch modes for this capture only.",
        comment: "Description of the analysis window and one-time Option shortcut for OCR"
      )
    }

    static var afterActionCopy: String {
      string(
        "preferences-capture.ocr-after-action-copy",
        defaultValue: "Copy Automatically",
        comment: "Segmented option for copying OCR text directly to the clipboard"
      )
    }

    static var afterActionWindow: String {
      string(
        "preferences-capture.ocr-after-action-window",
        defaultValue: "Open Analysis Window",
        comment: "Segmented option for opening the OCR analysis window"
      )
    }

    static var windowAutoCopyTitle: String {
      string(
        "preferences-capture.ocr-window-auto-copy-title",
        defaultValue: "Also Copy When Opening the Analysis Window",
        comment: "Toggle title for automatically copying recognized text when opening the OCR result window"
      )
    }

    static var windowAutoCopyDescription: String {
      string(
        "preferences-capture.ocr-window-auto-copy-description",
        defaultValue: "Copy the recognized text to the clipboard before you edit it.",
        comment: "Toggle description for window auto-copy option"
      )
    }
  }
}
