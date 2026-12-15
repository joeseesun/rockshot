//
//  InlineAnnotateToolbarLayout.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotationToolType 的 drawableTools、primaryTools 与形状工具集合
//  [OUTPUT]: 提供 InlineAnnotateToolbarLayout（截图并标注工具栏的独立布局模型）
//  [POS]: 截图并标注（InlineAreaAnnotate）横条的可定制布局模型，独立于主编辑器的
//         AnnotateToolbarLayout。选择工具固定在首位，仅存 pinned 绘制工具顺序，overflow 由
//         drawableTools 减去 pinned 推导，保证不会有工具同时缺席两边
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

/// Ordered drawable tools pinned to the Capture Markup (`InlineAreaAnnotate`) toolbar.
/// Selection stays anchored at the start; every unpinned drawable tool lives in the `...` menu.
nonisolated struct InlineAnnotateToolbarLayout: Equatable {
  let pinned: [AnnotationToolType]

  private static let drawableToolSet: Set<AnnotationToolType> = Set(AnnotationToolType.drawableTools)
  private static let shapeToolSet: Set<AnnotationToolType> = [
    .rectangle, .filledRectangle, .oval, .arrow, .line
  ]

  /// Default layout: primary tools on the bar, advanced tools (stamp, measure, magnifier, watermark) in `...`.
  static let `default` = InlineAnnotateToolbarLayout(validated: AnnotationToolType.primaryTools)

  /// Drops unknown, non-drawable, and duplicate IDs; falls back to `.default` if empty.
  init(rawIDs: [String]) {
    var seen = Set<AnnotationToolType>()
    let items = rawIDs
      .compactMap(AnnotationToolType.init(rawValue:))
      .filter { Self.drawableToolSet.contains($0) && seen.insert($0).inserted }
    self = items.isEmpty ? .default : InlineAnnotateToolbarLayout(validated: items)
  }

  init(pinned: [AnnotationToolType]) {
    self.init(rawIDs: pinned.map(\.rawValue))
  }

  private init(validated items: [AnnotationToolType]) {
    pinned = items
  }

  /// Unpinned drawable tools in canonical order.
  var overflow: [AnnotationToolType] {
    let pinnedSet = Set(pinned)
    return AnnotationToolType.drawableTools.filter { !pinnedSet.contains($0) }
  }

  var rawIDs: [String] { pinned.map(\.rawValue) }

  /// Tool groups rendered on the inline toolbar: `[.selection]` first, then pinned drawable tools.
  /// Preserves the hairline divider between shape/line tools and other tools whenever the user
  /// hasn't interleaved the two sets; otherwise renders pinned tools as one continuous group in
  /// the user's exact custom order.
  var displayGroups: [[AnnotationToolType]] {
    var groups: [[AnnotationToolType]] = [[.selection]]
    let shapeIndices = pinned.indices.filter { Self.shapeToolSet.contains(pinned[$0]) }
    let otherIndices = pinned.indices.filter { !Self.shapeToolSet.contains(pinned[$0]) }

    if let lastShape = shapeIndices.last,
       let firstOther = otherIndices.first,
       lastShape < firstOther {
      groups.append(shapeIndices.map { pinned[$0] })
      groups.append(otherIndices.map { pinned[$0] })
    } else if !pinned.isEmpty {
      groups.append(pinned)
    }
    return groups
  }
}

/// One toolbar slot: a lone tool, or a family slot that holds its variants
/// (rectangle / filled / oval, arrow / line, pencil / highlighter), the same
/// grouping the Annotate window toolbar uses.
enum InlineAnnotateToolbarSlot: Hashable {
  case tool(AnnotationToolType)
  case family(AnnotateToolFamily)
}

extension InlineAnnotateToolbarLayout {
  /// `displayGroups` with variants folded into one family slot each, first
  /// occurrence keeping its position.
  var displaySlotGroups: [[InlineAnnotateToolbarSlot]] {
    var seenFamilies = Set<AnnotateToolFamily>()
    return displayGroups.map { tools in
      tools.compactMap { tool -> InlineAnnotateToolbarSlot? in
        guard let family = AnnotateToolFamily.family(of: tool), family.hasVariants else {
          return .tool(tool)
        }
        return seenFamilies.insert(family).inserted ? .family(family) : nil
      }
    }
    .filter { !$0.isEmpty }
  }
}

/// `@AppStorage` persistence as comma-separated `AnnotationToolType.rawValue` IDs.
extension InlineAnnotateToolbarLayout: RawRepresentable {
  init?(rawValue: String) {
    self.init(rawIDs: rawValue.split(separator: ",").map(String.init))
  }

  var rawValue: String { rawIDs.joined(separator: ",") }
}
