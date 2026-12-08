/**
 * [INPUT]: 依赖 QuickAccessPinShelfModels、NativeFileDragSourceView、ShelfDragSessionBox 与 L10n.SuperPin。
 * [OUTPUT]: 提供 QuickAccessPinShelfCardView（统一中转架单卡视图，覆盖视觉画面卡与文档/文件夹/压缩包磨砂卡、常驻锁定状态徽章与全功能右键菜单）。
 * [POS]: Features/QuickAccess/Components 的中转架卡片组件。固定 106pt 高度、所有操作槽位常驻占位仅切换 opacity 与色调，
 *        通过 NativeFileDragSourceView 的 flipped excludedHitRects 精确避让角标按钮热区，彻底消除悬停跳动。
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
      if item.isVisualPreview {
        visualPreviewSurface(shape: shape)
      } else {
        documentCardSurface(shape: shape)
      }

      NativeFileDragSourceView(
        payloadProvider: {
          let snapshot = dragItemsProvider()
          dragBox.items = snapshot
          return onPrepareDragPayload(snapshot)
        },
        cursor: .pointingHand,
        excludedHitRects: { bounds in
          [
            CGRect(x: 0, y: 0, width: 38, height: 38),
            CGRect(x: max(0, bounds.width - 96), y: 0, width: 96, height: 38),
          ]
        },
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
    .contextMenu { cardContextMenu }
    .animation(.easeOut(duration: 0.12), value: isHovering)
    .animation(.easeOut(duration: 0.12), value: isSelected)
    .alwaysHover { isHovering = $0 }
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
          .shadow(color: .black.opacity(0.24), radius: 6, y: 2)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
      }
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
  // MARK: - 四角固定槽位浮层（零悬停抖动）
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

          Group {
            if item.isTuckedPin {
              ShelfCardCircleButton(
                systemName: "arrow.up.left",
                help: L10n.SuperPin.shelfRestoreSingle,
                action: onRestore
              )
            } else {
              ShelfCardCircleButton(
                systemName: "folder",
                help: L10n.SuperPin.shelfRevealInFinder,
                action: onRevealInFinder
              )
            }

            ShelfCardCircleButton(
              systemName: "xmark",
              help: item.isTuckedPin ? L10n.PreferencesQuickAccess.unpinAction : L10n.SuperPin.shelfRemoveItem,
              tint: .destructive,
              action: onClose
            )
          }
          .opacity(isHovering ? 1 : 0)
          .allowsHitTesting(isHovering)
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
    Button {
      onToggleSelect(NSEvent.modifierFlags.contains(.shift))
    } label: {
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
      .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
    }
    .buttonStyle(.plain)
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
  // MARK: - 右键上下文菜单
  // ==========================================================================

  @ViewBuilder
  private var cardContextMenu: some View {
    Button(item.isLocked ? L10n.SuperPin.shelfUnlockItem : L10n.SuperPin.shelfLockItem) {
      onToggleLock(false)
    }
    if totalCount > 1 {
      Button(hasUnlockedItems ? L10n.SuperPin.shelfLockAll : L10n.SuperPin.shelfUnlockAll) {
        onToggleLock(true)
      }
    }
    Divider()
    Button(L10n.SuperPin.shelfCopyItem, action: onCopyItem)
    if item.isTuckedPin {
      Button(L10n.SuperPin.shelfRestoreSingle, action: onRestore)
    } else {
      Button(L10n.SuperPin.shelfRevealInFinder, action: onRevealInFinder)
    }
    Button(
      (item.isSingleImageFile || item.isSingleVideoFile)
        ? L10n.SuperPin.shelfEditSingle
        : L10n.SuperPin.shelfOpenItem,
      action: onOpenItem
    )
    Divider()
    if canMergeSelectedIntoStack {
      Button(L10n.SuperPin.shelfMergeStack, action: onMergeStack)
    }
    if item.isFileStack {
      Button(L10n.SuperPin.shelfSplitStack, action: onSplitStack)
    }
    Button(L10n.SuperPin.shelfPackZip, action: onPackZip)
    if item.canConvertWebImageToPNG {
      Button(L10n.SuperPin.shelfConvertPNG, action: onConvertPNG)
    }
    Divider()
    Button(
      item.isTuckedPin ? L10n.PreferencesQuickAccess.unpinAction : L10n.SuperPin.shelfRemoveItem,
      role: .destructive,
      action: onClose
    )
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
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: 9.5, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: 22, height: 22)
        .background(Circle().fill(fillColor))
        .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
    }
    .buttonStyle(.plain)
    .alwaysHover { isHovering = $0 }
    .tip(help)
  }
}
