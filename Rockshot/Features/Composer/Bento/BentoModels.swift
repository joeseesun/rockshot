//
//  BentoModels.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Annotate/Models/AnnotateBackdrop.swift 的 BackdropSpec 与 GradientPreset（只读）；依赖 CoreGraphics。
 * [OUTPUT]: 提供 BentoLayoutKind（12 种版式）、BentoLayoutGroup、BentoCanvasAspect、BentoBadgeLabels、BentoStyle、
 *           BentoSlotContentMode、BentoSlotAdjustment、BentoDividerHandle、BentoBadge、BentoCell、BentoLayoutPlan。
 * [POS]: 拼图的纯数据层。BentoComposerEngine 读它算矩形与出图，ComposerState 持有并让界面编辑。
 *        布局坐标一律「自顶向下」，与界面直觉一致；渲染时才翻转。全部 nonisolated 值类型。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

// ============================================================
// MARK: - 版式
// ============================================================

nonisolated enum BentoLayoutGroup: String, CaseIterable, Identifiable, Sendable {
  case strip
  case grid
  case compare

  var id: String { rawValue }
}

nonisolated enum BentoLayoutKind: String, CaseIterable, Identifiable, Sendable {
  /// 纵向长拼图：2 到 12 张竖排，保留各自比例。
  case verticalStrip
  /// 横向长拼图：2 到 12 张横排，等高连拼。
  case horizontalStrip
  /// 纵向步骤流：2 到 12 张竖排，带序号与向下箭头。
  case verticalStepFlow
  /// 横向步骤流：2 到 8 张横排，带序号与向右箭头。
  case stepFlow
  /// 智能宫格：2 到 12 张均衡网格。
  case autoGrid
  /// 自适应瀑布流（Flickr justified-layout）：保留原图比例按行均衡排布。
  case justifiedMasonry
  /// 非对称双图：6:4 宽窄搭配（支持拖拽分隔线）。
  case bentoDuo
  /// 左主右从：3 张，左侧主图 + 右侧上下两张（支持拖拽分隔线）。
  case bentoHeroStack
  /// 上主下从：3 到 4 张，顶部主图 + 底部等分副图（支持拖拽分隔线）。
  case topHeroBottomStack
  /// 四图：2×2 错位便当格（支持拖拽分隔线）。
  case bentoGrid
  /// 改版前 / 改版后：两张独立卡片并排。
  case beforeAfterSideBySide
  /// 改版前 / 改版后：同一张卡片，竖线分割对比（支持拖拽分隔线）。
  case beforeAfterSplit

  var id: String { rawValue }

  var group: BentoLayoutGroup {
    switch self {
    case .verticalStrip, .horizontalStrip, .verticalStepFlow, .stepFlow: .strip
    case .autoGrid, .justifiedMasonry, .bentoDuo, .bentoHeroStack, .topHeroBottomStack, .bentoGrid: .grid
    case .beforeAfterSideBySide, .beforeAfterSplit: .compare
    }
  }

  /// 该版式接受的图片张数。
  var supportedCounts: ClosedRange<Int> {
    switch self {
    case .beforeAfterSideBySide, .beforeAfterSplit, .bentoDuo: 2 ... 2
    case .bentoHeroStack: 3 ... 3
    case .topHeroBottomStack: 3 ... 4
    case .bentoGrid: 4 ... 4
    case .stepFlow: 2 ... 8
    case .verticalStrip, .horizontalStrip, .verticalStepFlow, .autoGrid, .justifiedMasonry: 2 ... 12
    }
  }

  var isBeforeAfter: Bool { self == .beforeAfterSideBySide || self == .beforeAfterSplit }
  var isStepFlow: Bool { self == .stepFlow || self == .verticalStepFlow }
  var isFlowingCanvas: Bool {
    switch self {
    case .verticalStrip, .horizontalStrip, .verticalStepFlow, .justifiedMasonry, .autoGrid: true
    default: false
    }
  }

  var defaultPrimaryRatio: CGFloat {
    switch self {
    case .bentoDuo: 0.60
    case .bentoHeroStack: 0.58
    case .topHeroBottomStack: 0.56
    case .bentoGrid: 0.56
    case .beforeAfterSplit: 0.50
    default: 0.50
    }
  }

  var defaultSecondaryRatio: CGFloat {
    switch self {
    case .bentoHeroStack: 0.56
    case .bentoGrid: 0.62
    default: 0.50
    }
  }

  /// 适合当前张数的版式，顺序即界面顺序。
  static func kinds(forImageCount count: Int) -> [BentoLayoutKind] {
    allCases.filter { $0.supportedCounts.contains(count) }
  }

  /// 张数对应的默认版式。2 张默认前后对比，3 张左主右从，4 张便当格，5–12 张自适应瀑布流。
  static func recommended(forImageCount count: Int) -> BentoLayoutKind {
    switch count {
    case ...2: .beforeAfterSideBySide
    case 3: .bentoHeroStack
    case 4: .bentoGrid
    default: .justifiedMasonry
    }
  }
}

/// 画布比例。`auto` 由版式与首图决定。
nonisolated enum BentoCanvasAspect: String, CaseIterable, Identifiable, Sendable {
  case auto
  case landscape16x10
  case wide16x9
  case square
  case portrait3x4

  var id: String { rawValue }

  /// 宽 / 高；`auto` 为 nil。
  var ratio: CGFloat? {
    switch self {
    case .auto: nil
    case .landscape16x10: 16.0 / 10.0
    case .wide16x9: 16.0 / 9.0
    case .square: 1
    case .portrait3x4: 3.0 / 4.0
    }
  }

  var label: String {
    switch self {
    case .auto: ""
    case .landscape16x10: "16:10"
    case .wide16x9: "16:9"
    case .square: "1:1"
    case .portrait3x4: "3:4"
    }
  }
}

// ============================================================
// MARK: - 样式
// ============================================================

/// 前后对比的两枚可编辑角标文字。
nonisolated struct BentoBadgeLabels: Equatable, Sendable {
  var before: String
  var after: String

  static let english = BentoBadgeLabels(before: "BEFORE", after: "AFTER")
  static let chinese = BentoBadgeLabels(before: "改版前", after: "改版后")
}

nonisolated enum BentoSlotContentMode: String, CaseIterable, Identifiable, Codable, Sendable {
  case fill
  case fit

  var id: String { rawValue }
}

/// 单张拼图槽位的非破坏微调参数。
nonisolated struct BentoSlotAdjustment: Equatable, Codable, Sendable {
  var contentMode: BentoSlotContentMode
  /// 源图归一化裁剪框（左上角原点 0...1）；nil 表示未裁剪。
  var cropRect: CGRect?
  /// Fill 模式倍率（1.0...3.0）。
  var zoom: CGFloat
  /// Fill 模式附加归一化偏移（-1...1）。
  var panOffset: CGSize
  /// Vision 显著性分析或默认的视觉焦点（左上角原点 0...1）。
  var focalPoint: CGPoint
  /// 卡片底部可选说明文字，空串不绘制。
  var caption: String

  var hasCustomEdits: Bool {
    contentMode != .fill
      || cropRect != nil
      || abs(zoom - 1) > 0.01
      || abs(panOffset.width) > 0.005
      || abs(panOffset.height) > 0.005
      || !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  static let `default` = BentoSlotAdjustment(
    contentMode: .fill,
    cropRect: nil,
    zoom: 1,
    panOffset: .zero,
    focalPoint: CGPoint(x: 0.5, y: 0.28),
    caption: ""
  )
}

nonisolated struct BentoStyle: Equatable, Sendable {
  var backdrop: BackdropSpec
  /// 出图宽度（像素）。高度由比例与版式算出。
  var canvasWidth: CGFloat
  var aspect: BentoCanvasAspect
  /// 以下三项占画布宽度的比例。
  var paddingFraction: CGFloat
  var gutterFraction: CGFloat
  var cornerFraction: CGFloat
  var shadowOpacity: CGFloat
  var showsBadges: Bool
  var labels: BentoBadgeLabels
  var roundsCanvas: Bool
  /// 用户通过拖拽舞台分隔线覆盖的主/次分割比例；nil 时取当前版式默认值。
  var customPrimaryRatio: CGFloat?
  var customSecondaryRatio: CGFloat?
  /// 是否按 Vision 视觉焦点优先裁切 Fill 卡片。
  var autoSmartFocus: Bool

  static let `default` = BentoStyle(
    backdrop: GradientPreset.lagoon.spec,
    canvasWidth: 2400,
    aspect: .auto,
    paddingFraction: 0.045,
    gutterFraction: 0.022,
    cornerFraction: 0.016,
    shadowOpacity: 0.30,
    showsBadges: true,
    labels: .chinese,
    roundsCanvas: false,
    customPrimaryRatio: nil,
    customSecondaryRatio: nil,
    autoSmartFocus: true
  )
}

// ============================================================
// MARK: - 布局结果
// ============================================================

nonisolated enum BentoConnectorDirection: Equatable, Sendable {
  case horizontal
  case vertical
}

nonisolated struct BentoDividerHandle: Equatable, Identifiable, Sendable {
  enum Axis: Equatable, Sendable {
    /// 竖直分隔线：左右拖拽调节宽度或分割位置。
    case vertical
    /// 水平分隔线：上下拖拽调节上下高度比例。
    case horizontal
  }

  enum RatioTarget: Equatable, Sendable {
    case primary
    case secondary
  }

  let id: String
  let axis: Axis
  let lineRect: CGRect
  let range: ClosedRange<CGFloat>
  let target: RatioTarget
  let originCoordinate: CGFloat
  let spanLength: CGFloat
}

nonisolated enum BentoBadge: Equatable, Sendable {
  /// 磨砂胶囊文字（前后对比）。
  case text(String)
  /// 磨砂圆形序号（步骤流）。
  case number(Int)
}

nonisolated struct BentoCell: Equatable, Sendable {
  /// 使用 `images[imageIndex]`。
  let imageIndex: Int
  /// 卡片可见区域，自顶向下。
  let clipRect: CGRect
  let badge: BentoBadge?
  let caption: String?

  init(imageIndex: Int, clipRect: CGRect, badge: BentoBadge?, caption: String? = nil) {
    self.imageIndex = imageIndex
    self.clipRect = clipRect
    self.badge = badge
    self.caption = caption
  }
}

nonisolated struct BentoLayoutPlan: Equatable, Sendable {
  let kind: BentoLayoutKind
  let canvasSize: CGSize
  let cornerRadius: CGFloat
  let cells: [BentoCell]
  /// 分割对比的整幅卡片；非 nil 时 cells 为左右两半，只描一个圆角外框。
  let splitFrame: CGRect?
  /// 步骤流里放箭头的间隙，自顶向下。
  let connectors: [CGRect]
  let connectorDirection: BentoConnectorDirection
  let splitRatio: CGFloat
  let dividerHandles: [BentoDividerHandle]

  init(
    kind: BentoLayoutKind,
    canvasSize: CGSize,
    cornerRadius: CGFloat,
    cells: [BentoCell],
    splitFrame: CGRect? = nil,
    connectors: [CGRect] = [],
    connectorDirection: BentoConnectorDirection = .horizontal,
    splitRatio: CGFloat = 0.5,
    dividerHandles: [BentoDividerHandle] = []
  ) {
    self.kind = kind
    self.canvasSize = canvasSize
    self.cornerRadius = cornerRadius
    self.cells = cells
    self.splitFrame = splitFrame
    self.connectors = connectors
    self.connectorDirection = connectorDirection
    self.splitRatio = splitRatio
    self.dividerHandles = dividerHandles
  }
}
