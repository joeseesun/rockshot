/**
 * [INPUT]: 依赖 QuickAccessPinShelfModels、NativeFileDragSourceView、ShelfDragSessionBox 与 L10n.SuperPin。
 * [OUTPUT]: 提供 QuickAccessPinShelfCardView（统一中转架单卡视图，覆盖视觉画面卡与文档/文件夹/压缩包磨砂卡、原生首击按钮、常驻锁定状态徽章与原生 NSMenu 右键菜单）。
 * [POS]: Features/QuickAccess/Components 的中转架卡片组件。固定 106pt 高度、所有操作槽位常驻占位仅切换 opacity 与色调，
 *        采用 .overlay 挂载 NativeFileDragSourceView + 原生 NSMenu（移除会与拖拽冲突的 SwiftUI .contextMenu），
 *        右上角移除/锁定按钮附带 acceptsFirstMouse 原生点击层，确保非激活浮窗下首击即删、按住即拖出。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct QuickAccessPinShelfCardView: View {
  let item: QuickAccessPinShelfItem
  let selectionNumber: Int?
  let isAnySelected: Bool
  let totalCount: Int
  let hasUnlockedItems: Bool
  let canMergeSelectedIntoStack: Bool
  let dragItemsProvider: () -> [QuickAccessPinShelfItem]
  let onPrepareDragPayload: ([QuickAccessPinShelfItem]) -> NativeDragPayload
  let onDragWillBegin: () -> Void
  let onDragOutCompleted: ([QuickAccessPinShelfItem], Bool) -> Void
  let onToggleSelect: (_ shift: Bool) -> Void
  let onToggleLock: (_ applyToAll: Bool) -> Void
  let onRestore: () -> Void
  let onRevealInFinder: () -> Void
  let onCopyItem: () -> Void
  let onOpenItem: () -> Void
  let onMergeStack: () -> Void
  let onSplitStack: () -> Void
  let onPackZip: () -> Void
  let onConvertPNG: () -> Void
  let onClose: () -> Void

  @State private var isHovering = false
  @State private var dragBox = ShelfDragSessionBox()

  private var isSelected: Bool { selectionNumber != nil }
  private var showsSelectRing: Bool { isSelected || isAnySelected || isHovering }
  private var showsLockBadgeAlways: Bool { item.isLocked && !item.isTuckedPin }
  private var showsLockButton: Bool { showsLockBadgeAlways || isHovering }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    ZStack {
      cardSurface(shape: shape)
        .overlay {
          NativeFileDragSourceView(
            payloadProvider: {
              let snapshot = dragItemsProvider()
              dragBox.items = snapshot
              return onPrepareDragPayload(snapshot)
            },
            cursor: .openHand,
            excludedHitRects: { bounds in
              var rects: [CGRect] = [
                // 右上角 3 枚操作钮（锁定 / Finder 或还原 / x 移出）始终留出直通热区，绝不被拖拽层遮挡
                CGRect(x: max(0, bounds.width - 94), y: 0, width: 94, height: 36),
              ]
              if showsSelectRing {
                rects.append(CGRect(x: 0, y: 0, width: 36, height: 36))
              }
              return rects
            },
            contextMenuProvider: { buildNativeContextMenu() },
            onTap: { modifiers, clickCount in
              if clickCount >= 2 {
                if item.isTuckedPin {
                  onRestore()
                } else {
                  onOpenItem()
                }
              } else {
                onToggleSelect(modifiers.contains(.shift))
              }
            },
            onDragWillBegin: onDragWillBegin,
            onDragDidEnd: { succeeded, _ in
              let snapshot = dragBox.items
              dragBox.items = []
              onDragOutCompleted(snapshot, succeeded)
            }
          )
        }

      overlayChrome
    }
    .frame(height: 106)
    .overlay(
      shape.strokeBorder(
        isSelected
          ? Color.accentColor
          : Color.primary.opacity(isHovering ? 0.22 : 0.10),
        lineWidth: isSelected ? 2 : 0.75
      )
    )
    .clipShape(shape)
    .animation(.easeOut(duration: 0.12), value: isHovering)
    .animation(.easeOut(duration: 0.12), value: isSelected)
    .alwaysHover { isHovering = $0 }
  }

  @ViewBuilder
  private func cardSurface(shape: RoundedRectangle) -> some View {
    if item.isVisualPreview {
      visualPreviewSurface(shape: shape)
    } else {
      documentCardSurface(shape: shape)
    }
  }

  // ==========================================================================
  // MARK: - 视觉大图底板 vs 文件/文件夹磨砂底板
  // ==========================================================================

  private func visualPreviewSurface(shape: RoundedRectangle) -> some View {
    Color.clear
      .overlay {
        Image(nsImage: item.thumbnail)
          .resizable()
          .aspectRatio(contentMode: .fill)
          .blur(radius: 14)
          .opacity(0.45)
      }
      .overlay {
        Color(nsColor: .controlBackgroundColor).opacity(0.42)
      }
      .overlay {
        Image(nsImage: item.thumbnail)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
          .shadow(color: .black.opacity(0.18), radius: 4, y: 1.5)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipShape(shape)
  }

  private func documentCardSurface(shape: RoundedRectangle) -> some View {
    HStack(spacing: 11) {
      ZStack(alignment: .bottomTrailing) {
        Image(nsImage: item.thumbnail)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fit)
          .frame(width: 40, height: 40)

        if item.isFileStack {
          Text("\(item.fileCount)")
            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(Capsule(style: .continuous).fill(Color.accentColor))
            .offset(x: 4, y: 3)
        }
      }
      .frame(width: 42, height: 42)

      VStack(alignment: .leading, spacing: 3) {
        Text(item.title)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.primary.opacity(0.92))
          .lineLimit(2)
          .truncationMode(.middle)

        HStack(spacing: 5) {
          if item.isFileStack {
            Text(L10n.SuperPin.shelfStackBadge(item.fileCount))
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(Color.accentColor)
              .padding(.horizontal, 5)
              .frame(height: 15)
              .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
          }
          if !item.subtitle.isEmpty {
            Text(item.subtitle)
              .font(.system(size: 10.5, weight: .medium).monospacedDigit())
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.top, 14)
    .padding(.bottom, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(nsColor: .controlBackgroundColor).opacity(0.56))
    .clipShape(shape)
  }

  // ==========================================================================
  // MARK: - 四角固定槽位浮层（零悬停抖动 + 首击必响应）
  // ==========================================================================

  private var overlayChrome: some View {
    VStack {
      HStack {
        selectionBadgeButton
        Spacer()
        HStack(spacing: 5) {
          ShelfCardCircleButton(
            systemName: item.isLocked ? "lock.fill" : "lock.open",
            help: item.isLocked ? L10n.SuperPin.shelfUnlockItem : L10n.SuperPin.shelfLockItem,
            tint: item.isLocked ? .amberLocked : .standard
          ) {
            onToggleLock(NSEvent.modifierFlags.contains(.option))
          }
          .opacity(showsLockButton ? 1 : 0)
          .allowsHitTesting(showsLockButton)

          if item.isTuckedPin {
            ShelfCardCircleButton(
              systemName: "arrow.up.left",
              help: L10n.SuperPin.shelfRestoreSingle,
              action: onRestore
            )
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
          } else {
            ShelfCardCircleButton(
              systemName: "folder",
              help: L10n.SuperPin.shelfRevealInFinder,
              action: onRevealInFinder
            )
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
          }

          // x 移出按钮常驻可点击（静默态微显、悬停态高亮），避免非激活浮窗悬停竞态导致点不动
          ShelfCardCircleButton(
            systemName: "xmark",
            help: item.isTuckedPin ? L10n.PreferencesQuickAccess.unpinAction : L10n.SuperPin.shelfRemoveItem,
            tint: .destructive,
            action: onClose
          )
          .opacity(isHovering ? 1 : 0.42)
        }
      }

      Spacer()

      if item.isVisualPreview {
        visualBottomBadges
          .allowsHitTesting(false)
      }
    }
    .padding(7)
  }

  private var selectionBadgeButton: some View {
    ZStack {
      if let selectionNumber {
        Circle()
          .fill(Color.accentColor)
          .frame(width: 21, height: 21)
        Text("\(selectionNumber)")
          .font(.system(size: 11, weight: .bold).monospacedDigit())
          .foregroundStyle(.white)
      } else {
        Circle()
          .fill(Color.black.opacity(0.42))
          .frame(width: 21, height: 21)
        Circle()
          .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
          .frame(width: 21, height: 21)
      }
    }
    .frame(width: 22, height: 22)
    .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
    .overlay {
      FirstMouseClickTarget {
        onToggleSelect(NSEvent.modifierFlags.contains(.shift))
      }
    }
    .opacity(showsSelectRing ? 1 : 0)
    .allowsHitTesting(showsSelectRing)
  }

  private var visualBottomBadges: some View {
    HStack(spacing: 5) {
      if item.isFileStack {
        HStack(spacing: 3) {
          Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: 8.5, weight: .semibold))
          Text(L10n.SuperPin.shelfStackBadge(item.fileCount))
            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.88)))
      }

      let metaText = item.isFileStack ? item.subtitle : item.pixelDimensionsText
      if !metaText.isEmpty || item.isBeautifyEnabled {
        HStack(spacing: 4) {
          if !metaText.isEmpty {
            Text(metaText)
              .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
          }
          if item.isBeautifyEnabled {
            Image(systemName: "photo.artframe")
              .font(.system(size: 9, weight: .semibold))
          }
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.52)))
      }

      Spacer()
    }
  }

  // ==========================================================================
  // MARK: - 原生 NSMenu 右键菜单（零拖拽手势冲突）
  // ==========================================================================

  private func buildNativeContextMenu() -> NSMenu {
    let menu = NSMenu()
    func addItem(_ title: String, action: @escaping () -> Void) {
      let item = ShelfMenuActionItem(title: title, handler: action)
      menu.addItem(item)
    }

    addItem(item.isLocked ? L10n.SuperPin.shelfUnlockItem : L10n.SuperPin.shelfLockItem) {
      onToggleLock(false)
    }
    if totalCount > 1 {
      addItem(hasUnlockedItems ? L10n.SuperPin.shelfLockAll : L10n.SuperPin.shelfUnlockAll) {
        onToggleLock(true)
      }
    }
    menu.addItem(.separator())
    addItem(L10n.SuperPin.shelfCopyItem, action: onCopyItem)
    if item.isTuckedPin {
      addItem(L10n.SuperPin.shelfRestoreSingle, action: onRestore)
    } else {
      addItem(L10n.SuperPin.shelfRevealInFinder, action: onRevealInFinder)
    }
    addItem(
      (item.isSingleImageFile || item.isSingleVideoFile)
        ? L10n.SuperPin.shelfEditSingle
        : L10n.SuperPin.shelfOpenItem,
      action: onOpenItem
    )
    menu.addItem(.separator())
    if canMergeSelectedIntoStack {
      addItem(L10n.SuperPin.shelfMergeStack, action: onMergeStack)
    }
    if item.isFileStack {
      addItem(L10n.SuperPin.shelfSplitStack, action: onSplitStack)
    }
    addItem(L10n.SuperPin.shelfPackZip, action: onPackZip)
    if item.canConvertWebImageToPNG {
      addItem(L10n.SuperPin.shelfConvertPNG, action: onConvertPNG)
    }
    menu.addItem(.separator())
    addItem(
      item.isTuckedPin ? L10n.PreferencesQuickAccess.unpinAction : L10n.SuperPin.shelfRemoveItem,
      action: onClose
    )
    return menu
  }
}

private final class ShelfMenuActionItem: NSMenuItem {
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

private enum ShelfCardButtonTint {
  case standard
  case amberLocked
  case destructive
}

private struct ShelfCardCircleButton: View {
  let systemName: String
  let help: String
  var tint: ShelfCardButtonTint = .standard
  let action: () -> Void

  @State private var isHovering = false

  private var fillColor: Color {
    switch tint {
    case .standard:
      return isHovering ? Color.black.opacity(0.78) : Color.black.opacity(0.56)
    case .amberLocked:
      return isHovering ? Color.orange : Color.orange.opacity(0.88)
    case .destructive:
      return isHovering ? Color.red.opacity(0.88) : Color.black.opacity(0.56)
    }
  }

  var body: some View {
    Image(systemName: systemName)
      .font(.system(size: 9.5, weight: .bold))
      .foregroundStyle(.white)
      .frame(width: 22, height: 22)
      .background(Circle().fill(fillColor))
      .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
      .overlay {
        FirstMouseClickTarget(action: action)
      }
      .alwaysHover { isHovering = $0 }
      .tip(help)
  }
}

/// 原生 AppKit 首击按钮接收器：在 `.nonactivatingPanel` 内的 `ScrollView` 中，
/// 即便 Rockshot 未处于前台激活态也能单次点击直接触发动作，无需先点亮窗口。
struct FirstMouseClickTarget: NSViewRepresentable {
  let action: () -> Void

  func makeNSView(context _: Context) -> FirstMouseClickNSView {
    let view = FirstMouseClickNSView()
    view.onClick = action
    return view
  }

  func updateNSView(_ nsView: FirstMouseClickNSView, context _: Context) {
    nsView.onClick = action
  }
}

final class FirstMouseClickNSView: NSView {
  var onClick: (() -> Void)?
  private var isTrackingPress = false

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .pointingHand)
  }

  override func mouseDown(with _: NSEvent) {
    isTrackingPress = true
  }

  override func mouseUp(with event: NSEvent) {
    let wasTracking = isTrackingPress
    isTrackingPress = false
    guard wasTracking else { return }
    let local = convert(event.locationInWindow, from: nil)
    if bounds.contains(local) {
      onClick?()
    }
  }
}
