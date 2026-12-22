/**
 * [INPUT]: 依赖 QuickAccessPinZoomMode、QuickAccessPinImageGeometry、QuickAccessPinWindowSizing 的尺寸规则；
 *          依赖 QuickAccessSuperPinModels 的透明度与穿透会话类型。
 * [OUTPUT]: 提供 QuickAccessPinWindowState（单个钉图的可观察状态：图像、缩放、平移、锁定、
 *           超级钉图的透明度 / 穿透 / 折叠 / HUD）。
 * [POS]: 钉图模块的唯一状态源。视图只读它，窗口与 QuickAccessSuperPinController 写它；
 *        超级钉图的行为方法在 QuickAccessPinWindowState+SuperPin.swift。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine
import Foundation

@MainActor
final class QuickAccessPinWindowState: ObservableObject {
  let id: UUID

  @Published private(set) var url: URL
  @Published private(set) var image: NSImage
  @Published private(set) var thumbnail: NSImage
  @Published var isLocked = false
  @Published var isMouseInside = false
  @Published private(set) var zoomFactor: CGFloat = 1
  @Published private(set) var panOffset: CGPoint = .zero
  @Published private(set) var zoomMode: QuickAccessPinZoomMode

  // ---- 超级钉图 ----
  /// 钉图图像的透明度，范围见 QuickAccessPinOpacity。
  @Published var opacity: Double = 1
  /// 已收纳到右侧堆叠栈。
  @Published var isCollapsed = false
  /// 钉图划词取字（Live Text）模式：默认跟随偏好开启（非文本区域仍可直接拖动移窗，按 L 可随时关闭/恢复）。
  @Published var isLiveTextActive: Bool = UserDefaults.standard.object(forKey: PreferencesKeys.quickAccessPinLiveTextEnabled) as? Bool ?? true
  /// 按住 ⌘ 临时进入划词取字模式，松开恢复拖图。
  @Published var isCommandHeldForLiveText = false
  /// 钉图表面原地快速标注模式。
  @Published var isQuickAnnotating = false
  /// 复用主标注编辑器的非破坏性状态源（首次进入标注时懒创建，随钉图生命周期保留）。
  @Published var annotateState: AnnotateState?
  /// 是否开启边框美化（记住上次选择，默认关闭）。
  @Published var isBeautifyEnabled = false
  /// 当前显示的玻璃 HUD 胶囊。
  @Published var hud: QuickAccessPinHUD?

  var chromeDensity: QuickAccessPinChromeDensity {
    QuickAccessPinChromeDensity.resolve(for: displaySize)
  }

  var isLiveTextInteractive: Bool {
    let prefEnabled = UserDefaults.standard.object(forKey: PreferencesKeys.quickAccessPinLiveTextEnabled) as? Bool ?? true
    guard prefEnabled, !isLocked, !isCollapsed, !isQuickAnnotating, chromeDensity != .micro else { return false }
    return isLiveTextActive || isCommandHeldForLiveText
  }
  var hudToken = 0

  private(set) var baseSize: CGSize
  var onWindowResize: ((CGSize, CGPoint) -> Void)?
  var onQuickAnnotateCommit: (() -> Void)?
  var onQuickAnnotateCancel: (() -> Void)?
  var onQuickAnnotateCopy: (() -> Void)?

  static let minimumZoomFactor: CGFloat = 0.05
  static let maximumZoomFactor: CGFloat = 4

  static func effectiveMinimumZoomFactor(baseSize: CGSize) -> CGFloat {
    guard baseSize.width > 0, baseSize.height > 0 else { return minimumZoomFactor }
    let shortEdge = min(baseSize.width, baseSize.height)
    let longEdge = max(baseSize.width, baseSize.height)
    let minShort = min(shortEdge, QuickAccessPinWindowSizing.minimumResizedShortEdge)
    let minLong = min(longEdge, QuickAccessPinWindowSizing.minimumResizedLongEdge)
    let minScale = max(minShort / shortEdge, minLong / longEdge)
    return min(max(minimumZoomFactor, minScale), maximumZoomFactor)
  }

  static func windowFollowsImageDisplaySize(baseSize: CGSize, zoomFactor: CGFloat) -> CGSize {
    guard baseSize.width > 0, baseSize.height > 0 else {
      return QuickAccessPinWindowSizing.minimumInteractiveSize
    }
    let factor = min(max(zoomFactor, minimumZoomFactor), maximumZoomFactor)
    let effectiveScale = max(factor, effectiveMinimumZoomFactor(baseSize: baseSize))
    return CGSize(
      width: max((baseSize.width * effectiveScale).rounded(), 1),
      height: max((baseSize.height * effectiveScale).rounded(), 1)
    )
  }

  /// 当前窗口允许手动拖拽缩到的最小与最大宽度（严格保持 baseSize 宽高比）。
  var manualResizeWidthRange: ClosedRange<CGFloat> {
    let minSize = Self.windowFollowsImageDisplaySize(baseSize: baseSize, zoomFactor: Self.minimumZoomFactor)
    let maxWidth = max((baseSize.width * Self.maximumZoomFactor).rounded(), minSize.width)
    return minSize.width...maxWidth
  }

  init(
    id: UUID,
    url: URL,
    image: NSImage,
    thumbnail: NSImage,
    baseSize: CGSize,
    zoomMode: QuickAccessPinZoomMode = .defaultMode,
    isBeautifyEnabled: Bool = false
  ) {
    self.id = id
    self.url = url
    self.image = image
    self.thumbnail = thumbnail
    self.baseSize = baseSize
    self.zoomMode = zoomMode
    self.isBeautifyEnabled = isBeautifyEnabled
  }

  nonisolated deinit {}

  var displaySize: CGSize {
    zoomMode == .windowFollowsImage
      ? Self.windowFollowsImageDisplaySize(baseSize: baseSize, zoomFactor: zoomFactor)
      : baseSize
  }

  var imageDisplaySize: CGSize {
    if zoomMode == .windowFollowsImage {
      return QuickAccessPinImageGeometry.fittedContentSize(
        imageSize: image.size,
        viewportSize: displaySize
      )
    }
    return QuickAccessPinImageGeometry.fixedViewportContentSize(
      imageSize: image.size,
      viewportSize: baseSize,
      zoomFactor: zoomFactor
    )
  }

  var zoomPercent: Int {
    Int((zoomFactor * 100).rounded())
  }

  var zoomMenuPercents: [Int] {
    var percents = [10, 25, 50, 75, 100, 150, 200, 300, 400].filter { percent in
      let factor = CGFloat(percent) / 100
      return factor >= Self.minimumZoomFactor - 0.001 && factor <= Self.maximumZoomFactor + 0.001
    }
    if !percents.contains(zoomPercent) {
      percents.append(zoomPercent)
      percents.sort()
    }
    return percents
  }

  func setZoomPercent(_ percent: Int) {
    updateZoomFactor(CGFloat(percent) / 100)
  }

  func resetZoom() {
    zoomFactor = 1
    panOffset = .zero
    if zoomMode == .windowFollowsImage { onWindowResize?(baseSize, CGPoint(x: 0.5, y: 0.5)) }
  }

  @discardableResult
  func setZoomMode(_ mode: QuickAccessPinZoomMode, baseSize: CGSize) -> Bool {
    guard zoomMode != mode else { return false }
    zoomMode = mode
    self.baseSize = baseSize
    zoomFactor = 1
    panOffset = .zero
    return true
  }

  func update(url: URL, image: NSImage, thumbnail: NSImage, baseSize: CGSize) -> CGSize {
    self.url = url
    self.image = image
    self.thumbnail = thumbnail
    return updateSizing(baseSize: baseSize)
  }

  func updateSizing(baseSize: CGSize) -> CGSize {
    self.baseSize = baseSize
    zoomFactor = clampedZoomFactor(zoomFactor)
    panOffset = clampedPanOffset(panOffset)
    return displaySize
  }

  func updateZoomFactor(_ factor: CGFloat) {
    guard factor.isFinite else { return }
    zoomFactor = clampedZoomFactor(factor)
    panOffset = clampedPanOffset(panOffset)
    if zoomMode == .windowFollowsImage {
      onWindowResize?(displaySize, CGPoint(x: 0.5, y: 0.5))
    }
  }

  /// 用户手动拖拽钉图四边或四角后，把窗口新尺寸回写到状态，保持图窗同步与百分比 HUD 一致。
  func applyManualResize(displaySize newSize: CGSize) {
    guard newSize.width > 0, newSize.height > 0 else { return }
    if zoomMode == .windowFollowsImage {
      let ratio = newSize.width / max(baseSize.width, 1)
      zoomFactor = clampedZoomFactor(ratio)
      panOffset = .zero
    } else {
      baseSize = newSize
      panOffset = clampedPanOffset(panOffset)
    }
  }

  func updateViewport(magnification: CGFloat, panOffset: CGPoint) {
    guard magnification.isFinite, panOffset.x.isFinite, panOffset.y.isFinite else { return }
    let clampedMagnification = clampedZoomFactor(magnification)
    if abs(zoomFactor - clampedMagnification) > 0.000_1 {
      zoomFactor = clampedMagnification
    }
    let newPanOffset = clampedPanOffset(panOffset)
    if abs(self.panOffset.x - newPanOffset.x) > 0.000_1
      || abs(self.panOffset.y - newPanOffset.y) > 0.000_1 {
      self.panOffset = newPanOffset
    }
  }

  private func clampedPanOffset(_ offset: CGPoint) -> CGPoint {
    guard zoomMode == .fixedViewport else { return .zero }
    return QuickAccessPinImageGeometry.clampedPanOffset(
      offset,
      viewportSize: baseSize,
      contentSize: imageDisplaySize
    )
  }

  func clampedZoomFactor(_ factor: CGFloat) -> CGFloat {
    min(max(factor, Self.minimumZoomFactor), Self.maximumZoomFactor)
  }
}
