/**
 * [INPUT]: 依赖 XCTest、AppKit 与 @testable import Rockshot 的超级钉图模型、状态、窗口、视口与 OCR 识别器。
 * [OUTPUT]: 提供 SuperPinStateTests：覆盖穿透临摹、滚轮缩放与透明度、像素放大镜网格、边缘磁吸折叠布局与钉图即时 OCR。
 * [POS]: 超级钉图能力的单元测试集，锁定纯规则层与窗口鼠标放行 / 滚轮分发契约。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import XCTest
@testable import Rockshot

@MainActor
final class SuperPinStateTests: XCTestCase {
  // ==========================================================================
  // MARK: - 收纳态鼠标放行
  // ==========================================================================

  func testCollapsedWindowPassthrough_ignoresOldFrameAndClearsHover() {
    let state = makeState(baseSize: CGSize(width: 320, height: 220))
    let frame = NSRect(x: 200, y: 200, width: 320, height: 220)
    let window = QuickAccessPinWindow(contentRect: frame, state: state)
    defer { window.close() }

    // 收纳前指针在窗内，窗口不放行鼠标且标记 isMouseInside = true。
    let insidePoint = NSPoint(x: 320, y: 280)
    window.updateMousePassthrough(at: insidePoint)
    XCTAssertTrue(state.isMouseInside)
    XCTAssertFalse(window.ignoresMouseEvents)

    // 收纳后指针再次掠过旧窗口框：不得恢复鼠标拦截、不得亮出悬停或抢 key。
    state.isCollapsed = true
    window.updateMousePassthrough(at: insidePoint)
    XCTAssertTrue(window.ignoresMouseEvents)
    XCTAssertFalse(state.isMouseInside)
  }

  // ==========================================================================
  // MARK: - 滚轮缩放（25%–400%）、像素网格（>=300%）与 ⌥+滚轮透明度（15%–100%）
  // ==========================================================================

  func testZoomBoundsAndPixelLoupeThreshold() {
    let state = makeState()
    XCTAssertEqual(QuickAccessPinWindowState.minimumZoomFactor, 0.05)
    XCTAssertEqual(QuickAccessPinWindowState.maximumZoomFactor, 4.0)

    state.setZoomPercent(2)
    XCTAssertEqual(state.zoomPercent, 5)
    XCTAssertFalse(state.isPixelMode)

    state.setZoomPercent(299)
    XCTAssertFalse(state.isPixelMode)

    state.setZoomPercent(300)
    XCTAssertTrue(state.isPixelMode)
    XCTAssertTrue(
      QuickAccessPinLoupe.showsGrid(
        zoomFactor: state.zoomFactor,
        cellPoints: QuickAccessPinLoupe.cellPoints(
          documentWidth: 300,
          pixelWidth: 150,
          magnification: state.zoomFactor
        )
      )
    )
    // 超高密度图在 300% 时每像素仍不足 5pt，不画网格防止摩尔纹。
    XCTAssertFalse(
      QuickAccessPinLoupe.showsGrid(
        zoomFactor: state.zoomFactor,
        cellPoints: QuickAccessPinLoupe.cellPoints(
          documentWidth: 300,
          pixelWidth: 600,
          magnification: state.zoomFactor
        )
      )
    )

    state.setZoomPercent(600)
    XCTAssertEqual(state.zoomPercent, 400)
    XCTAssertTrue(state.isPixelMode)
  }

  func testScrollWheelZoomAndOptionScrollOpacity() {
    let state = makeState(baseSize: CGSize(width: 300, height: 200))
    let scrollView = QuickAccessPinImageScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    scrollView.isLockedProvider = { state.isLocked }
    scrollView.onViewportChange = { mag, pan in
      state.updateViewport(magnification: mag, panOffset: pan)
    }
    scrollView.onOpacityScroll = { delta in
      state.adjustOpacity(by: delta)
    }
    scrollView.update(
      image: state.image,
      viewportSize: state.displaySize,
      imageSize: state.baseSize,
      zoomMode: .fixedViewport,
      magnification: 1,
      panOffset: .zero
    )

    // 鼠标滚轮对数对称缩放：放大一格再缩小一格精确回到 100%。
    let zoomIn = SuperPinMockScrollEvent(deltaY: -1, modifierFlags: [], precise: false)
    let zoomOut = SuperPinMockScrollEvent(deltaY: 1, modifierFlags: [], precise: false)
    XCTAssertEqual(scrollView.scrollAction(for: zoomIn), .magnify)
    scrollView.scrollWheel(with: zoomIn)
    XCTAssertGreaterThan(state.zoomFactor, 1.1)
    scrollView.scrollWheel(with: zoomOut)
    XCTAssertEqual(state.zoomFactor, 1, accuracy: 0.001)

    // ⌥ + 滚轮调节透明度，并严格夹在 15%..100%。
    state.adjustOpacity(by: -0.5) // 50%
    let opacityUp = SuperPinMockScrollEvent(deltaY: 30, modifierFlags: [.option], precise: true)
    XCTAssertEqual(scrollView.scrollAction(for: opacityUp), .adjustOpacity)
    scrollView.scrollWheel(with: opacityUp)
    XCTAssertEqual(state.opacity, 0.65, accuracy: 0.001)
    XCTAssertEqual(state.hud, .opacity(percent: 65))

    for _ in 0..<30 {
      state.adjustOpacity(by: -QuickAccessPinOpacity.step)
    }
    XCTAssertEqual(state.opacity, 0.15, accuracy: 0.001)

    for _ in 0..<30 {
      state.adjustOpacity(by: QuickAccessPinOpacity.step)
    }
    XCTAssertEqual(state.opacity, 1.0, accuracy: 0.001)
  }

  // ==========================================================================
  // MARK: - 边缘磁吸折叠与快捷键解析
  // ==========================================================================

  func testEdgeCollapseLayout_snapsFlushEdgesIgnoresDisplaySeamsAndSizesTab() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let visible = CGRect(x: 0, y: 40, width: 1440, height: 835)

    // 左边缘贴齐 -> 折叠到左边，静止条 8×72。
    let leftPin = CGRect(x: 2, y: 300, width: 320, height: 220)
    XCTAssertEqual(
      QuickAccessPinEdgeLayout.collapseEdge(for: leftPin, screenFrame: screen, visibleFrame: visible),
      .left
    )
    let leftTab = QuickAccessPinEdgeLayout.tabFrame(
      edge: .left,
      size: QuickAccessPinEdgeLayout.restingTabSize(for: .left),
      anchoredTo: leftPin,
      screenFrame: screen,
      visibleFrame: visible
    )
    XCTAssertEqual(leftTab.size, CGSize(width: 8, height: 72))
    XCTAssertEqual(leftTab.minX, 0)

    // 右侧紧挨副屏时不把跨屏拖拽误判成边缘折叠。
    let secondDisplay = CGRect(x: 1440, y: 0, width: 1440, height: 900)
    let rightPin = CGRect(x: 1122, y: 300, width: 320, height: 220)
    XCTAssertNil(
      QuickAccessPinEdgeLayout.collapseEdge(
        for: rightPin,
        screenFrame: screen,
        visibleFrame: visible,
        otherScreenFrames: [secondDisplay]
      )
    )
    XCTAssertEqual(
      QuickAccessPinEdgeLayout.collapseEdge(for: rightPin, screenFrame: screen, visibleFrame: visible),
      .right
    )

    // 顶边要求窗口贴近可见区顶部且指针推到顶部，避免普通摆放误折叠。
    let topPin = CGRect(x: 500, y: visible.maxY - 220, width: 320, height: 220)
    XCTAssertNil(
      QuickAccessPinEdgeLayout.collapseEdge(
        for: topPin,
        screenFrame: screen,
        visibleFrame: visible,
        pointer: CGPoint(x: 660, y: visible.maxY - 80)
      )
    )
    XCTAssertEqual(
      QuickAccessPinEdgeLayout.collapseEdge(
        for: topPin,
        screenFrame: screen,
        visibleFrame: visible,
        pointer: CGPoint(x: 660, y: visible.maxY - 2)
      ),
      .top
    )
    XCTAssertEqual(QuickAccessPinEdgeLayout.restingTabSize(for: .top), CGSize(width: 72, height: 8))

    // 展开后退回可见区内部 16pt，不会松手立即再次折叠。
    let restored = QuickAccessPinEdgeLayout.restoredFrame(leftPin, from: .left, visibleFrame: visible)
    XCTAssertEqual(restored.minX, visible.minX + QuickAccessPinEdgeLayout.restoreInset)
    XCTAssertNil(
      QuickAccessPinEdgeLayout.collapseEdge(for: restored, screenFrame: screen, visibleFrame: visible)
    )
  }

  func testKeyCommandResolution_matchesShortcuts() {
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "b", modifiers: []), .toggleBeautify)
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "[", modifiers: []), .opacityDown)
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "]", modifiers: []), .opacityUp)
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "e", modifiers: []), .collapse)
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "o", modifiers: []), .recognizeText)
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "t", modifiers: []), .translateText)
    XCTAssertEqual(QuickAccessPinKeyCommand.resolve(characters: "T", modifiers: []), .translateText)

    XCTAssertNil(QuickAccessPinKeyCommand.resolve(characters: "x", modifiers: []))
    XCTAssertNil(QuickAccessPinKeyCommand.resolve(characters: "T", modifiers: [.command, .shift]))
    XCTAssertNil(QuickAccessPinKeyCommand.resolve(characters: "o", modifiers: [.command]))
    XCTAssertNil(QuickAccessPinKeyCommand.resolve(characters: "b", modifiers: [.control]))
  }

  // ==========================================================================
  // MARK: - 钉图手动拖拽等比缩放、边框美化开关与右侧堆叠收纳栈
  // ==========================================================================

  func testManualResizeGeometry_hitTestsEdgesAndCornersAndPreservesAspectAndAnchor() {
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
    XCTAssertEqual(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 4, y: 150), bounds: bounds), .left)
    XCTAssertEqual(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 396, y: 150), bounds: bounds), .right)
    XCTAssertEqual(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 200, y: 296), bounds: bounds), .top)
    XCTAssertEqual(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 200, y: 4), bounds: bounds), .bottom)
    XCTAssertEqual(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 395, y: 5), bounds: bounds), .bottomRight)
    XCTAssertEqual(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 5, y: 295), bounds: bounds), .topLeft)
    XCTAssertNil(QuickAccessPinResizeGeometry.hitTest(pointInWindow: CGPoint(x: 200, y: 150), bounds: bounds))

    // 拖动右下角放大：左上角锚点 (100, 400) 不动，宽高严格保持 4:3。
    let initial = CGRect(x: 100, y: 100, width: 400, height: 300)
    let grown = QuickAccessPinResizeGeometry.resizedFrame(
      initialFrame: initial,
      edge: .bottomRight,
      dragDelta: CGSize(width: 200, height: -150),
      minWidth: 180,
      maxWidth: 1600
    )
    XCTAssertEqual(grown.width, 600, accuracy: 1)
    XCTAssertEqual(grown.height, 450, accuracy: 1)
    XCTAssertEqual(grown.minX, initial.minX, accuracy: 1)
    XCTAssertEqual(grown.maxY, initial.maxY, accuracy: 1)

    // 手动缩放同步回 state 后，zoomPercent 与 imageDisplaySize 同步更新。
    let state = makeState(baseSize: CGSize(width: 400, height: 300))
    state.setZoomMode(.windowFollowsImage, baseSize: CGSize(width: 400, height: 300))
    state.applyManualResize(displaySize: grown.size)
    XCTAssertEqual(state.zoomPercent, 150)
    XCTAssertEqual(state.displaySize, CGSize(width: 600, height: 450))
    XCTAssertEqual(state.imageDisplaySize, CGSize(width: 600, height: 450))
  }

  func testBeautifyStore_defaultsOffAndRemembersLastChoice() {
    let suiteName = "PinBeautifyStoreTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = QuickAccessPinBeautifyStore(defaults: defaults)
    XCTAssertFalse(store.isEnabled)

    store.setEnabled(true)
    XCTAssertTrue(store.isEnabled)

    let reloaded = QuickAccessPinBeautifyStore(defaults: defaults)
    XCTAssertTrue(reloaded.isEnabled)

    reloaded.setEnabled(false)
    let reloadedAgain = QuickAccessPinBeautifyStore(defaults: defaults)
    XCTAssertFalse(reloadedAgain.isEnabled)

    // 样式与留白同步写入共享的 AnnotateBeautifyStyle。
    reloadedAgain.applyGradientPreset(.aurora)
    reloadedAgain.applyPadding(.spacious)
    XCTAssertEqual(reloadedAgain.currentGradientPreset, .aurora)
    XCTAssertEqual(reloadedAgain.currentPaddingLevel, .spacious)
  }

  func testPinShelfLayoutAndStore_docksRightHandlesMultiSelectAndBatchDrag() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let visible = CGRect(x: 0, y: 40, width: 1440, height: 835)

    // 右缘拖拽判定：贴近右缘触发，紧挨副屏不触发。
    let rightPin = CGRect(x: 1125, y: 300, width: 320, height: 220)
    XCTAssertTrue(
      QuickAccessPinShelfLayout.shouldSnapToRightShelf(
        windowFrame: rightPin,
        screenFrame: screen,
        visibleFrame: visible
      )
    )
    let rightMonitor = CGRect(x: 1440, y: 0, width: 1440, height: 900)
    XCTAssertFalse(
      QuickAccessPinShelfLayout.shouldSnapToRightShelf(
        windowFrame: rightPin,
        screenFrame: screen,
        visibleFrame: visible,
        otherScreenFrames: [rightMonitor]
      )
    )

    // 收起与展开均停靠屏幕右侧。
    let collapsed = QuickAccessPinShelfLayout.panelFrame(
      itemCount: 3,
      isExpanded: false,
      anchorY: 450,
      screenFrame: screen,
      visibleFrame: visible
    )
    XCTAssertEqual(collapsed.maxX, screen.maxX)
    XCTAssertEqual(collapsed.width, QuickAccessPinShelfLayout.collapsedWidth)

    let expanded = QuickAccessPinShelfLayout.panelFrame(
      itemCount: 3,
      isExpanded: true,
      anchorY: 450,
      screenFrame: screen,
      visibleFrame: visible
    )
    XCTAssertEqual(expanded.maxX, screen.maxX - QuickAccessPinShelfLayout.expandedRightInset)
    XCTAssertEqual(expanded.width, QuickAccessPinShelfLayout.expandedWidth)

    // 固定透明包络画布应同时覆盖收起态与展开态，确保弹簧滑出时不改窗口尺寸。
    let envelope = QuickAccessPinShelfLayout.envelopeFrame(
      itemCount: 3,
      anchorY: 450,
      screenFrame: screen,
      visibleFrame: visible
    )
    XCTAssertEqual(envelope.maxX, screen.maxX)
    XCTAssertTrue(envelope.contains(collapsed))
    XCTAssertTrue(envelope.contains(expanded))

    // Store 多选、顺序编号、区间连选与批量拖出目标解析。
    let store = QuickAccessPinShelfStore()
    let img = NSImage(size: CGSize(width: 100, height: 80))
    let a = QuickAccessPinShelfItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/a.png"), displayImage: img, cleanImage: img, thumbnail: img, isBeautifyEnabled: false, tuckedAt: Date())
    let b = QuickAccessPinShelfItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/b.png"), displayImage: img, cleanImage: img, thumbnail: img, isBeautifyEnabled: false, tuckedAt: Date())
    let c = QuickAccessPinShelfItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/c.png"), displayImage: img, cleanImage: img, thumbnail: img, isBeautifyEnabled: false, tuckedAt: Date())
    store.upsert(a)
    store.upsert(b)
    store.upsert(c)

    // 默认未勾选时，底部操作作用于全部 3 张；拖单张卡片只拖该张。
    XCTAssertEqual(store.actionTargetItems.count, 3)
    XCTAssertEqual(store.dragItems(startingFrom: b.id).map(\.id), [b.id])

    // 勾选 c 和 a 后，保留精确点击顺序（1=c, 2=a），从 c 拖出应按序打包全部已选（2 张）。
    store.handleSelection(id: c.id)
    store.handleSelection(id: a.id)
    XCTAssertEqual(store.selectionNumber(for: c.id), 1)
    XCTAssertEqual(store.selectionNumber(for: a.id), 2)
    XCTAssertNil(store.selectionNumber(for: b.id))
    XCTAssertEqual(store.actionTargetItems.map(\.id), [c.id, a.id])
    XCTAssertEqual(store.dragItems(startingFrom: c.id).map(\.id), [c.id, a.id])
    // 拖未勾选的 b，仍只拖 b。
    XCTAssertEqual(store.dragItems(startingFrom: b.id).map(\.id), [b.id])

    // Shift 连选把中间的 b 也包含进来。
    store.handleSelection(id: b.id, shift: true)
    XCTAssertTrue(store.areAllSelected)
  }

  func testPinShelfCollapsedCapsuleVerticalOffset_alignsWithHitRectAtTopAndBottomEdges() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let visible = CGRect(x: 0, y: 40, width: 1440, height: 835)

    for anchorY in [CGFloat(40), CGFloat(840)] {
      let collapsed = QuickAccessPinShelfLayout.panelFrame(
        itemCount: 3,
        isExpanded: false,
        anchorY: anchorY,
        screenFrame: screen,
        visibleFrame: visible
      )
      let expanded = QuickAccessPinShelfLayout.panelFrame(
        itemCount: 3,
        isExpanded: true,
        anchorY: anchorY,
        screenFrame: screen,
        visibleFrame: visible
      )
      let envelope = QuickAccessPinShelfLayout.envelopeFrame(
        itemCount: 3,
        anchorY: anchorY,
        screenFrame: screen,
        visibleFrame: visible
      )

      let collapsedOffsetY = QuickAccessPinShelfLayout.swiftUIVerticalOffset(for: collapsed, in: envelope)
      let expandedOffsetY = QuickAccessPinShelfLayout.swiftUIVerticalOffset(for: expanded, in: envelope)

      // SwiftUI ZStack(alignment: .trailing) places a child at centerY = envelope.height / 2 + offsetY
      // (top-down); converting back to AppKit screen Y (bottom-up) must match panelFrame 1:1.
      let swiftUICollapsedCenterY = envelope.height / 2 + collapsedOffsetY
      let appKitCollapsedMidY = envelope.maxY - swiftUICollapsedCenterY
      XCTAssertEqual(appKitCollapsedMidY, collapsed.midY, accuracy: 0.001, "anchorY=\(anchorY)")
      XCTAssertEqual(appKitCollapsedMidY - collapsed.height / 2, collapsed.minY, accuracy: 0.001, "anchorY=\(anchorY)")
      XCTAssertEqual(appKitCollapsedMidY + collapsed.height / 2, collapsed.maxY, accuracy: 0.001, "anchorY=\(anchorY)")

      let swiftUIExpandedCenterY = envelope.height / 2 + expandedOffsetY
      let appKitExpandedMidY = envelope.maxY - swiftUIExpandedCenterY
      XCTAssertEqual(appKitExpandedMidY, expanded.midY, accuracy: 0.001, "anchorY=\(anchorY)")
    }
  }

  // ==========================================================================
  // MARK: - 钉图即时 OCR
  // ==========================================================================

  func testTextRecognizer_ordersFragmentsInReadingOrderAndRecognizesRenderedText() async {
    let fragments = [
      QuickAccessPinTextRecognizer.Fragment(text: "World", box: CGRect(x: 0.42, y: 0.72, width: 0.25, height: 0.12)),
      QuickAccessPinTextRecognizer.Fragment(text: "Second line", box: CGRect(x: 0.10, y: 0.30, width: 0.50, height: 0.12)),
      QuickAccessPinTextRecognizer.Fragment(text: "Hello", box: CGRect(x: 0.10, y: 0.73, width: 0.25, height: 0.12)),
    ]
    let ordered = QuickAccessPinTextRecognizer.orderedText(from: fragments)
    XCTAssertEqual(ordered.text, "Hello World\nSecond line")
    XCTAssertEqual(ordered.lineCount, 2)

    let textImage = makeRenderedTextImage(text: "ROCKSHOT 2026")
    let recognized = await QuickAccessPinTextRecognizer.recognize(image: textImage)
    XCTAssertTrue(
      recognized.text.uppercased().contains("ROCKSHOT"),
      "Expected Vision OCR to recognize rendered text, got: \(recognized.text)"
    )
    XCTAssertGreaterThanOrEqual(recognized.lineCount, 1)
  }

  // ==========================================================================
  // MARK: - 响应式控件密度（Full / Compact / Micro）与微缩档自动暂停划词
  // ==========================================================================

  func testChromeDensityTiersAndMicroLiveTextAutoPause() {
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 300, height: 240)), .full)
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 240, height: 220)), .full)
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 239, height: 220)), .compact)
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 140, height: 100)), .compact)
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 139, height: 100)), .micro)
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 160, height: 99)), .micro)
    XCTAssertEqual(QuickAccessPinChromeDensity.resolve(for: CGSize(width: 80, height: 48)), .micro)

    let largeBase = CGSize(width: 800, height: 600)
    let image = NSImage(size: largeBase)
    let state = QuickAccessPinWindowState(
      id: UUID(),
      url: URL(fileURLWithPath: "/tmp/density-pin.png"),
      image: image,
      thumbnail: image,
      baseSize: largeBase,
      zoomMode: .windowFollowsImage
    )
    state.isLiveTextActive = true
    XCTAssertEqual(state.chromeDensity, .full)
    XCTAssertTrue(state.isLiveTextInteractive)

    // 缩至 25%（200×150）→ Compact 档，仍允许划词
    state.setZoomPercent(25)
    XCTAssertEqual(state.chromeDensity, .compact)
    XCTAssertTrue(state.isLiveTextInteractive)

    // 缩至 12%（96×72）→ Micro 档，自动暂停划词以便整张微缩图直接拖移
    state.setZoomPercent(12)
    XCTAssertEqual(state.chromeDensity, .micro)
    XCTAssertFalse(state.isLiveTextInteractive)

    // 放大回 100% 自动恢复划词
    state.resetZoom()
    XCTAssertEqual(state.chromeDensity, .full)
    XCTAssertTrue(state.isLiveTextInteractive)
  }

  // ==========================================================================
  // MARK: - 钉图原地标注外挂工具条布局与非破坏性状态
  // ==========================================================================

  func testAnnotateToolbarLayoutPrefersBelowAndFlipsAboveNearBottom() {
    let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let toolbar = CGSize(width: 480, height: 48)

    // 居中钉图：工具条优先放在正下方并水平居中。
    let centerPin = CGRect(x: 520, y: 360, width: 320, height: 220)
    let below = QuickAccessPinAnnotateToolbarLayout.frame(forPinFrame: centerPin, toolbarSize: toolbar, visibleFrame: visible)
    XCTAssertEqual(below.placement, .below)
    XCTAssertEqual(below.frame.minY, 360 - 8 - 48, accuracy: 0.5)
    XCTAssertEqual(below.frame.midX, centerPin.midX, accuracy: 0.5)

    // 贴底钉图：下方空间不足时自动翻到正上方。
    let bottomPin = CGRect(x: 520, y: 20, width: 320, height: 200)
    let above = QuickAccessPinAnnotateToolbarLayout.frame(forPinFrame: bottomPin, toolbarSize: toolbar, visibleFrame: visible)
    XCTAssertEqual(above.placement, .above)
    XCTAssertEqual(above.frame.minY, 220 + 8, accuracy: 0.5)

    // 贴左 / 贴右且钉图比工具条窄：水平方向夹紧在屏幕可见区内。
    let leftPin = CGRect(x: 10, y: 400, width: 120, height: 120)
    let leftResult = QuickAccessPinAnnotateToolbarLayout.frame(forPinFrame: leftPin, toolbarSize: toolbar, visibleFrame: visible)
    XCTAssertEqual(leftResult.frame.minX, 8, accuracy: 0.5)

    let rightPin = CGRect(x: 1310, y: 400, width: 120, height: 120)
    let rightResult = QuickAccessPinAnnotateToolbarLayout.frame(forPinFrame: rightPin, toolbarSize: toolbar, visibleFrame: visible)
    XCTAssertEqual(rightResult.frame.maxX, 1432, accuracy: 0.5)
  }

  func testPinAnnotateStateIsNonDestructiveAndSupportsRollback() {
    let image = makeRenderedTextImage(text: "PIN")
    let annotateState = AnnotateState(
      image: image,
      url: URL(fileURLWithPath: "/tmp/super-pin-annotate-test.png"),
      appliesDefaultCanvasPresetOnNewImages: false
    )
    annotateState.backgroundStyle = .none
    annotateState.padding = 0

    let textItem = AnnotationItem(
      type: .text("Hello 钉图"),
      bounds: CGRect(x: 40, y: 40, width: 140, height: 34),
      properties: AnnotationProperties()
    )
    let arrowItem = AnnotationItem(
      type: .arrow(ArrowGeometry(start: CGPoint(x: 20, y: 20), end: CGPoint(x: 120, y: 80), style: .straight)),
      bounds: CGRect(x: 20, y: 20, width: 100, height: 60),
      properties: AnnotationProperties()
    )
    let blurItem = AnnotationItem(
      type: .blur(.pixelated),
      bounds: CGRect(x: 180, y: 30, width: 100, height: 40),
      properties: AnnotationProperties()
    )
    annotateState.annotations = [textItem, arrowItem, blurItem]

    let snapshot = annotateState.annotations
    let rendered = AnnotateExporter.renderFinalImage(state: annotateState)
    XCTAssertNotNil(rendered)
    XCTAssertEqual(annotateState.annotations.count, 3)

    // 模拟再次进入编辑后新增并取消回滚。
    annotateState.annotations.append(
      AnnotationItem(
        type: .rectangle,
        bounds: CGRect(x: 10, y: 10, width: 80, height: 40),
        properties: AnnotationProperties()
      )
    )
    XCTAssertEqual(annotateState.annotations.count, 4)
    annotateState.annotations = snapshot
    XCTAssertEqual(annotateState.annotations.count, 3)
  }

  // ==========================================================================
  // MARK: - Helpers
  // ==========================================================================

  private func makeState(baseSize: CGSize = CGSize(width: 300, height: 200)) -> QuickAccessPinWindowState {
    let image = NSImage(size: baseSize)
    return QuickAccessPinWindowState(
      id: UUID(),
      url: URL(fileURLWithPath: "/tmp/super-pin-test.png"),
      image: image,
      thumbnail: image,
      baseSize: baseSize,
      zoomMode: .fixedViewport
    )
  }

  private func makeRenderedTextImage(text: String) -> NSImage {
    let size = NSSize(width: 480, height: 140)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor.white.setFill()
    NSBezierPath.fill(NSRect(origin: .zero, size: size))
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedSystemFont(ofSize: 42, weight: .bold),
      .foregroundColor: NSColor.black,
    ]
    (text as NSString).draw(at: NSPoint(x: 32, y: 44), withAttributes: attributes)
    image.unlockFocus()
    return image
  }
}

private final class SuperPinMockScrollEvent: NSEvent {
  private let dy: CGFloat
  private let flags: NSEvent.ModifierFlags
  private let precise: Bool

  init(deltaY: CGFloat, modifierFlags: NSEvent.ModifierFlags, precise: Bool) {
    dy = deltaY
    flags = modifierFlags
    self.precise = precise
    super.init()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var type: NSEvent.EventType { .scrollWheel }
  override var scrollingDeltaX: CGFloat { 0 }
  override var scrollingDeltaY: CGFloat { dy }
  override var modifierFlags: NSEvent.ModifierFlags { flags }
  override var hasPreciseScrollingDeltas: Bool { precise }
  override var locationInWindow: NSPoint { NSPoint(x: 150, y: 100) }
  override var phase: NSEvent.Phase { .changed }
}
