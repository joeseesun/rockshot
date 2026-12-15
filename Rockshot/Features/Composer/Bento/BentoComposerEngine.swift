//
//  BentoComposerEngine.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 BentoModels 的版式与样式；依赖 EmbeddedImageCropMath 做单图裁切；依赖 AnnotateBackdropRenderer.draw（只读调用）画背景；
 *          依赖 ComposerDrawing 的卡片、磨砂徽标与底部说明文字。
 * [OUTPUT]: 提供 BentoComposerEngine：layout（12 种版式纯几何，可测）、render（位图出图，含 Fit/Fill/焦点/缩放/说明）、badgeFontSize。
 * [POS]: 拼图与前后对比的核心。layout 只算矩形，不碰像素；render 按 layout 结果画背景、卡片、箭头、角标与说明。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

nonisolated enum BentoComposerEngine {
  // ============================================================
  // MARK: - 常量
  // ============================================================

  /// 固定版式画布最小 / 最大高宽比，防止被极端图片拉坏。
  static let minHeightRatio: CGFloat = 0.28
  static let maxHeightRatio: CGFloat = 1.5
  /// 长图拼图与瀑布流最大高度上限（像素）。
  static let maxFlowingCanvasHeight: CGFloat = 12_000
  /// 首图高宽比的采用范围。
  static let aspectClamp: ClosedRange<CGFloat> = 0.40 ... 2.6
  /// 步骤流间隙相对普通间隙的倍数，给箭头留位。
  static let stepGutterScale: CGFloat = 2.4

  // ============================================================
  // MARK: - 布局
  // ============================================================

  /// 计算矩形。张数不在版式支持范围内时返回 nil。
  static func layout(
    kind: BentoLayoutKind,
    imageSizes: [CGSize],
    style: BentoStyle,
    adjustments: [BentoSlotAdjustment] = []
  ) -> BentoLayoutPlan? {
    guard kind.supportedCounts.contains(imageSizes.count) else { return nil }

    let effectiveSizes: [CGSize] = imageSizes.enumerated().map { idx, size in
      guard adjustments.indices.contains(idx), let crop = adjustments[idx].cropRect else { return size }
      let c = EmbeddedImageCropMath.clamped(crop)
      return CGSize(width: max(1, size.width * c.width), height: max(1, size.height * c.height))
    }

    let width = max(style.canvasWidth.rounded(), 64)
    let padding = (width * style.paddingFraction).rounded()
    let gutter = (width * style.gutterFraction).rounded()
    let radius = width * style.cornerFraction
    let contentWidth = width - 2 * padding
    let firstAspect = clampedAspect(of: effectiveSizes[0])
    let labels = style.labels
    let showsBadges = style.showsBadges

    func caption(at index: Int) -> String? {
      guard adjustments.indices.contains(index) else { return nil }
      let trimmed = adjustments[index].caption.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }

    func fixedCanvasHeight(autoContentHeight: CGFloat, autoRatio: CGFloat? = nil) -> CGFloat {
      let raw: CGFloat
      if let ratio = style.aspect.ratio {
        raw = width / ratio
      } else if let autoRatio {
        raw = width / autoRatio
      } else {
        raw = autoContentHeight + 2 * padding
      }
      return min(max(raw, width * minHeightRatio), width * maxHeightRatio).rounded()
    }

    func flowingCanvasHeight(naturalContentHeight: CGFloat) -> CGFloat {
      if let ratio = style.aspect.ratio {
        return max((width / ratio).rounded(), width * minHeightRatio).rounded()
      }
      let raw = naturalContentHeight + 2 * padding
      return min(max(raw, width * minHeightRatio), maxFlowingCanvasHeight).rounded()
    }

    func clampedRatio(_ raw: CGFloat?, fallback: CGFloat, range: ClosedRange<CGFloat> = 0.22 ... 0.78) -> CGFloat {
      min(max(raw ?? fallback, range.lowerBound), range.upperBound)
    }

    func plan(
      height: CGFloat,
      cells: [BentoCell],
      split: CGRect? = nil,
      connectors: [CGRect] = [],
      connectorDirection: BentoConnectorDirection = .horizontal,
      splitRatio: CGFloat = 0.5,
      dividerHandles: [BentoDividerHandle] = []
    ) -> BentoLayoutPlan {
      BentoLayoutPlan(
        kind: kind,
        canvasSize: CGSize(width: width, height: height),
        cornerRadius: radius,
        cells: cells,
        splitFrame: split,
        connectors: connectors,
        connectorDirection: connectorDirection,
        splitRatio: splitRatio,
        dividerHandles: dividerHandles
      )
    }

    switch kind {
    case .verticalStrip:
      let targetAspectRects: [CGFloat] = effectiveSizes.map { (contentWidth / clampedAspect(of: $0)).rounded() }
      let naturalHeight = targetAspectRects.reduce(0, +) + gutter * CGFloat(max(0, effectiveSizes.count - 1))
      let height = flowingCanvasHeight(naturalContentHeight: naturalHeight)
      let availableContentH = height - 2 * padding - gutter * CGFloat(max(0, effectiveSizes.count - 1))
      let scale = style.aspect.ratio == nil && naturalHeight <= availableContentH
        ? 1.0
        : availableContentH / max(targetAspectRects.reduce(0, +), 1)
      var cells: [BentoCell] = []
      var y = padding
      for idx in effectiveSizes.indices {
        let cellH: CGFloat = idx == effectiveSizes.count - 1
          ? max(21, height - padding - y)
          : max(21, (targetAspectRects[idx] * scale).rounded())
        let rect = CGRect(x: padding, y: y, width: contentWidth, height: cellH)
        cells.append(BentoCell(imageIndex: idx, clipRect: rect, badge: nil, caption: caption(at: idx)))
        y = rect.maxY + gutter
      }
      return plan(height: height, cells: cells)

    case .horizontalStrip:
      let totalAspects = effectiveSizes.map { clampedAspect(of: $0) }.reduce(0, +)
      let usableWidth = max(contentWidth - gutter * CGFloat(max(0, effectiveSizes.count - 1)), 1)
      let naturalRowH = (usableWidth / max(totalAspects, 0.25)).rounded()
      let height: CGFloat = {
        if let ratio = style.aspect.ratio {
          return max((width / ratio).rounded(), width * minHeightRatio).rounded()
        }
        return min(max(naturalRowH + 2 * padding, width * 0.22), width * maxHeightRatio).rounded()
      }()
      let cellH = height - 2 * padding
      var cells: [BentoCell] = []
      var x = padding
      for idx in effectiveSizes.indices {
        let aspect = clampedAspect(of: effectiveSizes[idx])
        let cellW: CGFloat = idx == effectiveSizes.count - 1
          ? max(21, width - padding - x)
          : max(21, (usableWidth * (aspect / max(totalAspects, 0.01))).rounded())
        let rect = CGRect(x: x, y: padding, width: cellW, height: cellH)
        cells.append(BentoCell(imageIndex: idx, clipRect: rect, badge: nil, caption: caption(at: idx)))
        x = rect.maxX + gutter
      }
      return plan(height: height, cells: cells)

    case .verticalStepFlow:
      let stepGutter = max(12, (gutter * stepGutterScale).rounded())
      let targetHeights: [CGFloat] = effectiveSizes.map { (contentWidth / clampedAspect(of: $0)).rounded() }
      let totalGaps = stepGutter * CGFloat(max(0, effectiveSizes.count - 1))
      let naturalHeight = targetHeights.reduce(0, +) + totalGaps
      let height = flowingCanvasHeight(naturalContentHeight: naturalHeight)
      let availableContentH = height - 2 * padding - totalGaps
      let scale = style.aspect.ratio == nil && naturalHeight <= availableContentH
        ? 1.0
        : availableContentH / max(targetHeights.reduce(0, +), 1)
      var cells: [BentoCell] = []
      var connectors: [CGRect] = []
      var y = padding
      for idx in effectiveSizes.indices {
        let cellH: CGFloat = idx == effectiveSizes.count - 1
          ? max(21, height - padding - y)
          : max(21, (targetHeights[idx] * scale).rounded())
        let rect = CGRect(x: padding, y: y, width: contentWidth, height: cellH)
        cells.append(BentoCell(
          imageIndex: idx,
          clipRect: rect,
          badge: showsBadges ? .number(idx + 1) : nil,
          caption: caption(at: idx)
        ))
        if idx < effectiveSizes.count - 1 {
          connectors.append(CGRect(x: padding, y: rect.maxY, width: contentWidth, height: stepGutter))
        }
        y = rect.maxY + stepGutter
      }
      return plan(height: height, cells: cells, connectors: connectors, connectorDirection: .vertical)

    case .autoGrid:
      let count = effectiveSizes.count
      let cols: Int = switch count {
      case 2: 2
      case 3: 3
      case 4: 2
      case 5 ... 9: 3
      default: 4
      }
      let rows = Int(ceil(Double(count) / Double(cols)))
      let cellWApprox = (contentWidth - gutter * CGFloat(cols - 1)) / CGFloat(cols)
      let medianAspect = firstAspect
      let naturalRowH = (cellWApprox / max(medianAspect, 0.5)).rounded()
      let naturalContentH = naturalRowH * CGFloat(rows) + gutter * CGFloat(max(0, rows - 1))
      let height = flowingCanvasHeight(naturalContentHeight: naturalContentH)
      let totalContentH = height - 2 * padding
      let rowH = ((totalContentH - gutter * CGFloat(max(0, rows - 1))) / CGFloat(rows)).rounded(.down)

      var cells: [BentoCell] = []
      var index = 0
      for r in 0 ..< rows {
        let remaining = count - index
        let rowCols = r == rows - 1 ? remaining : min(cols, remaining)
        let actualRowH = (r == rows - 1) ? max(21, height - padding - (padding + CGFloat(r) * (rowH + gutter))) : max(21, rowH)
        let rowY = padding + CGFloat(r) * (rowH + gutter)
        let colW = ((contentWidth - gutter * CGFloat(max(0, rowCols - 1))) / CGFloat(rowCols)).rounded(.down)
        for c in 0 ..< rowCols {
          let x = padding + CGFloat(c) * (colW + gutter)
          let w = (c == rowCols - 1) ? max(21, width - padding - x) : colW
          let rect = CGRect(x: x, y: rowY, width: w, height: actualRowH)
          cells.append(BentoCell(imageIndex: index, clipRect: rect, badge: nil, caption: caption(at: index)))
          index += 1
        }
      }
      return plan(height: height, cells: cells)

    case .justifiedMasonry:
      let aspects = effectiveSizes.map { clampedAspect(of: $0) }
      let targetRowHeight = max(contentWidth * 0.34, 140)
      var rows: [[(idx: Int, aspect: CGFloat)]] = []
      var currentRow: [(idx: Int, aspect: CGFloat)] = []
      var currentAspectSum: CGFloat = 0
      for (idx, aspect) in aspects.enumerated() {
        let gapsBefore = gutter * CGFloat(max(0, currentRow.count))
        let naturalNextWidth = (currentAspectSum + aspect) * targetRowHeight + gapsBefore
        if !currentRow.isEmpty && naturalNextWidth > contentWidth * 1.12 {
          rows.append(currentRow)
          currentRow = [(idx, aspect)]
          currentAspectSum = aspect
        } else {
          currentRow.append((idx, aspect))
          currentAspectSum += aspect
        }
      }
      if !currentRow.isEmpty {
        // 如果最后一行只有 1 张且前面至少有 1 行、合并不会过窄，尽量避免孤立巨幅单卡。
        if currentRow.count == 1, let lastRow = rows.last, lastRow.count <= 3 {
          rows[rows.count - 1].append(contentsOf: currentRow)
        } else {
          rows.append(currentRow)
        }
      }

      var naturalRowHeights: [CGFloat] = rows.map { row in
        let sumA = row.reduce(CGFloat(0)) { $0 + $1.aspect }
        let usableW = contentWidth - gutter * CGFloat(max(0, row.count - 1))
        return max(60, (usableW / max(sumA, 0.25)).rounded())
      }
      let totalGaps = gutter * CGFloat(max(0, rows.count - 1))
      let naturalContentH = naturalRowHeights.reduce(0, +) + totalGaps
      let height = flowingCanvasHeight(naturalContentHeight: naturalContentH)
      let availableH = height - 2 * padding - totalGaps
      let scale = style.aspect.ratio == nil && naturalContentH <= availableH
        ? 1.0
        : availableH / max(naturalRowHeights.reduce(0, +), 1)
      naturalRowHeights = naturalRowHeights.map { max(22, ($0 * scale).rounded()) }

      var cells: [BentoCell] = []
      var y = padding
      for (rIdx, row) in rows.enumerated() {
        let rowH = rIdx == rows.count - 1
          ? max(22, height - padding - y)
          : naturalRowHeights[rIdx]
        let sumA = row.reduce(CGFloat(0)) { $0 + $1.aspect }
        let usableW = contentWidth - gutter * CGFloat(max(0, row.count - 1))
        var x = padding
        for (cIdx, item) in row.enumerated() {
          let w: CGFloat = cIdx == row.count - 1
            ? max(22, width - padding - x)
            : max(22, (usableW * (item.aspect / max(sumA, 0.01))).rounded())
          let rect = CGRect(x: x, y: y, width: w, height: rowH)
          cells.append(BentoCell(imageIndex: item.idx, clipRect: rect, badge: nil, caption: caption(at: item.idx)))
          x = rect.maxX + gutter
        }
        y += rowH + gutter
      }
      return plan(height: height, cells: cells)

    case .beforeAfterSideBySide:
      let cellWidth = ((contentWidth - gutter) / 2).rounded(.down)
      let height = fixedCanvasHeight(autoContentHeight: cellWidth / firstAspect)
      let cellHeight = height - 2 * padding
      let left = CGRect(x: padding, y: padding, width: cellWidth, height: cellHeight)
      let right = CGRect(x: width - padding - cellWidth, y: padding, width: cellWidth, height: cellHeight)
      return plan(height: height, cells: [
        BentoCell(imageIndex: 0, clipRect: left, badge: showsBadges ? .text(labels.before) : nil, caption: caption(at: 0)),
        BentoCell(imageIndex: 1, clipRect: right, badge: showsBadges ? .text(labels.after) : nil, caption: caption(at: 1)),
      ])

    case .beforeAfterSplit:
      let ratio = clampedRatio(style.customPrimaryRatio, fallback: kind.defaultPrimaryRatio, range: 0.15 ... 0.85)
      let height = fixedCanvasHeight(autoContentHeight: contentWidth / firstAspect)
      let frame = CGRect(x: padding, y: padding, width: contentWidth, height: height - 2 * padding)
      let leftWidth = (frame.width * ratio).rounded()
      let left = CGRect(x: frame.minX, y: frame.minY, width: leftWidth, height: frame.height)
      let right = CGRect(x: frame.minX + leftWidth, y: frame.minY, width: frame.width - leftWidth, height: frame.height)
      let divider = BentoDividerHandle(
        id: "split",
        axis: .vertical,
        lineRect: CGRect(x: left.maxX - 4, y: frame.minY, width: 8, height: frame.height),
        range: 0.15 ... 0.85,
        target: .primary,
        originCoordinate: frame.minX,
        spanLength: frame.width
      )
      return plan(height: height, cells: [
        BentoCell(imageIndex: 0, clipRect: left, badge: showsBadges ? .text(labels.before) : nil, caption: caption(at: 0)),
        BentoCell(imageIndex: 1, clipRect: right, badge: showsBadges ? .text(labels.after) : nil, caption: caption(at: 1)),
      ], split: frame, splitRatio: ratio, dividerHandles: [divider])

    case .bentoDuo:
      let ratio = clampedRatio(style.customPrimaryRatio, fallback: kind.defaultPrimaryRatio)
      let height = fixedCanvasHeight(autoContentHeight: 0, autoRatio: 16.0 / 10.0)
      let content = CGRect(x: padding, y: padding, width: contentWidth, height: height - 2 * padding)
      let available = content.width - gutter
      let leftWidth = (available * ratio).rounded()
      let left = CGRect(x: content.minX, y: content.minY, width: leftWidth, height: content.height)
      let right = CGRect(x: left.maxX + gutter, y: content.minY, width: available - leftWidth, height: content.height)
      let divider = BentoDividerHandle(
        id: "duo-v",
        axis: .vertical,
        lineRect: CGRect(x: left.maxX, y: content.minY, width: gutter, height: content.height),
        range: 0.22 ... 0.78,
        target: .primary,
        originCoordinate: content.minX,
        spanLength: available
      )
      return plan(height: height, cells: [
        BentoCell(imageIndex: 0, clipRect: left, badge: nil, caption: caption(at: 0)),
        BentoCell(imageIndex: 1, clipRect: right, badge: nil, caption: caption(at: 1)),
      ], dividerHandles: [divider])

    case .bentoHeroStack:
      let heroRatio = clampedRatio(style.customPrimaryRatio, fallback: kind.defaultPrimaryRatio)
      let stackRatio = clampedRatio(style.customSecondaryRatio, fallback: kind.defaultSecondaryRatio)
      let height = fixedCanvasHeight(autoContentHeight: 0, autoRatio: 16.0 / 10.0)
      let content = CGRect(x: padding, y: padding, width: contentWidth, height: height - 2 * padding)
      let available = content.width - gutter
      let heroWidth = (available * heroRatio).rounded()
      let hero = CGRect(x: content.minX, y: content.minY, width: heroWidth, height: content.height)
      let stackX = hero.maxX + gutter
      let stackWidth = available - heroWidth
      let availableH = content.height - gutter
      let topHeight = (availableH * stackRatio).rounded()
      let top = CGRect(x: stackX, y: content.minY, width: stackWidth, height: topHeight)
      let bottom = CGRect(
        x: stackX, y: top.maxY + gutter, width: stackWidth, height: availableH - topHeight
      )
      let primaryHandle = BentoDividerHandle(
        id: "hero-v",
        axis: .vertical,
        lineRect: CGRect(x: hero.maxX, y: content.minY, width: gutter, height: content.height),
        range: 0.25 ... 0.75,
        target: .primary,
        originCoordinate: content.minX,
        spanLength: available
      )
      let secondaryHandle = BentoDividerHandle(
        id: "hero-h",
        axis: .horizontal,
        lineRect: CGRect(x: stackX, y: top.maxY, width: stackWidth, height: gutter),
        range: 0.25 ... 0.75,
        target: .secondary,
        originCoordinate: content.minY,
        spanLength: availableH
      )
      return plan(height: height, cells: [
        BentoCell(imageIndex: 0, clipRect: hero, badge: nil, caption: caption(at: 0)),
        BentoCell(imageIndex: 1, clipRect: top, badge: nil, caption: caption(at: 1)),
        BentoCell(imageIndex: 2, clipRect: bottom, badge: nil, caption: caption(at: 2)),
      ], dividerHandles: [primaryHandle, secondaryHandle])

    case .topHeroBottomStack:
      let topRatio = clampedRatio(style.customPrimaryRatio, fallback: kind.defaultPrimaryRatio)
      let height = fixedCanvasHeight(autoContentHeight: 0, autoRatio: 4.0 / 3.0)
      let content = CGRect(x: padding, y: padding, width: contentWidth, height: height - 2 * padding)
      let availableH = content.height - gutter
      let topH = (availableH * topRatio).rounded()
      let topRect = CGRect(x: content.minX, y: content.minY, width: content.width, height: topH)
      let bottomCount = effectiveSizes.count - 1
      let bottomY = topRect.maxY + gutter
      let bottomH = availableH - topH
      let usableW = content.width - gutter * CGFloat(max(0, bottomCount - 1))
      let cellW = (usableW / CGFloat(bottomCount)).rounded(.down)
      var cells = [BentoCell(imageIndex: 0, clipRect: topRect, badge: nil, caption: caption(at: 0))]
      var x = content.minX
      for idx in 1 ..< effectiveSizes.count {
        let w = (idx == effectiveSizes.count - 1) ? max(21, content.maxX - x) : cellW
        let rect = CGRect(x: x, y: bottomY, width: w, height: bottomH)
        cells.append(BentoCell(imageIndex: idx, clipRect: rect, badge: nil, caption: caption(at: idx)))
        x = rect.maxX + gutter
      }
      let divider = BentoDividerHandle(
        id: "top-hero-h",
        axis: .horizontal,
        lineRect: CGRect(x: content.minX, y: topRect.maxY, width: content.width, height: gutter),
        range: 0.25 ... 0.78,
        target: .primary,
        originCoordinate: content.minY,
        spanLength: availableH
      )
      return plan(height: height, cells: cells, dividerHandles: [divider])

    case .bentoGrid:
      let rowRatio = clampedRatio(style.customPrimaryRatio, fallback: kind.defaultPrimaryRatio)
      let topLeftRatio = clampedRatio(style.customSecondaryRatio, fallback: kind.defaultSecondaryRatio)
      let height = fixedCanvasHeight(autoContentHeight: 0, autoRatio: 4.0 / 3.0)
      let content = CGRect(x: padding, y: padding, width: contentWidth, height: height - 2 * padding)
      let available = content.width - gutter
      let availableH = content.height - gutter
      let topHeight = (availableH * rowRatio).rounded()
      let bottomY = content.minY + topHeight + gutter
      let bottomHeight = availableH - topHeight
      let topLeftWidth = (available * topLeftRatio).rounded()
      let bottomLeftWidth = (available * (1 - topLeftRatio)).rounded()
      func row(y: CGFloat, height: CGFloat, leftWidth: CGFloat) -> (CGRect, CGRect) {
        let left = CGRect(x: content.minX, y: y, width: leftWidth, height: height)
        let right = CGRect(x: left.maxX + gutter, y: y, width: available - leftWidth, height: height)
        return (left, right)
      }
      let top = row(y: content.minY, height: topHeight, leftWidth: topLeftWidth)
      let bottom = row(y: bottomY, height: bottomHeight, leftWidth: bottomLeftWidth)
      let hHandle = BentoDividerHandle(
        id: "grid-h",
        axis: .horizontal,
        lineRect: CGRect(x: content.minX, y: top.0.maxY, width: content.width, height: gutter),
        range: 0.25 ... 0.75,
        target: .primary,
        originCoordinate: content.minY,
        spanLength: availableH
      )
      let vHandle = BentoDividerHandle(
        id: "grid-v",
        axis: .vertical,
        lineRect: CGRect(x: top.0.maxX, y: content.minY, width: gutter, height: topHeight),
        range: 0.25 ... 0.75,
        target: .secondary,
        originCoordinate: content.minX,
        spanLength: available
      )
      return plan(height: height, cells: [
        BentoCell(imageIndex: 0, clipRect: top.0, badge: nil, caption: caption(at: 0)),
        BentoCell(imageIndex: 1, clipRect: top.1, badge: nil, caption: caption(at: 1)),
        BentoCell(imageIndex: 2, clipRect: bottom.0, badge: nil, caption: caption(at: 2)),
        BentoCell(imageIndex: 3, clipRect: bottom.1, badge: nil, caption: caption(at: 3)),
      ], dividerHandles: [hHandle, vHandle])

    case .stepFlow:
      let count = CGFloat(effectiveSizes.count)
      let maxAllowedStepGutter = max(8, ((contentWidth * 0.42) / max(count - 1, 1)).rounded(.down))
      let stepGutter = min((gutter * stepGutterScale).rounded(), maxAllowedStepGutter)
      let cellWidth = ((contentWidth - stepGutter * (count - 1)) / count).rounded(.down)
      let height = fixedCanvasHeight(autoContentHeight: cellWidth / firstAspect)
      let cellHeight = height - 2 * padding
      var cells: [BentoCell] = []
      var connectors: [CGRect] = []
      for index in 0 ..< effectiveSizes.count {
        let x = padding + CGFloat(index) * (cellWidth + stepGutter)
        let rect = CGRect(x: x, y: padding, width: cellWidth, height: cellHeight)
        cells.append(BentoCell(
          imageIndex: index,
          clipRect: rect,
          badge: showsBadges ? .number(index + 1) : nil,
          caption: caption(at: index)
        ))
        if index < effectiveSizes.count - 1 {
          connectors.append(CGRect(x: rect.maxX, y: padding, width: stepGutter, height: cellHeight))
        }
      }
      return plan(height: height, cells: cells, connectors: connectors)
    }
  }

  private static func clampedAspect(of size: CGSize) -> CGFloat {
    guard size.width > 0, size.height > 0 else { return 1 }
    return min(max(size.width / size.height, aspectClamp.lowerBound), aspectClamp.upperBound)
  }

  // ============================================================
  // MARK: - 出图
  // ============================================================

  /// 按版式出图。`images` 张数须在版式支持范围内。
  static func render(
    kind: BentoLayoutKind,
    images: [CGImage],
    style: BentoStyle,
    adjustments: [BentoSlotAdjustment] = []
  ) -> CGImage? {
    let sizes = images.map { CGSize(width: $0.width, height: $0.height) }
    guard let plan = layout(kind: kind, imageSizes: sizes, style: style, adjustments: adjustments) else { return nil }
    return render(plan: plan, images: images, style: style, adjustments: adjustments)
  }

  static func render(
    plan: BentoLayoutPlan,
    images: [CGImage],
    style: BentoStyle,
    adjustments: [BentoSlotAdjustment] = []
  ) -> CGImage? {
    let width = Int(plan.canvasSize.width)
    let height = Int(plan.canvasSize.height)
    guard let context = ComposerDrawing.makeContext(width: width, height: height) else { return nil }
    let canvasHeight = plan.canvasSize.height
    let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    let padding = (plan.canvasSize.width * style.paddingFraction).rounded()
    let shadowBlur = padding * 0.8

    context.saveGState()
    if style.roundsCanvas {
      // 同心圆角：外框半径 = 卡片圆角 + 留白。
      context.addPath(ComposerDrawing.roundedPath(canvas, radius: plan.cornerRadius + padding))
      context.clip()
    }
    AnnotateBackdropRenderer.draw(style.backdrop, in: context, rect: canvas)

    if let frame = plan.splitFrame, plan.cells.count == 2, images.count >= 2 {
      drawSplit(in: context, plan: plan, frame: frame, images: images, style: style, adjustments: adjustments, shadowBlur: shadowBlur)
    } else {
      for cell in plan.cells where cell.imageIndex < images.count {
        let adj = adjustments.indices.contains(cell.imageIndex) ? adjustments[cell.imageIndex] : .default
        let image = croppedImage(images[cell.imageIndex], cropRect: adj.cropRect)
        let clip = ComposerDrawing.flipped(cell.clipRect, canvasHeight: canvasHeight)
        let imgSize = CGSize(width: image.width, height: image.height)
        let drawRect: CGRect
        let cardBacking: CGColor?
        if adj.contentMode == .fit {
          drawRect = ComposerDrawing.aspectFitRect(imageSize: imgSize, in: clip)
          cardBacking = CGColor(gray: 0.08, alpha: 0.22)
        } else {
          let focal = style.autoSmartFocus ? adj.focalPoint : CollageSaliencyAnalyzer.defaultFocalPoint
          drawRect = ComposerDrawing.aspectFillRect(
            imageSize: imgSize,
            in: clip,
            focalPoint: focal,
            zoom: adj.zoom,
            panOffset: adj.panOffset
          )
          cardBacking = nil
        }
        ComposerDrawing.drawCard(
          in: context, image: image, drawRect: drawRect, clipRect: clip,
          radius: plan.cornerRadius, shadowOpacity: style.shadowOpacity, shadowBlur: shadowBlur,
          backgroundColor: cardBacking
        )
      }
    }

    for connector in plan.connectors {
      let flippedRect = ComposerDrawing.flipped(connector, canvasHeight: canvasHeight)
      if plan.connectorDirection == .vertical {
        drawVerticalArrow(in: context, rect: flippedRect)
      } else {
        drawArrow(in: context, rect: flippedRect)
      }
    }
    drawBadges(in: context, plan: plan)
    drawCaptions(in: context, plan: plan)
    context.restoreGState()
    return context.makeImage()
  }

  private static func croppedImage(_ image: CGImage, cropRect: CGRect?) -> CGImage {
    guard let cropRect = EmbeddedImageCropMath.normalizedOrNil(cropRect) else { return image }
    let pixelRect = EmbeddedImageCropMath.pixelCropRect(
      normalized: cropRect,
      imageWidth: image.width,
      imageHeight: image.height
    )
    guard !pixelRect.isNull, pixelRect.width >= 1, pixelRect.height >= 1,
          let cropped = image.cropping(to: pixelRect) else {
      return image
    }
    return cropped
  }

  /// 分割对比：一个圆角外框，左半显示前图，右半显示后图，中间一条白色分割线加把手。
  private static func drawSplit(
    in context: CGContext, plan: BentoLayoutPlan, frame: CGRect,
    images: [CGImage], style: BentoStyle, adjustments: [BentoSlotAdjustment], shadowBlur: CGFloat
  ) {
    let canvasHeight = plan.canvasSize.height
    let full = ComposerDrawing.flipped(frame, canvasHeight: canvasHeight)
    let path = ComposerDrawing.roundedPath(full, radius: plan.cornerRadius)
    if style.shadowOpacity > 0 {
      context.saveGState()
      context.setShadow(
        offset: CGSize(width: 0, height: -shadowBlur * 0.32), blur: shadowBlur,
        color: CGColor(gray: 0, alpha: style.shadowOpacity)
      )
      context.addPath(path)
      context.setFillColor(CGColor(gray: 1, alpha: 1))
      context.fillPath()
      context.restoreGState()
    }
    context.saveGState()
    context.addPath(path)
    context.clip()
    for cell in plan.cells where cell.imageIndex < images.count {
      let adj = adjustments.indices.contains(cell.imageIndex) ? adjustments[cell.imageIndex] : .default
      let image = croppedImage(images[cell.imageIndex], cropRect: adj.cropRect)
      let half = ComposerDrawing.flipped(cell.clipRect, canvasHeight: canvasHeight)
      context.saveGState()
      context.clip(to: half)
      let focal = style.autoSmartFocus ? adj.focalPoint : CollageSaliencyAnalyzer.defaultFocalPoint
      let drawRect = adj.contentMode == .fit
        ? ComposerDrawing.aspectFitRect(imageSize: CGSize(width: image.width, height: image.height), in: full)
        : ComposerDrawing.aspectFillRect(
          imageSize: CGSize(width: image.width, height: image.height),
          in: full,
          focalPoint: focal,
          zoom: adj.zoom,
          panOffset: adj.panOffset
        )
      context.draw(image, in: drawRect)
      context.restoreGState()
    }
    context.restoreGState()

    let dividerX = full.minX + full.width * plan.splitRatio
    let lineWidth = max(2, plan.canvasSize.width * 0.0014)
    context.saveGState()
    context.setShadow(offset: .zero, blur: lineWidth * 3, color: CGColor(gray: 0, alpha: 0.35))
    context.setFillColor(CGColor(gray: 1, alpha: 0.95))
    context.fill(CGRect(x: dividerX - lineWidth / 2, y: full.minY, width: lineWidth, height: full.height))
    context.restoreGState()

    let handle = plan.canvasSize.width * 0.026
    let handleRect = CGRect(x: dividerX - handle / 2, y: full.midY - handle / 2, width: handle, height: handle)
    drawFrosted(handleRect, in: context, canvasHeight: canvasHeight)
    drawChevrons(in: context, rect: handleRect)
  }

  /// 纵向步骤之间的向下箭头：白色圆头折线 + 柔和投影。
  private static func drawVerticalArrow(in context: CGContext, rect: CGRect) {
    let length = max(14, rect.height * 0.56)
    let head = max(6, length * 0.28)
    let startY = rect.midY + length / 2
    let endY = rect.midY - length / 2
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: CGColor(gray: 0, alpha: 0.3))
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.96))
    context.setLineWidth(max(2.2, length * 0.11))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: rect.midX, y: startY))
    context.addLine(to: CGPoint(x: rect.midX, y: endY))
    context.move(to: CGPoint(x: rect.midX - head, y: endY + head))
    context.addLine(to: CGPoint(x: rect.midX, y: endY))
    context.addLine(to: CGPoint(x: rect.midX + head, y: endY + head))
    context.strokePath()
    context.restoreGState()
  }

  private static func drawCaptions(in context: CGContext, plan: BentoLayoutPlan) {
    let canvasHeight = plan.canvasSize.height
    let fontSize = badgeFontSize(canvasWidth: plan.canvasSize.width)
    for cell in plan.cells {
      guard let caption = cell.caption, !caption.isEmpty else { continue }
      let clip = ComposerDrawing.flipped(cell.clipRect, canvasHeight: canvasHeight)
      ComposerDrawing.drawCaption(in: context, text: caption, clipRect: clip, fontSize: fontSize, canvasHeight: canvasHeight)
    }
  }

  private static func drawFrosted(_ rect: CGRect, in context: CGContext, canvasHeight: CGFloat) {
    ComposerDrawing.drawFrosted(
      in: context, path: CGPath(ellipseIn: rect, transform: nil), rect: rect,
      canvasHeight: canvasHeight, darkness: 0.34
    )
  }

  /// 把手里的「‹ ›」。
  private static func drawChevrons(in context: CGContext, rect: CGRect) {
    let arm = rect.width * 0.12
    let offset = rect.width * 0.17
    context.saveGState()
    context.setStrokeColor(CGColor(gray: 1, alpha: 1))
    context.setLineWidth(max(1.5, rect.width * 0.07))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for direction: CGFloat in [-1, 1] {
      let tipX = rect.midX + direction * offset
      context.move(to: CGPoint(x: tipX - direction * arm, y: rect.midY + arm))
      context.addLine(to: CGPoint(x: tipX, y: rect.midY))
      context.addLine(to: CGPoint(x: tipX - direction * arm, y: rect.midY - arm))
    }
    context.strokePath()
    context.restoreGState()
  }

  /// 步骤之间的箭头：一条短线加箭头，白色，带柔和投影。
  private static func drawArrow(in context: CGContext, rect: CGRect) {
    let length = min(rect.width * 0.62, rect.height * 0.5)
    let head = length * 0.28
    let startX = rect.midX - length / 2
    let endX = rect.midX + length / 2
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: CGColor(gray: 0, alpha: 0.3))
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.96))
    context.setLineWidth(max(2, length * 0.1))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: startX, y: rect.midY))
    context.addLine(to: CGPoint(x: endX, y: rect.midY))
    context.move(to: CGPoint(x: endX - head, y: rect.midY + head))
    context.addLine(to: CGPoint(x: endX, y: rect.midY))
    context.addLine(to: CGPoint(x: endX - head, y: rect.midY - head))
    context.strokePath()
    context.restoreGState()
  }

  // ============================================================
  // MARK: - 角标
  // ============================================================

  static func badgeFontSize(canvasWidth: CGFloat) -> CGFloat {
    max(12, (canvasWidth * 0.0135).rounded())
  }

  private static func drawBadges(in context: CGContext, plan: BentoLayoutPlan) {
    let canvasHeight = plan.canvasSize.height
    let fontSize = badgeFontSize(canvasWidth: plan.canvasSize.width)
    let inset = fontSize * 1.1
    for cell in plan.cells {
      guard let badge = cell.badge else { continue }
      let clip = ComposerDrawing.flipped(cell.clipRect, canvasHeight: canvasHeight)
      switch badge {
      case let .text(text):
        guard !text.isEmpty else { continue }
        let isAscii = text.allSatisfy(\.isASCII)
        let kern = isAscii ? fontSize * 0.12 : fontSize * 0.04
        let size = ComposerDrawing.measureLabel(text, fontSize: fontSize, kern: kern)
        let pillWidth = size.width + fontSize * 1.7
        let pillHeight = fontSize * 1.9
        // 前图的角标靠自己卡片的左上角；分割对比里后图的角标靠右上角。
        let isAfterOfSplit = plan.splitFrame != nil && cell.imageIndex == 1
        let centerX = isAfterOfSplit
          ? clip.maxX - inset - pillWidth / 2
          : clip.minX + inset + pillWidth / 2
        ComposerDrawing.drawPill(
          in: context, text: text,
          center: CGPoint(x: centerX, y: clip.maxY - inset - pillHeight / 2),
          fontSize: fontSize, canvasHeight: canvasHeight, kern: kern
        )
      case let .number(number):
        let diameter = fontSize * 2.5
        ComposerDrawing.drawNumberBead(
          in: context, number: number,
          center: CGPoint(x: clip.minX + inset + diameter / 2, y: clip.maxY - inset - diameter / 2),
          diameter: diameter, canvasHeight: canvasHeight
        )
      }
    }
  }
}
