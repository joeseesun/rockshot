/**
 * [INPUT]: 依赖 SwiftUI、AppKit、NativeFileDragSourceView、QuickAccessPinShelfModels、
 *          DropShelfFloatingIslandStore 与 L10n.SuperPin。
 * [OUTPUT]: 提供 DropShelfFloatingIslandView（Dropover 风格原地磁吸接收圈与便携中转浮岛视图）。
 * [POS]: Features/QuickAccess/Components 的原地浮岛展示层。严格遵守零悬停抖动原则（无 scaleEffect/layout 跳动）、
 *        自定义提示与克制图标审美，支持原地继续拖入、整组/单条原生拖出、打包 ZIP 与一键收边归位右缘。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct DropShelfFloatingIslandView: View {
  @ObservedObject var islandStore: DropShelfFloatingIslandStore
  @ObservedObject var shelfStore: QuickAccessPinShelfStore

  let onDockToRight: () -> Void
  let onDismiss: () -> Void
  let onToggleLockAll: () -> Void
  let onQuickAction: (DropzoneActionSlot) -> Void
  let onRemoveItem: (UUID) -> Void
  let onOpenItem: (QuickAccessPinShelfItem) -> Void
  let onCopyItem: (QuickAccessPinShelfItem) -> Void
  let onRevealItem: (QuickAccessPinShelfItem) -> Void
  let onPrepareDragPayload: ([QuickAccessPinShelfItem]) -> NativeDragPayload
  let onDragOutCompleted: ([QuickAccessPinShelfItem], Bool) -> Void

  private var visibleItems: [QuickAccessPinShelfItem] {
    let byID = Dictionary(uniqueKeysWithValues: shelfStore.items.map { ($0.id, $0) })
    return islandStore.itemIDs.compactMap { byID[$0] }
  }

  private var allLocked: Bool {
    !visibleItems.isEmpty && visibleItems.allSatisfy(\.isLocked)
  }

  var body: some View {
    Group {
      switch islandStore.phase {
      case .receptor:
        receptorView
      case .stashed:
        stashedIslandView
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .environment(\.usesNonActivatingHoverTracking, true)
  }

  // MARK: - 态 1：统一接收盒（主寄存框 + 标注 / 拼图 / 翻译 / 压缩，与顶部 Dropzone 完全一致）

  private var receptorView: some View {
    let containerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    let stashHighlighted = islandStore.activeReceptorSlot == .stash
    let mainShape = RoundedRectangle(cornerRadius: 13, style: .continuous)

    return VStack(spacing: DropShelfMenuBarDropzoneLayout.sectionSpacing) {
      VStack(spacing: 5) {
        HStack(spacing: 6) {
          Image(systemName: "tray.and.arrow.down.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(stashHighlighted ? Color.accentColor : Color.primary)
          Text(islandStore.isShiftHeld ? L10n.SuperPin.dropzoneMainStackTitle : L10n.SuperPin.floatingIslandDropTitle)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Color.primary)
            .lineLimit(1)
        }

        Text(L10n.SuperPin.dropzoneMainSubtitle)
          .font(.system(size: 11))
          .foregroundStyle(Color.secondary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity)
      .frame(height: DropShelfMenuBarDropzoneLayout.mainZoneHeight)
      .background(
        mainShape.fill(stashHighlighted ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
      )
      .overlay(
        mainShape.strokeBorder(
          stashHighlighted ? Color.accentColor.opacity(0.88) : Color.primary.opacity(0.18),
          style: StrokeStyle(lineWidth: stashHighlighted ? 1.8 : 1.2, dash: stashHighlighted ? [] : [5, 4])
        )
      )

      HStack(spacing: DropShelfMenuBarDropzoneLayout.actionGridSpacing) {
        ForEach(DropzoneActionSlot.quickActions) { slot in
          let highlighted = islandStore.activeReceptorSlot == slot
          let tileShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

          VStack(spacing: 5) {
            Image(systemName: slot.symbolName)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(highlighted ? Color.accentColor : Color.primary)
            Text(slot.localizedTitle)
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(
            tileShape.fill(highlighted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
          )
          .overlay(
            tileShape.strokeBorder(
              highlighted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.10),
              lineWidth: highlighted ? 1.5 : 1
            )
          )
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(.horizontal, DropShelfMenuBarDropzoneLayout.horizontalPadding)
    .padding(.top, DropShelfMenuBarDropzoneLayout.topPadding)
    .padding(.bottom, DropShelfMenuBarDropzoneLayout.bottomPadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.ultraThinMaterial, in: containerShape)
    .overlay(
      containerShape.strokeBorder(
        islandStore.isDropHovering ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.14),
        lineWidth: 1
      )
    )
  }

  // MARK: - 态 2：便携中转浮岛

  private var stashedIslandView: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    let highlighted = islandStore.isDropHovering

    return VStack(spacing: 0) {
      headerBar
      Divider().opacity(0.35)
      itemsList
      Divider().opacity(0.35)
      footerBar
    }
    .background(.ultraThinMaterial, in: shape)
    .background(shape.fill(highlighted ? Color.accentColor.opacity(0.08) : Color.clear))
    .overlay(
      shape.strokeBorder(
        highlighted ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.14),
        lineWidth: highlighted ? 1.8 : 1
      )
    )
  }

  private var headerBar: some View {
    HStack(spacing: 6) {
      // 标题栏左侧与空白区挂接原生 AppKit 拖窗手柄，保证非激活浮岛按住即拖走
      ZStack(alignment: .leading) {
        HStack(spacing: 6) {
          Image(systemName: "line.3.horizontal")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.75))

          Image(systemName: "tray.full.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.accentColor)

          Text(L10n.SuperPin.floatingIslandHeader(visibleItems.count))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.primary)
            .lineLimit(1)

          Spacer(minLength: 4)
        }
        FloatingIslandWindowDragHandle()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      IslandChromeIconButton(
        symbol: allLocked ? "lock.fill" : "lock.open",
        tint: allLocked ? .accentColor : .secondary,
        accessibilityLabel: allLocked ? L10n.SuperPin.shelfUnlockAll : L10n.SuperPin.shelfLockAll,
        action: onToggleLockAll
      )

      IslandChromeIconButton(
        symbol: "sidebar.right",
        tint: .secondary,
        accessibilityLabel: L10n.SuperPin.floatingIslandDockToRight,
        action: onDockToRight
      )

      IslandChromeIconButton(
        symbol: "xmark",
        tint: .secondary,
        accessibilityLabel: L10n.Common.close,
        action: onDismiss
      )
    }
    .padding(.horizontal, 12)
    .frame(height: 38)
  }

  private var itemsList: some View {
    ScrollView(.vertical, showsIndicators: false) {
      LazyVStack(spacing: 6) {
        ForEach(visibleItems) { item in
          FloatingIslandItemRow(
            item: item,
            islandStore: islandStore,
            shelfStore: shelfStore,
            onRemove: { onRemoveItem(item.id) },
            onOpen: { onOpenItem(item) },
            onCopy: { onCopyItem(item) },
            onReveal: { onRevealItem(item) },
            onPrepareDrag: { onPrepareDragPayload([item]) },
            onDragCompleted: { succeeded in onDragOutCompleted([item], succeeded) }
          )
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
    }
  }

  private var footerBar: some View {
    HStack(spacing: 6) {
      // 整岛一键原生拖出握把（overlay 绑定精确胶囊尺寸，避免 fixedSize 造成 0×0）
      HStack(spacing: 5) {
        Image(systemName: "hand.draw")
          .font(.system(size: 11, weight: .medium))
        Text(L10n.SuperPin.floatingIslandDragAll)
          .font(.system(size: 11, weight: .medium))
          .lineLimit(1)
      }
      .foregroundStyle(Color.primary)
      .padding(.horizontal, 10)
      .frame(height: 26)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Color.primary.opacity(0.08))
      )
      .overlay {
        NativeFileDragSourceView(
          payloadProvider: { onPrepareDragPayload(visibleItems) },
          cursor: .openHand,
          onDragWillBegin: {
            islandStore.isDraggingOut = true
            shelfStore.isDraggingOut = true
          },
          onDragDidEnd: { succeeded, _ in
            shelfStore.isDraggingOut = false
            onDragOutCompleted(visibleItems, succeeded)
          }
        )
      }
      .fixedSize()

      Spacer(minLength: 4)

      HStack(spacing: 4) {
        ForEach(DropzoneActionSlot.quickActions) { slot in
          IslandFooterIconButton(
            symbol: slot.symbolName,
            help: slot.localizedTitle,
            action: { onQuickAction(slot) }
          )
        }
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 42)
  }
}

// MARK: - 浮岛单行条目（零悬停抖动 + 原生拖出）

private struct FloatingIslandItemRow: View {
  let item: QuickAccessPinShelfItem
  @ObservedObject var islandStore: DropShelfFloatingIslandStore
  @ObservedObject var shelfStore: QuickAccessPinShelfStore
  let onRemove: () -> Void
  let onOpen: () -> Void
  let onCopy: () -> Void
  let onReveal: () -> Void
  let onPrepareDrag: () -> NativeDragPayload
  let onDragCompleted: (Bool) -> Void

  @State private var isHovering = false

  var body: some View {
    HStack(spacing: 8) {
      thumbnailView
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 4) {
          Text(item.title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .truncationMode(.middle)
          if item.isLocked {
            Image(systemName: "lock.fill")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(Color.accentColor)
          }
        }
        Text(item.subtitle)
          .font(.system(size: 10.5))
          .foregroundStyle(Color.secondary)
          .lineLimit(1)
      }
      Spacer(minLength: 4)

      // 预留固定槽位，原生首击即删（零抖动）
      Image(systemName: "xmark")
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundStyle(Color.secondary)
        .frame(width: 20, height: 20)
        .background(Circle().fill(Color.primary.opacity(0.08)))
        .overlay {
          FirstMouseClickTarget(action: onRemove)
        }
        .opacity(isHovering ? 1 : 0.42)
    }
    .padding(.horizontal, 8)
    .frame(height: 56)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.primary.opacity(isHovering ? 0.08 : 0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Color.primary.opacity(isHovering ? 0.16 : 0.07), lineWidth: 1)
    )
    .overlay {
      NativeFileDragSourceView(
        payloadProvider: onPrepareDrag,
        cursor: .openHand,
        excludedHitRects: { bounds in
          [CGRect(x: max(0, bounds.width - 34), y: 0, width: 34, height: bounds.height)]
        },
        contextMenuProvider: { buildRowContextMenu() },
        onTap: { _, clickCount in
          if clickCount == 2 { onOpen() }
        },
        onDragWillBegin: {
          islandStore.isDraggingOut = true
          shelfStore.isDraggingOut = true
        },
        onDragDidEnd: { succeeded, _ in
          shelfStore.isDraggingOut = false
          onDragCompleted(succeeded)
        }
      )
    }
    .alwaysHover { isHovering = $0 }
  }

  private func buildRowContextMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(IslandRowMenuActionItem(title: L10n.Common.copy, handler: onCopy))
    menu.addItem(IslandRowMenuActionItem(title: L10n.SuperPin.shelfRevealInFinder, handler: onReveal))
    menu.addItem(.separator())
    menu.addItem(IslandRowMenuActionItem(title: L10n.SuperPin.shelfRemoveItem, handler: onRemove))
    return menu
  }

  private var thumbnailView: some View {
    Group {
      if item.isVisualPreview {
        Image(nsImage: item.thumbnail)
          .resizable()
          .aspectRatio(contentMode: .fill)
          .frame(width: 38, height: 38)
          .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
      } else {
        Image(nsImage: item.thumbnail)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 34, height: 34)
      }
    }
    .frame(width: 38, height: 38)
  }
}

private struct IslandChromeIconButton: View {
  let symbol: String
  let tint: Color
  let accessibilityLabel: String
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(isHovering ? Color.primary : tint)
        .frame(width: 22, height: 22)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(isHovering ? 0.10 : 0))
        )
    }
    .buttonStyle(.plain)
    .accessibilityLabel(accessibilityLabel)
    .onHover { isHovering = $0 }
  }
}

private struct IslandFooterIconButton: View {
  let symbol: String
  let help: String
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: 11.5, weight: .semibold))
      .foregroundStyle(isHovering ? Color.accentColor : Color.primary.opacity(0.84))
      .frame(width: 28, height: 26)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Color.primary.opacity(isHovering ? 0.13 : 0.06))
      )
      .overlay {
        FirstMouseClickTarget(action: action)
      }
      .alwaysHover { isHovering = $0 }
      .tip(help)
  }
}

/// 原生 AppKit 窗口拖动手柄：在 `.nonactivatingPanel` 顶栏按住鼠标首击即调用 `window.performDrag`，
/// 绕开 SwiftUI 吞事件导致 `isMovableByWindowBackground` 失效的问题，且绝不抢占前台 App 焦点。
private struct FloatingIslandWindowDragHandle: NSViewRepresentable {
  func makeNSView(context _: Context) -> FloatingIslandWindowDragNSView {
    FloatingIslandWindowDragNSView()
  }

  func updateNSView(_: FloatingIslandWindowDragNSView, context _: Context) {}
}

private final class IslandRowMenuActionItem: NSMenuItem {
  private let handler: () -> Void

  init(title: String, handler: @escaping () -> Void) {
    self.handler = handler
    super.init(title: title, action: #selector(invokeHandler), keyEquivalent: "")
    target = self
  }

  @available(*, unavailable)
  required init(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func invokeHandler() {
    handler()
  }
}

private final class FloatingIslandWindowDragNSView: NSView {
  override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .openHand)
  }

  override func mouseDown(with event: NSEvent) {
    window?.performDrag(with: event)
  }
}
