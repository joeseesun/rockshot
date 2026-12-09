//
//  AnnotateState+Inspector.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotateState 的 quickProperties* 能力判断与 selectedTranslation
//  [OUTPUT]: 提供 AnnotateQuickPropertyKind、isQuickPropertyVisible(_:)、quickPropertiesHasEditableControls、showsFloatingInspector
//  [POS]: 浮动检查器与选区即时标注栏的共享属性清单与唯一显隐判断。新增属性必须在枚举和两端穷举 switch 中同步声明
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

/// Single source of truth for every property control in Annotate quick-properties surfaces.
/// Exhaustive switches (no `default`) guarantee new tool properties cannot be silently dropped
/// from either the full editor or Capture Markup's inline bar.
enum AnnotateQuickPropertyKind: CaseIterable, Hashable {
  case translation
  case strokeColor
  case fill
  case textBackground
  case textFont
  case textFontSize
  case watermark
  case blurType
  case spotlightOpacity
  case strokeWidth
  case cornerRadius
  case lineStyle
  case arrowStyle
  case annotationRotation
  case stamp
  case highlighterTextSnapping
  case measureAxis
  case measureUnit
  case magnifier

  /// Explicit parity declaration for Capture Markup (`InlineAreaPropertiesBar`).
  var isSupportedInInlineAreaBar: Bool {
    switch self {
    case .strokeColor, .fill, .textBackground, .textFont, .textFontSize,
         .watermark, .blurType, .spotlightOpacity, .strokeWidth,
         .cornerRadius, .lineStyle, .arrowStyle, .stamp:
      return true
    case .translation, .annotationRotation, .highlighterTextSnapping,
         .measureAxis, .measureUnit, .magnifier:
      return false
    }
  }
}

extension AnnotateState {
  // ============================================================
  // MARK: 渐进式呈现
  // 检查器只在「有东西可改」时出现：选中了可调样式的标注，
  // 或拿着一个有默认样式的工具。选择工具空选时不出现，画布不被打扰。
  // ============================================================

  func isQuickPropertyVisible(_ kind: AnnotateQuickPropertyKind) -> Bool {
    switch kind {
    case .translation:
      return quickPropertiesSelectedAnnotationCount == 1 && selectedTranslation != nil
    case .strokeColor:
      return quickPropertiesSupportsStrokeColor
    case .fill:
      return quickPropertiesSupportsFill
    case .textBackground:
      return quickPropertiesSupportsTextBackground
    case .textFont:
      return quickPropertiesSupportsTextFont
    case .textFontSize:
      return quickPropertiesSupportsTextFontSize
    case .watermark:
      return quickPropertiesSupportsWatermark
    case .blurType:
      return quickPropertiesSupportsBlurType
    case .spotlightOpacity:
      return quickPropertiesSupportsSpotlightOpacity
    case .strokeWidth:
      return quickPropertiesSupportsStrokeWidth
    case .cornerRadius:
      return quickPropertiesSupportsCornerRadius
    case .lineStyle:
      return quickPropertiesSupportsLineStyle
    case .arrowStyle:
      return quickPropertiesSupportsArrowStyle
    case .annotationRotation:
      return quickPropertiesSupportsAnnotationRotation
    case .stamp:
      return quickPropertiesSupportsStamp
    case .highlighterTextSnapping:
      return quickPropertiesSupportsHighlighterTextSnapping
    case .measureAxis:
      return quickPropertiesSupportsMeasureAxis
    case .measureUnit:
      return quickPropertiesSupportsMeasureUnit
    case .magnifier:
      return quickPropertiesSupportsMagnifier
    }
  }

  /// All quick-property kinds active for the current selection or tool.
  var visibleQuickProperties: Set<AnnotateQuickPropertyKind> {
    Set(AnnotateQuickPropertyKind.allCases.filter(isQuickPropertyVisible))
  }

  /// 当前上下文是否有任何可编辑的样式控件。
  var quickPropertiesHasEditableControls: Bool {
    AnnotateQuickPropertyKind.allCases.contains(where: isQuickPropertyVisible)
  }

  /// 浮动检查器是否显示。预览模式与无可编辑项时隐藏。
  var showsFloatingInspector: Bool {
    editorMode != .preview && showsQuickPropertiesBar && quickPropertiesHasEditableControls
  }
}
