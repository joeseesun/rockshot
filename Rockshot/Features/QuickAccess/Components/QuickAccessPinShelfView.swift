/**
 * [INPUT]: 依赖 QuickAccessPinShelfModels、QuickAccessPinShelfCardView、NativeFileDragSourceView、ThemeManager 与 L10n.SuperPin。
 * [OUTPUT]: 提供 QuickAccessPinShelfActions 与 QuickAccessPinShelfView（右侧磁吸叠卡胶囊 + 边缘拖拽唤醒接收器 + 全格式暂存抽屉）。
 * [POS]: 右侧边统一临时中转架的容器视图层。固定透明包络内以临界阻尼物理弹簧从右屏边缘滑出/收回，
 *        统一复用 Shared/Components/NativeFileDragSourceView 驱动单卡与批量多文件拖出，严守零悬停抖动原则。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct QuickAccessPinShelfActions {
  let onExpandDrawer: () -> Void
  let onRestoreItem: (UUID) -> Void
  let onRestoreAll: () -> Void
  let onCloseItem: (UUID) -> Void
  let onToggleLock: (_ id: UUID, _ applyToAll: Bool) -> Void
  let onClearUnlocked: () -> Void
  let onRevealInFinder: (QuickAccessPinShelfItem) -> Void
  let onRevealItemsInFinder: ([QuickAccessPinShelfItem]) -> Void
  let onCopyToClipboard: (QuickAccessPinShelfItem) -> Void
  let onOpenItemInEditor: (QuickAccessPinShelfItem) -> Void
  let onMergeSelectedIntoStack: () -> Void
  let onSplitStack: (UUID) -> Void
  let onPackItemsAsZip: ([QuickAccessPinShelfItem]) -> Void
  let onConvertItemToPNG: (UUID) -> Void
  let onOpenInCanvas: ([QuickAccessPinShelfItem]) -> Void
  let onOpenInBento: ([QuickAccessPinShelfItem]) -> Void
  let onPrepareDragPayload: ([QuickAccessPinShelfItem]) -> NativeDragPayload
  let onDragOutCompleted: (_ items: [QuickAccessPinShelfItem], _ succeeded: Bool) -> Void
}

// MARK: - 根视图：固定包络内物理弹簧滑出

struct QuickAccessPinShelfView: View {
  @ObservedObject var store: QuickAccessPinShelfStore
  @ObservedObject private var themeManager = ThemeManager.shared
  let actions: QuickAccessPinShelfActions

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var shelfSpring: Animation { .spring(response: 0.28, dampingFraction: 0.90, blendDuration: 0) }
  private var collapsedSize: CGSize { QuickAccessPinShelfLayout.collapsedSize(itemCount: store.count) }

  var body: some View {
    let showsReceptor = store.isEmpty && store.isEdgeWakePreviewing
    let showsCollapsed = !store.isEmpty && !store.isExpanded
    let showsExpanded = !store.isEmpty && store.isExpanded

    ZStack(alignment: .trailing) {
      Color.clear.allowsHitTesting(false)

      if showsReceptor {
        edgeWakeReceptor
          .frame(
            width: QuickAccessPinShelfLayout.edgeWakeReceptorSize.width,
            height: QuickAccessPinShelfLayout.edgeWakeReceptorSize.height
          )
          .offset(y: store.collapsedOffsetY)
          .transition(.move(edge: .trailing).combined(with: .opacity))
      }

      if !store.isEmpty {
        collapsedDock
          .frame(width: collapsedSize.width, height: collapsedSize.height)
          .offset(x: showsCollapsed ? 0 : collapsedSize.width + 12, y: store.collapsedOffsetY)
          .opacity(showsCollapsed ? 1 : 0)
          .allowsHitTesting(showsCollapsed)

        expandedDrawer
          .frame(width: QuickAccessPinShelfLayout.expandedWidth, height: store.expandedHeight)
          .padding(.trailing, QuickAccessPinShelfLayout.expandedRightInset)
          .offset(
            x: showsExpanded ? 0 : QuickAccessPinShelfLayout.expandedWidth + QuickAccessPinShelfLayout.expandedRightInset + 18,
            y: store.expandedOffsetY
          )
          .opacity(showsExpanded ? 1 : 0)
          .allowsHitTesting(showsExpanded)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    .preferredColorScheme(themeManager.systemAppearance)
    .environment(\.usesNonActivatingHoverTracking, true)
    .animation(reduceMotion ? .easeOut(duration: 0.16) : shelfSpring, value: store.isExpanded)
    .animation(reduceMotion ? .easeOut(duration: 0.14) : shelfSpring, value: showsReceptor)
  }

  // MARK: - 空架边缘拖拽唤醒接收胶囊（76×152）

  private var edgeWakeReceptor: some View {
    let shape = LeftRoundedTabShape(radius: 18)
    let highlighted = store.isDropTargetHighlighted

    return VStack(spacing: 8) {
      Image(systemName: "tray.and.arrow.down.fill")
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(highlighted ? Color.accentColor : Color.primary.opacity(0.82))
      Text(L10n.SuperPin.shelfDropHere)
        .font(.system(size: 11, weight: .semibold))
        .multilineTextAlignment(.center)
        .foregroundStyle(highlighted ? Color.accentColor : Color.primary.opacity(0.82))
        .lineLimit(2)
        .padding(.horizontal, 6)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(shape.fill(.ultraThinMaterial))
    .background(shape.fill(highlighted ? Color.accentColor.opacity(0.18) : Color(nsColor: .windowBackgroundColor).opacity(0.36)))
    .overlay(
      shape.strokeBorder(
        highlighted ? Color.accentColor : Color.primary.opacity(0.18),
        style: StrokeStyle(lineWidth: highlighted ? 2 : 1, dash: highlighted ? [] : [5, 3])
      )
    )
    .clipShape(shape)
    .shadow(
      color: highlighted ? Color.accentColor.opacity(0.20) : Color.black.opacity(0.11),
      radius: highlighted ? 9 : 6,
      x: -1,
      y: 2
    )
  }

  // MARK: - 收起态：右侧磁吸叠卡胶囊

  private var collapsedDock: some View {
    let previewItems = Array(store.items.prefix(3))
    let shape = LeftRoundedTabShape(radius: 16)
    let highlighted = store.isDropTargetHighlighted

    return Button(action: actions.onExpandDrawer) {
      HStack(spacing: 3) {
        Capsule(style: .continuous).fill(Color.primary.opacity(0.22)).frame(width: 2.5, height: 18)
        VStack(spacing: 6) {
          ZStack {
            ForEach(Array(previewItems.enumerated().reversed()), id: \.element.id) { index, item in
              let scale: CGFloat = index == 0 ? 1.0 : (index == 1 ? 0.92 : 0.84)
              let offsetY: CGFloat = CGFloat(index) * -5.5
              let offsetX: CGFloat = index == 0 ? 0 : (index == 1 ? -2.5 : 2.5)
              let angle: Double = index == 0 ? 0 : (index == 1 ? -5.0 : 5.0)
              collapsedPreviewTile(for: item, isFront: index == 0)
                .scaleEffect(scale)
                .rotationEffect(.degrees(angle))
                .offset(x: offsetX, y: offsetY)
            }
          }
          .frame(width: 38, height: 50, alignment: .bottom)

          Text("\(store.count)")
            .font(.system(size: 10.5, weight: .bold).monospacedDigit())
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 7)
            .frame(height: 17)
            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.08)))
        }
      }
      .padding(.leading, 5).padding(.trailing, 6).padding(.vertical, 9)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(shape.fill(.ultraThinMaterial))
      .background(shape.fill(highlighted ? Color.accentColor.opacity(0.16) : Color(nsColor: .windowBackgroundColor).opacity(0.32)))
      .overlay(shape.strokeBorder(highlighted ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: highlighted ? 2 : 0.75))
      .clipShape(shape)
      .shadow(color: Color.black.opacity(0.11), radius: 6, x: -1, y: 2)
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(L10n.SuperPin.shelfExpandAccessibility(store.count))
    .tip(L10n.SuperPin.shelfTooltip(store.count))
  }

  @ViewBuilder
  private func collapsedPreviewTile(for item: QuickAccessPinShelfItem, isFront: Bool) -> some View {
    let tileShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    Group {
      if item.isVisualPreview {
        Image(nsImage: item.thumbnail).resizable().aspectRatio(contentMode: .fill)
      } else {
        ZStack {
          Color(nsColor: .controlBackgroundColor).opacity(0.92)
          Image(nsImage: item.thumbnail).resizable().aspectRatio(contentMode: .fit).padding(5)
        }
      }
    }
    .frame(width: 34, height: 40)
    .clipShape(tileShape)
    .overlay(tileShape.strokeBorder(Color.white.opacity(isFront ? 0.85 : 0.55), lineWidth: 1.2))
    .shadow(color: Color.black.opacity(0.20), radius: 3, x: 0, y: 1.5)
  }

  // MARK: - 展开态：全格式暂存抽屉

  private var expandedDrawer: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    let targets = store.actionTargetItems
    let allImages = !targets.isEmpty && targets.allSatisfy(\.isSingleImageFile)
    let canBento = allImages && CombineImagesLayout.composerImageCountRange.contains(targets.count)
    let canMergeSelection = store.actionTargetItems.filter { !$0.isTuckedPin }.count >= 2 && store.selectedIDs.count >= 2
    let highlighted = store.isDropTargetHighlighted

    return VStack(spacing: 0) {
      headerBar
      Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)

      ScrollView(.vertical, showsIndicators: false) {
        LazyVStack(spacing: 10) {
          ForEach(store.items) { item in
            QuickAccessPinShelfCardView(
              item: item,
              selectionNumber: store.selectionNumber(for: item.id),
              isAnySelected: !store.selectedIDs.isEmpty,
              totalCount: store.count,
              hasUnlockedItems: store.hasUnlockedItems,
              canMergeSelectedIntoStack: canMergeSelection,
              dragItemsProvider: { store.dragItems(startingFrom: item.id) },
              onPrepareDragPayload: actions.onPrepareDragPayload,
              onDragWillBegin: { store.isDraggingOut = true },
              onDragOutCompleted: actions.onDragOutCompleted,
              onToggleSelect: { shift in store.handleSelection(id: item.id, shift: shift) },
              onToggleLock: { applyAll in actions.onToggleLock(item.id, applyAll) },
              onRestore: { actions.onRestoreItem(item.id) },
              onRevealInFinder: { actions.onRevealInFinder(item) },
              onCopyItem: { actions.onCopyToClipboard(item) },
              onOpenItem: { actions.onOpenItemInEditor(item) },
              onMergeStack: actions.onMergeSelectedIntoStack,
              onSplitStack: { actions.onSplitStack(item.id) },
              onPackZip: {
                let packTargets = (store.selectedIDs.contains(item.id) && store.selectedIDs.count > 1)
                  ? store.actionTargetItems : [item]
                actions.onPackItemsAsZip(packTargets)
              },
              onConvertPNG: { actions.onConvertItemToPNG(item.id) },
              onClose: { actions.onCloseItem(item.id) }
            )
          }
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
      }

      Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
      footerBar(targets: targets, allImages: allImages, canBento: canBento)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(shape.fill(.regularMaterial))
    .background(shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.45)))
    .overlay(shape.strokeBorder(highlighted ? Color.accentColor : Color.primary.opacity(0.13), lineWidth: highlighted ? 2 : 0.75))
    .clipShape(shape)
    .shadow(color: Color.black.opacity(0.10), radius: 8, x: -1, y: 3)
  }

  private var headerBar: some View {
    HStack(spacing: 5) {
      Image(systemName: "tray.full.fill")
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Color.accentColor)

      Text(
        store.selectedIDs.isEmpty
          ? L10n.SuperPin.shelfHeaderCount(store.count)
          : L10n.SuperPin.shelfHeaderSelected(store.selectedIDs.count, store.count)
      )
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.primary.opacity(0.9))
      .lineLimit(1)

      Spacer(minLength: 2)

      PinShelfIconButton(
        systemName: store.defaultLockNewItems ? "lock.circle.fill" : "lock.circle",
        help: store.defaultLockNewItems ? L10n.SuperPin.shelfDefaultLockOnHelp : L10n.SuperPin.shelfDefaultLockOffHelp,
        isActive: store.defaultLockNewItems
      ) { store.defaultLockNewItems.toggle() }

      if store.hasUnlockedItems {
        PinShelfIconButton(systemName: "trash", help: L10n.SuperPin.shelfClearUnlocked, action: actions.onClearUnlocked)
      }

      if store.count > 1 {
        PinShelfIconButton(
          systemName: store.areAllSelected ? "checkmark.circle.fill" : "checkmark.circle",
          help: store.areAllSelected ? L10n.SuperPin.shelfDeselectAll : L10n.SuperPin.shelfSelectAll,
          isActive: store.areAllSelected
        ) { store.toggleSelectAll() }
      }

      PinShelfIconButton(
        systemName: store.isPinnedOpen ? "pin.fill" : "pin",
        help: store.isPinnedOpen ? L10n.SuperPin.shelfUnpinOpen : L10n.SuperPin.shelfPinOpen,
        isActive: store.isPinnedOpen
      ) { store.isPinnedOpen.toggle() }

      if store.hasTuckedPins {
        PinShelfIconButton(
          systemName: "arrow.up.left.and.arrow.down.right",
          help: L10n.SuperPin.shelfRestoreAll,
          action: actions.onRestoreAll
        )
      }
    }
    .padding(.horizontal, 11)
    .frame(height: 42)
  }

  private func footerBar(targets: [QuickAccessPinShelfItem], allImages: Bool, canBento: Bool) -> some View {
    let isSingleZip = targets.count == 1 && targets[0].fileCount == 1 && targets[0].primaryURL.pathExtension.lowercased() == "zip"

    return HStack(spacing: 6) {
      PinShelfBatchDragHandle(
        count: targets.count,
        itemsProvider: { store.actionTargetItems },
        onPrepareDragPayload: actions.onPrepareDragPayload,
        onDragWillBegin: { store.isDraggingOut = true },
        onDragOutCompleted: actions.onDragOutCompleted
      )
      .tip(L10n.SuperPin.shelfDragOutHelp)

      Spacer(minLength: 4)

      if allImages {
        if canBento {
          PinShelfFooterPill(icon: "rectangle.grid.2x2", title: L10n.SuperPin.shelfBentoShort, isProminent: false) {
            actions.onOpenInBento(targets)
          }
          .tip(L10n.SuperPin.shelfOpenBento)
        }
        PinShelfFooterPill(
          icon: targets.count > 1 ? "rectangle.on.rectangle" : "pencil",
          title: targets.count > 1 ? L10n.SuperPin.shelfCombineCanvas : L10n.SuperPin.shelfEditSingle,
          isProminent: true
        ) { actions.onOpenInCanvas(targets) }
        .disabled(targets.isEmpty)
        .tip(targets.count > 1 ? L10n.SuperPin.shelfCombineCanvasHelp : L10n.SuperPin.shelfEditSingle)
      } else {
        if !targets.isEmpty && !isSingleZip {
          PinShelfFooterPill(icon: "doc.zipper", title: L10n.SuperPin.shelfPackZip, isProminent: false) {
            actions.onPackItemsAsZip(targets)
          }
          .tip(L10n.SuperPin.shelfPackZip)
        }
        let isSingleVideo = targets.count == 1 && targets[0].isSingleVideoFile
        PinShelfFooterPill(
          icon: isSingleVideo ? "pencil" : "folder",
          title: isSingleVideo ? L10n.SuperPin.shelfEditSingle : L10n.SuperPin.shelfRevealShort,
          isProminent: true
        ) {
          if isSingleVideo { actions.onOpenItemInEditor(targets[0]) } else { actions.onRevealItemsInFinder(targets) }
        }
        .disabled(targets.isEmpty)
        .tip(L10n.SuperPin.shelfRevealInFinder)
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 48)
  }
}

// MARK: - 底部批量原生拖拽把手与按钮控件

final class ShelfDragSessionBox {
  var items: [QuickAccessPinShelfItem] = []
}

private struct PinShelfBatchDragHandle: View {
  let count: Int
  let itemsProvider: () -> [QuickAccessPinShelfItem]
  let onPrepareDragPayload: ([QuickAccessPinShelfItem]) -> NativeDragPayload
  let onDragWillBegin: () -> Void
  let onDragOutCompleted: ([QuickAccessPinShelfItem], Bool) -> Void

  @State private var isHovering = false
  @State private var dragBox = ShelfDragSessionBox()

  var body: some View {
    let shape = Capsule(style: .continuous)
    HStack(spacing: 4) {
      Image(systemName: "hand.draw").font(.system(size: 10.5, weight: .semibold))
      Text(L10n.SuperPin.shelfDragOutCount(count))
        .font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1)
    }
    .foregroundStyle(.primary.opacity(isHovering ? 1 : 0.82))
    .padding(.horizontal, 10)
    .frame(height: 28)
    .background(shape.fill(Color.primary.opacity(isHovering ? 0.12 : 0.06)))
    .overlay(shape.strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75))
    .overlay {
      NativeFileDragSourceView(
        payloadProvider: {
          let snapshot = itemsProvider()
          dragBox.items = snapshot
          return onPrepareDragPayload(snapshot)
        },
        cursor: .openHand,
        onDragWillBegin: onDragWillBegin,
        onDragDidEnd: { succeeded, _ in
          let snapshot = dragBox.items
          dragBox.items = []
          onDragOutCompleted(snapshot, succeeded)
        }
      )
    }
    .fixedSize()
    .alwaysHover { isHovering = $0 }
  }
}

private struct PinShelfFooterPill: View {
  let icon: String
  let title: String
  let isProminent: Bool
  let action: () -> Void
  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
        Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
      }
      .foregroundStyle(isProminent ? .white : .primary.opacity(isHovering ? 1 : 0.85))
      .padding(.horizontal, 10)
      .frame(height: 28)
      .background(
        Capsule(style: .continuous).fill(
          isProminent
            ? (isHovering ? Color.accentColor.opacity(0.9) : Color.accentColor)
            : Color.primary.opacity(isHovering ? 0.11 : 0.06)
        )
      )
      .overlay(Capsule(style: .continuous).strokeBorder(isProminent ? Color.clear : Color.primary.opacity(0.10), lineWidth: 0.75))
    }
    .buttonStyle(.plain)
    .alwaysHover { isHovering = $0 }
  }
}

private struct PinShelfIconButton: View {
  let systemName: String
  let help: String
  var isActive = false
  let action: () -> Void
  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(isHovering ? 0.95 : 0.65))
        .frame(width: 24, height: 24)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isActive ? Color.accentColor.opacity(0.15) : (isHovering ? Color.primary.opacity(0.08) : Color.clear))
        )
    }
    .buttonStyle(.plain)
    .alwaysHover { isHovering = $0 }
    .tip(help)
  }
}

private struct LeftRoundedTabShape: InsettableShape {
  let radius: CGFloat
  var insetAmount: CGFloat = 0

  func inset(by amount: CGFloat) -> Self {
    var copy = self
    copy.insetAmount += amount
    return copy
  }

  func path(in rect: CGRect) -> Path {
    let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
    let cr = min(radius, min(r.width, r.height) / 2)
    var path = Path()
    path.move(to: CGPoint(x: r.maxX, y: r.minY))
    path.addLine(to: CGPoint(x: r.minX + cr, y: r.minY))
    path.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + cr), control: CGPoint(x: r.minX, y: r.minY))
    path.addLine(to: CGPoint(x: r.minX, y: r.maxY - cr))
    path.addQuadCurve(to: CGPoint(x: r.minX + cr, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
    path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
    path.closeSubpath()
    return path
  }
}
