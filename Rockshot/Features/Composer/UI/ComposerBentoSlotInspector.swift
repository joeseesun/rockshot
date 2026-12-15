//
//  ComposerBentoSlotInspector.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 ComposerState 的选中卡槽与微调动作；依赖 EmbeddedImageCropMath 做单图归一化裁切；
 *          依赖 ComposerControls（ComposerSection / ComposerChip / ComposerSliderRow / ComposerToggleRow）。
 * [OUTPUT]: 提供 ComposerBentoSelectedSlotSection（单卡精修检查器）与 BentoSlotCropPopover（交互式单图裁切弹窗）。
 * [POS]: ComposerBentoSidebar 的子面板，专注选中拼图卡片的 Fill/Fit、缩放、Vision 焦点、单图裁切与底部说明。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct ComposerBentoSelectedSlotSection: View {
  @ObservedObject var state: ComposerState
  @State private var isCropPopoverPresented = false

  private var slotIndex: Int? {
    guard let idx = state.selectedSlotIndex,
          state.bentoImages.indices.contains(idx) else { return nil }
    return idx
  }

  private var adjustment: BentoSlotAdjustment {
    guard let idx = slotIndex, state.slotAdjustments.indices.contains(idx) else {
      return .default
    }
    return state.slotAdjustments[idx]
  }

  var body: some View {
    if let idx = slotIndex {
      let adj = adjustment
      let image = state.bentoImages[idx]
      ComposerSection(
        title: "卡片 #\(idx + 1) 精修",
        trailingText: adj.hasCustomEdits ? "已调整" : nil
      ) {
        HStack(spacing: 6) {
          ComposerChip(
            title: "铺满裁切",
            isSelected: adj.contentMode == .fill
          ) {
            state.updateSlotAdjustment(at: idx, debounce: 0) { $0.contentMode = .fill }
          }
          ComposerChip(
            title: "完整显示",
            isSelected: adj.contentMode == .fit
          ) {
            state.updateSlotAdjustment(at: idx, debounce: 0) { $0.contentMode = .fit }
          }
        }

        if adj.contentMode == .fill {
          ComposerToggleRow(title: "智能焦点优先", isOn: $state.bentoStyle.autoSmartFocus)

          ComposerSliderRow(
            title: "画面缩放",
            value: Binding(
              get: { adj.zoom },
              set: { newValue in
                state.updateSlotAdjustment(at: idx, debounce: 0.04) { $0.zoom = newValue }
              }
            ),
            range: 1.0 ... 2.5
          ) { String(format: "%.1f×", $0) }
        }

        HStack(spacing: 6) {
          ComposerStudioButton(
            title: adj.cropRect == nil ? "单图裁剪" : "调整裁剪",
            icon: "crop",
            emphasis: adj.cropRect == nil ? .secondary : .primary,
            controlHeight: 27
          ) {
            isCropPopoverPresented.toggle()
          }
          .frame(maxWidth: .infinity)
          .popover(isPresented: $isCropPopoverPresented, arrowEdge: .leading) {
            BentoSlotCropPopover(
              image: image,
              initialCrop: adj.cropRect,
              onApply: { crop in
                state.updateSlotAdjustment(at: idx, debounce: 0) { $0.cropRect = crop }
              },
              onClose: { isCropPopoverPresented = false }
            )
          }

          ComposerStudioButton(
            title: "重置此卡",
            icon: "arrow.counterclockwise",
            emphasis: .subtle,
            controlHeight: 27,
            isEnabled: adj.hasCustomEdits
          ) {
            state.resetSlotAdjustment(at: idx)
          }
        }

        VStack(alignment: .leading, spacing: 3) {
          Text("底部说明文字")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
          TextField(
            "可选：输入简短标注文字",
            text: Binding(
              get: { adj.caption },
              set: { newText in
                state.updateSlotAdjustment(at: idx, debounce: 0.14) { $0.caption = newText }
              }
            )
          )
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
    }
  }
}

// ============================================================
// MARK: - 交互式单图裁剪弹窗
// ============================================================

private struct BentoSlotCropPopover: View {
  let image: CGImage
  let initialCrop: CGRect?
  let onApply: (CGRect?) -> Void
  let onClose: () -> Void

  @State private var cropRect: CGRect
  @State private var dragStartCrop: CGRect?

  init(
    image: CGImage,
    initialCrop: CGRect?,
    onApply: @escaping (CGRect?) -> Void,
    onClose: @escaping () -> Void
  ) {
    self.image = image
    self.initialCrop = initialCrop
    self.onApply = onApply
    self.onClose = onClose
    _cropRect = State(initialValue: initialCrop.map(EmbeddedImageCropMath.clamped) ?? EmbeddedImageCropMath.fullRect)
  }

  private var aspect: CGFloat {
    CGFloat(image.width) / max(CGFloat(image.height), 1)
  }

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Text("单图局部裁剪")
          .font(.system(size: 12.5, weight: .semibold))
        Spacer()
        Text("\(Int((cropRect.width * CGFloat(image.width)).rounded())) × \(Int((cropRect.height * CGFloat(image.height)).rounded()))")
          .font(.system(size: 11, weight: .medium).monospacedDigit())
          .foregroundStyle(.secondary)
      }

      ZStack {
        Image(decorative: image, scale: 1)
          .resizable()
          .aspectRatio(aspect, contentMode: .fit)
          .overlay(cropOverlay)
      }
      .frame(width: 280, height: 210)
      .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

      HStack(spacing: 6) {
        aspectChip("全图", targetRatio: nil)
        aspectChip("1:1", targetRatio: 1)
        aspectChip("4:3", targetRatio: 4.0 / 3.0)
        aspectChip("16:9", targetRatio: 16.0 / 9.0)
        Spacer()
        ComposerStudioButton(title: "完成", emphasis: .primary, controlHeight: 26) {
          onClose()
        }
      }
    }
    .padding(14)
    .frame(width: 312)
  }

  private func aspectChip(_ title: String, targetRatio: CGFloat?) -> some View {
    ComposerStudioButton(title: title, emphasis: .secondary, controlHeight: 24) {
      if let targetRatio {
        let normalizedAspect = targetRatio / aspect
        let width: CGFloat
        let height: CGFloat
        if normalizedAspect >= 1 {
          width = 0.85
          height = min(0.92, width / normalizedAspect)
        } else {
          height = 0.85
          width = min(0.92, height * normalizedAspect)
        }
        let next = EmbeddedImageCropMath.clamped(CGRect(
          x: (1 - width) / 2,
          y: (1 - height) / 2,
          width: width,
          height: height
        ))
        cropRect = next
        onApply(EmbeddedImageCropMath.normalizedOrNil(next))
      } else {
        cropRect = EmbeddedImageCropMath.fullRect
        onApply(nil)
      }
    }
  }

  private var cropOverlay: some View {
    GeometryReader { proxy in
      let w = proxy.size.width
      let h = proxy.size.height
      let rect = CGRect(
        x: cropRect.minX * w,
        y: cropRect.minY * h,
        width: cropRect.width * w,
        height: cropRect.height * h
      )
      ZStack(alignment: .topLeading) {
        // 半透明遮罩挖空裁剪区
        Path { path in
          path.addRect(CGRect(origin: .zero, size: proxy.size))
          path.addRect(rect)
        }
        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)

        // 裁剪边框 + 内部拖拽移动
        Rectangle()
          .strokeBorder(Color.white, lineWidth: 1.5)
          .background(Color.white.opacity(0.001))
          .frame(width: rect.width, height: rect.height)
          .offset(x: rect.minX, y: rect.minY)
          .gesture(
            DragGesture()
              .onChanged { value in
                let base = dragStartCrop ?? cropRect
                if dragStartCrop == nil { dragStartCrop = base }
                let dx = value.translation.width / max(w, 1)
                let dy = value.translation.height / max(h, 1)
                let x = min(max(base.minX + dx, 0), 1 - base.width)
                let y = min(max(base.minY + dy, 0), 1 - base.height)
                cropRect = CGRect(x: x, y: y, width: base.width, height: base.height)
              }
              .onEnded { _ in
                dragStartCrop = nil
                onApply(EmbeddedImageCropMath.normalizedOrNil(cropRect))
              }
          )

        // 四角手柄
        cornerHandle(rect: rect, size: proxy.size, edge: .topLeft)
        cornerHandle(rect: rect, size: proxy.size, edge: .topRight)
        cornerHandle(rect: rect, size: proxy.size, edge: .bottomLeft)
        cornerHandle(rect: rect, size: proxy.size, edge: .bottomRight)
      }
    }
  }

  private enum Corner { case topLeft, topRight, bottomLeft, bottomRight }

  private func cornerHandle(rect: CGRect, size: CGSize, edge: Corner) -> some View {
    let pos: CGPoint = switch edge {
    case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
    case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
    case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
    case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
    }
    return Circle()
      .fill(Color.white)
      .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.5))
      .frame(width: 12, height: 12)
      .position(pos)
      .gesture(
        DragGesture()
          .onChanged { value in
            let base = dragStartCrop ?? cropRect
            if dragStartCrop == nil { dragStartCrop = base }
            let dx = value.translation.width / max(size.width, 1)
            let dy = value.translation.height / max(size.height, 1)
            let minF = EmbeddedImageCropMath.minimumFraction
            var minX = base.minX
            var maxX = base.maxX
            var minY = base.minY
            var maxY = base.maxY
            switch edge {
            case .topLeft:
              minX = min(max(base.minX + dx, 0), base.maxX - minF)
              minY = min(max(base.minY + dy, 0), base.maxY - minF)
            case .topRight:
              maxX = max(min(base.maxX + dx, 1), base.minX + minF)
              minY = min(max(base.minY + dy, 0), base.maxY - minF)
            case .bottomLeft:
              minX = min(max(base.minX + dx, 0), base.maxX - minF)
              maxY = max(min(base.maxY + dy, 1), base.minY + minF)
            case .bottomRight:
              maxX = max(min(base.maxX + dx, 1), base.minX + minF)
              maxY = max(min(base.maxY + dy, 1), base.minY + minF)
            }
            cropRect = EmbeddedImageCropMath.clamped(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
          }
          .onEnded { _ in
            dragStartCrop = nil
            onApply(EmbeddedImageCropMath.normalizedOrNil(cropRect))
          }
      )
  }
}
