//
//  InlineAnnotateToolbarCustomizeSheet.swift
//  Rockshot
//
//  [INPUT]: 依赖 InlineAnnotateToolbarLayout、PreferencesKeys.annotateInlineToolbarLayout、
//           AnnotateToolbarHelp、Image.glyph 与 L10n
//  [OUTPUT]: 提供 InlineAnnotateToolbarCustomizeSheet（偏好设置里自定义截图并标注工具栏的面板）
//  [POS]: 截图并标注工具栏的独立布局编辑器（偏好设置入口）。与主编辑器的
//         AnnotateToolbarCustomizeSheet 同构但读写独立的 annotateInlineToolbarLayout 键
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

struct InlineAnnotateToolbarCustomizeSheet: View {
  @AppStorage(PreferencesKeys.annotateInlineToolbarLayout)
  private var layout = InlineAnnotateToolbarLayout.default
  @Environment(\.dismiss) private var dismiss

  /// Single list showing pinned tools, the "More" divider, and overflow tools; dragging across
  /// the divider moves a tool between the bar and the `...` menu.
  nonisolated enum RowEntry: Hashable, Identifiable {
    case tool(AnnotationToolType)
    case overflowDivider

    var id: String {
      switch self {
      case .tool(let tool): tool.rawValue
      case .overflowDivider: "__inline_overflow_divider__"
      }
    }
  }

  private var entries: [RowEntry] {
    layout.pinned.map(RowEntry.tool) + [.overflowDivider] + layout.overflow.map(RowEntry.tool)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(L10n.AnnotateUI.customizeInlineToolbarTitle)
        .font(.headline)

      Text(L10n.AnnotateUI.customizeToolbarHint)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      List {
        ForEach(entries) { entry in
          switch entry {
          case .tool(let tool):
            row(tool)
          case .overflowDivider:
            overflowDividerRow
              .moveDisabled(true)
          }
        }
        .onMove(perform: move)
      }
      .listStyle(.bordered(alternatesRowBackgrounds: false))
      .frame(height: 396)

      Text(AreaSelectionStyleOption.prefersChinese ? "操作（勾选即放到工具条，其余在「更多」里）" : "Actions (checked ones sit on the bar, the rest in More)")
        .font(.callout)
        .foregroundStyle(.secondary)

      VStack(alignment: .leading, spacing: 6) {
        ForEach(InlineAnnotateAction.allCases) { action in
          Toggle(isOn: Binding(
            get: { layout.pinnedActions.contains(action) },
            set: { isOn in
              var actions = layout.pinnedActions.filter { $0 != action }
              if isOn { actions.append(action) }
              layout = layout.withPinnedActions(actions)
            }
          )) {
            HStack(spacing: 8) {
              Image.glyph(action.icon)
                .frame(width: 18, height: 18)
              Text(action.title)
            }
          }
          .toggleStyle(.checkbox)
        }
      }

      HStack {
        Button(L10n.AnnotateUI.restoreDefaultToolbar) {
          UserDefaults.standard.removeObject(forKey: PreferencesKeys.annotateInlineToolbarLayout)
        }
        .disabled(layout == .default)

        Spacer()

        Button(L10n.Common.done) { dismiss() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 372)
  }

  private func row(_ tool: AnnotationToolType) -> some View {
    let isPinned = layout.pinned.contains(tool)
    let shortcutKey = AnnotateToolbarHelp.menuKey(for: tool).uppercased()

    return HStack(spacing: 10) {
      Toggle("", isOn: pinnedBinding(tool))
        .toggleStyle(.checkbox)
        .labelsHidden()
        .disabled(isPinned && layout.pinned.count == 1)

      Image.glyph(tool.icon)
        .frame(width: 18, height: 18)
        .foregroundStyle(isPinned ? .primary : .secondary)

      Text(tool.displayName)
        .foregroundStyle(isPinned ? .primary : .secondary)
        .lineLimit(1)

      Spacer(minLength: 0)

      if !shortcutKey.isEmpty {
        Text(shortcutKey)
          .font(.system(size: 10, weight: .semibold, design: .rounded))
          .foregroundStyle(.tertiary)
          .padding(.horizontal, 5)
          .padding(.vertical, 2)
          .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .fill(Color.primary.opacity(0.06))
          )
      }

      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.tertiary)
        .accessibilityHidden(true)
    }
    .padding(.vertical, 2)
  }

  private var overflowDividerRow: some View {
    HStack(spacing: 8) {
      Image(systemName: "ellipsis.circle")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
      Text(L10n.Common.more)
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
      Rectangle()
        .fill(Color.secondary.opacity(0.22))
        .frame(height: 1)
    }
    .padding(.vertical, 3)
  }

  private func pinnedBinding(_ tool: AnnotationToolType) -> Binding<Bool> {
    Binding(
      get: { layout.pinned.contains(tool) },
      set: { isOn in
        var pinned = layout.pinned
        if isOn {
          if !pinned.contains(tool) { pinned.append(tool) }
        } else if pinned.count > 1 {
          pinned.removeAll { $0 == tool }
        }
        layout = layout.withPinned(pinned)
      }
    )
  }

  private func move(from source: IndexSet, to destination: Int) {
    layout = Self.layoutAfterMoving(current: layout, from: source, to: destination)
  }

  nonisolated static func layoutAfterMoving(
    current: InlineAnnotateToolbarLayout,
    from source: IndexSet,
    to destination: Int
  ) -> InlineAnnotateToolbarLayout {
    var order: [RowEntry] = current.pinned.map(RowEntry.tool) + [.overflowDivider] + current.overflow.map(RowEntry.tool)
    order.move(fromOffsets: source, toOffset: destination)
    guard let dividerIndex = order.firstIndex(of: .overflowDivider) else { return current }
    let nextPinned = order[..<dividerIndex].compactMap { entry -> AnnotationToolType? in
      if case .tool(let tool) = entry { return tool }
      return nil
    }
    guard !nextPinned.isEmpty else { return current }
    return current.withPinned(nextPinned)
  }
}
