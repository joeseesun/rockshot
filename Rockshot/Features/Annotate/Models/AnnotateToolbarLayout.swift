//
//  AnnotateToolbarLayout.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotateToolFamily 的家族顺序；依赖 AnnotationToolType.advancedTools
//  [OUTPUT]: 提供 AnnotateToolbarCollapsibleItem（可定制槽位，带稳定字符串 ID）与
//            AnnotateToolbarLayout（用户钉在工具栏上的槽位顺序）
//  [POS]: 标注工具栏的可定制布局模型。只存 pinned，overflow 由全集减去 pinned 推导，
//         所以没有槽位会同时缺席两边。AnnotateToolbarView 渲染它，
//         AnnotateToolbarCustomizeSheet 编辑它，配置导入导出读写 rawIDs
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

/// A toolbar slot the user can pin to the bar or leave in the "More" menu.
nonisolated enum AnnotateToolbarCollapsibleItem: Hashable, Identifiable {
  /// 一族工具合用的槽位（形状、线条、遮挡、画笔……）。
  case family(AnnotateToolFamily)
  /// 单个工具（贴纸、测量、放大镜、水印）。
  case tool(AnnotationToolType)

  /// 全部槽位的规范顺序：工具家族在前，进阶工具在后。overflow 按这个顺序排列。
  static let allItems: [Self] = AnnotateToolFamily.toolbarFamilies.map(Self.family)
    + AnnotationToolType.advancedTools.map(Self.tool)
  /// 拼图模式不读用户布局，固定显示全部家族。
  static let combineItems: [Self] = AnnotateToolFamily.toolbarFamilies.map(Self.family)

  /// 持久化用的稳定 ID，例如 `family.shape`、`tool.stamp`。
  var rawValue: String {
    switch self {
    case .family(let family): return "family.\(family.rawValue)"
    case .tool(let tool): return "tool.\(tool.rawValue)"
    }
  }

  /// 只接受 `allItems` 里的槽位：未知或已下线的 ID 返回 nil。
  init?(rawValue: String) {
    guard let item = Self.allItems.first(where: { $0.rawValue == rawValue }) else { return nil }
    self = item
  }

  var id: String { rawValue }

  /// 这个槽位里的全部工具。
  var tools: [AnnotationToolType] {
    switch self {
    case .family(let family): return family.tools
    case .tool(let tool): return [tool]
    }
  }
}

/// The ordered slots pinned to the annotate toolbar. Everything else lives in "More".
nonisolated struct AnnotateToolbarLayout: Equatable {
  let pinned: [AnnotateToolbarCollapsibleItem]

  /// 现有用户零变化：全部家族在栏上，进阶工具在「更多」。
  static let `default` = AnnotateToolbarLayout(
    validated: AnnotateToolFamily.toolbarFamilies.map(AnnotateToolbarCollapsibleItem.family)
  )

  /// 丢弃未知与重复 ID；结果为空时回到默认布局。新版本新增的槽位不在 rawIDs 里，因此落进 overflow。
  init(rawIDs: [String]) {
    var seen = Set<AnnotateToolbarCollapsibleItem>()
    let items = rawIDs.compactMap(AnnotateToolbarCollapsibleItem.init(rawValue:)).filter { seen.insert($0).inserted }
    self = items.isEmpty ? .default : AnnotateToolbarLayout(validated: items)
  }

  init(pinned: [AnnotateToolbarCollapsibleItem]) {
    self.init(rawIDs: pinned.map(\.rawValue))
  }

  private init(validated items: [AnnotateToolbarCollapsibleItem]) {
    pinned = items
  }

  /// 未钉住的槽位，按规范顺序。
  var overflow: [AnnotateToolbarCollapsibleItem] {
    let pinnedSet = Set(pinned)
    return AnnotateToolbarCollapsibleItem.allItems.filter { !pinnedSet.contains($0) }
  }

  var rawIDs: [String] { pinned.map(\.rawValue) }
}

/// `@AppStorage` 直接读写：逗号连接的 rawIDs。ID 里不含逗号。
extension AnnotateToolbarLayout: RawRepresentable {
  init?(rawValue: String) {
    self.init(rawIDs: rawValue.split(separator: ",").map(String.init))
  }

  var rawValue: String { rawIDs.joined(separator: ",") }
}
