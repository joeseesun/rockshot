//
//  InlineAnnotateToolbarLayout.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotationToolType 的 drawableTools、primaryTools、AnnotateToolFamily 与 InlineAnnotateAction
//  [OUTPUT]: 提供 InlineAnnotateToolbarLayout（截图并标注工具栏的独立布局模型）与 InlineAnnotateToolbarSlot
//  [POS]: 截图并标注（InlineAreaAnnotate）横条的可定制布局模型，独立于主编辑器的
//         AnnotateToolbarLayout。选择工具固定在首位；工具与动作（录屏、长截图、OCR、翻译、钉图、美化）
//         各存一份 pinned 顺序，overflow 由全集减去 pinned 推导，保证任何项都不会两边同时缺席
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

/// Ordered tools and actions pinned to the Capture Markup (`InlineAreaAnnotate`) toolbar.
/// Selection stays anchored at the start; everything unpinned lives in the `...` menu.
nonisolated struct InlineAnnotateToolbarLayout: Equatable {
  let pinned: [AnnotationToolType]
  let pinnedActions: [InlineAnnotateAction]

  private static let drawableToolSet: Set<AnnotationToolType> = Set(AnnotationToolType.drawableTools)
  private static let shapeToolSet: Set<AnnotationToolType> = [
    .rectangle, .filledRectangle, .oval, .arrow, .line
  ]

  /// Everyday markup tools on the bar; Spotlight (rare, icon not self-explanatory) and the
  /// advanced tools in `...`. Actions: see `InlineAnnotateAction.defaultPinned`.
  static let defaultTools: [AnnotationToolType] = AnnotationToolType.primaryTools.filter { $0 != .spotlight }

  static let `default` = InlineAnnotateToolbarLayout(
    validatedTools: defaultTools,
    actions: InlineAnnotateAction.defaultPinned
  )

  /// Drops unknown, non-drawable, and duplicate IDs; empty tools fall back to the default tools.
  /// `actionRawIDs == nil` (layouts saved before actions were customizable) means default actions.
  init(rawIDs: [String], actionRawIDs: [String]? = nil) {
    var seen = Set<AnnotationToolType>()
    let tools = rawIDs
      .compactMap(AnnotationToolType.init(rawValue:))
      .filter { Self.drawableToolSet.contains($0) && seen.insert($0).inserted }
    var seenActions = Set<InlineAnnotateAction>()
    let actions = actionRawIDs.map {
      $0.compactMap(InlineAnnotateAction.init(rawValue:)).filter { seenActions.insert($0).inserted }
    } ?? InlineAnnotateAction.defaultPinned
    self.init(validatedTools: tools.isEmpty ? Self.defaultTools : tools, actions: actions)
  }

  init(pinned: [AnnotationToolType], pinnedActions: [InlineAnnotateAction] = InlineAnnotateAction.defaultPinned) {
    self.init(rawIDs: pinned.map(\.rawValue), actionRawIDs: pinnedActions.map(\.rawValue))
  }

  private init(validatedTools: [AnnotationToolType], actions: [InlineAnnotateAction]) {
    pinned = validatedTools
    pinnedActions = actions
  }

  func withPinned(_ tools: [AnnotationToolType]) -> InlineAnnotateToolbarLayout {
    InlineAnnotateToolbarLayout(pinned: tools, pinnedActions: pinnedActions)
  }

  func withPinnedActions(_ actions: [InlineAnnotateAction]) -> InlineAnnotateToolbarLayout {
    InlineAnnotateToolbarLayout(pinned: pinned, pinnedActions: actions)
  }

  /// Unpinned drawable tools in canonical order.
  var overflow: [AnnotationToolType] {
    let pinnedSet = Set(pinned)
    return AnnotationToolType.drawableTools.filter { !pinnedSet.contains($0) }
  }

  /// Unpinned actions in canonical order.
  var overflowActions: [InlineAnnotateAction] {
    let pinnedSet = Set(pinnedActions)
    return InlineAnnotateAction.allCases.filter { !pinnedSet.contains($0) }
  }

  var rawIDs: [String] { pinned.map(\.rawValue) }
  var actionRawIDs: [String] { pinnedActions.map(\.rawValue) }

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

/// `@AppStorage` persistence: comma-separated tool IDs, then `actions:` and the action IDs.
/// Strings saved before actions existed carry no `actions:` part and get the default actions.
extension InlineAnnotateToolbarLayout: RawRepresentable {
  private static let actionsMarker = "actions:"

  init?(rawValue: String) {
    let parts = rawValue.components(separatedBy: "|")
    let tools = parts[0].split(separator: ",").map(String.init)
    let actionPart = parts.dropFirst().first { $0.hasPrefix(Self.actionsMarker) }
    let actions = actionPart.map {
      $0.dropFirst(Self.actionsMarker.count).split(separator: ",").map(String.init)
    }
    self.init(rawIDs: tools, actionRawIDs: actions)
  }

  var rawValue: String {
    rawIDs.joined(separator: ",") + "|" + Self.actionsMarker + actionRawIDs.joined(separator: ",")
  }
}
