//
//  InlineAnnotateAction.swift
//  Rockshot
//
//  [INPUT]: 依赖 RecordingOutputMode 的图标与 L10n 文案
//  [OUTPUT]: 提供 InlineAnnotateAction（截图并标注横条上可钉住或收进「更多」的动作）
//  [POS]: InlineAnnotateToolbarLayout 的动作维度。图标与菜单栏、录屏工具条、编辑器同源，
//         同一件事在各处用同一枚图标；执行逻辑在 InlineAreaUnifiedFloatingBar 里按会话分派
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

nonisolated enum InlineAnnotateAction: String, CaseIterable, Hashable, Identifiable {
  case recordVideo = "record_video"
  case recordGIF = "record_gif"
  case scrollingCapture = "scrolling_capture"
  case recognizeText = "ocr"
  case translate
  case pin
  case beautify
  case copyWithoutHistory = "copy_without_history"

  var id: String { rawValue }

  /// Pin (keep it on screen), OCR (the habit WeChat/QQ taught), Record Video (frame first,
  /// then decide to record) and Beautify (Rockshot's differentiator). GIF, scrolling capture
  /// and translate stay in `...`: each has a global shortcut, and scrolling greys out once
  /// anything is drawn.
  static let defaultPinned: [InlineAnnotateAction] = [.pin, .recognizeText, .recordVideo, .beautify]

  /// SF Symbol or `lucide.` glyph, matching the menu bar, recording toolbar and Annotate window.
  @MainActor var icon: String {
    switch self {
    case .recordVideo: return RecordingOutputMode.video.iconName
    case .recordGIF: return RecordingOutputMode.gif.iconName
    case .scrollingCapture: return "arrow.up.and.down"
    case .recognizeText: return "text.viewfinder"
    case .translate: return "translate"
    case .pin: return "lucide.pin"
    // 与编辑器「背景」、悬浮卡片「美化」同一枚相框：外框是背景，里面是图。
    case .beautify: return "lucide.image-framed"
    case .copyWithoutHistory: return "eye.slash"
    }
  }

  @MainActor var title: String {
    let zh = AreaSelectionStyleOption.prefersChinese
    switch self {
    case .recordVideo: return zh ? "录制视频" : "Record Video"
    case .recordGIF: return zh ? "录制 GIF" : "Record GIF"
    case .scrollingCapture: return L10n.Actions.scrollingCapture
    case .recognizeText: return L10n.Actions.captureTextOCR
    case .translate: return L10n.Translate.bobWindowTitle
    case .pin: return L10n.PreferencesQuickAccess.pinToScreenAction
    case .beautify: return zh ? "美化：加背景与边框" : "Beautify: Background & Frame"
    case .copyWithoutHistory: return zh ? "无痕复制（不入历史）" : "Copy Without History"
    }
  }
}
