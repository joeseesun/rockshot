//
//  ComposerBentoView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 ComposerState 的拼图状态与动作；依赖 ComposerControls 与 ComposerBentoSelectedSlotSection；
 *          依赖 BentoLayoutKind 的 12 种版式目录与 ComposerEmptyState（含最近剪贴板胶片条）。
 * [OUTPUT]: 提供 ComposerBentoPreview（交互式画布舞台实时预览 + 选卡平移 + 分割线拖拽 + 尺寸元信息胶囊）与
 *           ComposerBentoSidebar（分组矢量示意图版式选择、图片卡槽与单卡精修、角标、画布与背景）。
 * [POS]: 拼图与前后对比工作室的视图层。视觉统一到 Rockshot 原生自适应浅/深色语言，
 *        支持直接从剪贴板历史选图与拖入任意图片，全程零悬停抖动。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

// ============================================================
// MARK: - 舞台预览
// ============================================================

struct ComposerBentoPreview: View {
  @ObservedObject var state: ComposerState
  let onOpenClipboardPicker: () -> Void

  var body: some View {
    if state.bentoImages.isEmpty {
      ComposerEmptyState(
        icon: "rectangle.grid.2x2",
        title: "拼图与前后对比工作室",
        subtitle: "拖入 2–12 张图片，或直接点选下方最近剪贴板截图，支持长拼图、步骤流、瀑布流与前后对比。",
        primaryButtonTitle: L10n.Composer.addImages,
        allowsMultiple: true,
        maxSelection: ComposerState.maxBentoImages,
        prioritizeTall: false,
        onChooseFiles: {
          let urls = ComposerFilePicker.chooseImages(allowsMultiple: true)
          if !urls.isEmpty { state.setBentoImages(urls: urls) }
        },
        onOpenClipboardPicker: onOpenClipboardPicker,
        onPickedFromFilmstrip: { urls in
          state.setBentoImages(urls: urls)
        }
      )
    } else {
      VStack(spacing: 14) {
        stageCanvas
        stageMetaBar
      }
      .padding(22)
    }
  }

  private var stageCanvas: some View {
    ZStack {
      if let image = state.bentoPreview {
        GeometryReader { proxy in
          let fitted = Self.fittedImageFrame(
            imageSize: CGSize(width: image.width, height: image.height),
            in: proxy.size
          )
          ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1)
              .resizable()
              .interpolation(.high)
              .frame(width: fitted.width, height: fitted.height)
              .clipShape(RoundedRectangle(cornerRadius: state.bentoStyle.roundsCanvas ? 12 : 4, style: .continuous))
              .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
              .opacity(state.isComposing ? 0.78 : 1)
              .position(x: fitted.midX, y: fitted.midY)

            if let plan = state.bentoLayoutPlan {
              BentoStageInteractiveOverlay(
                state: state,
                plan: plan,
                renderedFrame: fitted
              )
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      } else if state.bentoImages.count == 1 {
        singleImagePrompt
      }

      if state.isComposing {
        ProgressView()
          .controlSize(.small)
          .padding(10)
          .background(.regularMaterial, in: Circle())
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(.easeOut(duration: 0.14), value: state.isComposing)
  }

  private static func fittedImageFrame(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0,
          containerSize.width > 0, containerSize.height > 0 else {
      return .zero
    }
    let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
    let w = imageSize.width * scale
    let h = imageSize.height * scale
    return CGRect(
      x: (containerSize.width - w) / 2,
      y: (containerSize.height - h) / 2,
      width: w,
      height: h
    )
  }

  /// 仅放了 1 张图时的友好引导态：展示当前图并引导再添 1 张。
  private var singleImagePrompt: some View {
    VStack(spacing: 14) {
      if let first = state.bentoImages.first {
        Image(decorative: first, scale: 1)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: 340, maxHeight: 240)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
      }
      Text("已载入 1 张图片，再拖入或从剪贴板添加至少 1 张即可拼图对比")
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(.secondary)
      HStack(spacing: 10) {
        ComposerStudioButton(
          title: "从剪贴板再选一张",
          icon: "photo.on.rectangle.angled",
          emphasis: .primary,
          action: onOpenClipboardPicker
        )
        ComposerStudioButton(
          title: L10n.Composer.addImages,
          icon: "plus",
          emphasis: .secondary
        ) {
          let urls = ComposerFilePicker.chooseImages(allowsMultiple: true)
          if !urls.isEmpty { state.appendBentoImages(urls: urls) }
        }
      }
    }
    .padding(24)
    .background(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
    )
  }

  private var stageMetaBar: some View {
    HStack(spacing: 10) {
      if let image = state.bentoPreview {
        HStack(spacing: 6) {
          Text("\(image.width) × \(image.height)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
          Text("·")
            .foregroundStyle(.tertiary)
          Text(ComposerBentoSidebar.title(for: state.layoutKind))
            .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
      }

      Spacer()

      if let plan = state.bentoLayoutPlan, !plan.dividerHandles.isEmpty {
        Text("提示：拖拽卡片可调取景，拖拽分隔条可调比例")
          .font(.system(size: 11))
          .foregroundStyle(.tertiary)
      }

      if state.layoutKind.isBeforeAfter, state.bentoImages.count >= 2 {
        ComposerStudioButton(
          title: L10n.Composer.swapOrder,
          icon: "arrow.left.arrow.right",
          emphasis: .secondary,
          controlHeight: 26
        ) {
          state.swapFirstTwoBentoImages()
        }
      }
    }
    .frame(height: 28)
  }
}

// ============================================================
// MARK: - 右侧检查器
// ============================================================

struct ComposerBentoSidebar: View {
  @ObservedObject var state: ComposerState
  let onOpenClipboardPicker: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      layoutSection
      imagesSection
      ComposerBentoSelectedSlotSection(state: state)
      if state.layoutKind.isBeforeAfter { badgeSection }
      if state.layoutKind.isStepFlow { stepBadgeSection }
      canvasSection
      backdropSection
    }
  }

  // ------------------------------------------------------------
  // 版式（带矢量布局微缩图）
  // ------------------------------------------------------------

  private var layoutSection: some View {
    ComposerSection(title: L10n.Composer.layout) {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(BentoLayoutGroup.allCases) { group in
          let layouts = state.availableLayouts.filter { $0.group == group }
          if !layouts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
              Text(Self.groupTitle(for: group))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
              LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(layouts) { kind in
                  ComposerVisualChip(
                    title: Self.title(for: kind),
                    isSelected: state.layoutKind == kind
                  ) {
                    state.layoutKind = kind
                  } glyph: {
                    BentoLayoutGlyph(kind: kind)
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  static func groupTitle(for group: BentoLayoutGroup) -> String {
    switch group {
    case .strip: L10n.Composer.groupStrip
    case .grid: L10n.Composer.groupGrid
    case .compare: L10n.Composer.groupCompare
    }
  }

  static func title(for kind: BentoLayoutKind) -> String {
    switch kind {
    case .verticalStrip: L10n.Composer.layoutVerticalStrip
    case .horizontalStrip: L10n.Composer.layoutHorizontalStrip
    case .verticalStepFlow: L10n.Composer.layoutVerticalSteps
    case .stepFlow: L10n.Composer.layoutSteps
    case .autoGrid: L10n.Composer.layoutAutoGrid
    case .justifiedMasonry: L10n.Composer.layoutJustifiedMasonry
    case .bentoDuo: L10n.Composer.layoutDuo
    case .bentoHeroStack: L10n.Composer.layoutHero
    case .topHeroBottomStack: L10n.Composer.layoutTopHero
    case .bentoGrid: L10n.Composer.layoutGrid
    case .beforeAfterSideBySide: L10n.Composer.layoutBeforeAfter
    case .beforeAfterSplit: L10n.Composer.layoutSplit
    }
  }

  // ------------------------------------------------------------
  // 图片顺序卡槽
  // ------------------------------------------------------------

  private var imagesSection: some View {
    ComposerSection(
      title: L10n.Composer.imageOrder,
      trailingText: "\(state.bentoImages.count) / \(ComposerState.maxBentoImages)"
    ) {
      VStack(spacing: 6) {
        ForEach(Array(state.bentoImages.enumerated()), id: \.offset) { index, image in
          BentoImageSlotRow(
            index: index,
            totalCount: state.bentoImages.count,
            image: image,
            title: state.bentoURLs.indices.contains(index) ? state.bentoURLs[index].lastPathComponent : "Image \(index + 1)",
            isSelected: state.selectedSlotIndex == index,
            hasEdits: state.slotAdjustments.indices.contains(index) && state.slotAdjustments[index].hasCustomEdits,
            onSelect: { state.selectedSlotIndex = index },
            onMoveUp: { state.moveBentoImage(at: index, by: -1) },
            onMoveDown: { state.moveBentoImage(at: index, by: 1) },
            onRemove: { state.removeBentoImage(at: index) }
          )
        }

        if state.bentoImages.count < ComposerState.maxBentoImages {
          HStack(spacing: 6) {
            ComposerStudioButton(
              title: "剪贴板",
              icon: "photo.on.rectangle.angled",
              emphasis: .secondary,
              controlHeight: 28,
              action: onOpenClipboardPicker
            )
            .frame(maxWidth: .infinity)

            ComposerStudioButton(
              title: "本地文件",
              icon: "plus",
              emphasis: .secondary,
              controlHeight: 28
            ) {
              let urls = ComposerFilePicker.chooseImages(allowsMultiple: true)
              if !urls.isEmpty { state.appendBentoImages(urls: urls) }
            }
            .frame(maxWidth: .infinity)
          }
          .padding(.top, 2)
        }
      }
    }
  }

  // ------------------------------------------------------------
  // 前后对比角标
  // ------------------------------------------------------------

  private var badgeSection: some View {
    ComposerSection(title: L10n.Composer.showBadges) {
      ComposerToggleRow(title: L10n.Composer.showBadges, isOn: $state.bentoStyle.showsBadges)
      if state.bentoStyle.showsBadges {
        HStack(spacing: 6) {
          ComposerChip(
            title: L10n.Composer.presetChinese,
            isSelected: state.bentoStyle.labels == .chinese
          ) { state.bentoStyle.labels = .chinese }
          ComposerChip(
            title: L10n.Composer.presetEnglish,
            isSelected: state.bentoStyle.labels == .english
          ) { state.bentoStyle.labels = .english }
        }
        HStack(spacing: 8) {
          labelField(title: L10n.Composer.beforeBadge, text: $state.bentoStyle.labels.before)
          labelField(title: L10n.Composer.afterBadge, text: $state.bentoStyle.labels.after)
        }
      }
    }
  }

  private var stepBadgeSection: some View {
    ComposerSection(title: L10n.Composer.showBadges) {
      ComposerToggleRow(title: L10n.Composer.showBadges, isOn: $state.bentoStyle.showsBadges)
    }
  }

  private func labelField(title: String, text: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.secondary)
      TextField("", text: text)
        .textFieldStyle(.plain)
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color(nsColor: .textBackgroundColor).opacity(0.72))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
        )
    }
  }

  // ------------------------------------------------------------
  // 画布规格
  // ------------------------------------------------------------

  private var canvasSection: some View {
    ComposerSection(title: L10n.Composer.canvas) {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], spacing: 6) {
        ForEach(BentoCanvasAspect.allCases) { aspect in
          ComposerChip(
            title: aspect == .auto ? L10n.Composer.canvasAuto : aspect.label,
            isSelected: state.bentoStyle.aspect == aspect
          ) { state.bentoStyle.aspect = aspect }
        }
      }
      HStack(spacing: 6) {
        ForEach([1600, 2400, 3200], id: \.self) { width in
          ComposerChip(
            title: "\(width)",
            subtitle: L10n.Composer.canvasWidth,
            isSelected: Int(state.bentoStyle.canvasWidth) == width
          ) { state.bentoStyle.canvasWidth = CGFloat(width) }
        }
      }
    }
  }

  // ------------------------------------------------------------
  // 背景与细节
  // ------------------------------------------------------------

  private var backdropSection: some View {
    ComposerSection(title: L10n.Composer.backdrop) {
      ComposerBackdropGrid(selection: $state.bentoStyle.backdrop)
      ComposerSliderRow(title: L10n.Composer.padding, value: $state.bentoStyle.paddingFraction, range: 0.02 ... 0.1) {
        "\(Int(($0 * 100).rounded()))%"
      }
      ComposerSliderRow(title: L10n.Composer.gap, value: $state.bentoStyle.gutterFraction, range: 0.008 ... 0.05) {
        "\(Int(($0 * 100).rounded()))%"
      }
      ComposerSliderRow(title: L10n.Composer.shadow, value: $state.bentoStyle.shadowOpacity, range: 0 ... 0.6) {
        "\(Int(($0 * 100).rounded()))%"
      }
      ComposerToggleRow(title: L10n.Composer.roundedCanvas, isOn: $state.bentoStyle.roundsCanvas)
    }
  }
}

// ============================================================
// MARK: - 舞台交互覆盖层（选卡平移 + 拖拽分割线）
// ============================================================

private struct BentoStageInteractiveOverlay: View {
  @ObservedObject var state: ComposerState
  let plan: BentoLayoutPlan
  let renderedFrame: CGRect

  @State private var panStartOffset: CGSize?
  @State private var hoveringDividerID: String?

  private var scaleX: CGFloat {
    renderedFrame.width / max(plan.canvasSize.width, 1)
  }

  private var scaleY: CGFloat {
    renderedFrame.height / max(plan.canvasSize.height, 1)
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      // 点击空白背景取消选中
      Color.clear
        .contentShape(Rectangle())
        .frame(width: renderedFrame.width, height: renderedFrame.height)
        .onTapGesture {
          state.selectedSlotIndex = nil
        }

      // 卡片点击选中 + Fill 平移拖拽
      ForEach(Array(plan.cells.enumerated()), id: \.offset) { _, cell in
        let isSelected = state.selectedSlotIndex == cell.imageIndex
        let rect = CGRect(
          x: cell.clipRect.minX * scaleX,
          y: cell.clipRect.minY * scaleY,
          width: cell.clipRect.width * scaleX,
          height: cell.clipRect.height * scaleY
        )
        RoundedRectangle(cornerRadius: plan.cornerRadius * scaleX, style: .continuous)
          .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: isSelected ? 2 : 0)
          .background(Color.white.opacity(0.001))
          .frame(width: max(rect.width, 1), height: max(rect.height, 1))
          .offset(x: rect.minX, y: rect.minY)
          .onTapGesture {
            state.selectedSlotIndex = cell.imageIndex
          }
          .gesture(
            DragGesture(minimumDistance: 4)
              .onChanged { value in
                state.selectedSlotIndex = cell.imageIndex
                let idx = cell.imageIndex
                guard state.slotAdjustments.indices.contains(idx),
                      state.slotAdjustments[idx].contentMode == .fill else { return }
                let base = panStartOffset ?? state.slotAdjustments[idx].panOffset
                if panStartOffset == nil { panStartOffset = base }
                let normDX = (value.translation.width / max(rect.width * 0.5, 1))
                let normDY = -(value.translation.height / max(rect.height * 0.5, 1))
                let nextPan = CGSize(
                  width: min(max(base.width + normDX, -1), 1),
                  height: min(max(base.height + normDY, -1), 1)
                )
                state.updateSlotAdjustment(at: idx, debounce: 0.03) {
                  $0.panOffset = nextPan
                }
              }
              .onEnded { _ in
                panStartOffset = nil
              }
          )
      }

      // 可拖拽 BSP / Split 分割线手柄
      ForEach(plan.dividerHandles) { handle in
        let handleRect = CGRect(
          x: handle.lineRect.minX * scaleX,
          y: handle.lineRect.minY * scaleY,
          width: handle.lineRect.width * scaleX,
          height: handle.lineRect.height * scaleY
        )
        let hitW = handle.axis == .vertical ? max(handleRect.width, 14) : max(handleRect.width, 20)
        let hitH = handle.axis == .horizontal ? max(handleRect.height, 14) : max(handleRect.height, 20)
        let isHovering = hoveringDividerID == handle.id

        ZStack {
          Capsule(style: .continuous)
            .fill(Color.accentColor.opacity(isHovering ? 0.92 : 0.45))
            .frame(
              width: handle.axis == .vertical ? 4 : min(34, max(16, hitW * 0.25)),
              height: handle.axis == .horizontal ? 4 : min(34, max(16, hitH * 0.25))
            )
            .shadow(color: .black.opacity(0.25), radius: 2)
        }
        .frame(width: hitW, height: hitH)
        .contentShape(Rectangle())
        .position(x: handleRect.midX, y: handleRect.midY)
        .onHover { hovering in
          if hovering {
            hoveringDividerID = handle.id
            if handle.axis == .vertical {
              NSCursor.resizeLeftRight.push()
            } else {
              NSCursor.resizeUpDown.push()
            }
          } else if hoveringDividerID == handle.id {
            hoveringDividerID = nil
            NSCursor.pop()
          }
        }
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { value in
              let canvasCoord: CGFloat = handle.axis == .vertical
                ? value.location.x / max(scaleX, 0.0001)
                : value.location.y / max(scaleY, 0.0001)
              let nextRatio = (canvasCoord - handle.originCoordinate) / max(handle.spanLength, 1)
              state.updateDividerRatio(target: handle.target, ratio: nextRatio, range: handle.range, debounce: 0.03)
            }
            .onEnded { value in
              let canvasCoord: CGFloat = handle.axis == .vertical
                ? value.location.x / max(scaleX, 0.0001)
                : value.location.y / max(scaleY, 0.0001)
              let nextRatio = (canvasCoord - handle.originCoordinate) / max(handle.spanLength, 1)
              state.updateDividerRatio(target: handle.target, ratio: nextRatio, range: handle.range, debounce: 0)
            }
        )
      }
    }
    .frame(width: renderedFrame.width, height: renderedFrame.height)
    .position(x: renderedFrame.midX, y: renderedFrame.midY)
  }
}

// ============================================================
// MARK: - 单张图片槽位行（固定几何，零悬停抖动）
// ============================================================

private struct BentoImageSlotRow: View {
  let index: Int
  let totalCount: Int
  let image: CGImage
  let title: String
  let isSelected: Bool
  let hasEdits: Bool
  let onSelect: () -> Void
  let onMoveUp: () -> Void
  let onMoveDown: () -> Void
  let onRemove: () -> Void

  @State private var isHovering = false

  var body: some View {
    HStack(spacing: 8) {
      Text("\(index + 1)")
        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
        .foregroundStyle(isSelected ? .white : Color.accentColor)
        .frame(width: 18, height: 18)
        .background(Circle().fill(isSelected ? Color.accentColor : Color.accentColor.opacity(0.14)))

      Image(decorative: image, scale: 1)
        .resizable()
        .scaledToFill()
        .frame(width: 44, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        )

      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(.primary.opacity(0.88))
          .lineLimit(1)
          .truncationMode(.middle)
        Text(hasEdits ? "\(image.width) × \(image.height) · 已微调" : "\(image.width) × \(image.height)")
          .font(.system(size: 9.5).monospacedDigit())
          .foregroundStyle(hasEdits ? Color.accentColor : Color.secondary.opacity(0.75))
      }

      Spacer(minLength: 4)

      HStack(spacing: 3) {
        ComposerIconButton(systemName: "chevron.up", label: L10n.Composer.moveEarlier, isEnabled: index > 0, action: onMoveUp)
        ComposerIconButton(systemName: "chevron.down", label: L10n.Composer.moveLater, isEnabled: index < totalCount - 1, action: onMoveDown)
        ComposerIconButton(systemName: "xmark", label: L10n.Composer.removeImage, isDestructive: true, action: onRemove)
      }
      .opacity(isHovering || isSelected ? 1 : 0.55)
    }
    .padding(.horizontal, 7)
    .frame(height: 42)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(
          isSelected
            ? Color.accentColor.opacity(0.12)
            : Color.primary.opacity(isHovering ? 0.065 : 0.03)
        )
    )
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(
          isSelected
            ? Color.accentColor.opacity(0.6)
            : Color.primary.opacity(isHovering ? 0.12 : 0.05),
          lineWidth: isSelected ? 1 : 0.75
        )
    )
    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    .onTapGesture(perform: onSelect)
    .onHover { isHovering = $0 }
  }
}

// ============================================================
// MARK: - 拼图版式微缩示意图
// ============================================================

private struct BentoLayoutGlyph: View {
  let kind: BentoLayoutKind

  var body: some View {
    Group {
      switch kind {
      case .verticalStrip:
        VStack(spacing: 2) {
          tile(opacity: 0.75)
          tile(opacity: 0.5)
          tile(opacity: 0.75)
        }
        .frame(width: 14, height: 22)

      case .horizontalStrip:
        HStack(spacing: 2) {
          tile(opacity: 0.75)
          tile(opacity: 0.5)
          tile(opacity: 0.75)
        }
        .frame(width: 36, height: 14)

      case .verticalStepFlow:
        VStack(spacing: 1) {
          tile(opacity: 0.55).frame(height: 5)
          Image(systemName: "arrow.down").font(.system(size: 5, weight: .bold))
          tile(opacity: 0.75).frame(height: 5)
          Image(systemName: "arrow.down").font(.system(size: 5, weight: .bold))
          tile(opacity: 0.9).frame(height: 5)
        }
        .frame(width: 18, height: 24)

      case .stepFlow:
        HStack(spacing: 2) {
          tile(opacity: 0.45)
          Image(systemName: "arrow.right").font(.system(size: 6, weight: .bold))
          tile(opacity: 0.65)
          Image(systemName: "arrow.right").font(.system(size: 6, weight: .bold))
          tile(opacity: 0.85)
        }
        .frame(width: 38, height: 18)

      case .autoGrid:
        VStack(spacing: 2) {
          HStack(spacing: 2) { tile(opacity: 0.7); tile(opacity: 0.6); tile(opacity: 0.5) }
          HStack(spacing: 2) { tile(opacity: 0.5); tile(opacity: 0.7); tile(opacity: 0.6) }
        }
        .frame(width: 34, height: 20)

      case .justifiedMasonry:
        VStack(spacing: 2) {
          HStack(spacing: 2) {
            tile(opacity: 0.8).frame(width: 18)
            tile(opacity: 0.55).frame(width: 14)
          }
          HStack(spacing: 2) {
            tile(opacity: 0.5).frame(width: 10)
            tile(opacity: 0.7).frame(width: 12)
            tile(opacity: 0.6).frame(width: 10)
          }
        }
        .frame(width: 36, height: 20)

      case .beforeAfterSideBySide:
        HStack(spacing: 3) {
          tile(opacity: 0.45)
          tile(opacity: 0.85)
        }
        .frame(width: 34, height: 20)

      case .beforeAfterSplit:
        ZStack {
          HStack(spacing: 0) {
            Rectangle().fill(.foreground).opacity(0.32)
            Rectangle().fill(.foreground).opacity(0.78)
          }
          .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
          Rectangle()
            .fill(Color(nsColor: .windowBackgroundColor))
            .frame(width: 1.5)
          Circle()
            .fill(.foreground)
            .frame(width: 5, height: 5)
        }
        .frame(width: 34, height: 20)

      case .bentoDuo:
        HStack(spacing: 3) {
          tile(opacity: 0.7).frame(width: 19)
          tile(opacity: 0.5).frame(width: 12)
        }
        .frame(width: 34, height: 20)

      case .bentoHeroStack:
        HStack(spacing: 3) {
          tile(opacity: 0.8).frame(width: 19)
          VStack(spacing: 3) {
            tile(opacity: 0.5)
            tile(opacity: 0.5)
          }
          .frame(width: 12)
        }
        .frame(width: 34, height: 20)

      case .topHeroBottomStack:
        VStack(spacing: 2) {
          tile(opacity: 0.82).frame(height: 11)
          HStack(spacing: 2) {
            tile(opacity: 0.5)
            tile(opacity: 0.5)
            tile(opacity: 0.5)
          }
          .frame(height: 7)
        }
        .frame(width: 34, height: 20)

      case .bentoGrid:
        VStack(spacing: 3) {
          HStack(spacing: 3) {
            tile(opacity: 0.75)
            tile(opacity: 0.5)
          }
          HStack(spacing: 3) {
            tile(opacity: 0.5)
            tile(opacity: 0.75)
          }
        }
        .frame(width: 32, height: 20)
      }
    }
  }

  private func tile(opacity: Double) -> some View {
    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
      .fill(.foreground)
      .opacity(opacity)
  }
}
