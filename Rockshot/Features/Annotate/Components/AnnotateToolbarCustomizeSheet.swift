//
//  AnnotateToolbarCustomizeSheet.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotateToolbarLayout 与 AnnotateToolbarCollapsibleItem；依赖 PreferencesKeys 的
//           annotateToolbarPinnedSlots；依赖 Image.glyph 与 L10n
//  [OUTPUT]: 提供 AnnotateToolbarCustomizeSheet（自定义标注工具栏的面板）
//  [POS]: 工具栏布局的唯一编辑器。标注窗口（「更多」末项、工具栏右键）与偏好设置都弹出它。
//         直接读写 @AppStorage，正在打开的标注工具栏随编辑实时变化
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

struct AnnotateToolbarCustomizeSheet: View {
  @AppStorage(PreferencesKeys.annotateToolbarPinnedSlots) private var layout = AnnotateToolbarLayout.default
  @Environment(\.dismiss) private var dismiss

  /// 单列表同时呈现已钉住槽位、分隔线与「更多」槽位；拖过分隔线即可切换显隐。
  nonisolated enum RowEntry: Hashable, Identifiable {
    case slot(AnnotateToolbarCollapsibleItem)
    case overflowDivider

    var id: String {
      switch self {
      case .slot(let item): item.rawValue
      case .overflowDivider: "__overflow_divider__"
      }
    }
  }

  private var entries: [RowEntry] {
    layout.pinned.map(RowEntry.slot) + [.overflowDivider] + layout.overflow.map(RowEntry.slot)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(L10n.AnnotateUI.customizeToolbarTitle)
        .font(.headline)

      Text(L10n.AnnotateUI.customizeToolbarHint)
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      List {
        ForEach(entries) { entry in
          switch entry {
          case .slot(let item):
            row(item)
          case .overflowDivider:
            overflowDividerRow
              .moveDisabled(true)
          }
        }
        .onMove(perform: move)
      }
      .listStyle(.bordered(alternatesRowBackgrounds: false))
      .frame(height: 368)

      HStack {
        Button(L10n.AnnotateUI.restoreDefaultToolbar) {
          // 删掉键而不是写入默认值：以后默认布局变化时，没定制过的用户自动跟上。
          UserDefaults.standard.removeObject(forKey: PreferencesKeys.annotateToolbarPinnedSlots)
        }
        .disabled(layout == .default)

        Spacer()

        Button(L10n.Common.done) { dismiss() }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 360)
  }

  private func row(_ item: AnnotateToolbarCollapsibleItem) -> some View {
    let isPinned = layout.pinned.contains(item)
    return HStack(spacing: 10) {
      Toggle("", isOn: pinnedBinding(item))
        .toggleStyle(.checkbox)
        .labelsHidden()
        // 栏上至少留一个槽位：空布局会回到默认，看起来像勾选失灵。
        .disabled(isPinned && layout.pinned.count == 1)

      Image.glyph(item.tools[0].icon)
        .frame(width: 18, height: 18)
        .foregroundStyle(isPinned ? .primary : .secondary)

      Text(item.tools.map(\.displayName).joined(separator: " / "))
        .foregroundStyle(isPinned ? .primary : .secondary)
        .lineLimit(1)

      Spacer(minLength: 0)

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

  private func pinnedBinding(_ item: AnnotateToolbarCollapsibleItem) -> Binding<Bool> {
    Binding(
      get: { layout.pinned.contains(item) },
      set: { isOn in
        var pinned = layout.pinned
        if isOn {
          if !pinned.contains(item) { pinned.append(item) }
        } else if pinned.count > 1 {
          pinned.removeAll { $0 == item }
        }
        layout = AnnotateToolbarLayout(pinned: pinned)
      }
    )
  }

  private func move(from source: IndexSet, to destination: Int) {
    layout = Self.layoutAfterMoving(current: layout, from: source, to: destination)
  }

  nonisolated static func layoutAfterMoving(
    current: AnnotateToolbarLayout,
    from source: IndexSet,
    to destination: Int
  ) -> AnnotateToolbarLayout {
    var order: [RowEntry] = current.pinned.map(RowEntry.slot) + [.overflowDivider] + current.overflow.map(RowEntry.slot)
    order.move(fromOffsets: source, toOffset: destination)
    guard let dividerIndex = order.firstIndex(of: .overflowDivider) else { return current }
    let nextPinned = order[..<dividerIndex].compactMap { entry -> AnnotateToolbarCollapsibleItem? in
      if case .slot(let item) = entry { return item }
      return nil
    }
    guard !nextPinned.isEmpty else { return current }
    return AnnotateToolbarLayout(pinned: nextPinned)
  }
}
