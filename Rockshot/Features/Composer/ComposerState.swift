//
//  ComposerState.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SmartImageSlicerService / SlicePageRenderer（切片）、BentoComposerEngine / CollageSaliencyAnalyzer（拼图与焦点分析）、
 *          ComposerImageIO（读写）；依赖 Annotate/Models/AnnotateBackdrop.swift 的 GradientPreset（只读）。
 * [OUTPUT]: 提供 ComposerState（ObservableObject）：模式、切片设置与结果、12 版式与 12 图拼图状态、单卡精修参数（slotAdjustments）与结果、
 *           loadSlicerImage / setBentoImages / appendBentoImages / rebuildSlices / rebuildBento。导出动作在 ComposerState+Export.swift。
 * [POS]: 工作室窗口的唯一状态源。界面只读 @Published 并调用方法；重活（行能量、整套渲染）在后台任务里做，
 *        每次改设置先取消旧任务再防抖重算，主线程只接收成品位图。窗口控制器持有它，关窗时销毁。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Combine
import CoreGraphics
import Foundation

@MainActor
final class ComposerState: ObservableObject {
  enum Mode: String, CaseIterable, Identifiable {
    case slicer
    case bento
    var id: String { rawValue }
  }

  static let maxBentoImages = 12

  // ============================================================
  // MARK: - 模式
  // ============================================================

  @Published var mode: Mode = .slicer

  // ============================================================
  // MARK: - 切片
  // ============================================================

  @Published private(set) var sourceURL: URL?
  @Published private(set) var sourceImage: CGImage?
  @Published private(set) var isAnalyzing = false
  @Published private(set) var loadFailed = false
  @Published private(set) var slicePlan: SlicePlan?
  @Published private(set) var pages: [CGImage] = []
  @Published var selectedPageIndex = 0

  @Published var aspect: SliceAspect = .portrait3x4 { didSet { rebuildSlices() } }
  @Published var searchBand: CGFloat = 0.18 { didSet { rebuildSlices() } }
  @Published var framingEnabled = true { didSet { rebuildSlices() } }
  @Published var framing: SliceFraming = .default { didSet { rebuildSlices() } }

  // ============================================================
  // MARK: - 拼图
  // ============================================================

  @Published private(set) var bentoURLs: [URL] = []
  @Published private(set) var bentoImages: [CGImage] = []
  @Published private(set) var bentoPreview: CGImage?
  @Published private(set) var bentoLayoutPlan: BentoLayoutPlan?
  @Published private(set) var isComposing = false
  @Published var slotAdjustments: [BentoSlotAdjustment] = []
  @Published var selectedSlotIndex: Int?
  @Published var layoutKind: BentoLayoutKind = .beforeAfterSideBySide {
    didSet {
      guard oldValue != layoutKind else { return }
      isSuppressingBentoRebuild = true
      bentoStyle.customPrimaryRatio = nil
      bentoStyle.customSecondaryRatio = nil
      isSuppressingBentoRebuild = false
      rebuildBento(debounce: 0)
    }
  }
  @Published var bentoStyle: BentoStyle = .default {
    didSet {
      guard !isSuppressingBentoRebuild else { return }
      rebuildBento()
    }
  }

  // ============================================================
  // MARK: - 任务
  // ============================================================

  init() {
    // 角标文字跟随界面语言：中文界面默认「改版前 / 改版后」。
    if !(Locale.preferredLanguages.first?.hasPrefix("zh") ?? false) {
      bentoStyle.labels = .english
    }
  }

  private var rowEnergy: [Float] = []
  private var sliceTask: Task<Void, Never>?
  private var loadTask: Task<Void, Never>?
  private var bentoTask: Task<Void, Never>?
  private var bentoLoadTask: Task<Void, Never>?
  private var isSuppressingBentoRebuild = false

  var sliceConfiguration: SliceConfiguration {
    SliceConfiguration(aspect: aspect, searchBand: searchBand, framing: framingEnabled ? framing : nil)
  }

  /// 当前张数可选的拼图版式。
  var availableLayouts: [BentoLayoutKind] {
    BentoLayoutKind.kinds(forImageCount: bentoImages.count)
  }

  // ============================================================
  // MARK: - 切片：载入与重算
  // ============================================================

  func loadSlicerImage(at url: URL) {
    mode = .slicer
    sourceURL = url
    loadFailed = false
    isAnalyzing = true
    loadTask?.cancel()
    sliceTask?.cancel()
    loadTask = Task { [weak self] in
      let loaded = await Task.detached(priority: .userInitiated) { () -> (ComposerImageBox, [Float])? in
        guard let image = ComposerImageIO.loadImage(at: url) else { return nil }
        return (ComposerImageBox(image: image), SmartImageSlicerService.rowEnergy(of: image))
      }.value
      guard let self, !Task.isCancelled else { return }
      guard let loaded else {
        self.sourceImage = nil
        self.rowEnergy = []
        self.slicePlan = nil
        self.pages = []
        self.loadFailed = true
        self.isAnalyzing = false
        return
      }
      self.sourceImage = loaded.0.image
      self.rowEnergy = loaded.1
      self.selectedPageIndex = 0
      self.rebuildSlices(debounce: 0)
    }
  }

  /// 设置改动后重算切线与页面。短防抖，拖滑杆时只算最后一帧。
  func rebuildSlices(debounce: Double = 0.12) {
    guard let image = sourceImage, !rowEnergy.isEmpty else { return }
    sliceTask?.cancel()
    isAnalyzing = true
    let configuration = sliceConfiguration
    let energy = rowEnergy
    let box = ComposerImageBox(image: image)
    sliceTask = Task { [weak self] in
      if debounce > 0 { try? await Task.sleep(nanoseconds: UInt64(debounce * 1_000_000_000)) }
      if Task.isCancelled { return }
      let result = await Task.detached(priority: .userInitiated) { () -> (SlicePlan, [ComposerImageBox]) in
        let plan = SmartImageSlicerService.plan(
          rowEnergy: energy, imageWidth: box.image.width, configuration: configuration
        )
        let rendered = SlicePageRenderer.renderPages(source: box.image, plan: plan, configuration: configuration)
        return (plan, rendered.map(ComposerImageBox.init))
      }.value
      guard let self, !Task.isCancelled else { return }
      self.slicePlan = result.0
      self.pages = result.1.map(\.image)
      self.selectedPageIndex = min(self.selectedPageIndex, max(self.pages.count - 1, 0))
      self.isAnalyzing = false
    }
  }

  // ============================================================
  // MARK: - 拼图：载入与重算
  // ============================================================

  func setBentoImages(urls: [URL]) {
    mode = .bento
    let limited = Array(urls.prefix(Self.maxBentoImages))
    bentoLoadTask?.cancel()
    isComposing = true
    bentoLoadTask = Task { [weak self] in
      let loaded = await Task.detached(priority: .userInitiated) { () -> [(URL, ComposerImageBox, CGPoint)] in
        limited.compactMap { url in
          guard let image = ComposerImageIO.loadImage(at: url) else { return nil }
          let focal = CollageSaliencyAnalyzer.attentionFocalPoint(of: image)
          return (url, ComposerImageBox(image: image), focal)
        }
      }.value
      guard let self, !Task.isCancelled else { return }
      self.bentoURLs = loaded.map(\.0)
      self.bentoImages = loaded.map(\.1.image)
      self.slotAdjustments = loaded.map { item in
        var adj = BentoSlotAdjustment.default
        adj.focalPoint = item.2
        return adj
      }
      self.selectedSlotIndex = loaded.isEmpty ? nil : 0
      self.adoptRecommendedLayout()
      self.rebuildBento(debounce: 0)
    }
  }

  func appendBentoImages(urls: [URL]) {
    mode = .bento
    let room = Self.maxBentoImages - bentoImages.count
    guard room > 0 else { return }
    let addition = Array(urls.prefix(room))
    guard !addition.isEmpty else { return }
    bentoLoadTask?.cancel()
    isComposing = true
    bentoLoadTask = Task { [weak self] in
      let loaded = await Task.detached(priority: .userInitiated) { () -> [(URL, ComposerImageBox, CGPoint)] in
        addition.compactMap { url in
          guard let image = ComposerImageIO.loadImage(at: url) else { return nil }
          let focal = CollageSaliencyAnalyzer.attentionFocalPoint(of: image)
          return (url, ComposerImageBox(image: image), focal)
        }
      }.value
      guard let self, !Task.isCancelled else { return }
      let appendedRoom = Self.maxBentoImages - self.bentoImages.count
      guard appendedRoom > 0 else {
        self.isComposing = false
        return
      }
      let sliced = Array(loaded.prefix(appendedRoom))
      self.bentoURLs.append(contentsOf: sliced.map(\.0))
      self.bentoImages.append(contentsOf: sliced.map(\.1.image))
      self.slotAdjustments.append(contentsOf: sliced.map { item in
        var adj = BentoSlotAdjustment.default
        adj.focalPoint = item.2
        return adj
      })
      if self.selectedSlotIndex == nil, !self.bentoImages.isEmpty {
        self.selectedSlotIndex = 0
      }
      self.adoptRecommendedLayout()
      self.rebuildBento(debounce: 0)
    }
  }

  func moveBentoImage(at index: Int, by offset: Int) {
    let target = index + offset
    guard bentoImages.indices.contains(index), bentoImages.indices.contains(target) else { return }
    bentoImages.swapAt(index, target)
    if bentoURLs.indices.contains(index), bentoURLs.indices.contains(target) {
      bentoURLs.swapAt(index, target)
    }
    if slotAdjustments.indices.contains(index), slotAdjustments.indices.contains(target) {
      slotAdjustments.swapAt(index, target)
    }
    if selectedSlotIndex == index {
      selectedSlotIndex = target
    } else if selectedSlotIndex == target {
      selectedSlotIndex = index
    }
    rebuildBento(debounce: 0)
  }

  /// 将第 `sourceIndex` 张图移动到 `destinationIndex`（拖拽排序）。
  func reorderBentoImage(from sourceIndex: Int, to destinationIndex: Int) {
    guard sourceIndex != destinationIndex,
          bentoImages.indices.contains(sourceIndex),
          bentoImages.indices.contains(destinationIndex)
    else { return }
    let image = bentoImages.remove(at: sourceIndex)
    bentoImages.insert(image, at: destinationIndex)
    if bentoURLs.indices.contains(sourceIndex), destinationIndex <= bentoURLs.count {
      let url = bentoURLs.remove(at: sourceIndex)
      bentoURLs.insert(url, at: destinationIndex)
    }
    if slotAdjustments.indices.contains(sourceIndex), destinationIndex <= slotAdjustments.count {
      let adj = slotAdjustments.remove(at: sourceIndex)
      slotAdjustments.insert(adj, at: destinationIndex)
    }
    if selectedSlotIndex == sourceIndex {
      selectedSlotIndex = destinationIndex
    }
    rebuildBento(debounce: 0)
  }

  func removeBentoImage(at index: Int) {
    guard bentoImages.indices.contains(index) else { return }
    bentoImages.remove(at: index)
    if bentoURLs.indices.contains(index) {
      bentoURLs.remove(at: index)
    }
    if slotAdjustments.indices.contains(index) {
      slotAdjustments.remove(at: index)
    }
    if let selected = selectedSlotIndex {
      if selected == index {
        selectedSlotIndex = bentoImages.isEmpty ? nil : min(index, bentoImages.count - 1)
      } else if selected > index {
        selectedSlotIndex = selected - 1
      }
    }
    adoptRecommendedLayout()
    rebuildBento(debounce: 0)
  }

  func clearBentoImages() {
    bentoLoadTask?.cancel()
    bentoTask?.cancel()
    bentoImages = []
    bentoURLs = []
    slotAdjustments = []
    selectedSlotIndex = nil
    bentoLayoutPlan = nil
    bentoPreview = nil
    isComposing = false
  }

  func updateSlotAdjustment(at index: Int, debounce: Double = 0.08, _ mutate: (inout BentoSlotAdjustment) -> Void) {
    guard bentoImages.indices.contains(index) else { return }
    while slotAdjustments.count < bentoImages.count {
      slotAdjustments.append(.default)
    }
    mutate(&slotAdjustments[index])
    rebuildBento(debounce: debounce)
  }

  func resetSlotAdjustment(at index: Int) {
    guard slotAdjustments.indices.contains(index) else { return }
    let preservedFocal = slotAdjustments[index].focalPoint
    var reset = BentoSlotAdjustment.default
    reset.focalPoint = preservedFocal
    slotAdjustments[index] = reset
    rebuildBento(debounce: 0)
  }

  func updateDividerRatio(
    target: BentoDividerHandle.RatioTarget,
    ratio: CGFloat,
    range: ClosedRange<CGFloat>,
    debounce: Double = 0.02
  ) {
    let clamped = min(max(ratio, range.lowerBound), range.upperBound)
    isSuppressingBentoRebuild = true
    switch target {
    case .primary: bentoStyle.customPrimaryRatio = clamped
    case .secondary: bentoStyle.customSecondaryRatio = clamped
    }
    isSuppressingBentoRebuild = false
    rebuildBento(debounce: debounce)
  }

  /// 前后对比里交换两张图的先后。
  func swapFirstTwoBentoImages() {
    moveBentoImage(at: 0, by: 1)
  }

  /// 张数变化后，若当前版式不再适用，换成推荐版式。
  private func adoptRecommendedLayout() {
    guard !bentoImages.isEmpty else { return }
    if !layoutKind.supportedCounts.contains(bentoImages.count) {
      layoutKind = BentoLayoutKind.recommended(forImageCount: bentoImages.count)
    }
  }

  func rebuildBento(debounce: Double = 0.12) {
    let images = bentoImages
    guard layoutKind.supportedCounts.contains(images.count) else {
      bentoLayoutPlan = nil
      bentoPreview = nil
      isComposing = false
      return
    }
    while slotAdjustments.count < images.count {
      slotAdjustments.append(.default)
    }
    bentoTask?.cancel()
    isComposing = true
    let kind = layoutKind
    let style = bentoStyle
    let adjustments = slotAdjustments
    let boxes = images.map(ComposerImageBox.init)
    bentoTask = Task { [weak self] in
      if debounce > 0 { try? await Task.sleep(nanoseconds: UInt64(debounce * 1_000_000_000)) }
      if Task.isCancelled { return }
      let result = await Task.detached(priority: .userInitiated) { () -> (BentoLayoutPlan, ComposerImageBox)? in
        let cgImages = boxes.map(\.image)
        let sizes = cgImages.map { CGSize(width: $0.width, height: $0.height) }
        guard let plan = BentoComposerEngine.layout(kind: kind, imageSizes: sizes, style: style, adjustments: adjustments),
              let rendered = BentoComposerEngine.render(plan: plan, images: cgImages, style: style, adjustments: adjustments) else {
          return nil
        }
        return (plan, ComposerImageBox(image: rendered))
      }.value
      guard let self, !Task.isCancelled else { return }
      self.bentoLayoutPlan = result?.0
      self.bentoPreview = result?.1.image
      self.isComposing = false
    }
  }

  func cancelAllTasks() {
    loadTask?.cancel()
    sliceTask?.cancel()
    bentoTask?.cancel()
    bentoLoadTask?.cancel()
  }
}
