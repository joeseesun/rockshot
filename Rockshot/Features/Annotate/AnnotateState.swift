//
//  AnnotateState.swift
//  Rockshot
//
//  Central state management for annotation window
//
//  [INPUT]: 依赖 AnnotationItem 模型、AnnotateTextFont 字体目录、AnnotateRenderSnapshot 与各 Annotate 服务
//  [OUTPUT]: 提供 AnnotateState（标注编辑器唯一状态源）与 AnnotateTextLayout（文字排版与字号上下限）
//  [POS]: 画布、检查器、导出都读写它。文字拖角缩放经 scaleTextAnnotation 提交，
//         与画布预览共用 AnnotationItem.applyingTextScale；字体切换经 setTextFont，一步撤销
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import CoreImage
import ImageIO
import RockshotMeasureCore
import SwiftUI

/// Stacking-order commands for selected canvas layers (Arrange).
nonisolated enum AnnotationArrangeAction: CaseIterable, Sendable {
  case bringToFront
  case bringForward
  case sendBackward
  case sendToBack
}

/// Central state for annotation window
@MainActor
final class AnnotateState: ObservableObject {
  struct AnnotationSnapshot {
    var annotations: [AnnotationItem]
    var embeddedImageAssets: [UUID: NSImage]
    var embeddedImageSourceData: [UUID: Data]
    var embeddedImageSnapshotCacheData: [UUID: Data]
    var autoSizingTextAnnotationIDs: Set<UUID>
    var freeCombineBoundsByAnnotationID: [UUID: CGRect]
    var combineStitchGrid: CombineStitchGrid?
    var combineOverlayIDs: Set<UUID>
    var selectedAnnotationIds: Set<UUID>
  }

  private struct AnnotationCloneResult {
    var annotations: [AnnotationItem] = []
    var embeddedImageAssets: [UUID: NSImage] = [:]
    var embeddedImageData: [UUID: Data] = [:]
    var autoSizingTextAnnotationIDs: Set<UUID> = []
    /// Clones of combine overlays, which stay overlays instead of joining the stitch.
    var combineOverlayIDs: Set<UUID> = []
  }

  private struct AnnotationClipboardPayload {
    let items: [PersistedAnnotationItem]
    let embeddedImageData: [UUID: Data]

    init(items: [AnnotationItem], embeddedImageData: [UUID: Data]) {
      self.items = items.map(PersistedAnnotationItem.init)
      self.embeddedImageData = embeddedImageData
    }

    var annotationItems: [AnnotationItem] {
      items.compactMap(\.annotationItem)
    }
  }

  /// Snapshot of every piece of state mutated by an image transform (90°
  /// rotation, cut-out strip operations). Used as a dedicated undo entry so
  /// these transforms never disturb the annotation-only undo path.
  private struct ImageTransformSnapshot {
    var sourceImage: NSImage?
    var cutoutImage: NSImage?
    var isCutoutApplied: Bool
    var embeddedImageAssets: [UUID: NSImage]
    var embeddedImageSourceData: [UUID: Data]
    var embeddedImageSnapshotCacheData: [UUID: Data]
    var annotations: [AnnotationItem]
    var cropRect: CGRect?
    var originalCropRect: CGRect?
    var cropAspectRatio: CropAspectRatio
    var isCropPortraitOrientation: Bool
    var didCutoutAutoApplyCrop: Bool
    var cutoutAutoAppliedCropRect: CGRect?
    var cropBaselineFootprints: [UUID: CGRect]
  }

  private enum UndoEntry {
    case annotations(AnnotationSnapshot)
    case imageTransform(ImageTransformSnapshot)
    /// Image adjustments before the change (see AnnotateState+ImageAdjustments.swift).
    case imageAdjustments(ImageAdjustments)
  }

  private struct TextEditingUndoTransaction {
    let annotationId: UUID
    let snapshotBeforeEdit: AnnotationSnapshot
    let originalText: String
    var didRecordUndo: Bool = false
  }

  private struct CropInteractionContext {
    let selectedTool: AnnotationToolType
    let selectedAnnotationIds: Set<UUID>
    let cropRect: CGRect?
    let didCutoutAutoApplyCrop: Bool
    let cutoutAutoAppliedCropRect: CGRect?
  }

  private struct SharedAnnotationParameterDefaults: Codable {
    var strokeWidth: CGFloat?
    var counterSize: CGFloat?
    var blurIntensity: CGFloat?
    var cornerRadius: CGFloat?
    var fontSize: CGFloat?
    var textIsBold: Bool?
    var textHasOutline: Bool?
    var watermarkText: String?
    var watermarkOpacity: CGFloat?
    var watermarkRotationDegrees: CGFloat?
    var spotlightCornerRadius: CGFloat?
    var arrowStyle: String?
    var arrowType: String?
    var arrowOutline: Bool?
    var arrowBendDirection: String?
    var arrowStartHead: String?
    var arrowEndHead: String?
    var lineStyle: String?
  }

  private struct PersistedAnnotationProperties: Codable {
    var strokeColor: RGBAColor
    var fillColor: RGBAColor
    var strokeWidth: CGFloat
    var cornerRadius: CGFloat
    var fontSize: CGFloat
    var fontName: String
    var isBold: Bool?
    var hasTextOutline: Bool?
    var opacity: CGFloat
    var rotationDegrees: CGFloat
    var watermarkStyle: String
    var textPresentation: String?
    var spotlightOpacity: CGFloat?
    var lineStyle: String?

    init?(_ properties: AnnotationProperties) {
      guard let strokeColor = RGBAColor(color: properties.strokeColor),
            let fillColor = RGBAColor(color: properties.fillColor) else {
        return nil
      }

      self.strokeColor = strokeColor
      self.fillColor = fillColor
      self.strokeWidth = properties.strokeWidth
      self.cornerRadius = properties.cornerRadius
      self.fontSize = properties.fontSize
      self.fontName = properties.fontName
      self.isBold = properties.isBold
      self.hasTextOutline = properties.hasTextOutline
      self.opacity = properties.opacity
      self.rotationDegrees = properties.rotationDegrees
      self.watermarkStyle = properties.watermarkStyle.rawValue
      self.textPresentation = properties.textPresentation.rawValue
      self.spotlightOpacity = properties.spotlightOpacity
      self.lineStyle = properties.lineStyle.rawValue
    }

    var annotationProperties: AnnotationProperties {
      AnnotationProperties(
        strokeColor: strokeColor.color,
        fillColor: fillColor.color,
        strokeWidth: strokeWidth,
        lineStyle: lineStyle.flatMap(LineDashStyle.init(rawValue:)) ?? .solid,
        cornerRadius: cornerRadius,
        fontSize: fontSize,
        fontName: fontName,
        isBold: isBold ?? false,
        hasTextOutline: hasTextOutline ?? false,
        opacity: opacity,
        rotationDegrees: rotationDegrees,
        watermarkStyle: WatermarkStyle(rawValue: watermarkStyle) ?? .single,
        spotlightOpacity: spotlightOpacity ?? 0.5,
        textPresentation: textPresentation.flatMap { TextPresentation(rawValue: $0) } ?? .plain
      )
    }
  }

  private static let importedImageMaxCoverage: CGFloat = 0.7
  private static let importedImageCascadeStep: CGFloat = 24
  private static let importedImageCountWarningThreshold: Int = 8
  private static let importedImagePixelBudgetWarningThreshold: Int64 = 40_000_000
  private static let canvasPresetLimit: Int = 20
  static let annotationDuplicationOffset = CGSize(width: 10, height: -10)
  private let canvasPresetStore: AnnotateCanvasPresetStore
  let defaults: UserDefaults
  var backdropMemoryDefaults: UserDefaults { defaults }
  private let appliesDefaultCanvasPresetOnNewImages: Bool
  private var suppressCanvasEffectChangeTracking = false

  // MARK: - Source Image

  @Published var sourceImage: NSImage? {
    didSet {
      invalidateImageAnalysisProfiles()
      imageAdjustmentBaseDidChange()
    }
  }
  @Published var sourceURL: URL?

  /// Base image as loaded/restored. Rotate, cut out and combine reorder replace
  /// `sourceImage` with a new instance, so an identity mismatch means the session
  /// must persist the transformed pixels instead of the originally loaded bytes.
  private var loadedSourceImage: NSImage?
  private var transformedSourceImageDataCache: (image: NSImage, data: Data)?

  var isSourceImageTransformed: Bool {
    sourceImage != nil && sourceImage !== loadedSourceImage
  }

  /// PNG bytes of the current (transformed) source image for session persistence.
  /// Cached per image instance so repeated save/copy snapshots don't re-encode.
  func transformedSourceImageData() -> Data? {
    guard let sourceImage else { return nil }
    if let cache = transformedSourceImageDataCache, cache.image === sourceImage {
      return cache.data
    }
    guard let data = AnnotateExporter.imageData(from: sourceImage, for: "png") else { return nil }
    transformedSourceImageDataCache = (sourceImage, data)
    return data
  }

  @Published private(set) var cutoutImage: NSImage? {
    didSet {
      invalidateImageAnalysisProfiles()
      imageAdjustmentBaseDidChange()
    }
  }
  @Published private(set) var isCutoutApplied: Bool = false {
    didSet {
      invalidateImageAnalysisProfiles()
      imageAdjustmentBaseDidChange()
    }
  }

  // MARK: Image Adjustments (managed by AnnotateState+ImageAdjustments.swift)
  /// Tone sliders + filter preset; identity = original pixels.
  @Published var imageAdjustments: ImageAdjustments = .identity
  /// Latest rendered adjusted image and what it was rendered from.
  @Published var adjustedSourceRender: AnnotateAdjustedImageRender?
  /// Preset thumbnails for the sidebar, rendered from the current base image.
  @Published var imageFilterPresetThumbnails: [ImageFilterPreset: NSImage] = [:]
  var imageFilterPresetThumbnailsBase: NSImage?
  var imageAdjustmentRenderTask: Task<Void, Never>?
  var imageAdjustmentRenderGeneration = 0
  /// Value at the start of a slider drag; the drag commits one undo step on release.
  var imageAdjustmentGestureStart: ImageAdjustments?
  /// Live slider value during a drag. Not published: the slider shows its own value and the
  /// canvas follows `adjustedSourceRender`, so a drag doesn't re-render every observer per tick.
  var imageAdjustmentGestureValue: ImageAdjustments?
  /// Coalescing low-resolution render loop that runs while a slider drags.
  var imageAdjustmentPreviewTask: Task<Void, Never>?
  /// Downscaled copy of the base reused by every drag preview.
  var imageAdjustmentPreviewBase: AnnotateAdjustmentPreviewBase?
  @Published private(set) var isCutoutProcessing: Bool = false
  @Published var cutoutErrorMessage: String?
  private var activeCutoutOperationID: UUID?
  @Published private(set) var isSensitiveRedactionScanning: Bool = false
  private var activeSensitiveRedactionOperationID: UUID?
  private var sensitiveRedactionToast: AppToastHandle?
  @Published private(set) var isOCRProcessing: Bool = false
  private var activeOCROperationID: UUID?
  private var ocrToast: AppToastHandle?

  // MARK: Auto Translate (see AnnotateState+AutoTranslate.swift)
  @Published var autoTranslatePhase: AnnotateAutoTranslatePhase = .idle
  /// Overlay blocks while a run is in flight (not annotations until committed).
  @Published var autoTranslateBlocks: [AnnotateAutoTranslateOverlayBlock] = []
  /// Result or error pill under the canvas.
  @Published var autoTranslateNotice: AnnotateAutoTranslateNotice?
  /// Batch for the hidden `.translationTask` host (Apple Translation).
  @Published var appleTranslationRequest: AnnotateAppleTranslationRequest?
  /// Holding ⌥ hides translations to show the text under them.
  @Published var isPeekingOriginalTranslations: Bool = false
  /// Whether `.translation` items are drawn into saved/copied/shared images.
  @Published var includesTranslationsInExport: Bool = true
  /// Translation whose editor popover is open (double-click or the edit button).
  @Published var translationEditorID: UUID?
  /// Translate Area: the canvas is waiting for a drag that picks the area.
  @Published var isTranslateAreaSelecting: Bool = false
  /// Live marquee while dragging a Translate Area (annotate space).
  @Published var translateAreaDraft: CGRect?
  /// Area of the run in flight (nil = whole image); the overlay focuses it.
  @Published var autoTranslateRegion: CGRect?
  let autoTranslateRuntime = AnnotateAutoTranslateRuntime()

  // MARK: In-Place Magic Text Surgery (see AnnotateState+InPlaceText.swift)
  @Published var isInPlaceTextSelecting: Bool = false
  @Published var inPlaceTextDraftRect: CGRect?
  @Published var isInPlaceTextProcessing: Bool = false
  var lastContextMenuImagePoint: CGPoint?
  let inPlaceTextRuntime = AnnotateInPlaceTextRuntime()
  // MARK: Chat Avatar & Nickname Redaction (see AnnotateState+ChatRedaction.swift)
  @Published var isChatRedactionScanning: Bool = false
  let chatRedactionRuntime = AnnotateChatRedactionRuntime()
  /// AI prompt ("Ask") for this window. Views observe it directly.
  lazy var agent = AnnotateAgentController(state: self)
  /// Off where the canvas styling (background, padding, shadow, corners) has no preview,
  /// i.e. Capture Markup: the AI prompt may only change annotations there.
  var allowsAgentCanvasChanges = true

  /// QuickAccess item ID if opened from quick access card (nil for drag-drop workflow)
  private(set) var quickAccessItemId: UUID?

  /// Cloud URL if file was already uploaded (passed from QuickAccessItem)
  @Published var cloudURL: URL?
  /// Cloud object key for overwrite re-uploads
  @Published var cloudKey: String?
  /// True when image has changed since last cloud upload (synced from QuickAccessItem)
  @Published var isCloudStale: Bool = false

  /// Whether an image is loaded
  var hasImage: Bool { sourceImage != nil }

  /// Image currently used by preview/export. Cutout is non-destructive and overlays the original
  /// source image; image adjustments are applied on top of that (see `adjustmentBaseImage`).
  var effectiveSourceImage: NSImage? {
    let base = adjustmentBaseImage
    return currentAdjustedImage(for: base) ?? base
  }

  /// Source image with the background cutout applied, before image adjustments.
  var adjustmentBaseImage: NSImage? {
    if isCutoutApplied {
      return cutoutImage ?? sourceImage
    }
    return sourceImage
  }

  var canExtractText: Bool {
    !isOCRProcessing && editorMode == .annotate && !isCombineMode && effectiveSourceImage != nil
  }

  var canUseBackgroundCutout: Bool {
    if #available(macOS 14.0, *) {
      return true
    }
    return false
  }

  var isBackgroundCutoutAutoCropEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.backgroundCutoutAutoCropEnabled) as? Bool ?? true
  }

  private var isQuickPropertiesSyncEnabled: Bool {
    AnnotateQuickPropertiesSyncPreference.isEnabled(userDefaults: defaults)
  }

  // MARK: - Tool State

  /// 鼠标在画布上按下期间为 true。浮动检查器据此让位，不遮挡正在画的内容。
  @Published var isCanvasPointerActive = false

  @Published var selectedTool: AnnotationToolType = .selection {
    didSet {
      if selectedTool != oldValue {
        flushPendingWheelTransaction()
      }
      // If user leaves crop by switching tool, restore sidebar if crop had auto-collapsed it.
      if oldValue == .crop, selectedTool != .crop {
        restoreSidebarAfterCropInteractionIfNeeded()
      }
      // Leaving cut-out by switching tool discards the preview and the restore context.
      if oldValue == .cutOut, selectedTool != .cutOut {
        cutOutPreviewStrip = nil
        isCutOutActive = false
        cutOutInteractionContext = nil
        restoreSidebarAfterCropInteractionIfNeeded()
      }
      // Text snapping needs the line profile ready before the first drag.
      if selectedTool == .highlighter {
        prepareTextLineProfileIfNeeded()
      }
      // Measuring reads source pixels; the raster is large, so it lives only while measuring.
      if selectedTool == .measure {
        prepareMeasureMapperIfNeeded()
      } else if oldValue == .measure {
        releaseMeasureMapper()
      }
      syncActiveToolProperties()
    }
  }
  var onToolActivated: ((AnnotationToolType) -> Void)?
  /// Fired when the user double-clicks inside the canvas while in Selection mode
  /// (and not on a text/translation annotation or resize handle). Used by Capture Markup
  /// for Snipaste-style double-click copy & close.
  var onSelectionCanvasDoubleClick: (() -> Void)?
  @Published var strokeWidth: CGFloat = 3
  @Published var strokeColor: Color = .red
  @Published var fillColor: Color = .clear
  @Published var rectangleCornerRadius: CGFloat = 0
  @Published var blurType: BlurType = .pixelated {
    didSet {
      guard blurType != oldValue else { return }
      defaults.set(blurType.rawValue, forKey: PreferencesKeys.annotateLastBlurType)
    }
  }
  @Published var arrowStyle: ArrowStyle = .straight
  @Published var arrowType: ArrowType = .tapered
  @Published var arrowOutline: Bool = true
  @Published var arrowBendDirection: ArrowBendDirection = .primary
  @Published var arrowStartHead: ArrowEndpointStyle = .none
  @Published var arrowEndHead: ArrowEndpointStyle = .arrow
  @Published var watermarkText: String = "Rockshot"
  @Published var spotlightOpacity: CGFloat = 0.5
  /// ID of the `.embeddedImage` annotation currently in non-destructive single-image crop mode.
  @Published var croppingEmbeddedImageID: UUID?
  @Published var wheelHud: AnnotateWheelHudState?
  @Published private var annotationToolProperties: [AnnotationToolType: AnnotationProperties] = [:]
  var pendingWheelUndoTransaction: PendingWheelUndoTransaction?
  var wheelHudDismissTask: Task<Void, Never>?
  var wheelTransactionFlushTask: Task<Void, Never>?
  private var isQuickPropertiesGestureEditing = false
  private var quickPropertiesGestureUndoSnapshot: AnnotationSnapshot?
  // Sidebar property slider drags (e.g. text font size) coalesce undo into one
  // checkpoint per gesture instead of one snapshot per tick (see issue #335).
  private var isPropertySliderGestureEditing = false
  private var propertySliderGestureUndoSnapshot: AnnotationSnapshot?
  private var sharedAnnotationColor: Color?
  private var sharedAnnotationParameterDefaults = SharedAnnotationParameterDefaults()
  /// New text starts as a natural-width line. Resizing it switches that item
  /// to a fixed width so deliberate wrapping is never overwritten while typing.
  private var autoSizingTextAnnotationIDs: Set<UUID> = []
  private var annotationClipboardPayload: AnnotationClipboardPayload?
  private var annotationPasteCount = 0
  /// Most recent pointer location over the canvas, in image coordinates. This
  /// is intentionally not published: mouse movement should not invalidate the
  /// SwiftUI annotation surface.
  var canvasMouseLocation: CGPoint?

  // MARK: - Editor Mode

  /// Editor mode determines whether user is annotating or applying mockup transforms
  nonisolated enum EditorMode: String, CaseIterable, Sendable {
    case annotate  // Normal annotation editing (flat image)
    case mockup    // 3D perspective transforms with controls
    case preview   // Preview combined result (hides all editing UI)
  }

  enum QuickPropertiesMode: Equatable {
    case hidden
    case toolDefaults
    case selectedItem
  }

  enum DragToAppPreparationState: Equatable {
    case unavailable
    case preparing
    case ready

    var isInteractive: Bool {
      self == .ready
    }
  }

  @Published var editorMode: EditorMode = .annotate

  // MARK: - UI State

  @Published var showSidebar: Bool = false
  @Published var zoomLevel: CGFloat = 1.0 {
    didSet {
      if zoomLevel != oldValue { refreshZoomDisplay() }
    }
  }
  @Published var isPinned: Bool = false
  @Published private(set) var dragToAppPreparationState: DragToAppPreparationState

  // MARK: - Combine Images

  static let combineBaseLayerID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

  @Published private(set) var isCombineMode = false
  /// Always `.freeCanvas` once active; `.autoStitch` only survives briefly while an older
  /// saved session is migrated (see `migrateAutoStitchToFreeLayers`).
  @Published private(set) var combineMode: CombineImagesMode = .freeCanvas
  @Published private(set) var combineDirection: CombineImagesDirection = .smart
  @Published private(set) var combineResolvedDirection: CombineImagesDirection = .horizontal
  @Published private(set) var combineGap: CGFloat = 0
  @Published private(set) var combineContentBounds: CGRect = .zero
  @Published var frozenCanvasBounds: CGRect?
  /// Canvas grown live while a layer is dragged or resized past the frozen bounds.
  /// The view keeps its fit scale from the frozen bounds and anchors the frozen area
  /// on screen, so the canvas grows around the pointer instead of rescaling under it.
  @Published var liveCanvasBounds: CGRect?
  /// Arrangement placed by dropping or dragging images on the canvas. nil means an
  /// automatic strip built from `combineDirection`; the arrangement buttons reset to it.
  @Published private(set) var combineStitchGrid: CombineStitchGrid?
  /// Embedded images floating above the stitched result (dropped onto an image's centre).
  /// Auto Stitch never moves or resizes them.
  @Published private(set) var combineOverlayIDs: Set<UUID> = []
  /// Where the image being dropped or dragged will land, drawn by the canvas.
  @Published private(set) var combineDropPreview: CombineDropPreview?
  let combineSnapTolerance: CGFloat = 14

  /// True when this editor session was opened manually (empty window / Combine picker).
  /// Its sourceURL points at a user-picked file, not a Rockshot capture, so combine saves
  /// must never silently overwrite it. Set once at window init; not an image property.
  var isManualImportSession = false

  var freeCombineBoundsByAnnotationID: [UUID: CGRect] = [:]

  var effectiveContentBounds: CGRect {
    guard isCombineMode else { return sourceImageBounds }
    return liveCanvasBounds ?? frozenCanvasBounds ?? combineContentBounds
  }

  /// Bounds the canvas view fits to the viewport. Stays fixed during a gesture even
  /// when `liveCanvasBounds` grows, so the pointer keeps its canvas position.
  var canvasFitBounds: CGRect {
    guard isCombineMode else { return frozenCanvasBounds ?? appliedCanvasRect ?? sourceImageBounds }
    return frozenCanvasBounds ?? combineContentBounds
  }

  // MARK: - Auto-expanding canvas (#492)

  /// Settings → Annotate → "Expand canvas automatically". Followed live from defaults.
  @Published private(set) var isCanvasAutoExpandEnabled: Bool = true
  /// Off for Capture Markup, whose canvas is the selected screen area.
  var allowsCanvasAutoExpand = true
  /// Each annotation's canvas footprint when a crop was last applied. An item still at
  /// that footprint was cut by the crop and never grows the canvas; once the user moves,
  /// resizes or restyles it, it counts again. Undo needs no extra state: restoring an
  /// item to its crop-time geometry makes it stop counting.
  private(set) var cropBaselineFootprints: [UUID: CGRect] = [:]
  private var canvasAutoExpandDefaultsCancellable: AnyCancellable?

  /// Annotations grow the canvas past the image (or applied crop) instead of being clamped.
  var autoExpandsCanvas: Bool {
    isCanvasAutoExpandEnabled && allowsCanvasAutoExpand && !isCombineMode && hasImage
  }

  /// The user's own canvas: the applied crop, or the whole image.
  var baseCanvasRect: CGRect {
    cropRect?.standardized ?? sourceImageBounds
  }

  /// Canvas grown past `baseCanvasRect` to fit every annotation that sticks out, or nil
  /// when nothing does. Derived from annotations, so it shrinks back when they move in.
  var autoExpandedCanvasRect: CGRect? {
    grownCanvasRect(from: baseCanvasRect)
  }

  /// `base` grown to fit every annotation footprint that counts, or nil when none sticks out.
  private func grownCanvasRect(from base: CGRect) -> CGRect? {
    guard autoExpandsCanvas, !isCropActive else { return nil }
    let grown = annotations.reduce(base) { result, item in
      guard let footprint = Self.canvasFootprint(of: item),
            cropBaselineFootprints[item.id] != footprint else { return result }
      return result.union(footprint)
    }
    return grown == base ? nil : grown
  }

  /// Canvas shown and exported outside combine mode when it is not the plain image:
  /// the live gesture canvas, the auto-expanded canvas, the auto-balanced canvas, or
  /// the applied crop. A balanced canvas still grows to fit annotations that stick out.
  var appliedCanvasRect: CGRect? {
    if !isCombineMode, let liveCanvasBounds { return liveCanvasBounds }
    if let balanced = autoBalanceLayout?.canvasRect {
      return grownCanvasRect(from: balanced) ?? balanced
    }
    return autoExpandedCanvasRect ?? cropRect?.standardized
  }

  // MARK: - Auto-balance

  /// Memo for the pixel analysis behind `autoBalanceLayout`. Keyed by the analysed image
  /// instance and region, so slider drags (inset) only redo the cheap layout step.
  private var contentAnalysisMemo: (image: NSImage, region: CGRect, analysis: AnnotateContentBalancer.ContentAnalysis?)?

  /// 缓存已裁剪预览切片：避免在 macOS 26/27 SwiftUI 中把超大原图通过 offset + 双重裁剪堆叠渲染导致画面变白或被 Metal 剔除。
  private var croppedPreviewMemo: (source: NSImage, intersection: CGRect, cropped: NSImage)?

  /// 从 `sourceImage` 按底部原点点坐标 `intersection` 切出精确预览子图（零拷贝 CGImage 切片 + 单槽缓存）。
  func croppedPreviewImage(for intersection: CGRect, from sourceImage: NSImage) -> NSImage? {
    let rect = intersection.standardized
    guard rect.width >= 1, rect.height >= 1 else { return nil }
    if let memo = croppedPreviewMemo, memo.source === sourceImage, memo.intersection == rect {
      return memo.cropped
    }
    guard let cgImage = AnnotateExporter.bestCGImage(from: sourceImage) else { return nil }
    let imgBounds = sourceImageBounds
    guard imgBounds.width > 0, imgBounds.height > 0 else { return nil }
    let scaleX = CGFloat(cgImage.width) / imgBounds.width
    let scaleY = CGFloat(cgImage.height) / imgBounds.height
    let fullPixels = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
    let pixelRect = CGRect(
      x: (rect.minX * scaleX).rounded(),
      y: ((imgBounds.height - rect.maxY) * scaleY).rounded(),
      width: (rect.width * scaleX).rounded(),
      height: (rect.height * scaleY).rounded()
    ).intersection(fullPixels)
    guard pixelRect.width >= 1, pixelRect.height >= 1,
          let slicedCG = cgImage.cropping(to: pixelRect) else { return nil }
    let sliced = NSImage(cgImage: slicedCG, size: rect.size)
    croppedPreviewMemo = (sourceImage, rect, sliced)
    return sliced
  }

  /// Canvas extended with the screenshot's own edge color: balanced margins (auto-balance)
  /// plus `inset`. Nil when both are off or there is no backdrop. Edges that are not one
  /// solid color skip balancing but still take the inset, filled with the commonest edge color.
  var autoBalanceLayout: AnnotateBalanceLayout? {
    let currentInset = effectiveInset
    guard autoBalance || currentInset > 0,
          backgroundStyle != .none, !isCombineMode, !isCropActive,
          let image = effectiveSourceImage else { return nil }
    let region = baseCanvasRect
    let analysis: AnnotateContentBalancer.ContentAnalysis?
    if let memo = contentAnalysisMemo, memo.image === image, memo.region == region {
      analysis = memo.analysis
    } else {
      analysis = AnnotateExporter.bestCGImage(from: image).flatMap {
        AnnotateContentBalancer.analyze(image: $0, region: region, imagePointSize: image.size)
      }
      contentAnalysisMemo = (image, region, analysis)
    }
    return analysis.flatMap {
      AnnotateContentBalancer.layout(for: $0, balances: autoBalance, inset: currentInset)
    }
  }

  /// Color filling canvas areas outside the screenshot pixels while auto-balance is active.
  var canvasFillColor: RGBAColor? {
    guard let layout = autoBalanceLayout else { return nil }
    return insetColor ?? layout.fill
  }

  /// Concentric inner corner radius for the screenshot when Inset expands non-solid edges.
  var innerScreenshotCornerRadius: CGFloat {
    guard let layout = autoBalanceLayout else { return 0 }
    return AnnotateContentBalancer.innerCornerRadius(
      outerCornerRadius: effectiveCornerRadius,
      inset: effectiveInset,
      hasSolidEdges: layout.hasSolidEdges,
      imageSize: baseCanvasRect.size
    )
  }

  /// Ids of annotations the last crop cut and nobody touched since.
  private var cropPinnedAnnotationIDs: Set<UUID> {
    Set(annotations.compactMap { item in
      guard let baseline = cropBaselineFootprints[item.id],
            baseline == Self.canvasFootprint(of: item) else { return nil }
      return item.id
    })
  }

  /// Record the current footprints of `ids` (all annotations when nil) as crop-cut.
  private func captureCropBaseline(for ids: Set<UUID>? = nil) {
    var baseline: [UUID: CGRect] = [:]
    for item in annotations where ids?.contains(item.id) ?? true {
      if let footprint = Self.canvasFootprint(of: item) {
        baseline[item.id] = footprint
      }
    }
    cropBaselineFootprints = baseline
  }

  /// Restore a persisted baseline. nil (sessions saved before auto-expand) treats every
  /// item as crop-cut, so reopening an older session never changes its size.
  func restoreCropBaselineFootprints(_ footprints: [UUID: CGRect]?) {
    if let footprints {
      cropBaselineFootprints = footprints
    } else {
      captureCropBaseline()
    }
  }

  private func observeCanvasAutoExpandPreference() {
    isCanvasAutoExpandEnabled =
      defaults.object(forKey: PreferencesKeys.annotateAutoExpandCanvasEnabled) as? Bool ?? true
    canvasAutoExpandDefaultsCancellable = NotificationCenter.default
      .publisher(for: UserDefaults.didChangeNotification, object: defaults)
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        guard let self else { return }
        let enabled =
          self.defaults.object(forKey: PreferencesKeys.annotateAutoExpandCanvasEnabled) as? Bool ?? true
        if self.isCanvasAutoExpandEnabled != enabled {
          self.isCanvasAutoExpandEnabled = enabled
        }
      }
  }

  /// Footprint a layer adds to the combine canvas: images by their frame, markup by
  /// what it visibly draws (stroke, arrowhead, callout tail, measure label), so the
  /// canvas never clips a layer moved to its edge. Hit-test padding is left out.
  static func canvasFootprint(of annotation: AnnotationItem) -> CGRect? {
    var rect: CGRect
    let strokeWidth = max(0, annotation.properties.strokeWidth)
    switch annotation.type {
    case .embeddedImage:
      rect = annotation.bounds
    case .highlight:
      rect = annotation.selectionDecorationBounds
    case .rectangle, .oval, .line, .path, .measurement, .magnifier:
      rect = annotation.resizeBounds.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
    case .arrow:
      // Matches the arrowhead width used by AnnotationItem.containsPoint.
      let headHalfWidth = (3.2 + strokeWidth * 2.0) * 1.2 / 2
      let pad = max(strokeWidth / 2, headHalfWidth)
      rect = annotation.resizeBounds.insetBy(dx: -pad, dy: -pad)
    case .text:
      rect = annotation.resizeBounds
      if annotation.properties.textPresentation == .callout,
         let tailTarget = annotation.properties.calloutTailTarget {
        rect = rect.union(
          TextBubbleGeometry.tailPath(
            in: annotation.bounds,
            to: tailTarget,
            fontSize: annotation.properties.fontSize
          ).boundingBoxOfPath
        )
      }
    default:
      rect = annotation.resizeBounds
    }
    if let label = AnnotateMeasureRenderer.labelRect(for: annotation) {
      rect = rect.union(label)
    }
    rect = rect.standardized
    guard !rect.isNull, !rect.isInfinite,
          rect.minX.isFinite, rect.minY.isFinite,
          rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
    return rect
  }

  /// Begin a gesture on a growing canvas (combine mode, or auto-expand): freeze the
  /// canvas so it does not shift under the pointer.
  func beginCanvasGesture() {
    guard isCombineMode || (autoExpandsCanvas && !isCropActive) else { return }
    // Cleared first: `appliedCanvasRect` prefers the live canvas.
    liveCanvasBounds = nil
    frozenCanvasBounds = isCombineMode ? combineContentBounds : (appliedCanvasRect ?? sourceImageBounds)
  }

  /// True while a pointer gesture may grow the canvas past its frozen bounds.
  var growsCanvasLive: Bool {
    frozenCanvasBounds != nil && (isCombineMode || autoExpandsCanvas)
  }

  /// Grow the canvas live to include `rects` (gesture-local layer footprints).
  /// Never shrinks mid-gesture; the canvas hugs its content again on release.
  func updateLiveCanvas(including rects: [CGRect]) {
    guard isCombineMode || autoExpandsCanvas, let frozen = frozenCanvasBounds else { return }
    let grown = rects.reduce(frozen) { $0.union($1) }
    let next: CGRect? = grown == frozen ? nil : grown
    if liveCanvasBounds != next {
      liveCanvasBounds = next
    }
  }

  /// End a combine-mode gesture. Content bounds are recomputed by the commit itself.
  func endCanvasGesture() {
    flushPendingWheelTransaction()
    if frozenCanvasBounds != nil { frozenCanvasBounds = nil }
    if liveCanvasBounds != nil { liveCanvasBounds = nil }
  }

  /// Stitched layer ids in reading order (row by row), base layer included.
  var combineStitchedOrder: [UUID] { currentStitchGrid().orderedIDs }

  var combineImageCount: Int { combineStitchedOrder.count }

  /// Embedded image whose position and size Auto Stitch controls (not an overlay).
  func isAutoStitchedLayer(_ annotation: AnnotationItem) -> Bool {
    guard isCombineMode, combineMode == .autoStitch,
          case .embeddedImage = annotation.type else { return false }
    return !combineOverlayIDs.contains(annotation.id)
  }

  /// Enter combine mode. Images are always free layers: they are placed once (beside
  /// an edge or where dropped) and then only move when the user moves them.
  func activateCombineMode() {
    guard hasImage else { return }
    if !isCombineMode {
      isCombineMode = true
      showSidebar = true
      selectedTool = .selection
      combineOverlayIDs = []
      combineStitchGrid = nil
      captureCurrentFreeCombineBounds()
    }
    setCombineMode(.freeCanvas)
  }

  func deactivateCombineMode() {
    guard isCombineMode else { return }
    isCombineMode = false
    combineContentBounds = sourceImageBounds
    frozenCanvasBounds = nil
    liveCanvasBounds = nil
    combineDropPreview = nil
  }

  func setCombineMode(_ mode: CombineImagesMode) {
    guard isCombineMode else { return }
    guard combineMode != mode else {
      refreshCombineLayout()
      return
    }

    if combineMode == .freeCanvas {
      captureCurrentFreeCombineBounds()
    }
    combineMode = mode
    combineDropPreview = nil
    switch mode {
    case .autoStitch:
      applyAutomaticCombineLayout()
    case .freeCanvas:
      restoreFreeCombineBounds()
    }
  }

  /// Pick an automatic strip. Replaces a hand-placed arrangement (undoable).
  func setCombineDirection(_ direction: CombineImagesDirection) {
    if combineStitchGrid != nil {
      saveState()
      combineStitchGrid = nil
      hasUnsavedChanges = true
    }
    combineDirection = direction
    if isCombineMode, combineMode == .autoStitch {
      applyAutomaticCombineLayout()
    }
  }

  func setCombineGap(_ gap: CGFloat) {
    combineGap = max(0, gap)
    if isCombineMode, combineMode == .autoStitch {
      applyAutomaticCombineLayout()
    } else if isCombineMode {
      updateCombineContentBounds()
    }
  }

  func refreshCombineLayout() {
    guard isCombineMode else { return }
    if combineMode == .autoStitch {
      applyAutomaticCombineLayout()
    } else {
      updateCombineContentBounds()
    }
  }

  // MARK: Positional drop (stitch by edge / overlay by centre)

  /// External drops pick a side of the image under the pointer (or float on it), the
  /// way users know from other screenshot editors. Once placed, images move freely.
  var supportsPositionalCombineDrop: Bool {
    hasImage && editorMode == .annotate
  }

  /// Resolve where an image dropped from outside at `point` (canvas space) goes: beside
  /// the nearest image edge, or floating on the image under the pointer.
  func resolveCombineDrop(at point: CGPoint) -> CombineDropTarget? {
    guard supportsPositionalCombineDrop else { return nil }
    return CombineDropResolver.resolve(point: point, layers: combineImageLayerRects())
  }

  /// True between an external drag entering the canvas and its drop/exit. AppKit can
  /// deliver a late `dropUpdated` after `performDrop`; without this gate that call would
  /// re-show a preview nothing clears.
  private var isExternalCombineDropActive = false

  func beginExternalCombineDrop(at point: CGPoint?) {
    guard isExternalDragInFlight else {
      endExternalCombineDrop()
      return
    }
    isExternalCombineDropActive = true
    updateCombineDropPreview(at: point)
  }

  func updateExternalCombineDrop(at point: CGPoint?) {
    guard isExternalCombineDropActive, isExternalDragInFlight else {
      endExternalCombineDrop()
      return
    }
    updateCombineDropPreview(at: point)
  }

  /// A drag session always holds a mouse button. SwiftUI can re-deliver `dropEntered`/
  /// `dropUpdated` after the drop finished (button released); without this check that
  /// late call leaves the preview frame on the canvas with nothing left to clear it.
  private var isExternalDragInFlight: Bool {
    NSEvent.pressedMouseButtons & 1 != 0
  }

  func endExternalCombineDrop() {
    isExternalCombineDropActive = false
    clearCombineDropPreview()
  }

  func updateCombineDropPreview(at point: CGPoint?) {
    let preview = point
      .flatMap { resolveCombineDrop(at: $0) }
      .flatMap { makeCombineDropPreview(for: $0) }
    if preview != combineDropPreview {
      combineDropPreview = preview
    }
  }

  func clearCombineDropPreview() {
    if combineDropPreview != nil {
      combineDropPreview = nil
    }
  }

  /// Add `image` where it was dropped: beside the target image's edge (top/left aligned,
  /// one Image Gap away) or floating on the image under the pointer. Either way it is a
  /// free layer afterwards; nothing re-arranges it later.
  /// - Returns: the new layer's annotation id, or nil when nothing was added.
  @discardableResult
  func importImage(_ image: NSImage, sourceData: Data?, at target: CombineDropTarget?) -> UUID? {
    guard hasImage, let target else {
      let countBefore = annotations.count
      importImage(image, sourceURL: nil, sourceData: sourceData)
      return annotations.count > countBefore ? annotations.last?.id : nil
    }
    let imageSize = normalizedCanvasImageSize(for: image)
    guard imageSize.width > 0, imageSize.height > 0 else { return nil }

    let layers = combineImageLayerRects()
    let bounds: CGRect
    switch target {
    case .stitch(let anchor, let edge):
      guard let anchorRect = layers.first(where: { $0.id == anchor })?.rect else { return nil }
      bounds = Self.besideBounds(
        for: imageSize,
        edge: edge,
        of: anchorRect,
        gap: combineGap,
        avoiding: layers.map(\.rect)
      )
    case .overlay(let point):
      let host = layers.last { $0.rect.contains(point) }?.rect ?? sourceImageBounds
      bounds = Self.overlayBounds(for: imageSize, centeredAt: point, within: host)
    }

    activateCombineMode()
    saveState()
    let layerID = insertEmbeddedImageLayer(image, sourceData: sourceData, bounds: bounds)
    freeCombineBoundsByAnnotationID[layerID] = bounds
    refreshCombineLayout()

    combineDropPreview = nil
    selectedAnnotationId = layerID
    editingTextAnnotationId = nil
    selectedTool = .selection
    hasUnsavedChanges = true
    updateImportWarningIfNeeded()
    return layerID
  }

  /// Capture the active combine session's layout flags for persistence.
  /// Returns nil when not in combine mode. Source pixels persist separately via
  /// embedded image assets, so only the layout flags are captured here.
  func combineSessionSnapshot() -> CombineSessionSnapshot? {
    guard isCombineMode else { return nil }
    return CombineSessionSnapshot(
      mode: combineMode,
      direction: combineDirection,
      gap: combineGap,
      freeBoundsByAnnotationID: freeCombineBoundsByAnnotationID,
      stitchRows: combineStitchGrid?.rows,
      overlayIDs: combineOverlayIDs.intersection(embeddedImageAnnotationIDs()),
      stripsGrowDownward: true
    )
  }

  /// Restore a persisted combine session. Must run AFTER annotations and embedded assets
  /// are restored. Bypasses `activateCombineMode()` on purpose — that method's side effects
  /// (capturing current bounds, sidebar/tool changes) are for interactive activation, not
  /// deterministic rehydration. Does not touch `hasUnsavedChanges` or the undo stack.
  func restoreCombineSession(_ snapshot: CombineSessionSnapshot) {
    guard hasImage else { return }
    isCombineMode = true
    // Surface the sidebar so the combine controls (mode/direction/gap) are visible on
    // reopen — matches interactive activation and lets the user keep adjusting the stitch.
    showSidebar = true
    combineMode = snapshot.mode
    combineDirection = snapshot.direction
    combineGap = max(0, snapshot.gap)
    freeCombineBoundsByAnnotationID = snapshot.freeBoundsByAnnotationID
    combineOverlayIDs = snapshot.overlayIDs
    combineStitchGrid = snapshot.stitchRows.map(CombineStitchGrid.init(rows:))
    if !snapshot.stripsGrowDownward, combineStitchGrid == nil {
      // Older builds stacked vertical strips upward on screen. Keep those sessions
      // looking the same by pinning the column in that visual order.
      let items = stitchedLayoutItems()
      let direction = CombineImagesLayout.resolveDirection(
        requested: combineDirection,
        items: items,
        gap: combineGap
      )
      if direction == .vertical, items.count > 1 {
        combineStitchGrid = CombineStitchGrid(rows: items.reversed().map { [$0.id] })
      }
    }
    // Deterministic: autoStitch recomputes layout from the arrangement/direction/gap;
    // freeCanvas derives content bounds from the restored annotation bounds.
    refreshCombineLayout()
    migrateAutoStitchToFreeLayers()
    // Free layers carry no stitch arrangement; drop any a legacy session saved.
    combineStitchGrid = nil
    combineOverlayIDs = []
  }

  /// Sessions saved while Auto Stitch existed reopen looking the same: their laid-out
  /// frames become the free positions, and from then on images only move by hand.
  private func migrateAutoStitchToFreeLayers() {
    guard isCombineMode, combineMode == .autoStitch else { return }
    combineMode = .freeCanvas
    combineStitchGrid = nil
    combineOverlayIDs = []
    combineDropPreview = nil
    captureCurrentFreeCombineBounds()
    refreshCombineLayout()
  }

  static let minimumZoomLevel: CGFloat = 0.25
  static let defaultMaximumZoomLevel: CGFloat = 4.0
  static let hardMaximumZoomLevel: CGFloat = 16.0
  static let zoomPresetPercents = [25, 50, 75, 100, 125, 150, 200, 300, 400, 600, 800, 1200, 1600]

  func toggleSidebarVisibility() {
    guard editorMode != .preview else { return }
    withAnimation(.easeInOut(duration: 0.2)) {
      showSidebar.toggle()
    }
    if showSidebar {
      applyDefaultBackdropIfNeeded()
    }
  }

  /// 默认即最好看：第一次打开背景工具且截图还没有背景时，套上「美化」样式。
  /// 有记忆用最近用过的背景，没有就用「自动」配色 + 自动平衡 + 建议边距。用户随时可点「无」回到原图。
  func applyDefaultBackdropIfNeeded() {
    guard backgroundStyle == .none, !isCombineMode, editorMode == .annotate, hasImage else { return }
    assignCanvasPayload(AnnotateBeautifyStyle.payload(for: CGSize(width: imageWidth, height: imageHeight), defaults: defaults))
    hasUnsavedChanges = true
  }

  /// 侧栏选背景的唯一入口。从「无」切到任何背景时，补上边距、阴影与圆角，
  /// 保证第一眼就是成品，而不是一张贴在色块上的直角截图。
  func selectBackground(_ style: BackgroundStyle) {
    if backgroundStyle == .none, style != .none {
      applySuggestedPaddingIfNeeded()
      // 「无」会把阴影和圆角清零；重新上背景时恢复成默认的精致值。
      if shadowIntensity <= 0 { shadowIntensity = Self.defaultBackdropShadow }
      if cornerRadius <= 0 { cornerRadius = suggestedBackdropCornerRadius }
    }
    if case .solidColor(let color) = style {
      AnnotateBeautifyStyle.rememberSolidColor(color, defaults: defaults)
    }
    backgroundStyle = style
  }

  static let defaultBackdropShadow = AnnotateBeautifyStyle.defaultShadow

  var suggestedBackdropCornerRadius: CGFloat {
    AnnotateBeautifyStyle.suggestedCornerRadius(for: CGSize(width: imageWidth, height: imageHeight))
  }

  /// Base fitted canvas size before zoom is applied.
  ///
  /// Not `@Published`: it changes on every frame of a live window resize, and publishing it
  /// re-rendered every view observing `AnnotateState` (toolbar, properties bar, sidebar, bottom
  /// bar) per frame. The only UI that depends on it is the zoom readout, which observes
  /// `zoomDisplay` instead.
  private(set) var baseCanvasDisplaySize: CGSize = .zero

  /// Fit scale used to derive a dynamic max zoom for very long captures. Not `@Published`; see
  /// `baseCanvasDisplaySize`.
  private(set) var fitScale: CGFloat = 1.0

  /// Publishes only when the fit-scale-derived zoom readout actually changes.
  let zoomDisplay = AnnotateZoomDisplayModel()

  /// Keeps `zoomDisplay` in sync with `fitScale` and `zoomLevel`, so its change detection never
  /// compares against a stale value.
  private func refreshZoomDisplay() {
    zoomDisplay.update(
      AnnotateZoomDisplayModel.Signature(
        displayedPercent: currentDisplayedZoomPercent,
        presetPercents: zoomMenuPresetPercents
      )
    )
  }

  var effectiveMaximumZoomLevel: CGFloat {
    guard fitScale > 0 else { return Self.defaultMaximumZoomLevel }
    return min(Self.hardMaximumZoomLevel, max(Self.defaultMaximumZoomLevel, 1.0 / fitScale))
  }

  var effectiveZoomRange: ClosedRange<CGFloat> {
    Self.minimumZoomLevel...effectiveMaximumZoomLevel
  }

  var actualPixelZoomLevel: CGFloat {
    guard fitScale > 0 else { return 1.0 }
    return clampedZoom(1.0 / fitScale)
  }

  var currentDisplayedZoomPercent: Int {
    Int((fitScale * zoomLevel * 100).rounded())
  }

  var zoomMenuPresetPercents: [Int] {
    let maxDisplayedPercent = max(
      25,
      Int((effectiveMaximumZoomLevel * fitScale * 100).rounded(.down) / 25) * 25
    )

    var options = Self.zoomPresetPercents.filter {
      $0 <= maxDisplayedPercent
    }

    if maxDisplayedPercent > (options.last ?? 0) {
      options.append(maxDisplayedPercent)
    }

    return options
  }

  func zoomLevel(forDisplayedPercent percent: Int) -> CGFloat {
    let normalizedFitScale = max(fitScale, 0.0001)
    return clampedZoom(CGFloat(percent) / 100 / normalizedFitScale)
  }

  /// Clamp a zoom level to the valid range
  func clampedZoom(_ level: CGFloat) -> CGFloat {
    min(max(level, effectiveZoomRange.lowerBound), effectiveZoomRange.upperBound)
  }

  // MARK: - Pan State (for zoomed canvas navigation)

  /// Viewport pan offset (points). Applied alongside scaleEffect.
  @Published var panOffset: CGSize = .zero

  /// Keeps the canvas in a direct manipulation mode while the hand button is active.
  @Published var isCanvasPanningMode = false

  /// Whether Space key is currently held (hand tool active)
  @Published var isSpacePanning: Bool = false

  /// Canvas container size for pan bounds calculation (updated by GeometryReader)
  var canvasContainerSize: CGSize = .zero

  var canPanInteractively: Bool {
    let overflow = panOverflow(at: zoomLevel)
    return overflow.width > 0.5 || overflow.height > 0.5
  }

  func updateViewportMetrics(containerSize: CGSize, baseCanvasSize: CGSize, fitScale: CGFloat) {
    let normalizedFitScale = max(fitScale, 0.0001)
    let metricsChanged = canvasContainerSize != containerSize
      || baseCanvasDisplaySize != baseCanvasSize
      || abs(self.fitScale - normalizedFitScale) > 0.0001

    canvasContainerSize = containerSize
    if baseCanvasDisplaySize != baseCanvasSize {
      baseCanvasDisplaySize = baseCanvasSize
    }
    if abs(self.fitScale - normalizedFitScale) > 0.0001 {
      self.fitScale = normalizedFitScale
    }

    guard metricsChanged else { return }

    refreshZoomDisplay()

    let clampedLevel = clampedZoom(zoomLevel)
    if abs(clampedLevel - zoomLevel) > 0.0001 {
      zoomLevel = clampedLevel
    } else {
      resetPanIfNeeded()
    }
  }

  func pan(by delta: CGSize) {
    guard canPanInteractively else {
      panOffset = .zero
      return
    }

    panOffset.width += delta.width
    panOffset.height += delta.height
    clampPanOffset()
  }

  /// Reset pan when content no longer overflows.
  func resetPanIfNeeded() {
    if !canPanInteractively {
      // Guarded: `@Published` notifies even when assigning an equal value, and this runs on
      // every resize frame.
      if panOffset != .zero { panOffset = .zero }
      if isCanvasPanningMode { isCanvasPanningMode = false }
    } else {
      clampPanOffset()
    }
  }

  /// Clamp pan offset to keep content partially visible.
  /// At least ~40% of the canvas remains in the viewport at all times.
  func clampPanOffset() {
    let overflow = panOverflow(at: zoomLevel)
    guard overflow.width > 0 || overflow.height > 0 else {
      if panOffset != .zero { panOffset = .zero }
      return
    }

    let marginX = overflow.width > 0 ? canvasContainerSize.width * 0.1 : 0
    let marginY = overflow.height > 0 ? canvasContainerSize.height * 0.1 : 0
    let maxPanX = overflow.width + marginX
    let maxPanY = overflow.height + marginY

    // One assignment, and only when clamping changes it (each `@Published` write notifies).
    let clamped = CGSize(
      width: min(max(panOffset.width, -maxPanX), maxPanX),
      height: min(max(panOffset.height, -maxPanY), maxPanY)
    )
    if clamped != panOffset { panOffset = clamped }
  }

  private func panOverflow(at zoomLevel: CGFloat) -> CGSize {
    guard canvasContainerSize.width > 0,
          canvasContainerSize.height > 0,
          baseCanvasDisplaySize.width > 0,
          baseCanvasDisplaySize.height > 0 else {
      return .zero
    }

    let renderedWidth = baseCanvasDisplaySize.width * zoomLevel
    let renderedHeight = baseCanvasDisplaySize.height * zoomLevel

    return CGSize(
      width: max((renderedWidth - canvasContainerSize.width) / 2, 0),
      height: max((renderedHeight - canvasContainerSize.height) / 2, 0)
    )
  }

  // MARK: - Background Settings

  @Published var backgroundStyle: BackgroundStyle = .none {
    didSet {
      // Pre-cache image-backed backgrounds when style changes.
      switch backgroundStyle {
      case .wallpaper(let url), .blurred(let url):
        loadBackgroundImage(from: url)
      default:
        cachedBackgroundImage = nil
        cachedBlurredImage = nil
        cachedBackgroundURL = nil
        loadingBackgroundURL = nil
      }

      if backgroundStyle.supportsBlurredBackgroundEffect == false && isBlurredBackgroundEnabled {
        isBlurredBackgroundEnabled = false
      } else {
        refreshCachedBlurredBackgroundImage()
      }
      handleCanvasEffectDidChange()
    }
  }

  @Published var isBlurredBackgroundEnabled: Bool = false {
    didSet {
      refreshCachedBlurredBackgroundImage()
      handleCanvasEffectDidChange()
    }
  }

  @Published var blurredBackgroundEffect: BlurredBackgroundEffect = .soft {
    didSet {
      refreshCachedBlurredBackgroundImage()
      handleCanvasEffectDidChange()
    }
  }

  /// Cached background image for performance (avoids disk reads during slider drag)
  /// IMPORTANT: @Published to trigger SwiftUI re-render when async load completes
  @Published private(set) var cachedBackgroundImage: NSImage?

  /// Cached pre-computed blurred image (avoids real-time blur on every frame)
  @Published private(set) var cachedBlurredImage: NSImage?

  /// URL represented by the current cached background image.
  private var cachedBackgroundURL: URL?

  /// Track the URL being loaded to prevent race conditions
  private var loadingBackgroundURL: URL?

  var isBlurredBackgroundEffectActive: Bool {
    guard backgroundStyle.supportsBlurredBackgroundEffect else { return false }
    if case .blurred = backgroundStyle {
      return true
    }
    return isBlurredBackgroundEnabled
  }

  private var activeBlurredBackgroundURL: URL? {
    guard isBlurredBackgroundEffectActive else { return nil }
    return backgroundStyle.blurredEffectImageURL
  }

  private func loadBackgroundImage(from url: URL) {
    // Skip preset URLs (handled via gradient)
    guard url.scheme != "preset" else {
      cachedBackgroundImage = nil
      cachedBlurredImage = nil
      cachedBackgroundURL = nil
      loadingBackgroundURL = nil
      return
    }

    // Track which URL we're loading to prevent race conditions
    loadingBackgroundURL = url
    cachedBackgroundImage = nil
    cachedBlurredImage = nil
    cachedBackgroundURL = nil

    // Instant 0ms reuse when ScreenshotPresetAutoApplier or a prior editor already blurred this wallpaper.
    let resolvedURL = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
    let initialEffect = blurredBackgroundEffect
    if activeBlurredBackgroundURL == url,
       let preblurred = AnnotateExporter.peekCachedWallpaperImage(at: resolvedURL, blurSpec: .preset(initialEffect)) {
      cachedBlurredImage = preblurred
    }

    // Use preview cache (2048px) instead of full resolution for performance
    SystemWallpaperManager.shared.loadPreviewImage(for: url) { [weak self] image in
      Task { @MainActor in
        guard let self, self.loadingBackgroundURL == url else { return }

        self.cachedBackgroundImage = image
        self.cachedBackgroundURL = url
        self.loadingBackgroundURL = nil

        // Reuse or compute blurred variant off-main if the selected background uses this effect.
        if self.activeBlurredBackgroundURL == url {
          self.refreshCachedBlurredBackgroundImage()
        } else {
          self.cachedBlurredImage = nil
        }
      }
    }
  }

  private func refreshCachedBlurredBackgroundImage() {
    guard let url = activeBlurredBackgroundURL else {
      cachedBlurredImage = nil
      return
    }
    let effect = blurredBackgroundEffect
    let resolvedURL = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
    if let preblurred = AnnotateExporter.peekCachedWallpaperImage(at: resolvedURL, blurSpec: .preset(effect)) {
      cachedBlurredImage = preblurred
      return
    }
    guard let cachedBackgroundImage = cachedBackgroundImage(for: url),
          let sourceCG = AnnotateExporter.bestCGImage(from: cachedBackgroundImage) else {
      cachedBlurredImage = nil
      return
    }
    let imageSize = cachedBackgroundImage.size
    Task.detached(priority: .userInitiated) { [weak self] in
      guard let blurredCG = AnnotateExporter.makeBlurredBackgroundCGImage(from: sourceCG, effect: effect) else {
        return
      }
      await MainActor.run {
        guard let self,
              self.activeBlurredBackgroundURL == url,
              self.blurredBackgroundEffect == effect else { return }
        let size = imageSize.width > 0 && imageSize.height > 0
          ? imageSize
          : CGSize(width: blurredCG.width, height: blurredCG.height)
        self.cachedBlurredImage = NSImage(cgImage: blurredCG, size: size)
      }
    }
  }

  func backgroundImage(for url: URL) -> NSImage? {
    if cachedBackgroundURL == url, let cachedBackgroundImage {
      return cachedBackgroundImage
    }
    let resolved = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
    return SandboxFileAccessManager.shared.withScopedAccess(to: resolved, {
      NSImage(contentsOf: resolved)
    })
  }

  func cachedBackgroundImage(for url: URL) -> NSImage? {
    guard cachedBackgroundURL == url else { return nil }
    return cachedBackgroundImage
  }

  func cachedBlurredBackgroundImage(for url: URL) -> NSImage? {
    guard activeBlurredBackgroundURL == url else { return nil }
    return cachedBlurredImage
  }

  func blurredBackgroundImage(for url: URL) -> NSImage? {
    if let customBlur = wallpaperAdjustments.customBlurRadius {
      guard customBlur > 0.1 else { return backgroundImage(for: url) }
      let resolved = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
      if let cached = SandboxFileAccessManager.shared.withScopedAccess(to: resolved, {
        AnnotateExporter.cachedWallpaperCGImage(at: resolved, blurSpec: .custom(customBlur))
      }) {
        return NSImage(cgImage: cached, size: CGSize(width: cached.width, height: cached.height))
      }
      return AnnotateExporter.makeCustomBlurredBackgroundImage(from: backgroundImage(for: url), blurRadius: customBlur)
    }
    if activeBlurredBackgroundURL == url,
       let cachedBlurredImage {
      return cachedBlurredImage
    }
    let resolved = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
    let effect = blurredBackgroundEffect
    if let preblurred = AnnotateExporter.peekCachedWallpaperImage(at: resolved, blurSpec: .preset(effect)) {
      return preblurred
    }
    return makeBlurredBackgroundImage(from: backgroundImage(for: url))
  }

  /// Apply CI filters to an NSImage once, then cache the result for preview/export reuse.
  func makeBlurredBackgroundImage(from image: NSImage?) -> NSImage? {
    AnnotateExporter.makeBlurredBackgroundImage(from: image, effect: blurredBackgroundEffect)
  }

  @Published var padding: CGFloat = 0 {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  /// Extra screenshot-colored margin around the content (CleanShot's Inset), in points.
  @Published var inset: CGFloat = 0 {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  /// Optional manual override for the inset fill color; nil samples the screenshot edge automatically.
  @Published var insetColor: RGBAColor? = nil {
    didSet {
      if let insetColor, !suppressCanvasEffectChangeTracking {
        AnnotateBeautifyStyle.rememberInsetColor(insetColor, defaults: defaults)
      }
      handleCanvasEffectDidChange()
    }
  }
  @Published var autoBalance: Bool = true {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var frameStyle: CanvasFrameStyle = .none {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  /// Optional title/URL text drawn inside macOS/Arc window chrome titlebar pills.
  @Published var frameTitle: String = "" {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  /// Optional subtle footer caption/watermark drawn inside the bottom backdrop margin.
  @Published var canvasWatermark: String = "" {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  /// Natural lighting / shadow overlay (Shots.so-style procedural studio light).
  @Published var lightingStyle: BackdropLightingStyle = .none {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var lightingIntensity: CGFloat = 0.45 {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var usesAmbientShadow: Bool = false {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var wallpaperAdjustments: WallpaperAdjustments = .default {
    didSet {
      refreshCachedBlurredBackgroundImage()
      handleCanvasEffectDidChange()
    }
  }
  @Published var shadowIntensity: CGFloat = 0.3 {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var cornerRadius: CGFloat = AnnotateCanvasDefaults.cornerRadius {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  /// Backdrop corner radius. nil = automatic, concentric with the screenshot corners.
  @Published var outerCornerRadius: CGFloat? = nil {
    didSet {
      handleCanvasEffectDidChange()
    }
  }

  /// Live value while the slider is dragged; nil otherwise.
  @Published var previewOuterCornerRadius: CGFloat?

  /// The backdrop radius actually drawn. 0 without a backdrop.
  var resolvedOuterCornerRadius: CGFloat {
    guard backgroundStyle != .none, !isCombineMode else { return 0 }
    return AnnotateOuterCorner.resolved(
      manual: previewOuterCornerRadius ?? outerCornerRadius,
      innerRadius: effectiveCornerRadius,
      padding: effectivePadding
    )
  }

  @Published var imageAlignment: ImageAlignment = .center {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var aspectRatio: AspectRatioOption = .auto {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published var aspectRatioOrientation: AspectRatioOrientation = .horizontal {
    didSet {
      handleCanvasEffectDidChange()
    }
  }
  @Published private(set) var canvasPresets: [AnnotateCanvasPreset] = []
  @Published private(set) var recentBackdropPayload: AnnotateCanvasPresetPayload?
  @Published var selectedCanvasPresetId: UUID?
  @Published private(set) var isSelectedCanvasPresetDirty: Bool = false
  @Published private(set) var defaultCanvasPresetId: UUID?
  @Published private(set) var isDefaultCanvasPresetAutoApplied = false

  enum CanvasPresetMutationResult {
    case success
    case invalidName
    case limitReached
    case unavailablePayload
    case missingSelection
  }

  var selectedCanvasPreset: AnnotateCanvasPreset? {
    guard let selectedCanvasPresetId else { return nil }
    return canvasPresets.first(where: { $0.id == selectedCanvasPresetId })
  }

  var defaultCanvasPreset: AnnotateCanvasPreset? {
    guard let defaultCanvasPresetId else { return nil }
    return canvasPresets.first(where: { $0.id == defaultCanvasPresetId })
  }

  var canUpdateSelectedCanvasPreset: Bool {
    selectedCanvasPresetId != nil && isSelectedCanvasPresetDirty
  }

  var canDeleteSelectedCanvasPreset: Bool {
    selectedCanvasPresetId != nil
  }

  var isCanvasPresetLimitReached: Bool {
    canvasPresets.count >= Self.canvasPresetLimit
  }

  var requiresRenderedOutputForSharing: Bool {
    hasUnsavedChanges || isDefaultCanvasPresetAutoApplied
  }

  var nextSuggestedCanvasPresetName: String {
    "Preset \(canvasPresets.count + 1)"
  }

  var isNoneCanvasEffectsActive: Bool {
    backgroundStyle == .none
      && abs(padding) <= 0.0001
      && abs(shadowIntensity) <= 0.0001
      && abs(cornerRadius) <= 0.0001
      && aspectRatio == .auto
  }

  var isRecentBackdropActive: Bool {
    guard !isNoneCanvasEffectsActive,
          selectedCanvasPresetId == nil,
          let recentBackdropPayload,
          let currentPayload = currentCanvasPresetPayload() else {
      return false
    }
    let imageSize = CGSize(width: imageWidth, height: imageHeight)
    let expectedPayload: AnnotateCanvasPresetPayload
    if AnnotateBeautifyStyle.remembered(defaults: defaults) != nil, imageSize.width > 0, imageSize.height > 0 {
      expectedPayload = AnnotateBeautifyStyle.payload(for: imageSize, defaults: defaults)
    } else {
      expectedPayload = recentBackdropPayload
    }
    return currentPayload.approximatelyEquals(expectedPayload)
  }

  var showsSavePresetHint: Bool {
    guard !isNoneCanvasEffectsActive else { return false }
    if isSelectedCanvasPresetDirty {
      return true
    }
    guard selectedCanvasPresetId == nil,
          hasExplicitCanvasStyling,
          let currentPayload = currentCanvasPresetPayload() else {
      return false
    }
    return canvasPresets.contains(where: { $0.payload.approximatelyEquals(currentPayload) }) == false
  }

  /// Untouched captures open with default shadowIntensity (0.3) and cornerRadius (0) on a `.none`
  /// backdrop; only surface the save-preset bookmark when an actual canvas style is configured.
  private var hasExplicitCanvasStyling: Bool {
    backgroundStyle != .none
      || abs(padding) > 0.0001
      || abs(cornerRadius) > 0.0001
      || abs(inset) > 0.0001
      || insetColor != nil
      || frameStyle != .none
      || !frameTitle.isEmpty
      || !canvasWatermark.isEmpty
      || lightingStyle != .none
      || usesAmbientShadow
      || !wallpaperAdjustments.isDefault
      || aspectRatio != .auto
  }

  var canvasEffectsSnapshot: AnnotationCanvasEffects {
    AnnotationCanvasEffects(
      backgroundStyle: backgroundStyle,
      isBlurredBackgroundEnabled: isBlurredBackgroundEnabled,
      blurredBackgroundEffect: blurredBackgroundEffect,
      padding: padding,
      inset: inset,
      insetColor: insetColor,
      autoBalance: autoBalance,
      frameStyle: frameStyle,
      frameTitle: frameTitle,
      canvasWatermark: canvasWatermark,
      lightingStyle: lightingStyle,
      lightingIntensity: lightingIntensity,
      usesAmbientShadow: usesAmbientShadow,
      wallpaperAdjustments: wallpaperAdjustments,
      shadowIntensity: shadowIntensity,
      cornerRadius: cornerRadius,
      outerCornerRadius: outerCornerRadius,
      imageAlignment: imageAlignment,
      aspectRatio: aspectRatio,
      aspectRatioOrientation: aspectRatioOrientation
    )
  }

  func applyCanvasEffects(
    _ effects: AnnotationCanvasEffects,
    preferredSelectedCanvasPresetId: UUID? = nil,
    preferredPresetDirtyState: Bool? = nil
  ) {
    withCanvasEffectChangeTrackingSuspended {
      backgroundStyle = effects.backgroundStyle
      isBlurredBackgroundEnabled = effects.isBlurredBackgroundEnabled && effects.backgroundStyle.supportsBlurredBackgroundEffect
      blurredBackgroundEffect = effects.blurredBackgroundEffect
      padding = effects.padding
      inset = effects.inset
      insetColor = effects.insetColor
      autoBalance = effects.autoBalance
      frameStyle = effects.frameStyle
      frameTitle = effects.frameTitle
      canvasWatermark = effects.canvasWatermark
      lightingStyle = effects.lightingStyle
      lightingIntensity = effects.lightingIntensity
      usesAmbientShadow = effects.usesAmbientShadow
      wallpaperAdjustments = effects.wallpaperAdjustments
      shadowIntensity = effects.shadowIntensity
      cornerRadius = effects.cornerRadius
      outerCornerRadius = effects.outerCornerRadius
      imageAlignment = effects.imageAlignment
      aspectRatio = effects.aspectRatio
      aspectRatioOrientation = effects.aspectRatioOrientation
    }

    restoreCanvasPresetSelection(
      preferredSelectedCanvasPresetId: preferredSelectedCanvasPresetId,
      preferredPresetDirtyState: preferredPresetDirtyState
    )
    isDefaultCanvasPresetAutoApplied = false

    previewPadding = nil
    previewInset = nil
    previewShadowIntensity = nil
    previewCornerRadius = nil
  }

  func loadCanvasPresets() {
    canvasPresets = canvasPresetStore.loadPresets()
    defaultCanvasPresetId = canvasPresetStore.loadDefaultPresetId(validating: canvasPresets)
    if let selectedCanvasPresetId,
       canvasPresets.contains(where: { $0.id == selectedCanvasPresetId }) == false {
      self.selectedCanvasPresetId = nil
    }
    recomputeCanvasPresetDirtyState()
  }

  func isDefaultCanvasPreset(_ preset: AnnotateCanvasPreset) -> Bool {
    defaultCanvasPresetId == preset.id
  }

  func toggleDefaultCanvasPreset(id: UUID) {
    if defaultCanvasPresetId == id {
      clearDefaultCanvasPreset()
    } else {
      setDefaultCanvasPreset(id: id)
    }
  }

  func setDefaultCanvasPreset(id: UUID) {
    guard canvasPresets.contains(where: { $0.id == id }) else { return }
    defaultCanvasPresetId = id
    canvasPresetStore.saveDefaultPresetId(id)
  }

  func clearDefaultCanvasPreset() {
    defaultCanvasPresetId = nil
    canvasPresetStore.clearDefaultPresetId()
  }

  func resetCanvasEffectsToNone() {
    let beforePayload = currentCanvasPresetPayload()
    withCanvasEffectChangeTrackingSuspended {
      backgroundStyle = .none
      isBlurredBackgroundEnabled = false
      blurredBackgroundEffect = .soft
      padding = 0
      shadowIntensity = 0
      cornerRadius = 0
      outerCornerRadius = nil
      frameStyle = .none
      frameTitle = ""
      canvasWatermark = ""
      lightingStyle = .none
      lightingIntensity = 0.45
      usesAmbientShadow = false
      wallpaperAdjustments = .default
      inset = 0
      insetColor = nil
      aspectRatio = .auto
      aspectRatioOrientation = .horizontal
      previewPadding = nil
      previewShadowIntensity = nil
      previewCornerRadius = nil
    }
    selectedCanvasPresetId = nil
    isSelectedCanvasPresetDirty = false
    isDefaultCanvasPresetAutoApplied = false

    if let beforePayload,
       let afterPayload = currentCanvasPresetPayload(),
       beforePayload.approximatelyEquals(afterPayload) == false {
      hasUnsavedChanges = true
    }
  }

  /// Sets every canvas-effect property from `payload` without marking the edit as a user change.
  private func assignCanvasPayload(_ payload: AnnotateCanvasPresetPayload) {
    withCanvasEffectChangeTrackingSuspended {
      let style = payload.backgroundStyle.toBackgroundStyle()
      backgroundStyle = style
      isBlurredBackgroundEnabled = payload.isBlurredBackgroundEnabled && style.supportsBlurredBackgroundEffect
      blurredBackgroundEffect = payload.blurredBackgroundEffect
      padding = payload.padding
      shadowIntensity = payload.shadowIntensity
      cornerRadius = payload.cornerRadius
      outerCornerRadius = payload.outerCornerRadius
      autoBalance = payload.autoBalance
      inset = payload.inset
      insetColor = payload.insetColor
      frameStyle = payload.frameStyle
      frameTitle = payload.frameTitle
      canvasWatermark = payload.canvasWatermark
      lightingStyle = payload.lightingStyle
      lightingIntensity = payload.lightingIntensity
      usesAmbientShadow = payload.usesAmbientShadow
      wallpaperAdjustments = payload.wallpaperAdjustments
      aspectRatio = payload.aspectRatio
      aspectRatioOrientation = payload.aspectRatioOrientation
      previewPadding = nil
      previewShadowIntensity = nil
      previewCornerRadius = nil
    }
  }

  func applyCanvasPreset(_ preset: AnnotateCanvasPreset, marksUnsaved: Bool = true) {
    let beforePayload = currentCanvasPresetPayload()
    assignCanvasPayload(preset.payload)
    selectedCanvasPresetId = preset.id
    isSelectedCanvasPresetDirty = false

    let afterPayload = currentCanvasPresetPayload()
    let didChange: Bool
    if let beforePayload, let afterPayload {
      didChange = beforePayload.approximatelyEquals(afterPayload) == false
    } else {
      didChange = beforePayload != nil || afterPayload != nil
    }

    if marksUnsaved && didChange {
      isDefaultCanvasPresetAutoApplied = false
    } else if !marksUnsaved {
      isDefaultCanvasPresetAutoApplied = didChange
    }

    if marksUnsaved && didChange {
      hasUnsavedChanges = true
      // 用户亲手选的预设也算「最近用过的背景」。
      scheduleRememberBackdrop()
    }
  }

  func applyRecentBackdrop() {
    guard let recentBackdropPayload else { return }
    let beforePayload = currentCanvasPresetPayload()
    let imageSize = CGSize(width: imageWidth, height: imageHeight)
    let targetPayload: AnnotateCanvasPresetPayload
    if AnnotateBeautifyStyle.remembered(defaults: defaults) != nil, imageSize.width > 0, imageSize.height > 0 {
      targetPayload = AnnotateBeautifyStyle.payload(for: imageSize, defaults: defaults)
    } else {
      targetPayload = recentBackdropPayload
    }
    assignCanvasPayload(targetPayload)
    selectedCanvasPresetId = nil
    isSelectedCanvasPresetDirty = false
    isDefaultCanvasPresetAutoApplied = false

    if let beforePayload,
       let afterPayload = currentCanvasPresetPayload(),
       beforePayload.approximatelyEquals(afterPayload) == false {
      hasUnsavedChanges = true
    }
  }

  @discardableResult
  func saveCurrentCanvasAsPreset(name: String) -> CanvasPresetMutationResult {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmedName.isEmpty == false else {
      return .invalidName
    }

    guard canvasPresets.count < Self.canvasPresetLimit else {
      return .limitReached
    }

    guard let payload = currentCanvasPresetPayload() else {
      return .unavailablePayload
    }

    let uniqueName = uniqueCanvasPresetName(from: trimmedName)
    let preset = AnnotateCanvasPreset(name: uniqueName, payload: payload)
    canvasPresets.insert(preset, at: 0)
    selectedCanvasPresetId = preset.id
    isSelectedCanvasPresetDirty = false
    persistCanvasPresets()
    return .success
  }

  @discardableResult
  func updateSelectedCanvasPreset() -> CanvasPresetMutationResult {
    guard let selectedCanvasPresetId,
          let index = canvasPresets.firstIndex(where: { $0.id == selectedCanvasPresetId }) else {
      return .missingSelection
    }

    guard let payload = currentCanvasPresetPayload() else {
      return .unavailablePayload
    }

    var updatedPreset = canvasPresets[index]
    updatedPreset.payload = payload
    updatedPreset.updatedAt = Date()
    canvasPresets.remove(at: index)
    canvasPresets.insert(updatedPreset, at: 0)
    self.selectedCanvasPresetId = updatedPreset.id
    isSelectedCanvasPresetDirty = false
    persistCanvasPresets()
    return .success
  }

  @discardableResult
  func deleteSelectedCanvasPreset() -> Bool {
    guard let selectedCanvasPresetId else {
      return false
    }
    return deleteCanvasPreset(id: selectedCanvasPresetId)
  }

  @discardableResult
  func deleteCanvasPreset(id: UUID) -> Bool {
    let isDeletingSelectedPreset = selectedCanvasPresetId == id

    let countBefore = canvasPresets.count
    canvasPresets.removeAll(where: { $0.id == id })
    guard canvasPresets.count != countBefore else {
      return false
    }

    if isDeletingSelectedPreset {
      selectedCanvasPresetId = nil
      isSelectedCanvasPresetDirty = false
    } else {
      recomputeCanvasPresetDirtyState()
    }

    if defaultCanvasPresetId == id {
      clearDefaultCanvasPreset()
    }

    persistCanvasPresets()
    return true
  }

  @discardableResult
  func renameCanvasPreset(id: UUID, name: String) -> Bool {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmedName.isEmpty == false,
          let index = canvasPresets.firstIndex(where: { $0.id == id }) else {
      return false
    }

    let uniqueName = uniqueCanvasPresetName(from: trimmedName, excludingId: id)
    canvasPresets[index].name = uniqueName
    canvasPresets[index].updatedAt = Date()
    persistCanvasPresets()
    return true
  }

  func recomputeCanvasPresetDirtyState() {
    guard let selectedPreset = selectedCanvasPreset else {
      isSelectedCanvasPresetDirty = false
      return
    }

    guard let currentPayload = currentCanvasPresetPayload() else {
      isSelectedCanvasPresetDirty = true
      return
    }

    isSelectedCanvasPresetDirty = currentPayload.approximatelyEquals(selectedPreset.payload) == false
  }

  private func handleCanvasEffectDidChange() {
    recomputeCanvasPresetDirtyState()
    guard !suppressCanvasEffectChangeTracking else { return }
    isDefaultCanvasPresetAutoApplied = false
    hasUnsavedChanges = true
    scheduleRememberBackdrop()
  }

  /// 滑杆拖动时每帧都会改值；停手 0.4 秒后再写一次「最近用过的背景」。
  private var rememberBackdropWork: DispatchWorkItem?

  private func scheduleRememberBackdrop() {
    rememberBackdropWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, !self.isCombineMode, let payload = self.currentCanvasPresetPayload() else { return }
      let imageSize = CGSize(width: self.imageWidth, height: self.imageHeight)
      AnnotateBeautifyStyle.remember(payload, imageSize: imageSize, defaults: self.defaults)
      if payload.backgroundStyle.kind != .none, imageSize.width > 0, imageSize.height > 0 {
        self.recentBackdropPayload = payload
      }
    }
    rememberBackdropWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
  }

  private func withCanvasEffectChangeTrackingSuspended(_ operation: () -> Void) {
    suppressCanvasEffectChangeTracking = true
    operation()
    suppressCanvasEffectChangeTracking = false
    recomputeCanvasPresetDirtyState()
  }

  private func currentCanvasPresetPayload() -> AnnotateCanvasPresetPayload? {
    guard let codableStyle = CodableBackgroundStyle(from: backgroundStyle) else {
      return nil
    }

    return AnnotateCanvasPresetPayload(
      backgroundStyle: codableStyle,
      isBlurredBackgroundEnabled: isBlurredBackgroundEffectActive,
      blurredBackgroundEffect: blurredBackgroundEffect,
      padding: padding,
      shadowIntensity: shadowIntensity,
      cornerRadius: cornerRadius,
      outerCornerRadius: outerCornerRadius,
      autoBalance: autoBalance,
      inset: inset,
      insetColor: insetColor,
      frameStyle: frameStyle,
      frameTitle: frameTitle,
      canvasWatermark: canvasWatermark,
      lightingStyle: lightingStyle,
      lightingIntensity: lightingIntensity,
      usesAmbientShadow: usesAmbientShadow,
      wallpaperAdjustments: wallpaperAdjustments,
      aspectRatio: aspectRatio,
      aspectRatioOrientation: aspectRatioOrientation
    )
  }

  /// Padding that suits the current screenshot the first time a backdrop is picked:
  /// about 6% of the long side, so small and large captures get the same proportions.
  func applySuggestedPaddingIfNeeded() {
    guard padding <= 0 else { return }
    padding = AnnotateBeautifyStyle.suggestedPadding(for: CGSize(width: imageWidth, height: imageHeight))
  }

  // MARK: - Backdrop

  /// Memo for the Auto backdrop, keyed by the analysed image instance.
  private var adaptiveBackdropMemo: (image: NSImage, spec: BackdropSpec)?

  /// The look to draw for a gradient preset. `.auto` follows the current screenshot.
  func resolvedBackdropSpec(for preset: GradientPreset) -> BackdropSpec {
    guard preset == .auto, let image = effectiveSourceImage else { return preset.spec }
    if let memo = adaptiveBackdropMemo, memo.image === image { return memo.spec }
    let spec = AnnotateExporter.bestCGImage(from: image).map(AnnotateBackdropPalette.adaptiveSpec(for:))
      ?? preset.spec
    adaptiveBackdropMemo = (image, spec)
    return spec
  }

  /// Backdrop for the active style, or nil when the style is not procedural.
  var resolvedBackdropSpec: BackdropSpec? {
    switch backgroundStyle {
    case .gradient(let preset):
      return resolvedBackdropSpec(for: preset)
    case .customGradient(let recipe):
      return recipe.backdropSpec
    case .pattern(let pattern):
      return pattern.backdropSpec
    case .none, .wallpaper, .blurred, .solidColor:
      return nil
    }
  }

  /// Resolves the procedural backdrop spec for a saved/recent preset thumbnail card.
  func resolvedBackdropSpec(for payload: AnnotateCanvasPresetPayload) -> BackdropSpec? {
    switch payload.backgroundStyle.toBackgroundStyle() {
    case .gradient(let preset):
      return resolvedBackdropSpec(for: preset)
    case .customGradient(let recipe):
      return recipe.backdropSpec
    case .pattern(let pattern):
      return pattern.backdropSpec
    case .none, .wallpaper, .blurred, .solidColor:
      return nil
    }
  }

  /// Shadow tint matching `AnnotateExporter.resolvedShadowColor` for WYSIWYG live preview.
  var resolvedPreviewShadowColor: Color {
    let cg = AnnotateExporter.resolvedShadowColor(
      for: backgroundStyle,
      backdropSpec: resolvedBackdropSpec,
      usesAmbientShadow: usesAmbientShadow
    )
    return Color(nsColor: NSColor(cgColor: cg) ?? .black)
  }

  /// Whether active backdrop is dark (used to auto-contrast bottom watermark text).
  var isDarkBackdropForPreview: Bool {
    AnnotateExporter.isDarkBackdrop(backgroundStyle, backdropSpec: resolvedBackdropSpec)
  }

  private func restoreCanvasPresetSelection(
    preferredSelectedCanvasPresetId: UUID?,
    preferredPresetDirtyState: Bool?
  ) {
    if let preferredSelectedCanvasPresetId,
       canvasPresets.contains(where: { $0.id == preferredSelectedCanvasPresetId }) {
      selectedCanvasPresetId = preferredSelectedCanvasPresetId
      if let preferredPresetDirtyState {
        isSelectedCanvasPresetDirty = preferredPresetDirtyState
      } else {
        recomputeCanvasPresetDirtyState()
      }
      return
    }

    guard let currentPayload = currentCanvasPresetPayload(),
          let matchingPreset = canvasPresets.first(where: { $0.payload.approximatelyEquals(currentPayload) }) else {
      selectedCanvasPresetId = nil
      isSelectedCanvasPresetDirty = false
      return
    }

    selectedCanvasPresetId = matchingPreset.id
    isSelectedCanvasPresetDirty = false
  }

  private func uniqueCanvasPresetName(
    from baseName: String,
    excludingId: UUID? = nil
  ) -> String {
    let normalizedBaseName = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard normalizedBaseName.isEmpty == false else {
      return nextSuggestedCanvasPresetName
    }

    let existingNames = Set(
      canvasPresets
        .filter({ preset in
          guard let excludingId else { return true }
          return preset.id != excludingId
        })
        .map { $0.name.lowercased() }
    )

    if existingNames.contains(normalizedBaseName.lowercased()) == false {
      return normalizedBaseName
    }

    var suffix = 2
    while suffix < 1_000 {
      let candidate = "\(normalizedBaseName) \(suffix)"
      if existingNames.contains(candidate.lowercased()) == false {
        return candidate
      }
      suffix += 1
    }

    return "\(normalizedBaseName) \(UUID().uuidString.prefix(4))"
  }

  private func persistCanvasPresets() {
    canvasPresetStore.savePresets(canvasPresets)
  }

  private func applyDefaultCanvasPresetForNewImageIfNeeded(forcing: Bool = false) {
    guard (forcing || appliesDefaultCanvasPresetOnNewImages),
          let defaultCanvasPreset else { return }
    applyCanvasPreset(defaultCanvasPreset, marksUnsaved: false)
  }

  // MARK: - Preview Values (for smooth slider dragging)

  /// Preview values during slider drag - nil when not dragging
  @Published var previewPadding: CGFloat?
  @Published var previewInset: CGFloat?
  @Published var previewShadowIntensity: CGFloat?
  @Published var previewCornerRadius: CGFloat?

  /// Effective values for canvas rendering (preview overrides actual during drag)
  var effectivePadding: CGFloat { previewPadding ?? padding }
  var effectiveInset: CGFloat { previewInset ?? inset }
  var effectiveShadowIntensity: CGFloat { previewShadowIntensity ?? shadowIntensity }
  var effectiveCornerRadius: CGFloat { previewCornerRadius ?? cornerRadius }

  // MARK: - Display Metrics (for inset padding layout)

  /// Default canvas size when no image loaded
  private static let defaultCanvasWidth: CGFloat = 400
  private static let defaultCanvasHeight: CGFloat = 300

  /// Original image dimensions (points, not pixels)
  var imageWidth: CGFloat { effectiveSourceImage?.size.width ?? Self.defaultCanvasWidth }
  var imageHeight: CGFloat { effectiveSourceImage?.size.height ?? Self.defaultCanvasHeight }
  var imageAspectRatio: CGFloat { imageWidth / imageHeight }
  var sourceImageBounds: CGRect {
    CGRect(origin: .zero, size: CGSize(width: imageWidth, height: imageHeight))
  }
  /// Where annotations live: the crop being edited, or the (possibly grown) canvas.
  var activeAnnotationBounds: CGRect {
    if isCropActive { return cropRect?.standardized ?? sourceImageBounds }
    return appliedCanvasRect ?? sourceImageBounds
  }

  /// Calculate display scale for given container size
  /// Image shrinks to fit within (container - padding*2)
  func displayScale(for containerSize: CGSize, margin: CGFloat = 40) -> CGFloat {
    let availableWidth = containerSize.width - margin * 2
    let availableHeight = containerSize.height - margin * 2

    // Available space for image after padding
    let imageAreaWidth = max(availableWidth - padding * 2, 1)
    let imageAreaHeight = max(availableHeight - padding * 2, 1)

    let scaleX = imageAreaWidth / imageWidth
    let scaleY = imageAreaHeight / imageHeight

    return min(scaleX, scaleY, 1.0) // Don't scale up
  }

  /// Calculate image offset within container based on alignment
  /// Note: ZStack centers children, so offset is relative to center (not top-left)
  /// - containerSize: The background size (already scaled)
  /// - imageDisplaySize: The image size (already scaled)
  /// - displayPadding: The padding in display coordinates (already scaled) - unused for seamless alignment
  func imageOffset(for containerSize: CGSize, imageDisplaySize: CGSize, displayPadding: CGFloat) -> CGPoint {
    // For SEAMLESS edge alignment: use total extra space (container - image)
    // This moves image to touch the background edge with NO gap
    let totalExtraWidth = containerSize.width - imageDisplaySize.width
    let totalExtraHeight = containerSize.height - imageDisplaySize.height

    // In ZStack, children are centered. Offset is relative to center.
    // For center: offset = 0
    // For edges: offset = +/- totalExtraSpace/2 (moves image to touch edge)
    let xOffset: CGFloat
    let yOffset: CGFloat

    switch imageAlignment {
    case .center:
      xOffset = 0
      yOffset = 0
    case .topLeft:
      xOffset = -totalExtraWidth / 2
      yOffset = -totalExtraHeight / 2  // Negative Y = move up toward top
    case .top:
      xOffset = 0
      yOffset = -totalExtraHeight / 2
    case .topRight:
      xOffset = totalExtraWidth / 2
      yOffset = -totalExtraHeight / 2
    case .left:
      xOffset = -totalExtraWidth / 2
      yOffset = 0
    case .right:
      xOffset = totalExtraWidth / 2
      yOffset = 0
    case .bottomLeft:
      xOffset = -totalExtraWidth / 2
      yOffset = totalExtraHeight / 2  // Positive Y = move down toward bottom
    case .bottom:
      xOffset = 0
      yOffset = totalExtraHeight / 2
    case .bottomRight:
      xOffset = totalExtraWidth / 2
      yOffset = totalExtraHeight / 2
    }

    return CGPoint(x: xOffset, y: yOffset)
  }

  // MARK: - Annotations

  @Published var annotations: [AnnotationItem] = [] {
    didSet {
      // Mutations outside `updateAnnotationProperties` are structural
      // (add/remove/undo/drag-commit) and can't be redrawn via dirty rects.
      if !isApplyingPropertyEdit {
        pendingFullCanvasInvalidation = true
      }
      // The combine canvas hugs its layers: any add, move, resize or undo can grow
      // or shrink it. Reads annotations only, so it cannot re-enter this observer.
      if isCombineMode {
        refreshCombineCanvasBounds()
      }
    }
  }

  /// True while `updateAnnotationProperties` applies mutations — lets the
  /// annotations observer tell property-only edits apart from structural ones.
  var isApplyingPropertyEdit = false
  /// Image-space rects dirtied by property-only edits since the last flush.
  var pendingPropertyEditRects: [CGRect] = []
  /// Set when a mutation can't be served by dirty rects (structural change, or
  /// a property affecting full-canvas layers such as spotlight dimming).
  var pendingFullCanvasInvalidation = false

  /// Drains pending invalidation info for the canvas view. Scoped dirty rects
  /// let property slider drags redraw only the edited annotation instead of
  /// every layer in full bounds (see issue #335).
  func consumePendingCanvasInvalidation() -> (rects: [CGRect], needsFullRedraw: Bool) {
    defer {
      pendingPropertyEditRects.removeAll()
      pendingFullCanvasInvalidation = false
    }
    return (pendingPropertyEditRects, pendingFullCanvasInvalidation)
  }

  /// Imported image assets referenced by `.embeddedImage(assetId)` annotations.
  @Published private(set) var embeddedImageAssets: [UUID: NSImage] = [:]
  /// Non-blocking warning for large multi-image imports.
  @Published private(set) var importWarningMessage: String?
  /// Original bytes for imported assets when available (file drop/paste raw data).
  /// Reused for session snapshot to avoid expensive re-encode on save/copy path.
  private var embeddedImageSourceData: [UUID: Data] = [:]
  /// Cached serialized bytes for imported assets that did not have direct source data.
  private var embeddedImageSnapshotCacheData: [UUID: Data] = [:]
  /// Cached decoded CGImage for faster repeated canvas/export draws.
  private var embeddedImageCGImageCache: [UUID: CGImage] = [:]
  private var lastImportWarningSignature: String?
  private var isSynchronizingSelection = false
  @Published var selectedAnnotationId: UUID? {
    didSet {
      guard !isSynchronizingSelection else { return }
      flushPendingWheelTransaction()
      selectedAnnotationIds = selectedAnnotationId.map { Set([$0]) } ?? []
    }
  }
  @Published private(set) var selectedAnnotationIds: Set<UUID> = []
  @Published var editingTextAnnotationId: UUID? {
    didSet {
      if editingTextAnnotationId == nil {
        textEditingUndoTransaction = nil
      }
    }
  }

  // MARK: - Counter Tool State (derived from annotations, not stored)

  // MARK: - Crop State

  /// Current crop rectangle in image coordinates (nil = no crop, full image)
  @Published var cropRect: CGRect?
  /// Original crop rect when crop mode started (used as base for aspect ratio calculations)
  private var originalCropRect: CGRect?
  /// Context to restore after leaving crop mode.
  private var cropInteractionContext: CropInteractionContext?
  /// Whether crop mode is actively being edited
  @Published var isCropActive: Bool = false
  /// Selected aspect ratio for crop
  @Published var cropAspectRatio: CropAspectRatio = .free
  /// Whether crop aspect ratio is in portrait orientation
  @Published var isCropPortraitOrientation: Bool = false
  /// Whether to show rule of thirds grid
  @Published var showCropGrid: Bool = true
  /// Whether currently resizing (for dimension display)
  @Published var isCropResizing: Bool = false
  /// Whether Shift is held (for aspect ratio lock)
  @Published var isCropShiftLocked: Bool = false
  /// Restore sidebar when leaving crop if it was auto-collapsed on crop entry.
  private var shouldRestoreSidebarAfterCropInteraction: Bool = false
  /// True when current crop was auto-applied from the latest background cutout.
  private var didCutoutAutoApplyCrop: Bool = false
  /// Tracks the exact crop rect auto-applied by background cutout for safe revert behavior.
  private var cutoutAutoAppliedCropRect: CGRect?
  /// Whether crop handle drags snap to detected content borders (CleanShot X style).
  /// Persisted; defaults to true when the preference was never set.
  @Published var isCropEdgeSnappingEnabled: Bool = true {
    didSet {
      defaults.set(isCropEdgeSnappingEnabled, forKey: PreferencesKeys.annotateCropSnapToEdgesEnabled)
    }
  }
  /// Detected content borders of the current effective source image, in image
  /// points (cropRect space). Computed lazily by `prepareCropEdgeProfileIfNeeded()`;
  /// nilled whenever the effective image changes (load/cutout/rotation/...).
  private(set) var cropEdgeProfile: CropEdgeProfile?
  /// Identity of the NSImage the profile (or its in-flight computation) belongs
  /// to; guards against stale async results and repeat computation.
  private var cropEdgeProfileImageID: ObjectIdentifier?
  /// Whether highlighter drags snap to detected text lines (CleanShot X style).
  /// Persisted; defaults to true when the preference was never set.
  @Published var isHighlighterTextSnappingEnabled: Bool = true {
    didSet {
      defaults.set(isHighlighterTextSnappingEnabled, forKey: PreferencesKeys.annotateHighlighterTextSnappingEnabled)
      if isHighlighterTextSnappingEnabled, selectedTool == .highlighter {
        prepareTextLineProfileIfNeeded()
      }
    }
  }
  /// Detected text lines of the current effective source image, in image points
  /// (annotation space). Computed lazily by `prepareTextLineProfileIfNeeded()`;
  /// nilled whenever the effective image changes (load/cutout/rotation/...).
  private(set) var textLineProfile: AnnotateTextLineProfile?
  /// Identity of the NSImage the text profile (or its in-flight computation)
  /// belongs to; guards against stale async results and repeat computation.
  private var textLineProfileImageID: ObjectIdentifier?

  func setTextLineProfileForTesting(_ profile: AnnotateTextLineProfile) {
    textLineProfile = profile
    textLineProfileImageID = effectiveSourceImage.map(ObjectIdentifier.init)
  }

  // MARK: - Measure State

  /// Source pixels for the Measure tool, built off-main when the tool is selected and dropped
  /// when it is left or the effective image changes. Nil while building.
  private(set) var measureMapper: AnnotateMeasureMapper?
  private var measureMapperImageID: ObjectIdentifier?
  private var measureMapperTask: Task<Void, Never>?
  /// Which directions a click measures (persisted).
  @Published var measureAxis: MeasureAxis = .both {
    didSet { defaults.set(measureAxis.rawValue, forKey: PreferencesKeys.annotateMeasureAxis) }
  }
  /// Unit for new measurements (persisted). Changing it with a measurement selected converts
  /// that one too (see `setMeasureUnit`).
  @Published private(set) var measureUnit: MeasureUnit = .points
  /// Edge tolerance, shared with Screen Ruler.
  var measureTolerance: Int { ScreenRulerPreferences(defaults: defaults).edgeTolerance }

  // MARK: - Magnifier State

  /// Style for new magnifiers (persisted). Editing it with magnifiers selected restyles them too
  /// (see `updateMagnifierStyle`).
  @Published var magnifierStyle = MagnifierStyle()

  // MARK: - Cut Out State

  /// Whether cut-out mode is actively editing (a strip can be drawn/committed).
  @Published var isCutOutActive: Bool = false
  /// Strip being drawn or previewed, in image points, standardized. nil = none.
  @Published var cutOutPreviewStrip: CGRect?
  /// Horizontal strip bands the full image width (image shrinks vertically);
  /// vertical strips shrink horizontally.
  @Published var cutOutOrientation: CutOutOrientation = .horizontal
  /// Remove joins the halves; insert pushes content apart and adds space.
  @Published var cutOutMode: CutOutMode = .remove
  /// Context to restore after leaving cut-out mode (same shape as crop's).
  private var cutOutInteractionContext: CropInteractionContext?

  var isCutOutInteractionActive: Bool { selectedTool == .cutOut && isCutOutActive }

  /// True when the user may enter cut-out mode or commit a strip. Conflicts
  /// with crop (rect is in the same image coordinate space) and the combine /
  /// mockup surfaces, which own their own layout of the source image.
  var canApplyCutOut: Bool {
    hasImage && editorMode == .annotate && !isCombineMode
      && !isCropActive && !isCutoutProcessing && !isOCRProcessing
  }

  // MARK: - Mockup State

  @Published var mockupRotationX: Double = 0
  @Published var mockupRotationY: Double = 0
  @Published var mockupRotationZ: Double = 0
  @Published var mockupPerspective: Double = 0.5
  @Published var mockupShadowIntensity: Double = 0.3
  @Published var mockupCornerRadius: Double = 12
  @Published var mockupPadding: CGFloat = 40
  @Published var selectedMockupPresetId: UUID?

  /// Computed shadow properties for mockup
  var mockupShadowOffsetX: CGFloat { CGFloat(mockupRotationY) * 0.8 }
  var mockupShadowOffsetY: CGFloat { CGFloat(mockupRotationX) * 0.5 + 8 }
  var mockupShadowRadius: CGFloat { CGFloat(20 * (1.1 - mockupPerspective) * mockupShadowIntensity * 2) }
  var isCropInteractionActive: Bool { selectedTool == .crop && isCropActive }

  /// Apply mockup preset
  func applyMockupPreset(_ preset: MockupPreset) {
    DiagnosticLogger.shared.log(.info, .annotate, "Mockup preset applied", context: ["id": preset.id.uuidString])
    mockupRotationX = preset.rotationX
    mockupRotationY = preset.rotationY
    mockupRotationZ = preset.rotationZ
    mockupPerspective = preset.perspective
    mockupPadding = preset.padding
    selectedMockupPresetId = preset.id
    hasUnsavedChanges = true
  }

  /// Reset mockup to defaults
  func resetMockup() {
    DiagnosticLogger.shared.log(.info, .annotate, "Mockup reset")
    mockupRotationX = 0
    mockupRotationY = 0
    mockupRotationZ = 0
    mockupPerspective = 0.5
    mockupShadowIntensity = 0.3
    mockupCornerRadius = 12
    mockupPadding = 40
    selectedMockupPresetId = nil
  }

  // MARK: - Unsaved Changes Tracking

  /// Whether canvas has modifications not yet saved to disk
  @Published var hasUnsavedChanges: Bool = false

  // MARK: - Undo/Redo

  @Published var canUndo: Bool = false
  @Published var canRedo: Bool = false

  private var undoStack: [UndoEntry] = [] {
    didSet { undoGeneration &+= 1 }
  }
  private var redoStack: [UndoEntry] = []
  /// Changes whenever the undo stack changes, so callers can tell whether "their" checkpoint
  /// is still on top (the AI prompt's Undo).
  private(set) var undoGeneration = 0
  private var textEditingUndoTransaction: TextEditingUndoTransaction?

  init(
    image: NSImage,
    url: URL,
    quickAccessItemId: UUID? = nil,
    cloudURL: URL? = nil,
    cloudKey: String? = nil,
    isCloudStale: Bool = false,
    defaults: UserDefaults = .standard,
    canvasPresetStore: AnnotateCanvasPresetStore? = nil,
    appliesDefaultCanvasPresetOnNewImages: Bool = true
  ) {
    self.defaults = defaults
    self.canvasPresetStore = canvasPresetStore ?? AnnotateCanvasPresetStore.shared
    self.appliesDefaultCanvasPresetOnNewImages = appliesDefaultCanvasPresetOnNewImages
    self.sourceImage = image
    self.loadedSourceImage = image
    self.sourceURL = url
    self.quickAccessItemId = quickAccessItemId
    self.cloudURL = cloudURL
    self.cloudKey = cloudKey
    self.isCloudStale = isCloudStale
    self.dragToAppPreparationState = .ready
    self.isCropEdgeSnappingEnabled =
      defaults.object(forKey: PreferencesKeys.annotateCropSnapToEdgesEnabled) as? Bool ?? true
    self.isHighlighterTextSnappingEnabled =
      defaults.object(forKey: PreferencesKeys.annotateHighlighterTextSnappingEnabled) as? Bool ?? true
    self.measureAxis = defaults.string(forKey: PreferencesKeys.annotateMeasureAxis).flatMap(MeasureAxis.init(rawValue:)) ?? .both
    self.magnifierStyle = Self.loadMagnifierStyle(from: defaults)
    self.measureUnit = defaults.string(forKey: PreferencesKeys.annotateMeasureUnit).flatMap(MeasureUnit.init(rawValue:)) ?? .points
    self.blurType = defaults.string(forKey: PreferencesKeys.annotateLastBlurType).flatMap(BlurType.init(rawValue:)) ?? .pixelated
    self.recentBackdropPayload = AnnotateBeautifyStyle.remembered(defaults: defaults)?.payload
    loadSharedAnnotationColor()
    loadSharedAnnotationParameterDefaults()
    loadAnnotationToolProperties()
    loadCanvasPresets()
    observeCanvasAutoExpandPreference()
    applyDefaultCanvasPresetForNewImageIfNeeded()
  }

  /// Empty initializer for drag-drop workflow
  init(
    defaults: UserDefaults = .standard,
    canvasPresetStore: AnnotateCanvasPresetStore? = nil,
    appliesDefaultCanvasPresetOnNewImages: Bool = true
  ) {
    self.defaults = defaults
    self.canvasPresetStore = canvasPresetStore ?? AnnotateCanvasPresetStore.shared
    self.appliesDefaultCanvasPresetOnNewImages = appliesDefaultCanvasPresetOnNewImages
    self.sourceImage = nil
    self.sourceURL = nil
    self.quickAccessItemId = nil
    self.cloudURL = nil
    self.cloudKey = nil
    self.dragToAppPreparationState = .unavailable
    self.isCropEdgeSnappingEnabled =
      defaults.object(forKey: PreferencesKeys.annotateCropSnapToEdgesEnabled) as? Bool ?? true
    self.isHighlighterTextSnappingEnabled =
      defaults.object(forKey: PreferencesKeys.annotateHighlighterTextSnappingEnabled) as? Bool ?? true
    self.measureAxis = defaults.string(forKey: PreferencesKeys.annotateMeasureAxis).flatMap(MeasureAxis.init(rawValue:)) ?? .both
    self.magnifierStyle = Self.loadMagnifierStyle(from: defaults)
    self.measureUnit = defaults.string(forKey: PreferencesKeys.annotateMeasureUnit).flatMap(MeasureUnit.init(rawValue:)) ?? .points
    self.blurType = defaults.string(forKey: PreferencesKeys.annotateLastBlurType).flatMap(BlurType.init(rawValue:)) ?? .pixelated
    self.recentBackdropPayload = AnnotateBeautifyStyle.remembered(defaults: defaults)?.payload
    loadSharedAnnotationColor()
    loadSharedAnnotationParameterDefaults()
    loadAnnotationToolProperties()
    loadCanvasPresets()
    observeCanvasAutoExpandPreference()
  }

  // MARK: - Image Loading

  /// Load image from URL with Retina scaling
  func loadImage(from url: URL) {
    DiagnosticLogger.shared.log(.info, .annotate, "Loading image from URL", context: ["file": url.lastPathComponent])
    guard let image = Self.loadImageWithCorrectScale(from: url) else {
      DiagnosticLogger.shared.log(.error, .annotate, "Failed to load image", context: ["file": url.lastPathComponent])
      return
    }
    resetCanvasForNewBaseImage(image: image, url: url)
  }

  /// Load image directly
  func loadImage(_ image: NSImage, url: URL? = nil) {
    DiagnosticLogger.shared.log(.info, .annotate, "Loading image directly", context: [
      "size": "\(Int(image.size.width))x\(Int(image.size.height))",
      "url": url?.lastPathComponent ?? "nil"
    ])
    resetCanvasForNewBaseImage(image: image, url: url)
  }

  /// Bind a captured image and file URL into a pre-warmed standby editor state.
  func bindCaptureImage(
    _ image: NSImage,
    url: URL,
    quickAccessItemId: UUID? = nil,
    cloudURL: URL? = nil,
    cloudKey: String? = nil,
    isCloudStale: Bool = false,
    applyDefaultPreset: Bool
  ) {
    self.quickAccessItemId = quickAccessItemId
    self.cloudURL = cloudURL
    self.cloudKey = cloudKey
    self.isCloudStale = isCloudStale
    reloadPersistedToolDefaults()
    resetCanvasForNewBaseImage(image: image, url: url)
    if applyDefaultPreset {
      applyDefaultCanvasPresetForNewImageIfNeeded(forcing: true)
    }
  }

  /// Refreshes persisted tool defaults before reusing a pre-warmed standby window so
  /// edits made in another editor or inline capture overlay are immediately picked up.
  private func reloadPersistedToolDefaults() {
    isCropEdgeSnappingEnabled =
      defaults.object(forKey: PreferencesKeys.annotateCropSnapToEdgesEnabled) as? Bool ?? true
    isHighlighterTextSnappingEnabled =
      defaults.object(forKey: PreferencesKeys.annotateHighlighterTextSnappingEnabled) as? Bool ?? true
    measureAxis = defaults.string(forKey: PreferencesKeys.annotateMeasureAxis).flatMap(MeasureAxis.init(rawValue:)) ?? .both
    magnifierStyle = Self.loadMagnifierStyle(from: defaults)
    measureUnit = defaults.string(forKey: PreferencesKeys.annotateMeasureUnit).flatMap(MeasureUnit.init(rawValue:)) ?? .points
    blurType = defaults.string(forKey: PreferencesKeys.annotateLastBlurType).flatMap(BlurType.init(rawValue:)) ?? .pixelated
    recentBackdropPayload = AnnotateBeautifyStyle.remembered(defaults: defaults)?.payload
    loadSharedAnnotationColor()
    loadSharedAnnotationParameterDefaults()
    loadAnnotationToolProperties()
    syncActiveToolProperties()
  }

  /// Replace the backing screenshot while keeping editable annotations.
  /// Used by inline area annotate when the selected region moves or resizes.
  func replaceSourceImagePreservingAnnotations(_ image: NSImage, annotationOffset: CGPoint = .zero) {
    // An auto-redact scan in flight was computed against the old image's coordinates.
    cancelSensitiveRedactionScan()
    cancelChatRedactionScan()
    sourceImage = image
    if annotationOffset != .zero {
      translateAnnotations(dx: annotationOffset.x, dy: annotationOffset.y)
    }
    cutoutImage = nil
    isCutoutApplied = false
    isCutoutProcessing = false
    cutoutErrorMessage = nil
    activeCutoutOperationID = nil
    cropRect = nil
    originalCropRect = nil
    cropInteractionContext = nil
    isCropActive = false
    cutOutInteractionContext = nil
    isCutOutActive = false
    cutOutPreviewStrip = nil
    selectedTool = switch selectedTool {
    case .crop, .cutOut: AnnotationToolType.selection
    default: selectedTool
    }
  }

  /// Import an image from a file URL.
  /// - Returns: true if import succeeded.
  @discardableResult
  func importImage(from url: URL) -> Bool {
    guard let image = Self.loadImageWithCorrectScale(from: url) else { return false }
    if !hasImage {
      loadImage(image, url: url)
      return true
    }

    addImportedImage(image, sourceData: Self.readImageData(from: url))
    return true
  }

  /// Import an image object. If the editor has no base image, this becomes the base image.
  /// Otherwise it is appended as a movable embedded-image layer.
  /// - Returns: true if import succeeded.
  @discardableResult
  func importImage(_ image: NSImage, sourceURL: URL? = nil, sourceData: Data? = nil) -> Bool {
    if !hasImage {
      loadImage(image, url: sourceURL)
      return true
    }

    addImportedImage(image, sourceData: sourceData)
    return true
  }

  /// Append an additional image layer into the current annotation canvas.
  func addImportedImage(_ image: NSImage, sourceData: Data? = nil) {
    guard hasImage else {
      loadImage(image, url: nil)
      return
    }

    let imageSize = normalizedCanvasImageSize(for: image)
    guard imageSize.width > 0, imageSize.height > 0 else { return }

    activateCombineMode()

    let placementBounds = importedImagePlacementBounds(for: imageSize)

    saveState()
    let layerID = insertEmbeddedImageLayer(image, sourceData: sourceData, bounds: placementBounds)
    freeCombineBoundsByAnnotationID[layerID] = placementBounds
    refreshCombineLayout()
    selectedAnnotationId = layerID
    editingTextAnnotationId = nil
    selectedTool = .selection
    hasUnsavedChanges = true
    updateImportWarningIfNeeded()
  }

  /// Store `image` as an embedded asset and append its layer. No undo checkpoint,
  /// layout pass or selection change; callers own those.
  func insertEmbeddedImageLayer(_ image: NSImage, sourceData: Data?, bounds: CGRect) -> UUID {
    let assetId = UUID()
    embeddedImageAssets[assetId] = image
    if let sourceData {
      embeddedImageSourceData[assetId] = sourceData
      embeddedImageSnapshotCacheData[assetId] = sourceData
    }
    embeddedImageCGImageCache.removeValue(forKey: assetId)
    let item = AnnotationItem(
      type: .embeddedImage(assetId),
      bounds: bounds,
      properties: AnnotationProperties(strokeColor: .clear, fillColor: .clear, strokeWidth: 1)
    )
    annotations.append(item)
    return item.id
  }

  /// Overlay frame for an image of `size`: at most `maxCoverage` of the host image on
  /// each side (never upscaled), centred on `center` and kept inside the host.
  static func overlayBounds(
    for size: CGSize,
    centeredAt center: CGPoint,
    within host: CGRect,
    maxCoverage: CGFloat = 0.5
  ) -> CGRect {
    guard size.width > 0, size.height > 0 else { return CGRect(origin: center, size: .zero) }
    let scale = min(
      host.width * maxCoverage / size.width,
      host.height * maxCoverage / size.height,
      1
    )
    let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
    var origin = CGPoint(x: center.x - target.width / 2, y: center.y - target.height / 2)
    origin.x = min(max(origin.x, host.minX), max(host.maxX - target.width, host.minX))
    origin.y = min(max(origin.y, host.minY), max(host.maxY - target.height, host.minY))
    return CGRect(origin: origin, size: target)
  }

  func embeddedImage(for assetId: UUID) -> NSImage? {
    embeddedImageAssets[assetId]
  }

  func embeddedCGImage(for assetId: UUID) -> CGImage? {
    if let cached = embeddedImageCGImageCache[assetId] {
      return cached
    }
    guard let image = embeddedImageAssets[assetId],
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      return nil
    }
    embeddedImageCGImageCache[assetId] = cgImage
    return cgImage
  }

  /// Freeze every render input into a value-type snapshot so final-image rendering can run
  /// off the main actor. Warms lazy caches (embedded CGImage) and resolves main-bound
  /// resources (sandboxed wallpaper disk access, CI blur) before copying.
  func makeRenderSnapshot() -> AnnotateRenderSnapshot? {
    // Full-resolution adjusted pixels, never a live-preview downscale: preview matches export.
    guard let sourceImage = exportSourceImage() else { return nil }

    // Warm the lazy CGImage cache for every embedded asset referenced by annotations,
    // then freeze plain dictionary copies (off-main render must be read-only).
    for annotation in annotations {
      if case .embeddedImage(let assetId) = annotation.type {
        _ = embeddedCGImage(for: assetId)
      }
    }

    // Pre-resolve the background image for the active style (mirrors the exporter's
    // resolve logic: blurred preferred when the effect is active / for .blurred style).
    let resolvedBackgroundImage: NSImage?
    switch backgroundStyle {
    case .wallpaper(let url) where url.scheme != "preset":
      if let customBlur = wallpaperAdjustments.customBlurRadius {
        resolvedBackgroundImage = customBlur > 0.1
          ? blurredBackgroundImage(for: url)
          : backgroundImage(for: url)
      } else {
        resolvedBackgroundImage = isBlurredBackgroundEffectActive
          ? blurredBackgroundImage(for: url)
          : backgroundImage(for: url)
      }
    case .blurred(let url):
      resolvedBackgroundImage = blurredBackgroundImage(for: url)
    default:
      resolvedBackgroundImage = nil
    }

    return AnnotateRenderSnapshot(
      sourceImage: sourceImage,
      editorMode: editorMode,
      isCombineMode: isCombineMode,
      effectiveContentBounds: effectiveContentBounds,
      // Applied crop and/or auto-expanded canvas: the exporter crops (or extends) to it.
      cropRect: isCombineMode ? cropRect : appliedCanvasRect,
      // The single choke point for every flattened output (save, copy, drag, upload, mockup).
      annotations: includesTranslationsInExport ? annotations : annotations.filter { !$0.type.isTranslation },
      embeddedImages: embeddedImageAssets,
      embeddedCGImages: embeddedImageCGImageCache,
      backgroundStyle: backgroundStyle,
      isBlurredBackgroundEffectActive: isBlurredBackgroundEffectActive,
      blurredBackgroundEffect: blurredBackgroundEffect,
      resolvedBackgroundImage: resolvedBackgroundImage,
      backdropSpec: resolvedBackdropSpec,
      canvasFill: isCombineMode ? nil : canvasFillColor,
      frameStyle: frameStyle,
      frameTitle: frameTitle,
      canvasWatermark: canvasWatermark,
      lightingStyle: lightingStyle,
      lightingIntensity: lightingIntensity,
      usesAmbientShadow: usesAmbientShadow,
      wallpaperAdjustments: wallpaperAdjustments,
      padding: padding,
      cornerRadius: cornerRadius,
      innerScreenshotCornerRadius: isCombineMode ? 0 : innerScreenshotCornerRadius,
      outerCornerRadius: resolvedOuterCornerRadius,
      shadowIntensity: shadowIntensity,
      imageAlignment: imageAlignment,
      aspectRatio: aspectRatio,
      aspectRatioOrientation: aspectRatioOrientation,
      mockupRotationX: mockupRotationX,
      mockupRotationY: mockupRotationY,
      mockupRotationZ: mockupRotationZ,
      mockupPerspective: mockupPerspective,
      mockupShadowRadius: mockupShadowRadius,
      mockupShadowOffsetX: mockupShadowOffsetX,
      mockupShadowOffsetY: mockupShadowOffsetY
    )
  }

  func restoreEmbeddedImageAssets(from snapshot: [UUID: Data]) {
    var restored: [UUID: NSImage] = [:]
    for (assetId, data) in snapshot {
      guard let image = NSImage(data: data) else { continue }
      restored[assetId] = image
    }
    embeddedImageAssets = restored
    embeddedImageSourceData = snapshot
    embeddedImageSnapshotCacheData = snapshot
    embeddedImageCGImageCache.removeAll()
    // Prune only when annotations are already populated. Controllers restore assets BEFORE
    // assigning annotations, so pruning here would key off an empty annotation list and wipe
    // every restored asset — collapsing a stitched combine session back to the base image.
    // The persisted snapshot only ever contains in-use assets, so skipping prune is safe.
    if !annotations.isEmpty {
      pruneUnusedEmbeddedAssets()
    }
    updateImportWarningIfNeeded()
  }

  func embeddedImageAssetsSnapshotData() -> [UUID: Data] {
    let startedAt = CFAbsoluteTimeGetCurrent()
    pruneUnusedEmbeddedAssets()
    var result: [UUID: Data] = [:]
    let usedAssetIds = usedEmbeddedImageAssetIDs()
    for assetId in usedAssetIds {
      if let sourceData = embeddedImageSourceData[assetId] {
        result[assetId] = sourceData
        continue
      }
      if let cachedData = embeddedImageSnapshotCacheData[assetId] {
        result[assetId] = cachedData
        continue
      }
      guard let image = embeddedImageAssets[assetId] else { continue }
      if let tiffData = image.tiffRepresentation {
        embeddedImageSnapshotCacheData[assetId] = tiffData
        result[assetId] = tiffData
        continue
      }
      guard let pngData = Self.pngData(from: image) else { continue }
      embeddedImageSnapshotCacheData[assetId] = pngData
      result[assetId] = pngData
    }

    let durationMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
    let totalBytes = result.values.reduce(0) { $0 + $1.count }
    DiagnosticLogger.shared.log(.debug, .annotate, "Embedded image snapshot serialized", context: [
      "assets": "\(result.count)",
      "bytes": "\(totalBytes)",
      "durationMs": "\(durationMs)"
    ])
    return result
  }

  func pruneUnusedEmbeddedAssets() {
    let usedAssetIds = usedEmbeddedImageAssetIDs()
    embeddedImageAssets = embeddedImageAssets.filter { usedAssetIds.contains($0.key) }
    embeddedImageSourceData = embeddedImageSourceData.filter { usedAssetIds.contains($0.key) }
    embeddedImageSnapshotCacheData = embeddedImageSnapshotCacheData.filter { usedAssetIds.contains($0.key) }
    embeddedImageCGImageCache = embeddedImageCGImageCache.filter { usedAssetIds.contains($0.key) }
  }

  func consumeImportWarningMessage() {
    importWarningMessage = nil
  }

  func setDragToAppPreparationState(_ newState: DragToAppPreparationState) {
    guard dragToAppPreparationState != newState else { return }
    dragToAppPreparationState = newState
  }

  private func resetCanvasForNewBaseImage(image: NSImage, url: URL?) {
    let shouldApplyDefaultPreset = !hasImage
    resetBackgroundCutoutState(markUnsaved: false)
    resetImageAdjustmentsForNewImage()
    cancelSensitiveRedactionScan()
    cancelChatRedactionScan()
    cancelAutoTranslate()
    endTranslateAreaSelection()
    cancelInPlaceTextSurgery()
    autoTranslateNotice = nil
    isPeekingOriginalTranslations = false
    sourceImage = image
    loadedSourceImage = image
    transformedSourceImageDataCache = nil
    sourceURL = url
    // Reset annotations for new image
    annotations.removeAll()
    embeddedImageAssets.removeAll()
    embeddedImageSourceData.removeAll()
    embeddedImageSnapshotCacheData.removeAll()
    embeddedImageCGImageCache.removeAll()
    isCombineMode = false
    combineMode = .freeCanvas
    combineDirection = .smart
    combineResolvedDirection = .horizontal
    combineGap = 0
    combineContentBounds = CGRect(origin: .zero, size: image.size)
    frozenCanvasBounds = nil
    liveCanvasBounds = nil
    freeCombineBoundsByAnnotationID.removeAll()
    combineStitchGrid = nil
    combineOverlayIDs.removeAll()
    combineDropPreview = nil
    selectedAnnotationId = nil
    editingTextAnnotationId = nil
    undoStack.removeAll()
    redoStack.removeAll()
    canUndo = false
    canRedo = false

    // Reset crop for new image
    cropRect = nil
    cropBaselineFootprints = [:]
    originalCropRect = nil
    cropInteractionContext = nil
    isCropActive = false
    cutOutInteractionContext = nil
    isCutOutActive = false
    cutOutPreviewStrip = nil
    editorMode = .annotate
    hasUnsavedChanges = false
    isDefaultCanvasPresetAutoApplied = false
    importWarningMessage = nil
    lastImportWarningSignature = nil
    dragToAppPreparationState = url == nil ? .preparing : .ready

    if shouldApplyDefaultPreset {
      applyDefaultCanvasPresetForNewImageIfNeeded()
    }
  }

  // MARK: - Background Cutout

  func extractText() {
    guard canExtractText, let image = effectiveSourceImage else { return }

    let operationID = UUID()
    let imageID = ObjectIdentifier(image)
    activeOCROperationID = operationID
    isOCRProcessing = true
    ocrToast = AppToastManager.shared.show(
      message: L10n.OCR.extractingContent,
      style: .info,
      duration: nil,
      variant: .compact,
      iconMode: .spinner
    )
    DiagnosticLogger.shared.log(.info, .ocr, "Annotate OCR started", context: [
      "width": "\(Int(image.size.width))",
      "height": "\(Int(image.size.height))"
    ])

    Task { [weak self] in
      do {
        let text = try await OCRService.shared.recognizeText(
          from: image,
          preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
          contentType: .interfaceText
        )

        guard let self, self.finishOCRExtraction(operationID: operationID, imageID: imageID) else { return }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
          DiagnosticLogger.shared.log(.warning, .ocr, "Annotate OCR found no text")
          OCRResultNotifier.shared.report(.noText)
          return
        }

        ClipboardHelper.copyText(text)
        DiagnosticLogger.shared.log(.info, .ocr, "Annotate OCR text copied to clipboard", context: [
          "chars": "\(text.count)"
        ])
        OCRResultNotifier.shared.report(.copied(text))
      } catch OCRError.noTextFound {
        guard let self, self.finishOCRExtraction(operationID: operationID, imageID: imageID) else { return }
        DiagnosticLogger.shared.log(.warning, .ocr, "Annotate OCR found no text")
        OCRResultNotifier.shared.report(.noText)
      } catch {
        guard let self, self.finishOCRExtraction(operationID: operationID, imageID: imageID) else { return }
        DiagnosticLogger.shared.logError(.ocr, error, "Annotate OCR failed")
        OCRResultNotifier.shared.report(.failure(for: error))
      }
    }
  }

  private func finishOCRExtraction(operationID: UUID, imageID: ObjectIdentifier) -> Bool {
    guard activeOCROperationID == operationID,
          effectiveSourceImage.map({ ObjectIdentifier($0) }) == imageID else { return false }
    activeOCROperationID = nil
    isOCRProcessing = false
    if let ocrToast {
      AppToastManager.shared.dismiss(ocrToast)
      self.ocrToast = nil
    }
    return true
  }

  private func cancelOCRExtraction() {
    activeOCROperationID = nil
    isOCRProcessing = false
    if let ocrToast {
      AppToastManager.shared.dismiss(ocrToast)
      self.ocrToast = nil
    }
  }

  func autoRedactSensitiveData(
    preferredBlurType: BlurType? = nil,
    policyOverride: AnnotateRedactionPolicy? = nil
  ) {
    let preferredLanguageIdentifier = AppLanguageManager.shared.activeOCRLanguageIdentifier
    let activePolicy = policyOverride ?? AnnotateRedactionPolicy.load()
    let resolvedBlurType = preferredBlurType ?? activePolicy.defaultBlurType
    runAutoRedactionScan(
      scanningMessage: L10n.AnnotateUI.autoRedactionScanning,
      noMatchesMessage: L10n.AnnotateUI.autoRedactionNoMatches,
      logName: "Sensitive redaction scan",
      preferredBlurType: resolvedBlurType
    ) { image in
      try await AnnotateSensitiveRedactionService.shared.detectRegions(
        in: image,
        preferredLanguageIdentifier: preferredLanguageIdentifier,
        policy: activePolicy
      )
    }
  }

  /// Vision face/person detection → one blur item per detection, in one undo checkpoint.
  func autoRedactVisual(_ target: AnnotateVisualRedactionTarget) {
    runAutoRedactionScan(
      scanningMessage: L10n.AnnotateUI.autoRedactionScanning(target),
      noMatchesMessage: L10n.AnnotateUI.autoRedactionNoMatches(target),
      logName: "Visual redaction scan (\(target.rawValue))",
      preferredBlurType: nil
    ) { image in
      try await AnnotateSensitiveRedactionService.shared.detectVisualRegions(in: image, target: target)
    }
  }

  private func runAutoRedactionScan(
    scanningMessage: String,
    noMatchesMessage: String,
    logName: String,
    preferredBlurType: BlurType?,
    detect: @escaping (NSImage) async throws -> AnnotateSensitiveRedactionResult
  ) {
    guard !isAnyAutoRedactionScanning else { return }
    guard let image = effectiveSourceImage else {
      showSensitiveRedactionToast(message: L10n.AnnotateUI.autoRedactionImageUnavailable, style: .warning)
      return
    }

    if editingTextAnnotationId != nil {
      commitTextEditing()
    }

    let operationID = UUID()
    activeSensitiveRedactionOperationID = operationID
    isSensitiveRedactionScanning = true
    sensitiveRedactionToast = AppToastManager.shared.show(
      message: scanningMessage,
      style: .info,
      duration: nil,
      variant: .compact,
      iconMode: .spinner
    )

    Task {
      do {
        let result = try await detect(image)
        guard activeSensitiveRedactionOperationID == operationID else { return }

        isSensitiveRedactionScanning = false
        activeSensitiveRedactionOperationID = nil

        let insertedCount = applySensitiveRedactionRegions(result.regions, preferredBlurType: preferredBlurType)
        if insertedCount == 0 {
          updateSensitiveRedactionToast(message: noMatchesMessage, style: .warning)
        } else if let breakdown = AnnotateRedactionPolicy.summaryBreakdown(for: result.regions.map(\.kind)) {
          updateSensitiveRedactionToast(
            message: L10n.SuperAnnotate.redactionCompleteBreakdown(insertedCount, breakdown),
            style: .success
          )
        } else {
          updateSensitiveRedactionToast(
            message: L10n.AnnotateUI.autoRedactionComplete(insertedCount),
            style: .success
          )
        }

        DiagnosticLogger.shared.log(.info, .annotate, "\(logName) completed", context: [
          "regions": "\(insertedCount)"
        ])
      } catch {
        guard activeSensitiveRedactionOperationID == operationID else { return }

        isSensitiveRedactionScanning = false
        activeSensitiveRedactionOperationID = nil
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        updateSensitiveRedactionToast(message: message, style: .error)
        DiagnosticLogger.shared.log(.error, .annotate, "\(logName) failed", context: [
          "error": String(describing: type(of: error))
        ])
      }
    }
  }

  @discardableResult
  func applySensitiveRedactionRegions(
    _ regions: [AnnotateSensitiveRedactionRegion],
    preferredBlurType: BlurType? = nil
  ) -> Int {
    let clampedRegions = regions
      .map { region in
        AnnotateSensitiveRedactionRegion(
          kind: region.kind,
          bounds: region.bounds.standardized.intersection(sourceImageBounds).standardized,
          confidence: region.confidence
        )
      }
      .filter { !$0.bounds.isEmpty && $0.bounds.width >= 2 && $0.bounds.height >= 2 }

    guard !clampedRegions.isEmpty else { return 0 }

    saveState()
    let blurProperties = annotationCreationProperties(for: .blur)
    let redactionBlurType = preferredBlurType ?? blurType
    let newAnnotations = clampedRegions.map { region in
      AnnotationItem(
        type: .blur(redactionBlurType),
        bounds: region.bounds,
        properties: blurProperties
      )
    }

    annotations.append(contentsOf: newAnnotations)
    setSelectedAnnotationIds([])
    selectedTool = .selection
    finishTextEditing()
    return newAnnotations.count
  }

  private func cancelSensitiveRedactionScan() {
    activeSensitiveRedactionOperationID = nil
    isSensitiveRedactionScanning = false
    if let toast = sensitiveRedactionToast {
      AppToastManager.shared.dismiss(toast)
      sensitiveRedactionToast = nil
    }
  }

  private func showSensitiveRedactionToast(message: String, style: AppToastStyle) {
    AppToastManager.shared.show(
      message: message,
      style: style,
      variant: .compact
    )
  }

  private func updateSensitiveRedactionToast(message: String, style: AppToastStyle) {
    if let toast = sensitiveRedactionToast {
      AppToastManager.shared.update(
        toast,
        message: message,
        style: style,
        duration: 2.5,
        variant: .compact
      )
      sensitiveRedactionToast = nil
    } else {
      showSensitiveRedactionToast(message: message, style: style)
    }
  }

  func toggleBackgroundCutout() {
    if isCutoutApplied {
      resetBackgroundCutoutState(markUnsaved: true)
    } else {
      applyBackgroundCutout()
    }
  }

  func applyBackgroundCutout() {
    guard !isCutoutProcessing else { return }

    guard canUseBackgroundCutout else {
      cutoutErrorMessage = ForegroundCutoutError.unsupportedOS.localizedDescription
      return
    }

    guard let sourceImage,
          let sourceCGImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      cutoutErrorMessage = "Unable to load image data for background cutout."
      return
    }

    let operationID = UUID()
    activeCutoutOperationID = operationID
    clearCutoutAutoCropTracking()
    isCutoutProcessing = true
    cutoutErrorMessage = nil

    Task {
      do {
        let cutoutResult = try await ForegroundCutoutService.shared.extractForegroundResult(from: sourceCGImage)

        guard activeCutoutOperationID == operationID else { return }
        cutoutImage = NSImage(cgImage: cutoutResult.fullCanvasImage, size: sourceImage.size)
        isCutoutApplied = true
        isCutoutProcessing = false
        applyCutoutSuggestedAutoCropIfNeeded(
          cutoutResult: cutoutResult,
          sourceCGImage: sourceCGImage,
          autoCropEnabled: isBackgroundCutoutAutoCropEnabled
        )
        hasUnsavedChanges = true
      } catch {
        guard activeCutoutOperationID == operationID else { return }
        isCutoutProcessing = false

        if let localizedError = error as? LocalizedError, let message = localizedError.errorDescription {
          cutoutErrorMessage = message
        } else {
          cutoutErrorMessage = error.localizedDescription
        }
      }
    }
  }

  func resetBackgroundCutoutState(markUnsaved: Bool) {
    activeCutoutOperationID = nil
    isCutoutProcessing = false
    revertCutoutAutoCropIfNeeded()
    clearCutoutAutoCropTracking()
    cutoutImage = nil
    isCutoutApplied = false
    cutoutErrorMessage = nil

    if markUnsaved {
      hasUnsavedChanges = true
    }
  }

  /// Snapshot cutout state for Quick Access session caching.
  func cutoutSnapshot() -> (
    isApplied: Bool,
    cutoutImageData: Data?,
    didAutoApplyCrop: Bool,
    autoAppliedCropRect: CGRect?
  ) {
    guard isCutoutApplied, let cutoutImage else { return (false, nil, false, nil) }
    guard let cutoutImageData = Self.pngData(from: cutoutImage) else {
      DiagnosticLogger.shared.log(.warning, .annotate, "Cutout snapshot skipped: PNG encoding failed")
      return (false, nil, false, nil)
    }
    return (
      true,
      cutoutImageData,
      didCutoutAutoApplyCrop,
      didCutoutAutoApplyCrop ? cutoutAutoAppliedCropRect : nil
    )
  }

  /// Restore cutout state from Quick Access session cache.
  func restoreBackgroundCutout(
    isApplied: Bool,
    cutoutImageData: Data?,
    didAutoApplyCrop: Bool = false,
    autoAppliedCropRect: CGRect? = nil
  ) {
    activeCutoutOperationID = nil
    isCutoutProcessing = false
    cutoutErrorMessage = nil

    guard isApplied,
          let cutoutImageData,
          let restoredImage = NSImage(data: cutoutImageData) else {
      cutoutImage = nil
      isCutoutApplied = false
      clearCutoutAutoCropTracking()
      return
    }

    if let sourceImage {
      restoredImage.size = sourceImage.size
    }
    cutoutImage = restoredImage
    isCutoutApplied = true
    if didAutoApplyCrop, let autoAppliedCropRect {
      didCutoutAutoApplyCrop = true
      cutoutAutoAppliedCropRect = autoAppliedCropRect
    } else {
      clearCutoutAutoCropTracking()
    }
  }

  private func applyCutoutSuggestedAutoCropIfNeeded(
    cutoutResult: ForegroundCutoutResult,
    sourceCGImage: CGImage,
    autoCropEnabled: Bool
  ) {
    guard autoCropEnabled else { return }
    guard cropRect == nil, !isCropActive else { return }
    guard cutoutResult.autoCropDecision == .suggested,
          let suggestedPixelRect = cutoutResult.suggestedAutoCropRect else { return }

    let convertedRect = Self.convertAutoCropRectToImageCoordinates(
      pixelRectTopLeft: suggestedPixelRect,
      sourceImageSize: sourceImage?.size ?? .zero,
      sourcePixelSize: CGSize(width: sourceCGImage.width, height: sourceCGImage.height)
    )
    guard !convertedRect.isEmpty else { return }

    let clampedRect = constrainCropToImageBounds(convertedRect)
    cropRect = clampedRect
    didCutoutAutoApplyCrop = true
    cutoutAutoAppliedCropRect = clampedRect
    // Acts as a crop: annotations it cuts do not grow the canvas back out.
    captureCropBaseline()
  }

  private func revertCutoutAutoCropIfNeeded() {
    guard didCutoutAutoApplyCrop,
          let autoCropRect = cutoutAutoAppliedCropRect,
          let currentCropRect = cropRect else { return }
    if Self.rectApproximatelyEqual(currentCropRect, autoCropRect) {
      cropRect = nil
      isCropActive = false
    }
  }

  private func clearCutoutAutoCropTracking() {
    didCutoutAutoApplyCrop = false
    cutoutAutoAppliedCropRect = nil
  }

  private static func rectApproximatelyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 0.5) -> Bool {
    abs(lhs.origin.x - rhs.origin.x) <= tolerance &&
      abs(lhs.origin.y - rhs.origin.y) <= tolerance &&
      abs(lhs.width - rhs.width) <= tolerance &&
      abs(lhs.height - rhs.height) <= tolerance
  }

  private static func convertAutoCropRectToImageCoordinates(
    pixelRectTopLeft: CGRect,
    sourceImageSize: CGSize,
    sourcePixelSize: CGSize
  ) -> CGRect {
    guard sourceImageSize.width > 0,
          sourceImageSize.height > 0,
          sourcePixelSize.width > 0,
          sourcePixelSize.height > 0 else { return .zero }

    let scaleX = sourceImageSize.width / sourcePixelSize.width
    let scaleY = sourceImageSize.height / sourcePixelSize.height

    let x = pixelRectTopLeft.origin.x * scaleX
    let width = pixelRectTopLeft.width * scaleX
    let height = pixelRectTopLeft.height * scaleY
    let topY = pixelRectTopLeft.origin.y * scaleY
    let y = sourceImageSize.height - topY - height

    return CGRect(x: x, y: y, width: width, height: height)
  }

  private static func pngData(from image: NSImage) -> Data? {
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let bitmap = NSBitmapImageRep(cgImage: cgImage)
    return bitmap.representation(using: .png, properties: [:])
  }

  /// Load image and adjust logical size for the density recorded in the file itself.
  static func loadImageWithCorrectScale(from url: URL) -> NSImage? {
    guard let data = SandboxFileAccessManager.shared.withScopedAccess(to: url, {
      try? Data(contentsOf: url)
    }) else { return nil }
    return loadImageWithCorrectScale(from: data)
  }

  /// Decodes an image from already-read file bytes and applies its DPI density metadata
  /// without re-reading the file from disk.
  static func loadImageWithCorrectScale(from data: Data) -> NSImage? {
    guard let image = NSImage(data: data) else { return nil }

    // Prefer the file's own DPI metadata (Rockshot writes scale × 72 DPI on save) so
    // native-density (1×) captures keep their authored logical size on any display
    // arrangement. Files without usable DPI (e.g. WebP) fall back to the legacy
    // main-screen heuristic.
    let scaleFactor = fileDensityScaleFactor(from: data)
      ?? NSScreen.main?.backingScaleFactor ?? 2.0
    if let normalizedSize = normalizedRetinaLogicalSizeIfNeeded(for: image, scaleFactor: scaleFactor) {
      image.size = normalizedSize
    }

    return image
  }

  /// Pixel density carried by the image file's own DPI metadata (DPI ÷ 72), read
  /// via ImageIO. Returns nil when the file has no usable DPI information, letting
  /// callers apply a fallback heuristic.
  static func fileDensityScaleFactor(from url: URL) -> CGFloat? {
    SandboxFileAccessManager.shared.withScopedAccess(to: url) {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      return densityScaleFactor(from: source)
    }
  }

  static func fileDensityScaleFactor(from data: Data) -> CGFloat? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return densityScaleFactor(from: source)
  }

  private static func densityScaleFactor(from source: CGImageSource) -> CGFloat? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let dpiWidth = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue,
          let dpiHeight = (properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue,
          dpiWidth > 0, dpiHeight > 0 else {
      return nil
    }
    let scale = max(dpiWidth, dpiHeight) / 72.0
    guard scale.isFinite, scale > 0 else { return nil }
    return CGFloat(scale)
  }

  /// Exposed (internal) for unit-testing the density-normalization branches.
  static func normalizedRetinaLogicalSizeIfNeeded(
    for image: NSImage,
    scaleFactor: CGFloat
  ) -> NSSize? {
    guard scaleFactor > 1 else { return nil }
    guard let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else {
      return nil
    }

    let pixelWidth = CGFloat(rep.pixelsWide)
    let pixelHeight = CGFloat(rep.pixelsHigh)
    let currentSize = image.size
    let expectedSize = NSSize(
      width: pixelWidth / scaleFactor,
      height: pixelHeight / scaleFactor
    )

    let isAlreadyScaled =
      abs(currentSize.width - expectedSize.width) < 0.5 &&
      abs(currentSize.height - expectedSize.height) < 0.5
    if isAlreadyScaled {
      return nil
    }

    let isUnscaledLogicalSize =
      abs(currentSize.width - pixelWidth) < 0.5 &&
      abs(currentSize.height - pixelHeight) < 0.5
    return isUnscaledLogicalSize ? expectedSize : nil
  }

  private static func readImageData(from url: URL) -> Data? {
    SandboxFileAccessManager.shared.withScopedAccess(to: url) {
      try? Data(contentsOf: url, options: .mappedIfSafe)
    }
  }

  private func usedEmbeddedImageAssetIDs() -> Set<UUID> {
    Set(annotations.compactMap { annotation -> UUID? in
      guard case .embeddedImage(let assetId) = annotation.type else { return nil }
      return assetId
    })
  }

  private func totalEmbeddedImagePixelCount(for assetIds: Set<UUID>) -> Int64 {
    assetIds.reduce(into: Int64(0)) { total, assetId in
      guard let image = embeddedImageAssets[assetId] else { return }
      if let rep = image.representations.first {
        total += Int64(rep.pixelsWide) * Int64(rep.pixelsHigh)
        return
      }
      if let cgImage = embeddedCGImage(for: assetId) {
        total += Int64(cgImage.width) * Int64(cgImage.height)
        return
      }
      total += Int64(max(image.size.width, 0) * max(image.size.height, 0))
    }
  }

  private func updateImportWarningIfNeeded() {
    let usedAssetIds = usedEmbeddedImageAssetIDs()
    let layerCount = usedAssetIds.count
    let totalPixelCount = totalEmbeddedImagePixelCount(for: usedAssetIds)

    let shouldWarnByCount = layerCount > Self.importedImageCountWarningThreshold
    let shouldWarnByPixels = totalPixelCount > Self.importedImagePixelBudgetWarningThreshold
    guard shouldWarnByCount || shouldWarnByPixels else {
      lastImportWarningSignature = nil
      importWarningMessage = nil
      return
    }

    let totalMegaPixels = Double(totalPixelCount) / 1_000_000
    let warning = "Performance warning: imported layers \(layerCount), total ~\(String(format: "%.1f", totalMegaPixels))MP. Canvas may be less smooth."
    let signature = "\(layerCount)-\(totalPixelCount)"

    guard signature != lastImportWarningSignature else { return }
    lastImportWarningSignature = signature
    importWarningMessage = warning
    DiagnosticLogger.shared.log(.warning, .annotate, "Imported image budget warning", context: [
      "layers": "\(layerCount)",
      "pixels": "\(totalPixelCount)",
      "thresholdPixels": "\(Self.importedImagePixelBudgetWarningThreshold)"
    ])
  }

  private func normalizedCanvasImageSize(for image: NSImage) -> CGSize {
    if image.size.width > 0, image.size.height > 0 {
      return image.size
    }

    guard let rep = image.representations.first else { return .zero }
    return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
  }

  private func embeddedImageAnnotationIDs() -> [UUID] {
    annotations.compactMap { annotation in
      guard case .embeddedImage = annotation.type else { return nil }
      return annotation.id
    }
  }

  /// Base layer plus stitched (non-overlay) embedded images, in annotation order.
  private func stitchedLayoutItems() -> [CombineImagesLayoutItem] {
    var items = [
      CombineImagesLayoutItem(
        id: Self.combineBaseLayerID,
        size: CGSize(width: imageWidth, height: imageHeight)
      )
    ]
    guard isCombineMode else { return items }
    for annotation in annotations where !combineOverlayIDs.contains(annotation.id) {
      guard case .embeddedImage(let assetID) = annotation.type,
            let image = embeddedImageAssets[assetID] else { continue }
      let size = normalizedCanvasImageSize(for: image)
      guard size.width > 0, size.height > 0 else { continue }
      items.append(CombineImagesLayoutItem(id: annotation.id, size: size))
    }
    return items
  }

  /// The arrangement Auto Stitch lays out: the hand-placed grid reconciled with the
  /// current layers, or a strip resolved from `combineDirection`.
  private func currentStitchGrid() -> CombineStitchGrid {
    currentStitchGrid(items: stitchedLayoutItems()).grid
  }

  private func currentStitchGrid(
    items: [CombineImagesLayoutItem]
  ) -> (grid: CombineStitchGrid, direction: CombineImagesDirection) {
    let ids = items.map(\.id)
    if var grid = combineStitchGrid {
      grid.reconcile(with: ids)
      return (grid, grid.stripDirection ?? .horizontal)
    }
    let direction = CombineImagesLayout.resolveDirection(
      requested: combineDirection,
      items: items,
      gap: combineGap
    )
    return (CombineStitchGrid.strip(ids, direction: direction), direction)
  }

  private func applyAutomaticCombineLayout() {
    guard isCombineMode, hasImage else { return }
    let items = stitchedLayoutItems()
    let (grid, direction) = currentStitchGrid(items: items)
    if combineStitchGrid != nil, combineStitchGrid != grid {
      combineStitchGrid = grid
    }
    let sizes = Dictionary(items.map { ($0.id, $0.size) }, uniquingKeysWith: { lhs, _ in lhs })
    let result = CombineImagesLayout.layout(
      grid: grid,
      sizes: sizes,
      anchorID: Self.combineBaseLayerID,
      gap: combineGap
    )
    combineResolvedDirection = direction
    for index in annotations.indices {
      guard case .embeddedImage = annotations[index].type,
            let bounds = result.boundsByID[annotations[index].id],
            annotations[index].bounds != bounds else { continue }
      annotations[index].bounds = bounds
    }
    let stitchedBounds = result.contentBounds.isEmpty ? sourceImageBounds : result.contentBounds
    combineContentBounds = unionWithFloatingCombineLayers(stitchedBounds)
  }

  /// Base image plus every embedded image in canvas space, base first: the images a drop
  /// can attach to (and must not cover), whether or not combine mode is active yet.
  private func combineImageLayerRects() -> [(id: UUID, rect: CGRect)] {
    var layers: [(id: UUID, rect: CGRect)] = [(Self.combineBaseLayerID, sourceImageBounds)]
    for annotation in annotations {
      guard case .embeddedImage = annotation.type else { continue }
      layers.append((annotation.id, annotation.bounds))
    }
    return layers
  }

  /// Frame for an image dropped on `edge` of `anchor`: matched to the anchor's height
  /// (left/right) or width (top/bottom) without upscaling, top- or left-aligned with it,
  /// one `gap` away. Pushed further out along the same side while it would overlap
  /// another image, so a second drop on a filled side queues up instead of covering it.
  static func besideBounds(
    for size: CGSize,
    edge: CombineStitchEdge,
    of anchor: CGRect,
    gap: CGFloat,
    avoiding occupied: [CGRect]
  ) -> CGRect {
    guard size.width > 0, size.height > 0 else { return CGRect(origin: anchor.origin, size: .zero) }
    let safeGap = max(0, gap)
    let scale = edge.isHorizontal
      ? min(anchor.height / size.height, 1)
      : min(anchor.width / size.width, 1)
    let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))

    // Canvas space is y-up: the visual top edge is maxY.
    var rect: CGRect
    switch edge {
    case .right:
      rect = CGRect(x: anchor.maxX + safeGap, y: anchor.maxY - target.height, width: target.width, height: target.height)
    case .left:
      rect = CGRect(x: anchor.minX - safeGap - target.width, y: anchor.maxY - target.height, width: target.width, height: target.height)
    case .top:
      rect = CGRect(x: anchor.minX, y: anchor.maxY + safeGap, width: target.width, height: target.height)
    case .bottom:
      rect = CGRect(x: anchor.minX, y: anchor.minY - safeGap - target.height, width: target.width, height: target.height)
    }

    // Bounded: each step moves past one obstacle, so it ends after at most one per image.
    for _ in 0 ... occupied.count {
      let blockers = occupied.filter { $0.intersects(rect.insetBy(dx: 0.5, dy: 0.5)) }
      guard !blockers.isEmpty else { break }
      switch edge {
      case .right:
        rect.origin.x = (blockers.map(\.maxX).max() ?? rect.minX) + safeGap
      case .left:
        rect.origin.x = (blockers.map(\.minX).min() ?? rect.maxX) - safeGap - rect.width
      case .top:
        rect.origin.y = (blockers.map(\.maxY).max() ?? rect.minY) + safeGap
      case .bottom:
        rect.origin.y = (blockers.map(\.minY).min() ?? rect.maxY) - safeGap - rect.height
      }
    }
    rect.origin = CGPoint(x: rect.origin.x.rounded(), y: rect.origin.y.rounded())
    return rect
  }

  /// Stitched layers in canvas space, base first. Outside combine mode only the base.
  private func stitchedLayerRects(excluding excludedID: UUID? = nil) -> [(id: UUID, rect: CGRect)] {
    var layers: [(id: UUID, rect: CGRect)] = [(Self.combineBaseLayerID, sourceImageBounds)]
    guard isCombineMode else { return layers }
    for annotation in annotations where annotation.id != excludedID {
      guard case .embeddedImage = annotation.type,
            !combineOverlayIDs.contains(annotation.id) else { continue }
      layers.append((annotation.id, annotation.bounds))
    }
    return layers
  }

  private func makeCombineDropPreview(for target: CombineDropTarget) -> CombineDropPreview? {
    let layers = combineImageLayerRects()
    switch target {
    case .overlay(let point):
      let host = layers.last { $0.rect.contains(point) }?.rect ?? sourceImageBounds
      return CombineDropPreview(target: target, highlightRect: host, insertionLine: nil)

    case .stitch(let anchor, let edge):
      guard let anchorRect = layers.first(where: { $0.id == anchor })?.rect else { return nil }
      // The dragged file's size is unknown until it drops; estimate with the anchor's
      // size so the line sits where the image will start (gap and push-past included).
      let span = Self.besideBounds(
        for: anchorRect.size,
        edge: edge,
        of: anchorRect,
        gap: combineGap,
        avoiding: layers.map(\.rect)
      )
      // Draw on the edge the image will sit against (the anchor, or the image it is
      // pushed past), which lies inside the current canvas so the clip never hides it.
      let gap = max(0, combineGap)
      let line: CombineInsertionLine
      switch edge {
      case .right:
        let x = span.minX - gap
        line = CombineInsertionLine(start: CGPoint(x: x, y: span.minY), end: CGPoint(x: x, y: span.maxY))
      case .left:
        let x = span.maxX + gap
        line = CombineInsertionLine(start: CGPoint(x: x, y: span.minY), end: CGPoint(x: x, y: span.maxY))
      case .top:
        let y = span.minY - gap
        line = CombineInsertionLine(start: CGPoint(x: span.minX, y: y), end: CGPoint(x: span.maxX, y: y))
      case .bottom:
        let y = span.maxY + gap
        line = CombineInsertionLine(start: CGPoint(x: span.minX, y: y), end: CGPoint(x: span.maxX, y: y))
      }
      return CombineDropPreview(target: target, highlightRect: anchorRect, insertionLine: line)
    }
  }

  private func captureCurrentFreeCombineBounds() {
    for annotation in annotations {
      guard case .embeddedImage = annotation.type else { continue }
      freeCombineBoundsByAnnotationID[annotation.id] = annotation.bounds
    }
  }

  private func restoreFreeCombineBounds() {
    for index in annotations.indices {
      guard case .embeddedImage = annotations[index].type else { continue }
      if let bounds = freeCombineBoundsByAnnotationID[annotations[index].id] {
        annotations[index].bounds = bounds
      } else {
        freeCombineBoundsByAnnotationID[annotations[index].id] = annotations[index].bounds
      }
    }
    updateCombineContentBounds()
  }

  private func updateCombineContentBounds() {
    guard isCombineMode else {
      combineContentBounds = sourceImageBounds
      return
    }
    guard combineMode == .freeCanvas else {
      applyAutomaticCombineLayout()
      return
    }
    // Free Canvas hugs every layer, so moving one past the edge grows the canvas.
    setCombineContentBounds(
      annotations
        .compactMap(Self.canvasFootprint(of:))
        .reduce(sourceImageBounds) { $0.union($1) }
    )
  }

  /// Recompute the canvas after layers moved, without re-running the Auto Stitch layout
  /// (a moved overlay or markup must not reshuffle the stitched images).
  func refreshCombineCanvasBounds() {
    guard isCombineMode else { return }
    if combineMode == .freeCanvas {
      updateCombineContentBounds()
      return
    }
    let layers = stitchedLayerRects()
    let stitchedBounds = layers.dropFirst().reduce(layers[0].rect) { $0.union($1.rect) }
    setCombineContentBounds(unionWithFloatingCombineLayers(stitchedBounds))
  }

  /// Publish only real changes: this runs on every annotations mutation.
  private func setCombineContentBounds(_ bounds: CGRect) {
    if combineContentBounds != bounds {
      combineContentBounds = bounds
    }
  }

  /// Auto Stitch result plus layers it does not place (overlays, markup), so moving
  /// those past the stitched edge grows the canvas instead of clipping them.
  private func unionWithFloatingCombineLayers(_ stitchedBounds: CGRect) -> CGRect {
    annotations.reduce(stitchedBounds) { result, annotation in
      if case .embeddedImage = annotation.type, !combineOverlayIDs.contains(annotation.id) {
        return result
      }
      guard let footprint = Self.canvasFootprint(of: annotation) else { return result }
      return result.union(footprint)
    }
  }

  private func importedImagePlacementBounds(for imageSize: CGSize) -> CGRect {
    if isCombineMode {
      // Same rule as dropping on the right edge of the rightmost image, so paste,
      // file import and drop all place images alike.
      let layers = combineImageLayerRects().map(\.rect)
      let anchor = layers.max { $0.maxX < $1.maxX } ?? sourceImageBounds
      return Self.besideBounds(for: imageSize, edge: .right, of: anchor, gap: combineGap, avoiding: layers)
    }

    let drawingBounds: CGRect
    if let cropRect = cropRect, !isCropActive {
      drawingBounds = cropRect
    } else {
      drawingBounds = CGRect(origin: .zero, size: CGSize(width: imageWidth, height: imageHeight))
    }

    let maxWidth = max(1, drawingBounds.width * Self.importedImageMaxCoverage)
    let maxHeight = max(1, drawingBounds.height * Self.importedImageMaxCoverage)
    let scale = min(maxWidth / imageSize.width, maxHeight / imageSize.height, 1)
    let targetSize = CGSize(
      width: max(1, imageSize.width * scale),
      height: max(1, imageSize.height * scale)
    )

    let existingEmbeddedCount = annotations.reduce(into: 0) { count, annotation in
      if case .embeddedImage = annotation.type {
        count += 1
      }
    }
    let cascade = CGFloat(existingEmbeddedCount) * Self.importedImageCascadeStep
    let baseX = drawingBounds.midX - targetSize.width / 2 + cascade
    let baseY = drawingBounds.midY - targetSize.height / 2 - cascade

    let minX = drawingBounds.minX
    let maxX = drawingBounds.maxX - targetSize.width
    let minY = drawingBounds.minY
    let maxY = drawingBounds.maxY - targetSize.height

    let clampedX = min(max(baseX, minX), maxX)
    let clampedY = min(max(baseY, minY), maxY)

    return CGRect(origin: CGPoint(x: clampedX, y: clampedY), size: targetSize)
  }

  // MARK: - Undo/Redo Methods

  /// Bounds undo memory; per-tick slider snapshots previously grew the stack
  /// without limit during a single drag (see issue #335).
  private static let maxUndoStackSize = 50

  func saveState() {
    flushPendingWheelTransaction()
    pushUndoSnapshot(currentSnapshot(), annotationCount: annotations.count)
  }

  /// Records an undo checkpoint for a change already applied to `annotations`, so callers
  /// can skip the checkpoint when the change turned out to be a no-op (AI prompt runs).
  func recordUndoCheckpoint(annotationsBeforeChange before: [AnnotationItem]) {
    flushPendingWheelTransaction()
    var snapshot = currentSnapshot()
    snapshot.annotations = before
    pushUndoSnapshot(snapshot, annotationCount: before.count)
  }

  func pushUndoSnapshot(_ snapshot: AnnotationSnapshot, annotationCount: Int) {
    DiagnosticLogger.shared.log(.debug, .annotate, "Undo checkpoint", context: ["annotations": "\(annotationCount)"])
    undoStack.append(.annotations(snapshot))
    capUndoStack()
    redoStack.removeAll()
    canUndo = true
    canRedo = false
    hasUnsavedChanges = true
  }

  private func pushImageTransformUndo(_ snapshot: ImageTransformSnapshot) {
    DiagnosticLogger.shared.log(.debug, .annotate, "Undo checkpoint", context: ["kind": "imageTransform"])
    undoStack.append(.imageTransform(snapshot))
    capUndoStack()
    redoStack.removeAll()
    canUndo = true
    canRedo = false
    hasUnsavedChanges = true
  }

  /// Records `previous` as one image-adjustment undo step (see AnnotateState+ImageAdjustments.swift).
  func pushImageAdjustmentsUndo(_ previous: ImageAdjustments) {
    DiagnosticLogger.shared.log(.debug, .annotate, "Undo checkpoint", context: ["kind": "imageAdjustments"])
    undoStack.append(.imageAdjustments(previous))
    capUndoStack()
    redoStack.removeAll()
    canUndo = true
    canRedo = false
    hasUnsavedChanges = true
  }

  private func capUndoStack() {
    if undoStack.count > Self.maxUndoStackSize {
      undoStack.removeFirst(undoStack.count - Self.maxUndoStackSize)
    }
  }

  func undo() {
    // An AI prompt run owns the top checkpoint while it works.
    guard !agent.isRunning else { return }
    flushPendingWheelTransaction()
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }
    DiagnosticLogger.shared.log(.debug, .annotate, "Undo", context: ["stackDepth": "\(undoStack.count)"])
    guard let previous = undoStack.popLast() else { return }
    switch previous {
    case .annotations(let snapshot):
      redoStack.append(.annotations(currentSnapshot()))
      applySnapshot(snapshot)
    case .imageTransform(let snapshot):
      redoStack.append(.imageTransform(currentImageTransformSnapshot()))
      applyImageTransformSnapshot(snapshot)
    case .imageAdjustments(let previous):
      redoStack.append(.imageAdjustments(imageAdjustments))
      applyImageAdjustmentsFromUndo(previous)
    }
    canUndo = !undoStack.isEmpty
    canRedo = true
  }

  func redo() {
    guard !agent.isRunning else { return }
    flushPendingWheelTransaction()
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }
    DiagnosticLogger.shared.log(.debug, .annotate, "Redo", context: ["stackDepth": "\(redoStack.count)"])
    guard let next = redoStack.popLast() else { return }
    switch next {
    case .annotations(let snapshot):
      undoStack.append(.annotations(currentSnapshot()))
      applySnapshot(snapshot)
    case .imageTransform(let snapshot):
      undoStack.append(.imageTransform(currentImageTransformSnapshot()))
      applyImageTransformSnapshot(snapshot)
    case .imageAdjustments(let next):
      undoStack.append(.imageAdjustments(imageAdjustments))
      applyImageAdjustmentsFromUndo(next)
    }
    canUndo = true
    canRedo = !redoStack.isEmpty
  }

  func currentSnapshot() -> AnnotationSnapshot {
    AnnotationSnapshot(
      annotations: annotations,
      embeddedImageAssets: embeddedImageAssets,
      embeddedImageSourceData: embeddedImageSourceData,
      embeddedImageSnapshotCacheData: embeddedImageSnapshotCacheData,
      autoSizingTextAnnotationIDs: autoSizingTextAnnotationIDs,
      freeCombineBoundsByAnnotationID: freeCombineBoundsByAnnotationID,
      combineStitchGrid: combineStitchGrid,
      combineOverlayIDs: combineOverlayIDs,
      selectedAnnotationIds: selectedAnnotationIds
    )
  }

  private func currentImageTransformSnapshot() -> ImageTransformSnapshot {
    ImageTransformSnapshot(
      sourceImage: sourceImage,
      cutoutImage: cutoutImage,
      isCutoutApplied: isCutoutApplied,
      embeddedImageAssets: embeddedImageAssets,
      embeddedImageSourceData: embeddedImageSourceData,
      embeddedImageSnapshotCacheData: embeddedImageSnapshotCacheData,
      annotations: annotations,
      cropRect: cropRect,
      originalCropRect: originalCropRect,
      cropAspectRatio: cropAspectRatio,
      isCropPortraitOrientation: isCropPortraitOrientation,
      didCutoutAutoApplyCrop: didCutoutAutoApplyCrop,
      cutoutAutoAppliedCropRect: cutoutAutoAppliedCropRect,
      cropBaselineFootprints: cropBaselineFootprints
    )
  }

  func beginTextEditing(id: UUID, recordsUndo: Bool = true) {
    flushPendingWheelTransaction()
    if let activeId = editingTextAnnotationId, activeId != id {
      commitTextEditing()
    }

    if recordsUndo,
       let annotation = annotations.first(where: { $0.id == id }),
       case .text(let text) = annotation.type {
      textEditingUndoTransaction = TextEditingUndoTransaction(
        annotationId: id,
        snapshotBeforeEdit: currentSnapshot(),
        originalText: text
      )
    } else {
      textEditingUndoTransaction = nil
    }

    editingTextAnnotationId = id
  }

  func useAutomaticTextWidth(for id: UUID) {
    guard let annotation = annotations.first(where: { $0.id == id }),
          case .text = annotation.type else { return }
    autoSizingTextAnnotationIDs.insert(id)
  }

  func finishTextEditing() {
    editingTextAnnotationId = nil
  }

  private func recordTextEditingUndoIfNeeded(id: UUID, newText: String) {
    guard var transaction = textEditingUndoTransaction,
          transaction.annotationId == id,
          !transaction.didRecordUndo,
          transaction.originalText != newText else { return }

    pushUndoSnapshot(
      transaction.snapshotBeforeEdit,
      annotationCount: transaction.snapshotBeforeEdit.annotations.count
    )
    transaction.didRecordUndo = true
    textEditingUndoTransaction = transaction
  }

  private func applySnapshot(_ snapshot: AnnotationSnapshot) {
    annotations = snapshot.annotations
    embeddedImageAssets = snapshot.embeddedImageAssets
    embeddedImageSourceData = snapshot.embeddedImageSourceData
    embeddedImageSnapshotCacheData = snapshot.embeddedImageSnapshotCacheData
    embeddedImageCGImageCache.removeAll()
    autoSizingTextAnnotationIDs = snapshot.autoSizingTextAnnotationIDs
    freeCombineBoundsByAnnotationID = snapshot.freeCombineBoundsByAnnotationID
    combineStitchGrid = snapshot.combineStitchGrid
    combineOverlayIDs = snapshot.combineOverlayIDs
    pruneUnusedEmbeddedAssets()
    updateImportWarningIfNeeded()

    let validAnnotationIds = Set(annotations.map(\.id))
    setSelectedAnnotationIds(snapshot.selectedAnnotationIds.intersection(validAnnotationIds))

    if let editingTextAnnotationId,
       !annotations.contains(where: { $0.id == editingTextAnnotationId }) {
      self.editingTextAnnotationId = nil
    }
    refreshCombineLayout()
  }

  private func applyImageTransformSnapshot(_ snapshot: ImageTransformSnapshot) {
    sourceImage = snapshot.sourceImage
    cutoutImage = snapshot.cutoutImage
    isCutoutApplied = snapshot.isCutoutApplied
    embeddedImageAssets = snapshot.embeddedImageAssets
    embeddedImageSourceData = snapshot.embeddedImageSourceData
    embeddedImageSnapshotCacheData = snapshot.embeddedImageSnapshotCacheData
    embeddedImageCGImageCache.removeAll()
    annotations = snapshot.annotations
    cropRect = snapshot.cropRect
    originalCropRect = snapshot.originalCropRect
    cropAspectRatio = snapshot.cropAspectRatio
    isCropPortraitOrientation = snapshot.isCropPortraitOrientation
    didCutoutAutoApplyCrop = snapshot.didCutoutAutoApplyCrop
    cutoutAutoAppliedCropRect = snapshot.cutoutAutoAppliedCropRect
    cropBaselineFootprints = snapshot.cropBaselineFootprints

    // Rotation is gated on `!isCropActive` (see `canRotateImage`), so any rotation snapshot
    // by definition represents a non-crop state. If the user enters crop mode and then
    // undoes the rotation, we must clear the crop interaction so it doesn't keep editing
    // against the differently-sized restored image with stale bounds.
    if isCropActive {
      isCropActive = false
      isCropResizing = false
      isCropShiftLocked = false
      cropInteractionContext = nil
      shouldRestoreSidebarAfterCropInteraction = false
      if selectedTool == .crop {
        selectedTool = .selection
      }
    }

    // An undo restores a differently-sized image; a stale strip would propose
    // the wrong band, so drop the preview while cut-out stays in mode.
    if cutOutPreviewStrip != nil {
      cutOutPreviewStrip = nil
    }

    pruneUnusedEmbeddedAssets()
    updateImportWarningIfNeeded()

    let validAnnotationIds = Set(annotations.map(\.id))
    setSelectedAnnotationIds(selectedAnnotationIds.intersection(validAnnotationIds))

    if let editingTextAnnotationId,
       !annotations.contains(where: { $0.id == editingTextAnnotationId }) {
      self.editingTextAnnotationId = nil
    }
  }

  // MARK: - Rotation

  /// True when the user can rotate the source image 90°. Disabled while no image is loaded,
  /// in combine mode, while crop or cut-out is being actively edited, or while background-cutout / in-place text is in flight.
  var canRotateImage: Bool {
    hasImage && !isCombineMode && !isCropActive && !isCutOutActive && !isCutoutProcessing && !isInPlaceTextProcessing
  }

  /// Rotate the source image 90° clockwise (or counter-clockwise) and bring all annotations,
  /// crop bounds, embedded image layers, and cutout state along for the ride. Pushes a
  /// dedicated rotation undo entry so this transform can be reversed without touching the
  /// annotation-only undo path.
  func rotateImage(clockwise: Bool) {
    guard canRotateImage,
          let source = sourceImage,
          let rotatedSource = source.rotated90(clockwise: clockwise) else {
      return
    }

    cancelInPlaceTextSurgery()
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }

    DiagnosticLogger.shared.log(.info, .annotate, "Image rotated", context: [
      "direction": clockwise ? "clockwise" : "counterclockwise",
      "oldSize": "\(Int(imageWidth))x\(Int(imageHeight))"
    ])

    let oldSize = CGSize(width: imageWidth, height: imageHeight)
    pushImageTransformUndo(currentImageTransformSnapshot())
    let cropPinnedIDs = cropPinnedAnnotationIDs

    sourceImage = rotatedSource
    if let cutoutImage {
      self.cutoutImage = cutoutImage.rotated90(clockwise: clockwise)
    }

    // Rotate each embedded image asset so the rendered bitmap matches the rotated bounds, and
    // invalidate the serialised data caches so persistence re-encodes from the rotated NSImage.
    for (assetId, image) in embeddedImageAssets {
      guard let rotatedAsset = image.rotated90(clockwise: clockwise) else { continue }
      embeddedImageAssets[assetId] = rotatedAsset
      embeddedImageSourceData.removeValue(forKey: assetId)
      embeddedImageSnapshotCacheData.removeValue(forKey: assetId)
    }
    embeddedImageCGImageCache.removeAll()

    annotations = annotations.map { rotateAnnotation($0, oldSize: oldSize, clockwise: clockwise) }

    cropRect = cropRect.map { AnnotateImageRotation.rotateRect($0, oldSize: oldSize, clockwise: clockwise) }
    originalCropRect = originalCropRect.map { AnnotateImageRotation.rotateRect($0, oldSize: oldSize, clockwise: clockwise) }
    cutoutAutoAppliedCropRect = cutoutAutoAppliedCropRect.map {
      AnnotateImageRotation.rotateRect($0, oldSize: oldSize, clockwise: clockwise)
    }

    // Aspect-ratio presets such as 16:9 keep their identity but the physical orientation flips.
    if cropAspectRatio != .free, cropAspectRatio != .square {
      isCropPortraitOrientation.toggle()
    }

    captureCropBaseline(for: cropPinnedIDs)
    hasUnsavedChanges = true
  }

  private func rotateAnnotation(
    _ annotation: AnnotationItem,
    oldSize: CGSize,
    clockwise: Bool
  ) -> AnnotationItem {
    var rotated = annotation
    rotated.bounds = AnnotateImageRotation.rotateRect(annotation.bounds, oldSize: oldSize, clockwise: clockwise)

    switch annotation.type {
    case .arrow(let geometry):
      let newStart = AnnotateImageRotation.rotatePoint(geometry.start, oldSize: oldSize, clockwise: clockwise)
      let newEnd = AnnotateImageRotation.rotatePoint(geometry.end, oldSize: oldSize, clockwise: clockwise)
      let newControl = geometry.resolvedControlPoint.map {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      }
      rotated.type = .arrow(ArrowGeometry(
        start: newStart,
        end: newEnd,
        style: geometry.style,
        controlPoint: newControl,
        waypoints: geometry.waypoints.map {
          AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
        },
        cornerRadius: geometry.cornerRadius,
        arrowType: geometry.arrowType,
        startHead: geometry.startHead,
        endHead: geometry.endHead,
        hasOutline: geometry.hasOutline
      ))
      if case .arrow(let updatedGeometry) = rotated.type {
        rotated.bounds = updatedGeometry.bounds()
      }

    case .line(let start, let end):
      let newStart = AnnotateImageRotation.rotatePoint(start, oldSize: oldSize, clockwise: clockwise)
      let newEnd = AnnotateImageRotation.rotatePoint(end, oldSize: oldSize, clockwise: clockwise)
      rotated.type = .line(start: newStart, end: newEnd)

    case .path(let points):
      rotated.type = .path(points.map {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      })

    case .highlight(let points):
      rotated.type = .highlight(points.map {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      })

    case .text:
      rotated.bounds = AnnotateImageRotation.rotateLayoutRectPreservingSize(
        annotation.bounds,
        oldSize: oldSize,
        clockwise: clockwise
      )
      rotated.properties.calloutTailTarget = annotation.properties.calloutTailTarget.map {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      }

    case .translation, .stamp:
      rotated.bounds = AnnotateImageRotation.rotateLayoutRectPreservingSize(
        annotation.bounds,
        oldSize: oldSize,
        clockwise: clockwise
      )

    case .counter:
      rotated.properties.counterArrowTarget = annotation.properties.counterArrowTarget.map {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      }

    case .measurement(let geometry):
      rotated.type = .measurement(geometry.rotated {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      })

    case .magnifier(let geometry):
      // The lens is the rotated `bounds` above; the source turns with the pixels.
      rotated.type = .magnifier(geometry.movingSource {
        AnnotateImageRotation.rotatePoint($0, oldSize: oldSize, clockwise: clockwise)
      })

    case .rectangle, .filledRectangle, .oval, .blur, .watermark, .embeddedImage, .spotlight:
      // Bounds-only annotations: the rotated `bounds` above is the full transform we need.
      // Watermark `rotationDegrees` is user-controlled and clamped to ±45°, so we leave it
      // unchanged while moving the watermark region with the canvas.
      break
    }

    return rotated
  }

  // MARK: - Flip

  /// Mirror the source image across `axis` and bring annotations, crop bounds, embedded image
  /// layers and cutout state along. Shares the rotation gate and undo entry type, so it is
  /// reversible without touching the annotation-only undo path.
  ///
  /// Text and watermark glyphs are never mirrored: only their placement moves, so they stay
  /// readable after the flip.
  func flipImage(_ axis: AnnotateImageFlipAxis) {
    guard canRotateImage,
          let source = sourceImage,
          let flippedSource = source.flipped(axis) else {
      return
    }

    cancelInPlaceTextSurgery()
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }

    DiagnosticLogger.shared.log(.info, .annotate, "Image flipped", context: [
      "axis": axis.rawValue,
      "size": "\(Int(imageWidth))x\(Int(imageHeight))"
    ])

    let size = CGSize(width: imageWidth, height: imageHeight)
    pushImageTransformUndo(currentImageTransformSnapshot())
    let cropPinnedIDs = cropPinnedAnnotationIDs

    sourceImage = flippedSource
    if let cutoutImage {
      self.cutoutImage = cutoutImage.flipped(axis)
    }

    for (assetId, image) in embeddedImageAssets {
      guard let flippedAsset = image.flipped(axis) else { continue }
      embeddedImageAssets[assetId] = flippedAsset
      embeddedImageSourceData.removeValue(forKey: assetId)
      embeddedImageSnapshotCacheData.removeValue(forKey: assetId)
    }
    embeddedImageCGImageCache.removeAll()

    annotations = annotations.map { flipAnnotation($0, size: size, axis: axis) }

    cropRect = cropRect.map { AnnotateImageRotation.flipRect($0, size: size, axis: axis) }
    originalCropRect = originalCropRect.map { AnnotateImageRotation.flipRect($0, size: size, axis: axis) }
    cutoutAutoAppliedCropRect = cutoutAutoAppliedCropRect.map {
      AnnotateImageRotation.flipRect($0, size: size, axis: axis)
    }

    captureCropBaseline(for: cropPinnedIDs)
    hasUnsavedChanges = true
  }

  private func flipAnnotation(
    _ annotation: AnnotationItem,
    size: CGSize,
    axis: AnnotateImageFlipAxis
  ) -> AnnotationItem {
    let flipPoint = { AnnotateImageRotation.flipPoint($0, size: size, axis: axis) }
    var flipped = annotation
    // A mirror preserves dimensions, so this one call also moves text layout boxes correctly.
    flipped.bounds = AnnotateImageRotation.flipRect(annotation.bounds, size: size, axis: axis)

    switch annotation.type {
    case .arrow(let geometry):
      let newGeometry = ArrowGeometry(
        start: flipPoint(geometry.start),
        end: flipPoint(geometry.end),
        style: geometry.style,
        controlPoint: geometry.resolvedControlPoint.map(flipPoint),
        waypoints: geometry.waypoints.map(flipPoint),
        cornerRadius: geometry.cornerRadius,
        arrowType: geometry.arrowType,
        startHead: geometry.startHead,
        endHead: geometry.endHead,
        hasOutline: geometry.hasOutline
      )
      flipped.type = .arrow(newGeometry)
      flipped.bounds = newGeometry.bounds()

    case .line(let start, let end):
      flipped.type = .line(start: flipPoint(start), end: flipPoint(end))

    case .path(let points):
      flipped.type = .path(points.map(flipPoint))

    case .highlight(let points):
      flipped.type = .highlight(points.map(flipPoint))

    case .counter:
      flipped.properties.counterArrowTarget = annotation.properties.counterArrowTarget.map(flipPoint)

    case .measurement(let geometry):
      flipped.type = .measurement(geometry.mirrored(flipPoint))

    case .magnifier(let geometry):
      flipped.type = .magnifier(geometry.movingSource(flipPoint))

    case .text:
      flipped.properties.calloutTailTarget = annotation.properties.calloutTailTarget.map(flipPoint)

    case .rectangle, .filledRectangle, .oval, .blur, .watermark, .embeddedImage, .spotlight, .translation, .stamp:
      // Bounds-only annotations: the mirrored `bounds` above is the full transform we need.
      // Embedded image bitmaps were mirrored with the assets above.
      break
    }

    // A mirror reverses the turning direction: M·R(θ) = R(−θ)·M. Watermarks keep their
    // own user-set tilt, like they do for 90° rotation.
    if annotation.type.supportsRotation, annotation.properties.rotationDegrees != 0 {
      flipped.properties.rotationDegrees = annotation.type.clampedRotationDegrees(
        -annotation.properties.rotationDegrees
      )
    }

    return flipped
  }

  // MARK: - Counter

  /// Derive next counter value from existing annotations.
  /// This ensures undo/redo correctly adjusts future counter values.
  func nextCounterValue() -> Int {
    let maxExisting = annotations.compactMap { annotation -> Int? in
      if case .counter(let v) = annotation.type { return v }
      return nil
    }.max() ?? 0
    return maxExisting + 1
  }

  // MARK: - Crop Methods

  /// Collapse sidebar when user starts interacting with crop UI.
  func collapseSidebarForCropInteraction() {
    guard showSidebar else { return }
    shouldRestoreSidebarAfterCropInteraction = true
    withAnimation(.easeInOut(duration: 0.2)) {
      showSidebar = false
    }
  }

  /// Restore sidebar when crop interaction ends.
  func restoreSidebarAfterCropInteractionIfNeeded() {
    guard shouldRestoreSidebarAfterCropInteraction else { return }
    shouldRestoreSidebarAfterCropInteraction = false

    guard !showSidebar else { return }
    withAnimation(.easeInOut(duration: 0.2)) {
      showSidebar = true
    }
  }

  /// Activate crop tool from direct user interaction (toolbar/shortcut/canvas).
  func beginCropInteraction() {
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }
    if cropInteractionContext == nil {
      cropInteractionContext = CropInteractionContext(
        selectedTool: selectedTool == .crop ? .selection : selectedTool,
        selectedAnnotationIds: selectedAnnotationIds,
        cropRect: cropRect,
        didCutoutAutoApplyCrop: didCutoutAutoApplyCrop,
        cutoutAutoAppliedCropRect: cutoutAutoAppliedCropRect
      )
    }

    collapseSidebarForCropInteraction()
    deselectAnnotation()
    selectedTool = .crop

    guard hasImage else { return }

    if let grownCanvas = autoExpandedCanvasRect {
      // Start from what the user sees: the grown canvas, so Return keeps it and
      // the handles (or auto-crop) can tighten it.
      cropRect = grownCanvas
      originalCropRect = grownCanvas
      isCropActive = true
    } else if cropRect == nil {
      initializeCrop()
    } else if let cropRect {
      originalCropRect = cropRect
      isCropActive = true
    }

    isCropResizing = false
    isCropShiftLocked = false

    prepareCropEdgeProfileIfNeeded()
  }

  /// Initialize crop to full image bounds
  func initializeCrop() {
    DiagnosticLogger.shared.log(.info, .annotate, "Crop initialized", context: ["imageSize": "\(Int(imageWidth))x\(Int(imageHeight))"])
    let fullImageRect = CGRect(origin: .zero, size: CGSize(width: imageWidth, height: imageHeight))
    cropRect = fullImageRect
    originalCropRect = fullImageRect  // Save original for aspect ratio calculations
    isCropActive = true
  }

  /// Apply crop (confirm) - keeps cropRect for export
  func applyCrop() {
    DiagnosticLogger.shared.log(.info, .annotate, "Crop applied", context: [
      "rect": cropRect.map { "\(Int($0.width))x\(Int($0.height))" } ?? "nil"
    ])
    let previousCropRect = cropInteractionContext?.cropRect
    if previousCropRect != cropRect {
      let preCropSnapshot = ImageTransformSnapshot(
        sourceImage: sourceImage,
        cutoutImage: cutoutImage,
        isCutoutApplied: isCutoutApplied,
        embeddedImageAssets: embeddedImageAssets,
        embeddedImageSourceData: embeddedImageSourceData,
        embeddedImageSnapshotCacheData: embeddedImageSnapshotCacheData,
        annotations: annotations,
        cropRect: previousCropRect,
        originalCropRect: nil,
        cropAspectRatio: cropAspectRatio,
        isCropPortraitOrientation: isCropPortraitOrientation,
        didCutoutAutoApplyCrop: cropInteractionContext?.didCutoutAutoApplyCrop ?? didCutoutAutoApplyCrop,
        cutoutAutoAppliedCropRect: cropInteractionContext?.cutoutAutoAppliedCropRect ?? cutoutAutoAppliedCropRect,
        cropBaselineFootprints: cropBaselineFootprints
      )
      pushImageTransformUndo(preCropSnapshot)
    }
    if didCutoutAutoApplyCrop,
       let currentCropRect = cropRect,
       let autoCropRect = cutoutAutoAppliedCropRect,
       !Self.rectApproximatelyEqual(currentCropRect, autoCropRect) {
      clearCutoutAutoCropTracking()
    }
    isCropActive = false
    // The crop is now the canvas: items it cuts stay cut until touched again.
    captureCropBaseline()
    hasUnsavedChanges = true
    restoreSidebarAfterCropInteractionIfNeeded()
  }

  /// Apply crop and return to the context active before crop mode.
  func confirmCropInteraction() {
    applyCrop()
    restoreContextAfterCropInteraction()
  }

  /// Reset unsaved changes flag after successful save
  func markAsSaved() {
    hasUnsavedChanges = false
    isDefaultCanvasPresetAutoApplied = false
  }

  /// Cancel crop and reset
  func cancelCrop() {
    DiagnosticLogger.shared.log(.info, .annotate, "Crop cancelled")

    if let context = cropInteractionContext {
      cropRect = context.cropRect
      didCutoutAutoApplyCrop = context.didCutoutAutoApplyCrop
      cutoutAutoAppliedCropRect = context.cutoutAutoAppliedCropRect
    } else {
      cropRect = nil
      clearCutoutAutoCropTracking()
    }

    originalCropRect = nil
    isCropActive = false
    isCropResizing = false
    isCropShiftLocked = false
    restoreSidebarAfterCropInteractionIfNeeded()
    restoreContextAfterCropInteraction()
  }

  /// Reset crop to nil
  func resetCrop() {
    cropRect = nil
    originalCropRect = nil
    cropInteractionContext = nil
    isCropActive = false
    clearCutoutAutoCropTracking()
    cropAspectRatio = .free
    isCropPortraitOrientation = false
    isCropResizing = false
    isCropShiftLocked = false
  }

  /// Revert the active crop rect to the original image bounds while staying in crop mode.
  func revertCropToOriginalBounds() {
    guard hasImage else { return }

    DiagnosticLogger.shared.log(.info, .annotate, "Crop reverted to original bounds")
    let fullImageRect = sourceImageBounds
    cropRect = fullImageRect
    originalCropRect = fullImageRect
    cropAspectRatio = .free
    isCropPortraitOrientation = false
    isCropActive = true
    isCropResizing = false
    isCropShiftLocked = false
    clearCutoutAutoCropTracking()
  }

  /// Apply aspect ratio to current crop rect
  func applyCropAspectRatio(_ ratio: CropAspectRatio) {
    cropAspectRatio = ratio

    // Use original crop rect as base to prevent shrinking
    guard var rect = originalCropRect ?? cropRect, ratio != .free else { return }

    let targetRatio = ratio.effectiveRatio(isPortrait: isCropPortraitOrientation)
    let currentRatio = rect.width / rect.height

    if currentRatio > targetRatio {
      // Too wide, reduce width
      let newWidth = rect.height * targetRatio
      rect.origin.x += (rect.width - newWidth) / 2
      rect.size.width = newWidth
    } else {
      // Too tall, reduce height
      let newHeight = rect.width / targetRatio
      rect.origin.y += (rect.height - newHeight) / 2
      rect.size.height = newHeight
    }

    let constrainedRect = constrainCropToImageBounds(rect)
    if didCutoutAutoApplyCrop,
       let autoCropRect = cutoutAutoAppliedCropRect,
       !Self.rectApproximatelyEqual(constrainedRect, autoCropRect) {
      clearCutoutAutoCropTracking()
    }
    cropRect = constrainedRect
  }

  /// Toggle crop orientation between landscape and portrait
  func toggleCropOrientation() {
    guard cropAspectRatio != .free, cropAspectRatio != .square else { return }
    isCropPortraitOrientation.toggle()
    applyCropAspectRatio(cropAspectRatio)
  }

  private func restoreContextAfterCropInteraction() {
    let context = cropInteractionContext
    cropInteractionContext = nil
    originalCropRect = nil

    let restoredTool: AnnotationToolType
    switch context?.selectedTool {
    case .crop, .cutOut, nil: restoredTool = .selection
    case .some(let tool): restoredTool = tool
    }
    selectedTool = restoredTool
    setSelectedAnnotationIds(context?.selectedAnnotationIds ?? [])
  }

  // MARK: - Cut Out

  /// Activate cut-out from direct user interaction (toolbar/shortcut/canvas).
  /// Mirrors `beginCropInteraction()`: stash the pre-mode context, collapse the
  /// sidebar, deselect, and force the tool.
  func beginCutOutInteraction() {
    guard canApplyCutOut else { return }
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }
    if cutOutInteractionContext == nil {
      cutOutInteractionContext = CropInteractionContext(
        selectedTool: selectedTool == .cutOut ? .selection : selectedTool,
        selectedAnnotationIds: selectedAnnotationIds,
        cropRect: cropRect,
        didCutoutAutoApplyCrop: didCutoutAutoApplyCrop,
        cutoutAutoAppliedCropRect: cutoutAutoAppliedCropRect
      )
    }

    collapseSidebarForCropInteraction()
    deselectAnnotation()
    selectedTool = .cutOut
    isCutOutActive = true
  }

  /// Preview/update the strip being drawn (image points, full-crossing).
  func updateCutOutStrip(_ rect: CGRect) {
    // A drag still in flight after Esc/Cancel must not resurrect a strip.
    guard canApplyCutOut, isCutOutInteractionActive else { return }
    cutOutPreviewStrip = rect.standardized.isNull ? nil : rect.standardized
  }

  /// Esc handling while cut-out owns the editor: the first press discards the
  /// drawn strip and keeps the mode, the next one leaves the mode. Never lets
  /// Esc fall through to closing the window.
  func cancelCutOutInteraction() {
    guard isCutOutInteractionActive else { return }
    if cutOutPreviewStrip != nil {
      cutOutPreviewStrip = nil
      return
    }
    cancelCutOut()
  }

  /// Leave cut-out mode and restore the tool/selection captured at entry.
  func cancelCutOut() {
    cutOutPreviewStrip = nil
    isCutOutActive = false
    restoreSidebarAfterCropInteractionIfNeeded()

    // Read the context before `selectedTool`'s didSet also clears it.
    let context = cutOutInteractionContext
    cutOutInteractionContext = nil
    guard let context else { return }
    selectedTool = context.selectedTool == .cutOut ? .selection : context.selectedTool
    setSelectedAnnotationIds(context.selectedAnnotationIds)
  }

  /// Commit the drawn strip: cut/insert the source image (and background
  /// cutout overlay), translate the content on the far side, push one
  /// image-transform undo entry, and stay in mode so several strips can be
  /// processed in a row.
  func commitCutOut() {
    guard canApplyCutOut, let strip = cutOutPreviewStrip, let image = sourceImage else {
      cutOutPreviewStrip = nil
      return
    }
    cancelInPlaceTextSurgery()

    let orientation = cutOutOrientation
    let mode = cutOutMode
    let imageBounds = sourceImageBounds
    let fullStrip = AnnotateCutOutTransform.pixelAlignedStrip(
      AnnotateCutOutTransform.fullCrossingStrip(
        from: strip,
        orientation: orientation,
        imageBounds: imageBounds
      ),
      in: image,
      orientation: orientation
    )

    guard let newSource = AnnotateCutOutTransform.apply(
      to: image,
      strip: fullStrip,
      orientation: orientation,
      mode: mode
    ) else {
      DiagnosticLogger.shared.log(.info, .annotate, "Cut out rejected", context: [
        "reason": "strip covers whole image",
        "strip": "\(Int(fullStrip.width))x\(Int(fullStrip.height))"
      ])
      cutOutPreviewStrip = nil
      return
    }

    DiagnosticLogger.shared.log(.info, .annotate, "Cut out committed", context: [
      "orientation": orientation == .horizontal ? "horizontal" : "vertical",
      "mode": mode == .remove ? "remove" : "insert",
      "strip": "\(Int(fullStrip.width))x\(Int(fullStrip.height))"
    ])
    pushImageTransformUndo(currentImageTransformSnapshot())
    let cropPinnedIDs = cropPinnedAnnotationIDs
    deselectAnnotation()

    sourceImage = newSource
    if let cutout = cutoutImage {
      // Same strip, same dimensions, so this mirrors the source result. If it
      // ever refuses, drop the overlay instead of leaving a misaligned cover.
      if let alignedCutout = AnnotateCutOutTransform.apply(to: cutout, strip: fullStrip, orientation: orientation, mode: mode) {
        cutoutImage = alignedCutout
      } else {
        cutoutImage = nil
        isCutoutApplied = false
      }
    }

    // Translate annotations across the strip: point-based geometry shifts per
    // point so shapes reconstruct faithfully across the joined band;
    // bounds-based shapes follow the majority-of-area half.
    let offset = AnnotateCutOutTransform.shiftOffset(strip: fullStrip, orientation: orientation, mode: mode)
    func shiftPoint(_ p: CGPoint) -> CGPoint {
      guard AnnotateCutOutTransform.isFarSidePoint(p, strip: fullStrip, orientation: orientation, mode: mode) else {
        return p
      }
      return CGPoint(x: p.x + offset.width, y: p.y + offset.height)
    }
    func shiftRect(_ r: CGRect) -> CGRect {
      AnnotateCutOutTransform.shiftRect(r, strip: fullStrip, orientation: orientation, mode: mode)
    }

    annotations = annotations.map { item -> AnnotationItem in
      var moved = item
      switch item.type {
      case .arrow(let geometry):
        let shifted = ArrowGeometry(
          start: shiftPoint(geometry.start),
          end: shiftPoint(geometry.end),
          style: geometry.style,
          controlPoint: geometry.resolvedControlPoint.map(shiftPoint),
          arrowType: geometry.arrowType,
          startHead: geometry.startHead,
          endHead: geometry.endHead,
          hasOutline: geometry.hasOutline
        )
        moved.type = .arrow(shifted)
        moved.bounds = shifted.bounds()
      case .line(let start, let end):
        let newStart = shiftPoint(start)
        let newEnd = shiftPoint(end)
        moved.type = .line(start: newStart, end: newEnd)
        moved.bounds = CGRect(
          x: min(newStart.x, newEnd.x),
          y: min(newStart.y, newEnd.y),
          width: abs(newEnd.x - newStart.x),
          height: abs(newEnd.y - newStart.y)
        ).standardized
      case .path(let points):
        // Strokes render from their points, so shifting bounds alone leaves them behind.
        moved.type = .path(points.map(shiftPoint))
        moved.bounds = shiftRect(item.bounds)
      case .highlight(let points):
        moved.type = .highlight(points.map(shiftPoint))
        moved.bounds = shiftRect(item.bounds)
      case .counter:
        moved.properties.counterArrowTarget = item.properties.counterArrowTarget.map(shiftPoint)
        moved.bounds = shiftRect(item.bounds)
      case .text:
        moved.properties.calloutTailTarget = item.properties.calloutTailTarget.map(shiftPoint)
        moved.bounds = shiftRect(item.bounds)
      case .measurement(let geometry):
        // Move with the far side as one piece; a measured extent is never stretched.
        let shiftedBounds = shiftRect(item.bounds)
        moved.type = .measurement(geometry.translated(
          dx: shiftedBounds.minX - item.bounds.minX,
          dy: shiftedBounds.minY - item.bounds.minY
        ))
        moved.bounds = CGRect(origin: shiftedBounds.origin, size: item.bounds.size)
      case .magnifier(let geometry):
        // The lens follows its half; the source follows the pixels under it.
        moved.type = .magnifier(geometry.movingSource(shiftPoint))
        moved.bounds = shiftRect(item.bounds)
      case .rectangle, .filledRectangle, .oval, .blur, .embeddedImage, .spotlight, .watermark, .translation, .stamp:
        moved.bounds = shiftRect(item.bounds)
      }

      return moved
    }

    // Crop state follows the joined image space with the same majority rule.
    cropRect = cropRect.map(shiftRect)
    originalCropRect = originalCropRect.map(shiftRect)
    cutoutAutoAppliedCropRect = cutoutAutoAppliedCropRect.map(shiftRect)

    cutOutPreviewStrip = nil
    captureCropBaseline(for: cropPinnedIDs)
    hasUnsavedChanges = true
  }

  /// Update crop rect with bounds constraint
  func updateCropRect(_ newRect: CGRect) {
    let constrainedRect = constrainCropToImageBounds(newRect)
    if didCutoutAutoApplyCrop,
       let autoCropRect = cutoutAutoAppliedCropRect,
       !Self.rectApproximatelyEqual(constrainedRect, autoCropRect) {
      clearCutoutAutoCropTracking()
    }
    cropRect = constrainedRect
  }

  /// Normalize crop rect with minimum size. Crop expansion outside the source image is allowed.
  private func constrainCropToImageBounds(_ rect: CGRect) -> CGRect {
    var constrained = rect.standardized

    // Enforce minimum size
    let minSize: CGFloat = 20
    if constrained.width < minSize { constrained.size.width = minSize }
    if constrained.height < minSize { constrained.size.height = minSize }

    return constrained
  }

  // MARK: - Crop Edge Profile (border snapping / auto-crop)

  /// Clear the cached image-analysis profiles (crop borders, text lines).
  /// Called automatically via didSet whenever the effective source image
  /// changes (load / cutout / rotation / undo); the matching
  /// `prepare…IfNeeded()` recomputes on demand.
  private func invalidateImageAnalysisProfiles() {
    cancelOCRExtraction()
    cropEdgeProfile = nil
    cropEdgeProfileImageID = nil
    textLineProfile = nil
    textLineProfileImageID = nil
    // The highlighter can already be active when the image arrives (remembered
    // tool, rotation, cutout), and the tool didSet has no second chance to run.
    if selectedTool == .highlighter {
      prepareTextLineProfileIfNeeded()
    }
    releaseMeasureMapper()
    if selectedTool == .measure {
      prepareMeasureMapperIfNeeded()
    }
  }

  // MARK: - Measure

  /// Builds the Measure raster for the current effective image unless it is built or building.
  func prepareMeasureMapperIfNeeded() {
    guard hasImage,
          let image = effectiveSourceImage,
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
    let imageID = ObjectIdentifier(image)
    guard measureMapperImageID != imageID else { return }
    measureMapperTask?.cancel()
    measureMapper = nil
    measureMapperImageID = imageID
    let imageSize = image.size
    measureMapperTask = Task { [weak self] in
      let mapper = await Task.detached(priority: .userInitiated) {
        MeasureRaster(image: cgImage).flatMap { AnnotateMeasureMapper(raster: $0, imageSize: imageSize) }
      }.value
      guard !Task.isCancelled, let self, self.measureMapperImageID == imageID,
            self.effectiveSourceImage.map({ ObjectIdentifier($0) }) == imageID else { return }
      self.measureMapper = mapper
      if mapper == nil {
        self.measureMapperImageID = nil
      }
    }
  }

  func releaseMeasureMapper() {
    measureMapperTask?.cancel()
    measureMapperTask = nil
    measureMapper = nil
    measureMapperImageID = nil
  }

  /// Changes the unit for new measurements, and for the selected measurements as one undo step.
  func setMeasureUnit(_ unit: MeasureUnit) {
    measureUnit = unit
    defaults.set(unit.rawValue, forKey: PreferencesKeys.annotateMeasureUnit)
    let targets = selectedAnnotationIds
    let indices = annotations.indices.filter { index in
      guard targets.contains(annotations[index].id),
            case .measurement(let geometry) = annotations[index].type else { return false }
      return geometry.unit != unit
    }
    guard !indices.isEmpty else { return }
    saveState()
    for index in indices {
      guard case .measurement(var geometry) = annotations[index].type else { continue }
      geometry.unit = unit
      annotations[index].type = .measurement(geometry)
    }
    hasUnsavedChanges = true
  }

  /// Adds a finished measurement as one undo step and selects it.
  @discardableResult
  func addMeasurement(geometry: MeasureGeometry, bounds: CGRect) -> AnnotationItem {
    let item = AnnotationItem(
      type: .measurement(geometry),
      bounds: bounds,
      properties: annotationCreationProperties(for: .measure)
    )
    saveState()
    annotations.append(item)
    hasUnsavedChanges = true
    return item
  }

  // MARK: - Magnifier

  private static func loadMagnifierStyle(from defaults: UserDefaults) -> MagnifierStyle {
    guard let data = defaults.data(forKey: PreferencesKeys.annotateMagnifierStyle),
          var style = try? JSONDecoder().decode(MagnifierStyle.self, from: data) else { return MagnifierStyle() }
    style.zoom = MagnifierGeometry.clampedZoom(style.zoom, for: style.shape)
    return style
  }

  /// Changes the magnifier style for new items, and for the selected magnifiers as one undo step.
  func updateMagnifierStyle(_ change: (inout MagnifierStyle) -> Void) {
    let targets = selectedAnnotationIds
    let indices = annotations.indices.filter { index in
      guard targets.contains(annotations[index].id), case .magnifier = annotations[index].type else { return false }
      return true
    }
    if indices.isEmpty {
      change(&magnifierStyle)
      magnifierStyle.zoom = MagnifierGeometry.clampedZoom(magnifierStyle.zoom, for: magnifierStyle.shape)
      if let data = try? JSONEncoder().encode(magnifierStyle) {
        defaults.set(data, forKey: PreferencesKeys.annotateMagnifierStyle)
      }
      return
    }
    var updated: [(Int, MagnifierGeometry)] = []
    for index in indices {
      guard case .magnifier(var geometry) = annotations[index].type else { continue }
      var style = geometry.style
      change(&style)
      geometry.style = style
      if geometry != (annotations[index].type.magnifierGeometry) {
        updated.append((index, geometry))
      }
    }
    guard !updated.isEmpty else { return }
    saveState()
    for (index, geometry) in updated {
      annotations[index].type = .magnifier(geometry)
    }
    change(&magnifierStyle)
    magnifierStyle.zoom = MagnifierGeometry.clampedZoom(magnifierStyle.zoom, for: magnifierStyle.shape)
    if let data = try? JSONEncoder().encode(magnifierStyle) {
      defaults.set(data, forKey: PreferencesKeys.annotateMagnifierStyle)
    }
    hasUnsavedChanges = true
  }

  /// Selected magnifiers, in drawing order.
  var selectedMagnifiers: [AnnotationItem] {
    annotations.filter { selectedAnnotationIds.contains($0.id) && $0.type.magnifierGeometry != nil }
  }

  /// Steps each selected magnifier to its next zoom preset (scroll wheel, `+` / `−`), as one undo
  /// step. False when no magnifier is selected, so the caller can let the event through.
  @discardableResult
  func stepSelectedMagnifierZoom(up: Bool) -> Bool {
    guard !selectedMagnifiers.isEmpty else { return false }
    updateMagnifierStyle { style in
      style.zoom = MagnifierGeometry.steppedZoom(from: style.zoom, up: up, for: style.shape)
    }
    return true
  }

  /// Whether the pointer is over a selected magnifier's lens, where the scroll wheel zooms it.
  var isPointerOverSelectedMagnifier: Bool {
    guard let point = canvasMouseLocation else { return false }
    return selectedMagnifiers.contains { $0.bounds.standardized.contains(point) }
  }

  /// Moves a magnifier's source area. Gestures checkpoint undo themselves.
  func updateMagnifierSource(id: UUID, center: CGPoint) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .magnifier(var geometry) = annotations[index].type,
          geometry.sourceCenter != center else { return }
    geometry.sourceCenter = center
    annotations[index].type = .magnifier(geometry)
    hasUnsavedChanges = true
  }

  /// Kick off content-border detection for the current image unless a profile
  /// is already computed (or in flight) for it. The result lands in
  /// `cropEdgeProfile` and backs border snapping and auto-crop.
  func prepareCropEdgeProfileIfNeeded() {
    guard hasImage,
          let image = effectiveSourceImage,
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
    let imageID = ObjectIdentifier(image)
    guard cropEdgeProfileImageID != imageID else { return }
    cropEdgeProfile = nil
    let imagePointSize = image.size
    Task { [weak self] in
      let profile = await Self.detectCropEdgeProfile(cgImage: cgImage, imagePointSize: imagePointSize)
      // Bail when the effective image changed mid-compute. The ID is set only
      // on a non-nil profile — on failure a later prepare retries this image.
      guard let self, let profile,
            self.effectiveSourceImage.map({ ObjectIdentifier($0) }) == imageID else { return }
      self.cropEdgeProfile = profile
      self.cropEdgeProfileImageID = imageID
      DiagnosticLogger.shared.log(.info, .annotate, "Crop edge profile computed", context: [
        "verticalEdges": "\(profile.verticalEdges.count)",
        "horizontalEdges": "\(profile.horizontalEdges.count)"
      ])
    }
  }

  // MARK: - Text Line Profile (highlighter text snapping)

  /// Kick off text-line detection for the current image unless a profile is
  /// already computed (or in flight) for it. The result lands in
  /// `textLineProfile` and backs highlighter text snapping. Called when the
  /// highlighter becomes the active tool, so images the user never highlights
  /// on never pay for a Vision pass.
  func prepareTextLineProfileIfNeeded() {
    guard isHighlighterTextSnappingEnabled,
          hasImage,
          let image = effectiveSourceImage,
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
    let imageID = ObjectIdentifier(image)
    guard textLineProfileImageID != imageID else { return }
    textLineProfile = nil
    textLineProfileImageID = imageID
    let imagePointSize = image.size

    Task { [weak self] in
      let profile = await Task.detached(priority: .userInitiated) {
        AnnotateTextSnapDetector.detectLines(in: cgImage, imagePointSize: imagePointSize)
      }.value
      // Bail when the effective image changed mid-compute.
      guard let self,
            self.effectiveSourceImage.map({ ObjectIdentifier($0) }) == imageID,
            self.textLineProfileImageID == imageID else { return }
      self.textLineProfile = profile
      DiagnosticLogger.shared.log(.info, .annotate, "Text line profile computed", context: [
        "lines": "\(profile.lines.count)"
      ])
    }
  }

  /// Edge detection off the main actor; shared by
  /// `prepareCropEdgeProfileIfNeeded` and `autoCropToContent`.
  private nonisolated static func detectCropEdgeProfile(
    cgImage: CGImage,
    imagePointSize: CGSize
  ) async -> CropEdgeProfile? {
    await Task.detached(priority: .userInitiated) {
      CropContentAnalyzer.edgeProfile(for: cgImage, imagePointSize: imagePointSize)
    }.value
  }

  /// Auto-crop the active crop rect to the detected content (Shottr-style `A`
  /// shortcut). Tries deterministic edge-profile tightening first; on macOS 14+
  /// falls back to the Vision foreground-subject heuristic. Shows an info toast
  /// and leaves the rect untouched when neither finds content. Stays in crop
  /// mode and does not touch the undo stacks (Esc still restores).
  func autoCropToContent() async {
    guard isCropActive, hasImage, !isCropResizing,
          let image = effectiveSourceImage,
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
    if cropRect == nil {
      initializeCrop()
    }
    guard let selection = cropRect else { return }

    // Direct invocations (A key, tests) can race the prepare task kicked off in
    // beginCropInteraction; compute inline when no profile is ready yet.
    if cropEdgeProfile == nil {
      let profile = await Self.detectCropEdgeProfile(cgImage: cgImage, imagePointSize: image.size)
      // Bail when the effective image changed mid-compute — the stale profile
      // must not be applied. Set the ID only on a non-nil profile so a failure
      // does not block prepare from retrying this image.
      guard effectiveSourceImage.map({ ObjectIdentifier($0) }) == ObjectIdentifier(image) else { return }
      if let profile {
        cropEdgeProfile = profile
        cropEdgeProfileImageID = ObjectIdentifier(image)
      }
    }

    if let profile = cropEdgeProfile,
       let tightened = CropContentAnalyzer.contentBounds(in: selection, profile: profile) {
      DiagnosticLogger.shared.log(.info, .annotate, "Auto-crop to content (edge profile)", context: [
        "from": "\(selection)", "to": "\(tightened)"
      ])
      withAnimation(.easeInOut(duration: 0.15)) {
        updateCropRect(tightened)
      }
      return
    }

    if canUseBackgroundCutout,
       let tightened = await visionSuggestedAutoCropRect(in: selection, image: image, cgImage: cgImage) {
      // The Vision pass can take ~1s; bail when the image changed or the user
      // kept dragging meanwhile — don't clobber their current rect.
      guard effectiveSourceImage.map({ ObjectIdentifier($0) }) == ObjectIdentifier(image),
            let currentCropRect = cropRect,
            Self.rectApproximatelyEqual(currentCropRect, selection) else { return }
      DiagnosticLogger.shared.log(.info, .annotate, "Auto-crop to content (Vision fallback)", context: [
        "from": "\(selection)", "to": "\(tightened)"
      ])
      withAnimation(.easeInOut(duration: 0.15)) {
        updateCropRect(tightened)
      }
      return
    }

    AppToastManager.shared.show(message: L10n.AnnotateUI.autoCropNoContent, style: .info)
  }

  /// Vision fallback for auto-crop: run foreground-subject detection on the
  /// selected region and convert its suggested crop back to image points.
  /// Returns nil on any failure (caller falls through to the no-content toast).
  private func visionSuggestedAutoCropRect(
    in selection: CGRect,
    image: NSImage,
    cgImage: CGImage
  ) async -> CGRect? {
    let selection = selection.standardized
    let pointSize = image.size
    guard selection.width > 0, selection.height > 0,
          pointSize.width > 0, pointSize.height > 0 else { return nil }

    // Selection (image points, bottom-left) -> backing pixels (top-left);
    // inverse of convertAutoCropRectToImageCoordinates.
    let scaleX = CGFloat(cgImage.width) / pointSize.width
    let scaleY = CGFloat(cgImage.height) / pointSize.height
    let pixelRect = CGRect(
      x: selection.minX * scaleX,
      y: (pointSize.height - selection.maxY) * scaleY,
      width: selection.width * scaleX,
      height: selection.height * scaleY
    ).integral.intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
    guard !pixelRect.isNull, pixelRect.width >= 1, pixelRect.height >= 1,
          let subImage = cgImage.cropping(to: pixelRect) else { return nil }

    guard let result = try? await ForegroundCutoutService.shared.extractForegroundResult(from: subImage),
          result.autoCropDecision == .suggested,
          let suggestedPixelRect = result.suggestedAutoCropRect else { return nil }

    // The sub-image's rect in image points: exact inverse of the pixel mapping
    // above, so this stays correct even when the selection extended beyond the
    // image and got clamped (crop expansion outside the source is allowed).
    let subPointRect = CGRect(
      x: pixelRect.minX / scaleX,
      y: pointSize.height - pixelRect.maxY / scaleY,
      width: pixelRect.width / scaleX,
      height: pixelRect.height / scaleY
    )
    // Suggested rect (sub-image pixels, top-left) -> sub-image points
    // (bottom-left), then offset into the full image's point space.
    let converted = Self.convertAutoCropRectToImageCoordinates(
      pixelRectTopLeft: suggestedPixelRect,
      sourceImageSize: subPointRect.size,
      sourcePixelSize: CGSize(width: subImage.width, height: subImage.height)
    )
    let tightened = converted
      .offsetBy(dx: subPointRect.minX, dy: subPointRect.minY)
      .standardized
      .intersection(selection)
    // Same acceptance rules as CropContentAnalyzer.contentBounds: non-empty,
    // >= 20pt per side, and a >= 5% area reduction.
    guard !tightened.isNull,
          tightened.width >= 20,
          tightened.height >= 20 else { return nil }
    let areaReduction = 1 - (tightened.width * tightened.height) / (selection.width * selection.height)
    guard areaReduction >= 0.05 else { return nil }
    return tightened
  }

  // MARK: - Annotation Selection

  @discardableResult
  func copySelectedAnnotations() -> Bool {
    guard editingTextAnnotationId == nil else { return false }

    var copyableItems: [AnnotationItem] = []
    var embeddedDataByAssetId: [UUID: Data] = [:]
    for annotation in selectedAnnotations {
      if case .embeddedImage(let assetId) = annotation.type {
        guard let data = embeddedImageData(for: assetId) else { continue }
        embeddedDataByAssetId[assetId] = data
      }
      copyableItems.append(annotation)
    }
    guard !copyableItems.isEmpty else { return false }

    let payload = AnnotationClipboardPayload(
      items: copyableItems,
      embeddedImageData: embeddedDataByAssetId
    )
    annotationClipboardPayload = payload
    annotationPasteCount = 0
    return true
  }

  /// Updates the pointer location used to place pasted annotations. The canvas
  /// owns the coordinate conversion and clears this when the pointer leaves it.
  func updateCanvasMouseLocation(_ point: CGPoint?) {
    canvasMouseLocation = point
  }

  @discardableResult
  func pasteAnnotationsFromClipboard() -> Bool {
    guard editingTextAnnotationId == nil,
          let payload = annotationClipboardPayload else {
      return false
    }

    let sourceItems = payload.annotationItems
    guard !sourceItems.isEmpty else { return false }

    let pasteIndex = annotationPasteCount + 1
    let proposedOffset = pasteOffset(for: sourceItems, pasteIndex: pasteIndex)
    let offset = clampedAnnotationOffset(
      for: sourceItems,
      proposedOffset: proposedOffset
    )
    let result = cloneAnnotations(
      sourceItems,
      offset: offset,
      embeddedImageData: payload.embeddedImageData
    )
    guard !result.annotations.isEmpty else { return false }

    annotationPasteCount = pasteIndex
    appendClonedAnnotations(result)
    return true
  }

  private func pasteOffset(
    for annotations: [AnnotationItem],
    pasteIndex: Int
  ) -> CGSize {
    let repeatedOffset = CGSize(
      width: Self.annotationDuplicationOffset.width * CGFloat(max(pasteIndex - 1, 0)),
      height: Self.annotationDuplicationOffset.height * CGFloat(max(pasteIndex - 1, 0))
    )

    guard let canvasMouseLocation else {
      // Preserve the existing source-relative behavior when paste is invoked
      // without a current canvas pointer (for example, from a non-canvas test
      // or after the pointer has left the editor).
      return CGSize(
        width: Self.annotationDuplicationOffset.width * CGFloat(pasteIndex),
        height: Self.annotationDuplicationOffset.height * CGFloat(pasteIndex)
      )
    }

    let selectionBounds = annotations
      .map(\.selectionBounds)
      .reduce(CGRect.null) { $0.union($1) }
    guard !selectionBounds.isNull, !selectionBounds.isEmpty else {
      return repeatedOffset
    }

    // Center the complete selection under the pointer. This matches the
    // cursor-centered affordance used when dragging an annotation group.
    return CGSize(
      width: canvasMouseLocation.x - selectionBounds.midX + repeatedOffset.width,
      height: canvasMouseLocation.y - selectionBounds.midY + repeatedOffset.height
    )
  }

  @discardableResult
  func duplicateSelectedAnnotations() -> Bool {
    guard editingTextAnnotationId == nil,
          !selectedAnnotations.isEmpty else { return false }

    let sourceItems = selectedAnnotations
    let sourceAssetData: [UUID: Data] = Dictionary(uniqueKeysWithValues: sourceItems.compactMap { annotation in
      guard case .embeddedImage(let assetId) = annotation.type,
            let data = embeddedImageData(for: assetId) else { return nil }
      return (assetId, data)
    })
    let offset = clampedAnnotationOffset(
      for: sourceItems,
      proposedOffset: Self.annotationDuplicationOffset
    )
    let result = cloneAnnotations(
      sourceItems,
      offset: offset,
      embeddedImageData: sourceAssetData
    )
    guard !result.annotations.isEmpty else { return false }

    appendClonedAnnotations(result)
    return true
  }

  // MARK: - Arrange (z-order)

  /// Layers Arrange can reorder. Images placed by Auto Stitch tile without overlapping,
  /// so they stay out of it and always sit beneath overlays and markup.
  private func isArrangeable(_ annotation: AnnotationItem) -> Bool {
    !isAutoStitchedLayer(annotation)
  }

  private var arrangeableSelectionIDs: Set<UUID> {
    Set(annotations.filter { selectedAnnotationIds.contains($0.id) && isArrangeable($0) }.map(\.id))
  }

  func canArrangeSelection(_ action: AnnotationArrangeAction) -> Bool {
    guard editingTextAnnotationId == nil else { return false }
    return arrangedAnnotations(for: action, selection: arrangeableSelectionIDs) != nil
  }

  /// Move the selected layers in the stacking order. Forward/backward step past the
  /// next layer that actually overlaps, so every press makes a visible change.
  @discardableResult
  func arrangeSelectedAnnotations(_ action: AnnotationArrangeAction) -> Bool {
    guard editingTextAnnotationId == nil,
          let reordered = arrangedAnnotations(for: action, selection: arrangeableSelectionIDs) else {
      return false
    }
    saveState()
    annotations = reordered
    hasUnsavedChanges = true
    return true
  }

  /// Arrange for an explicit set of layers, without an undo checkpoint (the caller owns it).
  @discardableResult
  func arrangeAnnotationsWithoutUndo(_ ids: Set<UUID>, action: AnnotationArrangeAction) -> Bool {
    let arrangeable = Set(annotations.filter { ids.contains($0.id) && isArrangeable($0) }.map(\.id))
    guard let reordered = arrangedAnnotations(for: action, selection: arrangeable) else { return false }
    annotations = reordered
    hasUnsavedChanges = true
    return true
  }

  /// Sets one text annotation's presentation (plain / label / callout) without an undo checkpoint.
  func setTextPresentationWithoutUndo(id: UUID, _ presentation: TextPresentation) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text = annotations[index].type else { return }
    annotations[index].properties.textPresentation = presentation
    switch presentation {
    case .plain, .label:
      annotations[index].properties.calloutTailTarget = nil
    case .callout:
      annotations[index].properties.calloutTailTarget = annotations[index].properties.calloutTailTarget
        ?? defaultCalloutTailTarget(for: annotations[index].bounds, fontSize: annotations[index].properties.fontSize)
    }
    if presentation != .plain, annotations[index].properties.fillColor == .clear {
      annotations[index].properties.fillColor = .black
    }
    hasUnsavedChanges = true
  }

  /// The annotation list after `action`, or nil when nothing would change.
  ///
  /// The canvas always paints images, then blurs, then markup (`renderOrdered`), so
  /// Arrange reorders within each of those tiers: images move among images, markup
  /// among markup. Auto-stitched images are the fixed floor of the image tier.
  private func arrangedAnnotations(
    for action: AnnotationArrangeAction,
    selection: Set<UUID>
  ) -> [AnnotationItem]? {
    guard !selection.isEmpty else { return nil }
    var floor: [AnnotationItem] = []
    var images: [AnnotationItem] = []
    var blurs: [AnnotationItem] = []
    var markup: [AnnotationItem] = []
    for item in annotations {
      if !isArrangeable(item) {
        floor.append(item)
        continue
      }
      switch item.type {
      case .embeddedImage: images.append(item)
      case .blur: blurs.append(item)
      default: markup.append(item)
      }
    }

    func arranged(_ tier: [AnnotationItem]) -> [AnnotationItem] {
      guard tier.contains(where: { selection.contains($0.id) }) else { return tier }
      switch action {
      case .bringToFront:
        return tier.filter { !selection.contains($0.id) } + tier.filter { selection.contains($0.id) }
      case .sendToBack:
        return tier.filter { selection.contains($0.id) } + tier.filter { !selection.contains($0.id) }
      case .bringForward:
        return Self.stepped(tier, selection: selection, forward: true)
      case .sendBackward:
        return Self.stepped(tier, selection: selection, forward: false)
      }
    }

    // Compare against the same tiers unarranged so regrouping alone never counts as a change.
    let baseline = floor + images + blurs + markup
    let reordered = floor + arranged(images) + arranged(blurs) + arranged(markup)
    guard reordered.map(\.id) != baseline.map(\.id) else { return nil }
    return reordered
  }

  /// Move each selected layer one place past the nearest unselected layer it overlaps
  /// in the given direction. Layers with nothing overlapping that way stay put.
  private static func stepped(
    _ stack: [AnnotationItem],
    selection: Set<UUID>,
    forward: Bool
  ) -> [AnnotationItem] {
    var items = stack
    let order = forward ? Array(items.indices.reversed()) : Array(items.indices)
    for originalIndex in order where selection.contains(stack[originalIndex].id) {
      guard let index = items.firstIndex(where: { $0.id == stack[originalIndex].id }) else { continue }
      let moving = items[index]
      let candidates = forward
        ? Array((index + 1) ..< items.count)
        : Array((0 ..< index).reversed())
      guard let target = candidates.first(where: {
        !selection.contains(items[$0].id) && items[$0].renderBounds.intersects(moving.renderBounds)
      }) else { continue }
      items.remove(at: index)
      items.insert(moving, at: target)
    }
    return items
  }

  var selectedAnnotations: [AnnotationItem] {
    annotations.filter { selectedAnnotationIds.contains($0.id) }
  }

  var hasSelectedAnnotations: Bool {
    !selectedAnnotationIds.isEmpty
  }

  func isAnnotationSelected(_ id: UUID) -> Bool {
    selectedAnnotationIds.contains(id)
  }

  private func cloneAnnotations(
    _ sourceItems: [AnnotationItem],
    offset: CGSize,
    embeddedImageData: [UUID: Data]
  ) -> AnnotationCloneResult {
    var result = AnnotationCloneResult()

    for source in sourceItems {
      var clone = source.duplicatedBy(dx: offset.width, dy: offset.height)
      if autoSizingTextAnnotationIDs.contains(source.id) {
        result.autoSizingTextAnnotationIDs.insert(clone.id)
      }

      if case .embeddedImage(let sourceAssetId) = source.type {
        guard let data = embeddedImageData[sourceAssetId],
              let image = NSImage(data: data) else {
          continue
        }
        let clonedAssetId = UUID()
        clone.type = .embeddedImage(clonedAssetId)
        result.embeddedImageAssets[clonedAssetId] = image
        result.embeddedImageData[clonedAssetId] = data
        if combineOverlayIDs.contains(source.id) {
          result.combineOverlayIDs.insert(clone.id)
        }
      }

      result.annotations.append(clone)
    }

    return result
  }

  private func appendClonedAnnotations(_ result: AnnotationCloneResult) {
    saveState()

    embeddedImageAssets.merge(result.embeddedImageAssets) { _, new in new }
    embeddedImageSourceData.merge(result.embeddedImageData) { _, new in new }
    embeddedImageSnapshotCacheData.merge(result.embeddedImageData) { _, new in new }
    annotations.append(contentsOf: result.annotations)
    autoSizingTextAnnotationIDs.formUnion(result.autoSizingTextAnnotationIDs)
    if isCombineMode {
      combineOverlayIDs.formUnion(result.combineOverlayIDs)
    }

    if isCombineMode, combineMode == .freeCanvas {
      for annotation in result.annotations {
        if case .embeddedImage = annotation.type {
          freeCombineBoundsByAnnotationID[annotation.id] = annotation.bounds
        }
      }
    }

    refreshCombineLayout()
    selectedTool = .selection
    setSelectedAnnotationIds(Set(result.annotations.map(\.id)))
    editingTextAnnotationId = nil
    hasUnsavedChanges = true
    updateImportWarningIfNeeded()
  }

  private func embeddedImageData(for assetId: UUID) -> Data? {
    if let sourceData = embeddedImageSourceData[assetId] {
      return sourceData
    }
    if let cachedData = embeddedImageSnapshotCacheData[assetId] {
      return cachedData
    }
    guard let image = embeddedImageAssets[assetId] else { return nil }
    if let tiffData = image.tiffRepresentation {
      embeddedImageSnapshotCacheData[assetId] = tiffData
      return tiffData
    }
    guard let pngData = Self.pngData(from: image) else { return nil }
    embeddedImageSnapshotCacheData[assetId] = pngData
    return pngData
  }

  private func clampedAnnotationOffset(
    for annotations: [AnnotationItem],
    proposedOffset: CGSize
  ) -> CGSize {
    guard !annotations.isEmpty else { return .zero }
    let canvasBounds = (isCombineMode ? effectiveContentBounds : activeAnnotationBounds).standardized
    let selectionBounds = annotations
      .map(\.selectionBounds)
      .reduce(CGRect.null) { $0.union($1) }
    guard !canvasBounds.isEmpty, !selectionBounds.isNull, !selectionBounds.isEmpty else {
      return proposedOffset
    }

    let minimumDX = canvasBounds.minX - selectionBounds.minX
    let maximumDX = canvasBounds.maxX - selectionBounds.maxX
    let minimumDY = canvasBounds.minY - selectionBounds.minY
    let maximumDY = canvasBounds.maxY - selectionBounds.maxY
    let dx = minimumDX <= maximumDX
      ? min(max(proposedOffset.width, minimumDX), maximumDX)
      : 0
    let dy = minimumDY <= maximumDY
      ? min(max(proposedOffset.height, minimumDY), maximumDY)
      : 0
    return CGSize(width: dx, height: dy)
  }

  func selectAnnotation(at point: CGPoint) -> AnnotationItem? {
    // Find annotation at point (in reverse render order to select topmost)
    for annotation in annotations.renderOrdered.reversed() {
      // Quick bounds check first (optimization)
      let expandedBounds = annotation.selectionBounds.insetBy(dx: -10, dy: -10)
      guard expandedBounds.contains(point) else { continue }

      // Precise hit test
      if annotation.containsPoint(point) {
        setSelectedAnnotationIds([annotation.id])
        return annotation
      }
    }
    deselectAnnotation()
    return nil
  }

  @discardableResult
  func selectAnnotations(in rect: CGRect) -> [AnnotationItem] {
    let selectionRect = rect.standardized
    guard selectionRect.width > 0, selectionRect.height > 0 else {
      deselectAnnotation()
      return []
    }

    let selected = annotations.filter { annotation in
      let annotationBounds = annotation.selectionBounds
      return selectionRect.intersects(annotationBounds)
        || selectionRect.contains(annotationBounds)
    }
    setSelectedAnnotationIds(Set(selected.map(\.id)))
    return selected
  }

  func setSelectedAnnotationIds(_ ids: Set<UUID>) {
    let validIds = Set(annotations.map(\.id))
    let filteredIds = ids.intersection(validIds)
    if filteredIds != selectedAnnotationIds {
      flushPendingWheelTransaction()
    }
    let primaryId = filteredIds.count == 1 ? filteredIds.first : nil

    isSynchronizingSelection = true
    selectedAnnotationIds = filteredIds
    selectedAnnotationId = primaryId
    isSynchronizingSelection = false
    if let cropID = croppingEmbeddedImageID, cropID != primaryId {
      croppingEmbeddedImageID = nil
    }
  }

  func updateAnnotationBounds(id: UUID, bounds: CGRect) {
    guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }

    let oldBounds = annotations[index].resizeBounds
    let normalizedBounds = bounds.standardized
    annotations[index] = annotations[index].applyingResizeBounds(normalizedBounds)
    refitTranslationAfterResize(at: index, oldBounds: oldBounds)

    if case .counter = annotations[index].type {
      rememberAnnotationStrokeWidth(annotations[index].properties.strokeWidth, for: .counter)
    }

    if case .text = annotations[index].type,
       abs(oldBounds.width - normalizedBounds.width) > 0.5 {
      autoSizingTextAnnotationIDs.remove(id)
    }

    if isCombineMode, combineMode == .freeCanvas,
       case .embeddedImage = annotations[index].type {
      freeCombineBoundsByAnnotationID[id] = annotations[index].bounds
    }
  }

  /// Drag/crop embedded image non-destructively in single-image crop mode.
  func beginEmbeddedImageCrop(id: UUID) {
    guard let annotation = annotations.first(where: { $0.id == id }),
          case .embeddedImage = annotation.type else { return }
    setSelectedAnnotationIds([id])
    croppingEmbeddedImageID = id
  }

  func endEmbeddedImageCrop() {
    croppingEmbeddedImageID = nil
  }

  func updateEmbeddedImageCrop(id: UUID, bounds: CGRect, cropRect: CGRect?) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .embeddedImage = annotations[index].type else { return }
    annotations[index].bounds = bounds.standardized
    annotations[index].properties.imageCropRect = EmbeddedImageCropMath.normalizedOrNil(cropRect)
    if isCombineMode, combineMode == .freeCanvas {
      freeCombineBoundsByAnnotationID[id] = annotations[index].bounds
    }
    hasUnsavedChanges = true
  }

  func resetEmbeddedImageCrop(id: UUID) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .embeddedImage = annotations[index].type,
          let existingCrop = annotations[index].properties.imageCropRect else { return }
    saveState()
    let full = EmbeddedImageCropMath.uncroppedBounds(
      croppedBounds: annotations[index].bounds,
      cropRect: existingCrop
    )
    annotations[index].bounds = full.standardized
    annotations[index].properties.imageCropRect = nil
    if isCombineMode, combineMode == .freeCanvas {
      freeCombineBoundsByAnnotationID[id] = annotations[index].bounds
    }
    hasUnsavedChanges = true
  }

  var quickPropertiesSupportsEmbeddedImage: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut,
          let annotation = selectedAnnotation,
          case .embeddedImage = annotation.type else {
      return false
    }
    return true
  }

  var quickSelectedEmbeddedImageIsCropped: Bool {
    guard let annotation = selectedAnnotation,
          case .embeddedImage = annotation.type else { return false }
    return EmbeddedImageCropMath.normalizedOrNil(annotation.properties.imageCropRect) != nil
  }
  /// 画布在手势首帧已记撤销点，这里只提交一次结果。自动宽度标记保留：缩放不改换行。
  func scaleTextAnnotation(id: UUID, proposedBounds: CGRect) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text = annotations[index].type else { return }
    let scaled = annotations[index].applyingTextScale(to: proposedBounds)
    // AnnotationItem 的 == 只比 id，这里比几何与属性。
    guard scaled.bounds != annotations[index].bounds
      || scaled.properties != annotations[index].properties else { return }
    annotations[index] = scaled
    hasUnsavedChanges = true
    // 拖角缩放后的字号同样记为文字工具的默认字号（滑杆范围内）。
    rememberAnnotationFontSize(scaled.properties.fontSize, for: .text)
  }

  /// 拖左右边柄只调整文本框宽度与换行高度，不改字号。
  func resizeTextAnnotationWidth(id: UUID, proposedBounds: CGRect) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text = annotations[index].type else { return }
    let resized = annotations[index].applyingTextWidthResize(to: proposedBounds)
    guard resized.bounds != annotations[index].bounds
      || resized.properties != annotations[index].properties else { return }
    annotations[index] = resized
    autoSizingTextAnnotationIDs.remove(id)
    hasUnsavedChanges = true
  }

  /// 拖上下边柄调整文本框显式最小高度（压回文本内容高度时清除显式高度），不改字号与宽度。
  func resizeTextAnnotationHeight(id: UUID, proposedBounds: CGRect, anchorBottom: Bool) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text = annotations[index].type else { return }
    let resized = annotations[index].applyingTextHeightResize(to: proposedBounds, anchorBottom: anchorBottom)
    guard resized.bounds != annotations[index].bounds
      || resized.properties != annotations[index].properties else { return }
    annotations[index] = resized
    hasUnsavedChanges = true
  }

  func updateLineEndpoint(id: UUID, start newStart: CGPoint? = nil, end newEnd: CGPoint? = nil) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .line(let start, let end) = annotations[index].type else { return }

    let updatedStart = newStart ?? start
    let updatedEnd = newEnd ?? end
    annotations[index].type = .line(start: updatedStart, end: updatedEnd)
    annotations[index].bounds = CGRect(
      x: min(updatedStart.x, updatedEnd.x),
      y: min(updatedStart.y, updatedEnd.y),
      width: abs(updatedEnd.x - updatedStart.x),
      height: abs(updatedEnd.y - updatedStart.y)
    ).standardized
  }

  /// Move an arrow's start/end endpoint (Figma-style line editing).
  /// Style, display type, and heads are preserved; curved arrows keep the
  /// control point's relative position to the endpoint chord.
  func updateArrowEndpoint(id: UUID, start newStart: CGPoint? = nil, end newEnd: CGPoint? = nil) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type else { return }

    let updatedStart = newStart ?? geometry.start
    let updatedEnd = newEnd ?? geometry.end
    let updated = geometry.withEndpoints(start: updatedStart, end: updatedEnd)
    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  /// Move a curved arrow's quadratic Bezier control point.
  /// The canvas clamps the requested point to its active drawing bounds before
  /// calling this method; the model keeps the point and synchronizes the
  /// curved style with its actual side of the endpoint chord.
  func updateArrowControlPoint(id: UUID, controlPoint: CGPoint) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type,
          geometry.style != .straight, geometry.style != .polyline else { return }

    let updated = geometry.withControlPoint(controlPoint)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateArrowWaypoint(id: UUID, index waypointIndex: Int, point: CGPoint) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type,
          geometry.style == .polyline else { return }

    let updated = geometry.withWaypoint(at: waypointIndex, movedTo: point)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateAnnotationText(id: UUID, text: String) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text(let currentText) = annotations[index].type else { return }

    let currentBounds = annotations[index].bounds
    let newBounds = resizedTextBounds(
      id: id,
      text: text,
      properties: annotations[index].properties,
      currentBounds: currentBounds
    )

    let textChanged = currentText != text
    let boundsChanged = annotations[index].bounds != newBounds
    guard textChanged || boundsChanged else { return }

    if textChanged {
      recordTextEditingUndoIfNeeded(id: id, newText: text)
      annotations[index].type = .text(text)
    }
    annotations[index].bounds = newBounds
    if annotations[index].properties.textPresentation == .callout,
       let tailTarget = annotations[index].properties.calloutTailTarget,
       TextBubbleGeometry.isDefaultTail(tailTarget, for: currentBounds, fontSize: annotations[index].properties.fontSize) {
      annotations[index].properties.calloutTailTarget = defaultCalloutTailTarget(for: newBounds, fontSize: annotations[index].properties.fontSize)
    }
    hasUnsavedChanges = true
  }

  func updateWatermarkText(id: UUID, text: String) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .watermark = annotations[index].type else { return }

    annotations[index].type = .watermark(text)
  }

  func updateArrowStyle(id: UUID, style: ArrowStyle) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type else { return }

    let updated = geometry.withStyle(style)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateArrowType(id: UUID, arrowType: ArrowType) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type else { return }

    let updated = geometry.withArrowType(arrowType)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateArrowOutline(id: UUID, hasOutline: Bool) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type else { return }

    let updated = geometry.withOutline(hasOutline)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateArrowBendDirection(id: UUID, bendDirection: ArrowBendDirection) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type,
          geometry.style.supportsBendDirection else { return }

    let updated = geometry.withBendDirection(bendDirection)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateArrowStartHead(id: UUID, head: ArrowEndpointStyle) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type else { return }

    let updated = geometry.withStartHead(head)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateArrowEndHead(id: UUID, head: ArrowEndpointStyle) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .arrow(let geometry) = annotations[index].type else { return }

    let updated = geometry.withEndHead(head)
    guard updated != geometry else { return }

    annotations[index].type = .arrow(updated)
    annotations[index].bounds = updated.bounds()
    hasUnsavedChanges = true
  }

  func updateBlurType(id: UUID, blurType: BlurType) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .blur = annotations[index].type else { return }

    annotations[index].type = .blur(blurType)
  }

  /// Update annotation properties (strokeWidth, fontSize, colors)
  func updateAnnotationProperties(
    id: UUID,
    strokeWidth: CGFloat? = nil,
    fontSize: CGFloat? = nil,
    isBold: Bool? = nil,
    hasTextOutline: Bool? = nil,
    strokeColor: Color? = nil,
    fillColor: Color? = nil,
    cornerRadius: CGFloat? = nil,
    opacity: CGFloat? = nil,
    rotationDegrees: CGFloat? = nil,
    watermarkStyle: WatermarkStyle? = nil,
    spotlightOpacity: CGFloat? = nil,
    lineStyle: LineDashStyle? = nil,
    recordsUndo: Bool = false
  ) {
    guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
    let colorUpdate = normalizedColorUpdate(
      for: annotations[index],
      strokeColor: strokeColor,
      fillColor: fillColor
    )

    // Re-selecting the current fill still matters for plain text: the
    // promotion below is what makes the fill visible, so an equal fill value
    // does not mean this update is a no-op.
    let fillPromotesTextPresentation: Bool = {
      guard let fillColor = colorUpdate.fillColor,
            fillColor != .clear,
            case .text = annotations[index].type,
            annotations[index].properties.textPresentation == .plain else {
        return false
      }
      return true
    }()

    guard annotationPropertiesWillChange(
      annotations[index],
      strokeWidth: strokeWidth,
      fontSize: fontSize,
      isBold: isBold,
      hasTextOutline: hasTextOutline,
      strokeColor: colorUpdate.strokeColor,
      fillColor: colorUpdate.fillColor,
      cornerRadius: cornerRadius,
      opacity: opacity,
      rotationDegrees: rotationDegrees,
      watermarkStyle: watermarkStyle,
      spotlightOpacity: spotlightOpacity,
      lineStyle: lineStyle
    ) || fillPromotesTextPresentation else { return }

    if recordsUndo {
      if let snapshot = propertySliderGestureUndoSnapshot {
        pushUndoSnapshot(snapshot, annotationCount: snapshot.annotations.count)
        propertySliderGestureUndoSnapshot = nil
      } else if !isPropertySliderGestureEditing {
        saveState()
      }
    }

    let oldSelectionBounds = annotations[index].selectionBounds
    isApplyingPropertyEdit = true
    defer { isApplyingPropertyEdit = false }

    if let strokeWidth = strokeWidth {
      let clampedWidth = AnnotationProperties.clampedControlValue(strokeWidth)
      annotations[index].properties.strokeWidth = clampedWidth
      if case .counter = annotations[index].type {
        let center = CGPoint(x: annotations[index].bounds.midX, y: annotations[index].bounds.midY)
        annotations[index].bounds = counterBounds(center: center, controlValue: clampedWidth)
      }
    }
    if let fontSize = fontSize {
      annotations[index].properties.fontSize = fontSize
      // Recalculate bounds for new font size
      if case .text(let content) = annotations[index].type {
        let currentBounds = annotations[index].bounds
        let properties = annotations[index].properties
        annotations[index].bounds = resizedTextBounds(
          id: id,
          text: content,
          properties: properties,
          currentBounds: currentBounds
        )
      }
    }
    if let isBold = isBold {
      annotations[index].properties.isBold = isBold
      if case .text(let content) = annotations[index].type {
        let currentBounds = annotations[index].bounds
        let properties = annotations[index].properties
        annotations[index].bounds = resizedTextBounds(
          id: id,
          text: content,
          properties: properties,
          currentBounds: currentBounds
        )
      }
    }
    if let hasTextOutline = hasTextOutline {
      annotations[index].properties.hasTextOutline = hasTextOutline
    }
    if let strokeColor = colorUpdate.strokeColor {
      annotations[index].properties.strokeColor = strokeColor
    }
    if let fillColor = colorUpdate.fillColor {
      annotations[index].properties.fillColor = fillColor
      // The background fill only renders for label/callout presentations, so a
      // colored fill on plain text would stay invisible. Promote it to a label.
      if case .text = annotations[index].type,
         fillColor != .clear,
         annotations[index].properties.textPresentation == .plain {
        annotations[index].properties.textPresentation = .label
      }
    }
    if let cornerRadius = cornerRadius {
      annotations[index].properties.cornerRadius = max(0, cornerRadius)
    }
    if let opacity = opacity {
      annotations[index].properties.opacity = AnnotationProperties.clampedOpacity(opacity)
    }
    if let rotationDegrees = rotationDegrees {
      annotations[index].properties.rotationDegrees = annotations[index].type.clampedRotationDegrees(rotationDegrees)
    }
    if let watermarkStyle = watermarkStyle {
      annotations[index].properties.watermarkStyle = watermarkStyle
    }
    if let spotlightOpacity = spotlightOpacity {
      annotations[index].properties.spotlightOpacity = AnnotationProperties.clampedSpotlightOpacity(spotlightOpacity)
    }
    if let lineStyle = lineStyle {
      annotations[index].properties.lineStyle = lineStyle
    }

    // Spotlight dimming paints the full canvas — its opacity edits need a full
    // redraw; everything else is scoped to the edited annotation's bounds.
    if spotlightOpacity != nil {
      pendingFullCanvasInvalidation = true
    } else {
      pendingPropertyEditRects.append(oldSelectionBounds.union(annotations[index].selectionBounds))
    }
    hasUnsavedChanges = true
  }

  func updateAnnotationPrimaryColor(
    id: UUID,
    color: Color,
    recordsUndo: Bool = false
  ) {
    let tool = annotations.first(where: { $0.id == id })?.type.toolType
    let isSpotlight = tool == .spotlight
    updateAnnotationProperties(
      id: id,
      strokeColor: color,
      recordsUndo: recordsUndo
    )
    if isSpotlight {
      updateDefaultAnnotationProperties(for: .spotlight, strokeColor: color)
      if !isTransparentColor(color), isQuickPropertiesSyncEnabled {
        rememberSharedAnnotationColor(color)
      }
    } else if isQuickPropertiesSyncEnabled {
      rememberSharedAnnotationColor(color)
    } else if let tool, tool.supportsQuickStrokeColor {
      updateDefaultAnnotationProperties(for: tool, strokeColor: color)
    }
  }

  private func normalizedColorUpdate(
    for annotation: AnnotationItem,
    strokeColor: Color?,
    fillColor: Color?
  ) -> (strokeColor: Color?, fillColor: Color?) {
    if case .filledRectangle = annotation.type,
       let color = strokeColor ?? fillColor {
      return (color, color)
    }

    return (strokeColor, fillColor)
  }

  private func annotationPropertiesWillChange(
    _ annotation: AnnotationItem,
    strokeWidth: CGFloat? = nil,
    fontSize: CGFloat? = nil,
    isBold: Bool? = nil,
    hasTextOutline: Bool? = nil,
    strokeColor: Color? = nil,
    fillColor: Color? = nil,
    cornerRadius: CGFloat? = nil,
    opacity: CGFloat? = nil,
    rotationDegrees: CGFloat? = nil,
    watermarkStyle: WatermarkStyle? = nil,
    spotlightOpacity: CGFloat? = nil,
    lineStyle: LineDashStyle? = nil
  ) -> Bool {
    let properties = annotation.properties
    let colorUpdate = normalizedColorUpdate(
      for: annotation,
      strokeColor: strokeColor,
      fillColor: fillColor
    )

    if let strokeWidth,
       properties.strokeWidth != AnnotationProperties.clampedControlValue(strokeWidth) {
      return true
    }
    if let fontSize,
       properties.fontSize != fontSize {
      return true
    }
    if let isBold,
       properties.isBold != isBold {
      return true
    }
    if let hasTextOutline,
       properties.hasTextOutline != hasTextOutline {
      return true
    }
    if let strokeColor = colorUpdate.strokeColor,
       properties.strokeColor != strokeColor {
      return true
    }
    if let fillColor = colorUpdate.fillColor,
       properties.fillColor != fillColor {
      return true
    }
    if let cornerRadius,
       properties.cornerRadius != max(0, cornerRadius) {
      return true
    }
    if let opacity,
       properties.opacity != AnnotationProperties.clampedOpacity(opacity) {
      return true
    }
    if let rotationDegrees,
       properties.rotationDegrees != annotation.type.clampedRotationDegrees(rotationDegrees) {
      return true
    }
    if let watermarkStyle,
       properties.watermarkStyle != watermarkStyle {
      return true
    }
    if let spotlightOpacity,
       properties.spotlightOpacity != AnnotationProperties.clampedSpotlightOpacity(spotlightOpacity) {
      return true
    }
    if let lineStyle,
       properties.lineStyle != lineStyle {
      return true
    }
    return false
  }

  /// Calculate text bounds based on content and font size with word wrapping
  /// - Parameters:
  ///   - text: The text content
  ///   - fontSize: Desired font size (will be clamped to 8-144pt range)
  ///   - origin: Origin point for the text bounds
  ///   - constrainedWidth: Width to constrain text wrapping to (nil = auto-width from content)
  /// - Returns: Bounded CGRect with enforced maximum dimensions
  private func calculateTextBounds(
    text: String,
    fontSize: CGFloat,
    origin: CGPoint,
    fontName: String? = nil,
    isBold: Bool = false,
    constrainedWidth: CGFloat? = nil,
    maximumHeight: CGFloat = AnnotateTextLayout.maxHeight,
    presentation: TextPresentation = .plain,
    minimumBoxHeight: CGFloat? = nil
  ) -> CGRect {
    AnnotateTextLayout.bounds(
      text: text,
      font: AnnotateTextLayout.resolvedFont(size: fontSize, fontName: fontName, isBold: isBold).font,
      origin: origin,
      constrainedWidth: constrainedWidth,
      maximumHeight: maximumHeight,
      presentation: presentation,
      minimumBoxHeight: minimumBoxHeight
    )
  }

  func resizedTextBounds(
    id: UUID,
    text: String,
    properties: AnnotationProperties,
    currentBounds: CGRect
  ) -> CGRect {
    let font = AnnotateTextLayout.resolvedFont(
      size: properties.fontSize,
      fontName: properties.fontName,
      isBold: properties.isBold
    ).font
    let annotationBounds = activeAnnotationBounds.standardized
    let topY = currentBounds.maxY
    let availableWidth = max(annotationBounds.maxX - currentBounds.minX, AnnotateTextLayout.minWidth)
    let availableHeight = max(
      topY - annotationBounds.minY,
      AnnotateTextLayout.minimumHeight(for: font, presentation: properties.textPresentation),
      properties.minimumTextHeight ?? 0
    )
    let targetWidth: CGFloat
    if autoSizingTextAnnotationIDs.contains(id) {
      targetWidth = AnnotateTextLayout.preferredAutoWidth(
        text: text,
        font: font,
        minimumWidth: AnnotateTextLayout.minWidth,
        maximumWidth: availableWidth,
        presentation: properties.textPresentation
      )
    } else {
      targetWidth = AnnotateTextLayout.clampedWidth(
        currentBounds.width,
        maximumWidth: availableWidth
      )
    }

    var bounds = calculateTextBounds(
      text: text,
      fontSize: properties.fontSize,
      origin: currentBounds.origin,
      fontName: properties.fontName,
      isBold: properties.isBold,
      constrainedWidth: targetWidth,
      maximumHeight: availableHeight,
      presentation: properties.textPresentation,
      minimumBoxHeight: properties.minimumTextHeight
    )
    bounds.origin.y = topY - bounds.height
    return bounds
  }

  /// Get selected annotation if it's a text type
  var selectedTextAnnotation: AnnotationItem? {
    guard let annotation = selectedAnnotation,
          case .text = annotation.type else {
      return nil
    }
    return annotation
  }

  /// Get selected annotation (any type)
  var selectedAnnotation: AnnotationItem? {
    guard selectedAnnotationIds.count == 1,
          let id = selectedAnnotationIds.first else { return nil }
    return annotations.first { $0.id == id }
  }

  var selectedArrowAnnotation: AnnotationItem? {
    guard let annotation = selectedAnnotation,
          case .arrow = annotation.type else {
      return nil
    }
    return annotation
  }

  private var selectedArrowAnnotations: [AnnotationItem] {
    selectedAnnotations.filter { annotation in
      if case .arrow = annotation.type { return true }
      return false
    }
  }

  private var selectedBlurAnnotations: [AnnotationItem] {
    selectedAnnotations.filter { annotation in
      if case .blur = annotation.type { return true }
      return false
    }
  }

  private var selectedWatermarkAnnotations: [AnnotationItem] {
    selectedAnnotations.filter { annotation in
      if case .watermark = annotation.type { return true }
      return false
    }
  }

  var activeArrowStyle: ArrowStyle {
    if let annotation = selectedArrowAnnotations.first,
       case .arrow(let geometry) = annotation.type {
      return geometry.style
    }
    return arrowStyle
  }

  func setActiveArrowStyle(_ style: ArrowStyle) {
    arrowStyle = style
    sharedAnnotationParameterDefaults.arrowStyle = style.rawValue
    persistSharedAnnotationParameterDefaults()

    let arrowAnnotations = selectedArrowAnnotations
    if !arrowAnnotations.isEmpty {
      if arrowAnnotations.contains(where: {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.style != style
      }) {
        saveState()
      }
      arrowAnnotations.forEach { updateArrowStyle(id: $0.id, style: style) }
    } else {
      arrowStyle = style
    }
  }

  var activeArrowType: ArrowType {
    if let annotation = selectedArrowAnnotations.first,
       case .arrow(let geometry) = annotation.type {
      return geometry.arrowType
    }
    return arrowType
  }

  func setActiveArrowType(_ type: ArrowType) {
    arrowType = type
    sharedAnnotationParameterDefaults.arrowType = type.rawValue
    persistSharedAnnotationParameterDefaults()

    let arrowAnnotations = selectedArrowAnnotations
    if !arrowAnnotations.isEmpty {
      if arrowAnnotations.contains(where: {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.arrowType != type
      }) {
        saveState()
      }
      arrowAnnotations.forEach { updateArrowType(id: $0.id, arrowType: type) }
    } else {
      arrowType = type
    }
  }

  var activeArrowOutline: Bool {
    if let annotation = selectedArrowAnnotations.first,
       case .arrow(let geometry) = annotation.type {
      return geometry.hasOutline
    }
    return arrowOutline
  }

  func setActiveArrowOutline(_ enabled: Bool) {
    arrowOutline = enabled
    sharedAnnotationParameterDefaults.arrowOutline = enabled
    persistSharedAnnotationParameterDefaults()

    let arrowAnnotations = selectedArrowAnnotations
    if !arrowAnnotations.isEmpty {
      if arrowAnnotations.contains(where: {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.hasOutline != enabled
      }) {
        saveState()
      }
      arrowAnnotations.forEach { updateArrowOutline(id: $0.id, hasOutline: enabled) }
    }
  }

  var activeArrowBendDirection: ArrowBendDirection {
    if let annotation = selectedArrowAnnotations.first,
       case .arrow(let geometry) = annotation.type {
      return geometry.bendDirection
    }
    return arrowBendDirection
  }

  func setActiveArrowBendDirection(_ bendDirection: ArrowBendDirection) {
    arrowBendDirection = bendDirection
    sharedAnnotationParameterDefaults.arrowBendDirection = bendDirection.rawValue
    persistSharedAnnotationParameterDefaults()

    let arrowAnnotations = selectedArrowAnnotations
    if !arrowAnnotations.isEmpty {
      if arrowAnnotations.contains(where: {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.style.supportsBendDirection && geometry.bendDirection != bendDirection
      }) {
        saveState()
      }
      arrowAnnotations.forEach {
        updateArrowBendDirection(id: $0.id, bendDirection: bendDirection)
      }
    } else {
      arrowBendDirection = bendDirection
    }
  }

  var activeArrowStartHead: ArrowEndpointStyle {
    if let annotation = selectedArrowAnnotations.first,
       case .arrow(let geometry) = annotation.type {
      return geometry.startHead
    }
    return arrowStartHead
  }

  func setActiveArrowStartHead(_ head: ArrowEndpointStyle) {
    arrowStartHead = head
    sharedAnnotationParameterDefaults.arrowStartHead = head.rawValue
    persistSharedAnnotationParameterDefaults()

    let arrowAnnotations = selectedArrowAnnotations
    if !arrowAnnotations.isEmpty {
      if arrowAnnotations.contains(where: {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.startHead != head
      }) {
        saveState()
      }
      arrowAnnotations.forEach { updateArrowStartHead(id: $0.id, head: head) }
    }
  }

  var activeArrowEndHead: ArrowEndpointStyle {
    if let annotation = selectedArrowAnnotations.first,
       case .arrow(let geometry) = annotation.type {
      return geometry.endHead
    }
    return arrowEndHead
  }

  func setActiveArrowEndHead(_ head: ArrowEndpointStyle) {
    arrowEndHead = head
    sharedAnnotationParameterDefaults.arrowEndHead = head.rawValue
    persistSharedAnnotationParameterDefaults()

    let arrowAnnotations = selectedArrowAnnotations
    if !arrowAnnotations.isEmpty {
      if arrowAnnotations.contains(where: {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.endHead != head
      }) {
        saveState()
      }
      arrowAnnotations.forEach { updateArrowEndHead(id: $0.id, head: head) }
    }
  }

  var activeBlurType: BlurType {
    if let annotation = selectedBlurAnnotations.first,
       case .blur(let type) = annotation.type {
      return type
    }
    return blurType
  }

  func setActiveBlurType(_ type: BlurType) {
    let blurAnnotations = selectedBlurAnnotations
    if !blurAnnotations.isEmpty {
      blurAnnotations.forEach { updateBlurType(id: $0.id, blurType: type) }
    }
    // 改选中项也记为下次默认：马赛克样式记住上次的选择。
    blurType = type
  }

  var activeWatermarkStyle: WatermarkStyle {
    selectedWatermarkAnnotations.first?.properties.watermarkStyle
      ?? defaultAnnotationProperties(for: .watermark).watermarkStyle
  }

  func setActiveWatermarkStyle(_ style: WatermarkStyle) {
    let rotationDegrees = style.defaultRotationDegrees
    let watermarkAnnotations = selectedWatermarkAnnotations
    if !watermarkAnnotations.isEmpty {
      watermarkAnnotations.forEach {
        updateAnnotationProperties(
          id: $0.id,
          rotationDegrees: rotationDegrees,
          watermarkStyle: style
        )
      }
    }
    updateDefaultAnnotationProperties(
      for: .watermark,
      rotationDegrees: rotationDegrees,
      watermarkStyle: style
    )
    rememberWatermarkRotation(rotationDegrees)
  }

  private func loadSharedAnnotationColor() {
    guard let data = defaults.data(forKey: PreferencesKeys.annotatePrimaryColor),
          let rgba = try? JSONDecoder().decode(RGBAColor.self, from: data) else {
      return
    }
    sharedAnnotationColor = rgba.color
    strokeColor = rgba.color
  }

  private func rememberSharedAnnotationColor(_ color: Color) {
    guard let rgba = RGBAColor(color: color),
          let data = try? JSONEncoder().encode(rgba) else {
      return
    }

    sharedAnnotationColor = color
    defaults.set(data, forKey: PreferencesKeys.annotatePrimaryColor)
    applySharedAnnotationColorToToolDefaults(color)
  }

  private func isTransparentColor(_ color: Color) -> Bool {
    guard let rgba = RGBAColor(color: color) else {
      return color == .clear
    }
    return rgba.alpha <= 0.001
  }

  private func loadSharedAnnotationParameterDefaults() {
    guard let data = defaults.data(forKey: PreferencesKeys.annotateParameterDefaults),
          let decoded = try? JSONDecoder().decode(SharedAnnotationParameterDefaults.self, from: data)
    else { return }

    sharedAnnotationParameterDefaults = sanitizedSharedAnnotationParameterDefaults(decoded)

    if let savedStyleRaw = sharedAnnotationParameterDefaults.arrowStyle,
       let savedStyle = ArrowStyle(rawValue: savedStyleRaw) {
      arrowStyle = savedStyle
    }
    if let savedTypeRaw = sharedAnnotationParameterDefaults.arrowType {
      if savedTypeRaw == "outlined" {
        arrowType = .tapered
        if sharedAnnotationParameterDefaults.arrowOutline == nil {
          arrowOutline = true
        }
      } else if let savedType = ArrowType(rawValue: savedTypeRaw) {
        arrowType = savedType
      }
    }
    if let savedOutline = sharedAnnotationParameterDefaults.arrowOutline {
      arrowOutline = savedOutline
    }
    if let savedBendRaw = sharedAnnotationParameterDefaults.arrowBendDirection,
       let savedBend = ArrowBendDirection(rawValue: savedBendRaw) {
      arrowBendDirection = savedBend
    }
    if let savedStartHeadRaw = sharedAnnotationParameterDefaults.arrowStartHead,
       let savedStartHead = ArrowEndpointStyle(rawValue: savedStartHeadRaw) {
      arrowStartHead = savedStartHead
    }
    if let savedEndHeadRaw = sharedAnnotationParameterDefaults.arrowEndHead,
       let savedEndHead = ArrowEndpointStyle(rawValue: savedEndHeadRaw) {
      arrowEndHead = savedEndHead
    }
    if let savedWatermarkText = sharedAnnotationParameterDefaults.watermarkText {
      watermarkText = savedWatermarkText
    }
  }

  private func persistSharedAnnotationParameterDefaults() {
    guard let data = try? JSONEncoder().encode(sharedAnnotationParameterDefaults) else { return }
    defaults.set(data, forKey: PreferencesKeys.annotateParameterDefaults)
  }

  private func sanitizedSharedAnnotationParameterDefaults(
    _ defaults: SharedAnnotationParameterDefaults
  ) -> SharedAnnotationParameterDefaults {
    SharedAnnotationParameterDefaults(
      strokeWidth: defaults.strokeWidth.map(AnnotationProperties.clampedControlValue(_:)),
      counterSize: defaults.counterSize.map(AnnotationProperties.clampedControlValue(_:)),
      blurIntensity: defaults.blurIntensity.map(AnnotationProperties.clampedControlValue(_:)),
      cornerRadius: defaults.cornerRadius.map { max(0, $0) },
      fontSize: defaults.fontSize.map { min(max($0, 12), 72) },
      textIsBold: defaults.textIsBold,
      textHasOutline: defaults.textHasOutline,
      watermarkText: defaults.watermarkText,
      watermarkOpacity: defaults.watermarkOpacity.map(AnnotationProperties.clampedOpacity(_:)),
      watermarkRotationDegrees: defaults.watermarkRotationDegrees.map(AnnotationProperties.clampedRotationDegrees(_:)),
      spotlightCornerRadius: defaults.spotlightCornerRadius.map { max(0, $0) },
      arrowStyle: defaults.arrowStyle,
      arrowType: defaults.arrowType,
      arrowOutline: defaults.arrowOutline,
      arrowBendDirection: defaults.arrowBendDirection,
      arrowStartHead: defaults.arrowStartHead,
      arrowEndHead: defaults.arrowEndHead,
      lineStyle: defaults.lineStyle
    )
  }

  private func loadAnnotationToolProperties() {
    guard let data = defaults.data(forKey: PreferencesKeys.annotateToolParameterDefaults),
          let decoded = try? JSONDecoder().decode([String: PersistedAnnotationProperties].self, from: data)
    else {
      migrateTextDefaultFontIfNeeded()
      return
    }

    annotationToolProperties = decoded.reduce(into: [:]) { result, entry in
      guard let tool = AnnotationToolType(rawValue: entry.key) else { return }
      result[tool] = sanitizedAnnotationProperties(entry.value.annotationProperties, for: tool)
    }
    migrateTextDefaultFontIfNeeded()
  }

  /// 文字默认字体改为思源黑体。旧版已持久化的「系统」字体只迁移一次，之后用户重新选「系统」会被保留。
  static let defaultTextFontName = "NotoSansSC-Bold"
  private static let textDefaultFontMigrationKey = "annotate.textDefaultFontMigrated.v1"

  private func migrateTextDefaultFontIfNeeded() {
    guard !defaults.bool(forKey: Self.textDefaultFontMigrationKey) else { return }
    defaults.set(true, forKey: Self.textDefaultFontMigrationKey)
    guard var properties = annotationToolProperties[.text],
          properties.fontName == AnnotateTextFont.systemFontName else { return }
    properties.fontName = Self.defaultTextFontName
    annotationToolProperties[.text] = properties
    persistAnnotationToolProperties()
  }

  private func persistAnnotationToolProperties() {
    let payload = annotationToolProperties.reduce(into: [String: PersistedAnnotationProperties]()) { result, entry in
      guard let persisted = PersistedAnnotationProperties(entry.value) else { return }
      result[entry.key.rawValue] = persisted
    }

    guard let data = try? JSONEncoder().encode(payload) else { return }
    defaults.set(data, forKey: PreferencesKeys.annotateToolParameterDefaults)
  }

  private func sanitizedAnnotationProperties(
    _ properties: AnnotationProperties,
    for tool: AnnotationToolType
  ) -> AnnotationProperties {
    var sanitized = properties
    sanitized.strokeWidth = AnnotationProperties.clampedControlValue(properties.strokeWidth)
    sanitized.cornerRadius = max(0, properties.cornerRadius)
    sanitized.fontSize = min(max(properties.fontSize, 12), 72)
    sanitized.opacity = AnnotationProperties.clampedOpacity(properties.opacity)
    sanitized.rotationDegrees = AnnotationProperties.clampedRotationDegrees(properties.rotationDegrees)
    sanitized.spotlightOpacity = AnnotationProperties.clampedSpotlightOpacity(properties.spotlightOpacity)
    if tool == .filledRectangle {
      sanitized.fillColor = sanitized.strokeColor
    }
    return sanitized
  }

  private func rememberSharedAnnotationStrokeWidth(_ strokeWidth: CGFloat) {
    let clampedWidth = AnnotationProperties.clampedControlValue(strokeWidth)
    sharedAnnotationParameterDefaults.strokeWidth = clampedWidth
    persistSharedAnnotationParameterDefaults()

    for tool in AnnotationToolType.allCases
      where tool.supportsQuickStrokeWidth && tool != .counter && tool != .blur {
      updateDefaultAnnotationProperties(for: tool, strokeWidth: clampedWidth)
    }

    if !selectedTool.supportsQuickPropertiesBar {
      self.strokeWidth = clampedWidth
    }
  }

  private func rememberSharedAnnotationCornerRadius(_ cornerRadius: CGFloat) {
    let clampedRadius = max(0, cornerRadius)
    sharedAnnotationParameterDefaults.cornerRadius = clampedRadius
    persistSharedAnnotationParameterDefaults()

    for tool in AnnotationToolType.allCases where tool.supportsQuickCornerRadius && tool != .spotlight {
      updateDefaultAnnotationProperties(for: tool, cornerRadius: clampedRadius)
    }

    if !selectedTool.supportsQuickPropertiesBar {
      rectangleCornerRadius = clampedRadius
    }
  }

  private func rememberSharedSpotlightCornerRadius(_ cornerRadius: CGFloat) {
    let clampedRadius = max(0, cornerRadius)
    sharedAnnotationParameterDefaults.spotlightCornerRadius = clampedRadius
    persistSharedAnnotationParameterDefaults()
    updateDefaultAnnotationProperties(for: .spotlight, cornerRadius: clampedRadius)
  }

  private func rememberSharedAnnotationFontSize(_ fontSize: CGFloat) {
    let clampedSize = min(max(fontSize, 12), 72)
    sharedAnnotationParameterDefaults.fontSize = clampedSize
    persistSharedAnnotationParameterDefaults()

    updateDefaultAnnotationProperties(for: .text, fontSize: clampedSize)
    updateDefaultAnnotationProperties(for: .watermark, fontSize: clampedSize)
  }

  private func rememberSharedWatermarkOpacity(_ opacity: CGFloat) {
    let clampedOpacity = AnnotationProperties.clampedOpacity(opacity)
    sharedAnnotationParameterDefaults.watermarkOpacity = clampedOpacity
    persistSharedAnnotationParameterDefaults()
    updateDefaultAnnotationProperties(for: .watermark, opacity: clampedOpacity)
  }

  private func rememberSharedWatermarkRotation(_ rotationDegrees: CGFloat) {
    let clampedRotation = AnnotationProperties.clampedRotationDegrees(rotationDegrees)
    sharedAnnotationParameterDefaults.watermarkRotationDegrees = clampedRotation
    persistSharedAnnotationParameterDefaults()
    updateDefaultAnnotationProperties(for: .watermark, rotationDegrees: clampedRotation)
  }

  private func rememberAnnotationPrimaryColor(_ color: Color, for tool: AnnotationToolType?) {
    if tool == .spotlight {
      updateDefaultAnnotationProperties(for: .spotlight, strokeColor: color)
      guard !isTransparentColor(color) else { return }
    }

    guard !isQuickPropertiesSyncEnabled else {
      rememberSharedAnnotationColor(color)
      return
    }

    if let tool, tool.supportsQuickStrokeColor {
      updateDefaultAnnotationProperties(for: tool, strokeColor: color)
    } else {
      strokeColor = color
    }
  }

  func rememberAnnotationStrokeWidth(_ strokeWidth: CGFloat, for tool: AnnotationToolType?) {
    let clampedWidth = AnnotationProperties.clampedControlValue(strokeWidth)
    if tool == .counter {
      sharedAnnotationParameterDefaults.counterSize = clampedWidth
      persistSharedAnnotationParameterDefaults()
      updateDefaultAnnotationProperties(for: .counter, strokeWidth: clampedWidth)
      return
    }
    if tool == .blur {
      sharedAnnotationParameterDefaults.blurIntensity = clampedWidth
      persistSharedAnnotationParameterDefaults()
      updateDefaultAnnotationProperties(for: .blur, strokeWidth: clampedWidth)
      return
    }

    guard !isQuickPropertiesSyncEnabled else {
      rememberSharedAnnotationStrokeWidth(clampedWidth)
      return
    }

    if let tool, tool.supportsQuickStrokeWidth {
      updateDefaultAnnotationProperties(for: tool, strokeWidth: clampedWidth)
    } else {
      self.strokeWidth = clampedWidth
    }
  }

  private func rememberTextIsBold(_ isBold: Bool) {
    sharedAnnotationParameterDefaults.textIsBold = isBold
    persistSharedAnnotationParameterDefaults()
    updateDefaultAnnotationProperties(for: .text, isBold: isBold)
  }

  private func rememberTextHasOutline(_ hasOutline: Bool) {
    sharedAnnotationParameterDefaults.textHasOutline = hasOutline
    persistSharedAnnotationParameterDefaults()
    updateDefaultAnnotationProperties(for: .text, hasTextOutline: hasOutline)
  }

  func rememberAnnotationCornerRadius(_ cornerRadius: CGFloat, for tool: AnnotationToolType?) {
    guard !isQuickPropertiesSyncEnabled else {
      if tool == .spotlight {
        rememberSharedSpotlightCornerRadius(cornerRadius)
      } else {
        rememberSharedAnnotationCornerRadius(cornerRadius)
      }
      return
    }

    let clampedRadius = max(0, cornerRadius)
    if let tool, tool.supportsQuickCornerRadius {
      updateDefaultAnnotationProperties(for: tool, cornerRadius: clampedRadius)
    } else {
      rectangleCornerRadius = clampedRadius
    }
  }

  private func rememberSharedAnnotationLineStyle(_ lineStyle: LineDashStyle) {
    sharedAnnotationParameterDefaults.lineStyle = lineStyle.rawValue
    persistSharedAnnotationParameterDefaults()

    for tool in AnnotationToolType.allCases where tool.supportsQuickLineStyle {
      updateDefaultAnnotationProperties(for: tool, lineStyle: lineStyle)
    }
  }

  private func rememberAnnotationLineStyle(_ lineStyle: LineDashStyle, for tool: AnnotationToolType?) {
    guard !isQuickPropertiesSyncEnabled else {
      rememberSharedAnnotationLineStyle(lineStyle)
      return
    }

    if let tool, tool.supportsQuickLineStyle {
      updateDefaultAnnotationProperties(for: tool, lineStyle: lineStyle)
    }
  }

  func rememberAnnotationFontSize(_ fontSize: CGFloat, for tool: AnnotationToolType?) {
    guard !isQuickPropertiesSyncEnabled else {
      rememberSharedAnnotationFontSize(fontSize)
      return
    }

    let clampedSize = min(max(fontSize, 12), 72)
    if let tool, tool == .text || tool == .watermark {
      updateDefaultAnnotationProperties(for: tool, fontSize: clampedSize)
    }
  }

  func rememberWatermarkOpacity(_ opacity: CGFloat) {
    guard !isQuickPropertiesSyncEnabled else {
      rememberSharedWatermarkOpacity(opacity)
      return
    }

    updateDefaultAnnotationProperties(
      for: .watermark,
      opacity: AnnotationProperties.clampedOpacity(opacity)
    )
  }

  func rememberWatermarkRotation(_ rotationDegrees: CGFloat) {
    guard !isQuickPropertiesSyncEnabled else {
      rememberSharedWatermarkRotation(rotationDegrees)
      return
    }

    updateDefaultAnnotationProperties(
      for: .watermark,
      rotationDegrees: AnnotationProperties.clampedRotationDegrees(rotationDegrees)
    )
  }

  private func applySharedAnnotationColorToToolDefaults(_ color: Color) {
    for tool in AnnotationToolType.allCases where tool.supportsQuickStrokeColor {
      if tool == .spotlight {
        guard let spotlightProperties = annotationToolProperties[.spotlight],
              !isTransparentColor(spotlightProperties.strokeColor) else {
          continue
        }
      }
      var properties = defaultAnnotationProperties(for: tool)
      properties.strokeColor = color
      if tool == .filledRectangle {
        properties.fillColor = color
      }
      annotationToolProperties[tool] = properties
    }
    persistAnnotationToolProperties()

    if selectedTool.supportsQuickPropertiesBar {
      applyToolPropertiesToLegacyState(defaultAnnotationProperties(for: selectedTool), for: selectedTool)
    } else {
      strokeColor = color
    }
  }

  func defaultAnnotationProperties(for tool: AnnotationToolType?) -> AnnotationProperties {
    guard let tool else {
      var properties = AnnotationProperties(strokeColor: sharedAnnotationColor ?? .red)
      applySharedParameterDefaults(to: &properties, for: nil)
      return properties
    }
    var properties = annotationToolProperties[tool] ?? baseAnnotationProperties(for: tool)
    if isQuickPropertiesSyncEnabled {
      applySynchronizedQuickProperties(to: &properties, for: tool)
    }

    return properties
  }

  private func baseAnnotationProperties(for tool: AnnotationToolType) -> AnnotationProperties {
    if tool == .spotlight {
      var properties = AnnotationProperties(
        strokeColor: .clear,
        fillColor: .clear,
        strokeWidth: 3,
        cornerRadius: 14, // radius-lint:allow — annotation content default, not chrome
        opacity: 1.0,
        spotlightOpacity: spotlightOpacity
      )
      applySharedParameterDefaults(to: &properties, for: tool)
      return properties
    }
    if tool != .watermark {
      var properties = AnnotationProperties(strokeColor: sharedAnnotationColor ?? .red)
      if tool == .blur {
        properties.strokeWidth = AnnotationProperties.controlValueRange.lowerBound
      }
      if tool == .text {
        properties.fontName = Self.defaultTextFontName
      }
      applySharedParameterDefaults(to: &properties, for: tool)
      if tool == .filledRectangle {
        properties.fillColor = properties.strokeColor
      }
      return properties
    }

    let strokeColor = sharedAnnotationColor ?? Color.white
    var properties = AnnotationProperties(
      strokeColor: strokeColor,
      fillColor: .clear,
      strokeWidth: 3,
      cornerRadius: 0, // radius-lint:allow — watermark content default, not chrome
      fontSize: 36,
      fontName: "SF Pro",
      opacity: 0.22,
      rotationDegrees: WatermarkStyle.diagonal.defaultRotationDegrees,
      watermarkStyle: .diagonal
    )
    applySharedParameterDefaults(to: &properties, for: tool)
    return properties
  }

  private func applySynchronizedQuickProperties(
    to properties: inout AnnotationProperties,
    for tool: AnnotationToolType
  ) {
    let sharedProperties = baseAnnotationProperties(for: tool)

    if tool.supportsQuickStrokeColor, tool != .spotlight {
      properties.strokeColor = sharedProperties.strokeColor
      if tool == .filledRectangle {
        properties.fillColor = sharedProperties.strokeColor
      }
    }

    if tool.supportsQuickStrokeWidth, tool != .counter, tool != .blur {
      properties.strokeWidth = sharedProperties.strokeWidth
    }

    if tool.supportsQuickCornerRadius {
      properties.cornerRadius = sharedProperties.cornerRadius
    }

    if tool.supportsQuickLineStyle {
      properties.lineStyle = sharedProperties.lineStyle
    }

    if tool == .text || tool == .watermark {
      properties.fontSize = sharedProperties.fontSize
    }

    if tool == .text {
      properties.isBold = sharedProperties.isBold
      properties.hasTextOutline = sharedProperties.hasTextOutline
    }

    if tool == .watermark {
      if sharedAnnotationParameterDefaults.watermarkOpacity != nil {
        properties.opacity = sharedProperties.opacity
      }
      if sharedAnnotationParameterDefaults.watermarkRotationDegrees != nil {
        properties.rotationDegrees = sharedProperties.rotationDegrees
      }
    }
  }

  private func applySharedParameterDefaults(
    to properties: inout AnnotationProperties,
    for tool: AnnotationToolType?
  ) {
    let defaults = sharedAnnotationParameterDefaults

    if tool == .counter {
      if let counterSize = defaults.counterSize {
        properties.strokeWidth = counterSize
      }
    } else if tool == .blur {
      if let blurIntensity = defaults.blurIntensity {
        properties.strokeWidth = blurIntensity
      }
    } else if tool == nil || tool?.supportsQuickStrokeWidth == true,
              let strokeWidth = defaults.strokeWidth {
      properties.strokeWidth = strokeWidth
    }

    if tool == nil || tool == .text {
      if let textIsBold = defaults.textIsBold {
        properties.isBold = textIsBold
      }
      if let textHasOutline = defaults.textHasOutline {
        properties.hasTextOutline = textHasOutline
      }
    }

    if tool == .spotlight {
      if let cornerRadius = defaults.spotlightCornerRadius {
        properties.cornerRadius = cornerRadius
      } else {
        properties.cornerRadius = 14
      }
    } else if tool == nil || tool?.supportsQuickCornerRadius == true {
      if let cornerRadius = defaults.cornerRadius {
        properties.cornerRadius = cornerRadius
      }
    }

    if tool == nil || tool == .text || tool == .watermark,
       let fontSize = defaults.fontSize {
      properties.fontSize = fontSize
    }

    if tool == nil || tool == .watermark {
      if let watermarkOpacity = defaults.watermarkOpacity {
        properties.opacity = watermarkOpacity
      }
      if let watermarkRotationDegrees = defaults.watermarkRotationDegrees {
        properties.rotationDegrees = watermarkRotationDegrees
      }
    }

    if tool == nil || tool?.supportsQuickLineStyle == true,
       let lineStyle = defaults.lineStyle.flatMap(LineDashStyle.init(rawValue:)) {
      properties.lineStyle = lineStyle
    }
  }

  func annotationCreationProperties(for tool: AnnotationToolType) -> AnnotationProperties {
    var properties = defaultAnnotationProperties(for: tool)
    if tool == .text, shouldUseRecommendedTextFontSize {
      properties.fontSize = recommendedTextFontSize()
    }
    if tool == .filledRectangle {
      properties.fillColor = properties.strokeColor
    }
    return properties
  }

  /// Starts new text at a readable size relative to the current image or combined canvas.
  /// A manually chosen text size is always preserved for subsequent annotations.
  func recommendedTextFontSize() -> CGFloat {
    let canvasSize = effectiveContentBounds.size
    let shortSide = max(min(canvasSize.width, canvasSize.height), 1)
    let suggested = shortSide * 0.026
    let stepped = (suggested / 2).rounded() * 2
    return min(max(stepped, 16), 36)
  }

  private var shouldUseRecommendedTextFontSize: Bool {
    sharedAnnotationParameterDefaults.fontSize == nil && annotationToolProperties[.text] == nil
  }

  func updateDefaultAnnotationProperties(
    for tool: AnnotationToolType,
    strokeWidth: CGFloat? = nil,
    strokeColor: Color? = nil,
    fillColor: Color? = nil,
    cornerRadius: CGFloat? = nil,
    fontSize: CGFloat? = nil,
    fontName: String? = nil,
    isBold: Bool? = nil,
    hasTextOutline: Bool? = nil,
    opacity: CGFloat? = nil,
    rotationDegrees: CGFloat? = nil,
    watermarkStyle: WatermarkStyle? = nil,
    spotlightOpacity: CGFloat? = nil,
    lineStyle: LineDashStyle? = nil
  ) {
    var properties = defaultAnnotationProperties(for: tool)

    if let strokeWidth = strokeWidth {
      properties.strokeWidth = AnnotationProperties.clampedControlValue(strokeWidth)
    }
    if tool == .filledRectangle,
       let color = strokeColor ?? fillColor {
      properties.strokeColor = color
      properties.fillColor = color
    } else {
      if let strokeColor = strokeColor {
        properties.strokeColor = strokeColor
      }
      if let fillColor = fillColor {
        properties.fillColor = fillColor
      }
    }
    if tool == .text,
       let fillColor = fillColor,
       fillColor != .clear,
       properties.textPresentation == .plain {
      properties.textPresentation = .label
    }
    if let cornerRadius = cornerRadius {
      properties.cornerRadius = max(0, cornerRadius)
    }
    if let fontSize = fontSize {
      properties.fontSize = min(max(fontSize, 12), 72)
    }
    if let fontName = fontName {
      properties.fontName = fontName
      if tool == .text {
        defaults.set(true, forKey: Self.textDefaultFontMigrationKey)
      }
    }
    if let isBold = isBold {
      properties.isBold = isBold
    }
    if let hasTextOutline = hasTextOutline {
      properties.hasTextOutline = hasTextOutline
    }
    if let opacity = opacity {
      properties.opacity = AnnotationProperties.clampedOpacity(opacity)
    }
    if let rotationDegrees = rotationDegrees {
      properties.rotationDegrees = AnnotationProperties.clampedRotationDegrees(rotationDegrees)
    }
    if let watermarkStyle = watermarkStyle {
      properties.watermarkStyle = watermarkStyle
    }
    if let spotlightOpacity = spotlightOpacity {
      properties.spotlightOpacity = AnnotationProperties.clampedSpotlightOpacity(spotlightOpacity)
    }
    if let lineStyle = lineStyle {
      properties.lineStyle = lineStyle
    }

    let sanitized = sanitizedAnnotationProperties(properties, for: tool)
    annotationToolProperties[tool] = sanitized
    persistAnnotationToolProperties()
    if selectedTool == tool {
      applyToolPropertiesToLegacyState(sanitized, for: tool)
    }
  }

  func counterBounds(center: CGPoint, controlValue: CGFloat) -> CGRect {
    let diameter = AnnotationProperties.counterDiameter(for: controlValue)
    return CGRect(
      x: center.x - diameter / 2,
      y: center.y - diameter / 2,
      width: diameter,
      height: diameter
    )
  }

  private func syncActiveToolProperties() {
    guard selectedTool.supportsQuickPropertiesBar else { return }
    applyToolPropertiesToLegacyState(defaultAnnotationProperties(for: selectedTool), for: selectedTool)
  }

  private func applyToolPropertiesToLegacyState(
    _ properties: AnnotationProperties,
    for tool: AnnotationToolType
  ) {
    strokeColor = properties.strokeColor
    fillColor = properties.fillColor
    strokeWidth = properties.strokeWidth
    if tool.supportsQuickCornerRadius {
      rectangleCornerRadius = properties.cornerRadius
    }
    if tool == .spotlight {
      spotlightOpacity = properties.spotlightOpacity
    }
  }

  private var quickPropertiesSelectionAnnotations: [AnnotationItem] {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else { return [] }
    return selectedAnnotations
  }

  private var quickPropertiesSelectionTargets: [AnnotationItem] {
    let selected = quickPropertiesSelectionAnnotations
    guard !selected.isEmpty else { return [] }
    if selected.count == 1 {
      guard selected[0].type.supportsQuickPropertiesBar else { return [] }
    }
    return selected
  }

  private var quickPropertiesCommonSelectedTool: AnnotationToolType? {
    let selected = quickPropertiesSelectionAnnotations
    guard !selected.isEmpty else { return nil }
    let tools = Set(selected.map { $0.type.toolType })
    guard tools.count == 1 else { return nil }
    return tools.first
  }

  private func quickSelectionAnySupport(_ predicate: (AnnotationType) -> Bool) -> Bool {
    let selected = quickPropertiesSelectionTargets
    guard !selected.isEmpty else { return false }
    return selected.contains { predicate($0.type) }
  }

  private func quickSelectionTargets(matching predicate: (AnnotationType) -> Bool) -> [AnnotationItem] {
    quickPropertiesSelectionTargets.filter { predicate($0.type) }
  }

  func setQuickPropertiesControlEditing(_ isEditing: Bool) {
    if isEditing {
      beginQuickPropertiesGestureUndoIfNeeded()
    } else {
      isQuickPropertiesGestureEditing = false
      quickPropertiesGestureUndoSnapshot = nil
    }
  }

  /// Marks a sidebar property slider drag as one undo gesture. The pre-gesture
  /// snapshot is pushed once on the first actual change; a drag that changes
  /// nothing records no undo entry.
  func setPropertySliderGestureEditing(_ isEditing: Bool) {
    if isEditing {
      guard !isPropertySliderGestureEditing else { return }
      isPropertySliderGestureEditing = true
      propertySliderGestureUndoSnapshot = currentSnapshot()
    } else {
      isPropertySliderGestureEditing = false
      propertySliderGestureUndoSnapshot = nil
    }
  }

  private var hasQuickPropertiesUndoTargets: Bool {
    !quickPropertiesSelectionTargets.isEmpty
      || (quickPropertiesSupportsSpotlightOpacity && annotations.contains {
        if case .spotlight = $0.type { return true }
        return false
      })
  }

  private func beginQuickPropertiesGestureUndoIfNeeded() {
    guard !isQuickPropertiesGestureEditing,
          hasQuickPropertiesUndoTargets else { return }
    isQuickPropertiesGestureEditing = true
    quickPropertiesGestureUndoSnapshot = currentSnapshot()
  }

  private func updateQuickSelectionProperties(
    strokeWidth: CGFloat? = nil,
    strokeColor: Color? = nil,
    fillColor: Color? = nil,
    cornerRadius: CGFloat? = nil,
    fontSize: CGFloat? = nil,
    isBold: Bool? = nil,
    hasTextOutline: Bool? = nil,
    opacity: CGFloat? = nil,
    rotationDegrees: CGFloat? = nil,
    watermarkStyle: WatermarkStyle? = nil,
    spotlightOpacity: CGFloat? = nil,
    lineStyle: LineDashStyle? = nil,
    recordsUndo: Bool = false,
    matching predicate: ((AnnotationType) -> Bool)? = nil
  ) -> Bool {
    let selected = quickPropertiesSelectionTargets.filter { annotation in
      predicate?(annotation.type) ?? true
    }
    guard !selected.isEmpty else { return false }

    let shouldRecordUndo = recordsUndo && selected.contains(where: {
      annotationPropertiesWillChange(
        $0,
        strokeWidth: strokeWidth,
        fontSize: fontSize,
        isBold: isBold,
        hasTextOutline: hasTextOutline,
        strokeColor: strokeColor,
        fillColor: fillColor,
        cornerRadius: cornerRadius,
        opacity: opacity,
        rotationDegrees: rotationDegrees,
        watermarkStyle: watermarkStyle,
        spotlightOpacity: spotlightOpacity,
        lineStyle: lineStyle
      )
    })

    if shouldRecordUndo {
      if let snapshot = quickPropertiesGestureUndoSnapshot {
        pushUndoSnapshot(snapshot, annotationCount: snapshot.annotations.count)
        quickPropertiesGestureUndoSnapshot = nil
      } else if !isQuickPropertiesGestureEditing {
        saveState()
      }
    }

    for annotation in selected {
      updateAnnotationProperties(
        id: annotation.id,
        strokeWidth: strokeWidth,
        fontSize: fontSize,
        isBold: isBold,
        hasTextOutline: hasTextOutline,
        strokeColor: strokeColor,
        fillColor: fillColor,
        cornerRadius: cornerRadius,
        opacity: opacity,
        rotationDegrees: rotationDegrees,
        watermarkStyle: watermarkStyle,
        spotlightOpacity: spotlightOpacity,
        lineStyle: lineStyle
      )
    }
    return true
  }

  var quickPropertiesSupportsArrowStyle: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        if case .arrow = $0.type { return true }
        return false
      }
    }

    return quickPropertiesTool == .arrow
  }

  var quickPropertiesSupportsArrowBendDirection: Bool {
    guard quickPropertiesSupportsArrowStyle else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.style.supportsBendDirection
      }
    }

    return quickPropertiesTool == .arrow && activeArrowStyle.supportsBendDirection
  }

  /// Per-endpoint head styles apply to the classic (stroked line) display type.
  var quickPropertiesSupportsArrowEndpoints: Bool {
    guard quickPropertiesSupportsArrowStyle else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        guard case .arrow(let geometry) = $0.type else { return false }
        return geometry.arrowType == .classic
      }
    }

    return quickPropertiesTool == .arrow && activeArrowType == .classic
  }

  var quickArrowStyleBinding: Binding<ArrowStyle> {
    Binding(
      get: { [weak self] in
        self?.activeArrowStyle ?? .straight
      },
      set: { [weak self] newStyle in
        self?.setActiveArrowStyle(newStyle)
      }
    )
  }

  var quickArrowTypeBinding: Binding<ArrowType> {
    Binding(
      get: { [weak self] in
        self?.activeArrowType ?? .tapered
      },
      set: { [weak self] newType in
        self?.setActiveArrowType(newType)
      }
    )
  }

  var quickArrowOutlineBinding: Binding<Bool> {
    Binding(
      get: { [weak self] in
        self?.activeArrowOutline ?? true
      },
      set: { [weak self] enabled in
        self?.setActiveArrowOutline(enabled)
      }
    )
  }

  var quickArrowBendDirectionBinding: Binding<ArrowBendDirection> {
    Binding(
      get: { [weak self] in
        self?.activeArrowBendDirection ?? .primary
      },
      set: { [weak self] newDirection in
        self?.setActiveArrowBendDirection(newDirection)
      }
    )
  }

  var quickArrowStartHeadBinding: Binding<ArrowEndpointStyle> {
    Binding(
      get: { [weak self] in
        self?.activeArrowStartHead ?? .none
      },
      set: { [weak self] newHead in
        self?.setActiveArrowStartHead(newHead)
      }
    )
  }

  var quickArrowEndHeadBinding: Binding<ArrowEndpointStyle> {
    Binding(
      get: { [weak self] in
        self?.activeArrowEndHead ?? .arrow
      },
      set: { [weak self] newHead in
        self?.setActiveArrowEndHead(newHead)
      }
    )
  }

  var quickPropertiesSupportsTextFontSize: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        switch $0.type {
        case .text, .watermark:
          return true
        default:
          return false
        }
      }
    }

    return quickPropertiesTool == .text || quickPropertiesTool == .watermark
  }

  var quickPropertiesSupportsTextBackground: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        if case .text = $0.type { return true }
        return false
      }
    }

    return quickPropertiesTool == .text
  }

  var quickPropertiesSupportsTextPresentation: Bool {
    quickPropertiesSupportsTextBackground
  }

  var quickTextPresentation: TextPresentation {
    quickSelectionTargets(matching: {
      if case .text = $0 { return true }
      return false
    }).first?.properties.textPresentation
      ?? defaultAnnotationProperties(for: quickPropertiesTool).textPresentation
  }

  func setTextPresentation(_ presentation: TextPresentation) {
    let selected = quickSelectionTargets(matching: {
      if case .text = $0 { return true }
      return false
    })

    if selected.isEmpty {
      guard quickPropertiesTool == .text else { return }
    } else {
      saveState()
      for annotation in selected {
        guard let index = annotations.firstIndex(where: { $0.id == annotation.id }) else { continue }
        annotations[index].properties.textPresentation = presentation
        if presentation == .plain {
          annotations[index].properties.calloutTailTarget = nil
        } else if presentation == .callout {
          annotations[index].properties.calloutTailTarget = annotations[index].properties.calloutTailTarget
            ?? defaultCalloutTailTarget(for: annotations[index].bounds, fontSize: annotations[index].properties.fontSize)
        } else {
          annotations[index].properties.calloutTailTarget = nil
        }
        if presentation != .plain, annotations[index].properties.fillColor == .clear {
          annotations[index].properties.fillColor = .black
        }
      }
      hasUnsavedChanges = true
    }

    var properties = defaultAnnotationProperties(for: .text)
    properties.textPresentation = presentation
    properties.calloutTailTarget = nil
    if presentation != .plain, properties.fillColor == .clear {
      properties.fillColor = .black
    }
    annotationToolProperties[.text] = properties
    persistAnnotationToolProperties()
  }

  // ------------------------------------------------------------
  // 文字字体
  // ------------------------------------------------------------

  var quickPropertiesSupportsTextFont: Bool {
    quickPropertiesSupportsTextPresentation
  }

  /// 选中文字的字体；无选中时为文字工具的默认字体。
  var quickTextFontName: String {
    quickSelectionTargets(matching: {
      if case .text = $0 { return true }
      return false
    }).first?.properties.fontName
      ?? defaultAnnotationProperties(for: quickPropertiesTool).fontName
  }

  /// 有选中文字时改它们的字体并重排框（一步撤销）；否则改文字工具的默认字体。
  func setTextFont(_ fontName: String) {
    let selected = quickSelectionTargets(matching: {
      if case .text = $0 { return true }
      return false
    })

    guard !selected.isEmpty else {
      guard quickPropertiesTool == .text else { return }
      updateDefaultAnnotationProperties(for: .text, fontName: fontName)
      return
    }
    guard selected.contains(where: { $0.properties.fontName != fontName }) else { return }

    saveState()
    for annotation in selected {
      guard let index = annotations.firstIndex(where: { $0.id == annotation.id }),
            case .text(let content) = annotations[index].type else { continue }
      annotations[index].properties.fontName = fontName
      annotations[index].bounds = resizedTextBounds(
        id: annotation.id,
        text: content,
        properties: annotations[index].properties,
        currentBounds: annotations[index].bounds
      )
    }
    updateDefaultAnnotationProperties(for: .text, fontName: fontName)
    hasUnsavedChanges = true
  }

  func prepareTextCalloutTail(for id: UUID) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text = annotations[index].type,
          annotations[index].properties.textPresentation == .callout,
          annotations[index].properties.calloutTailTarget == nil else { return }
    annotations[index].properties.calloutTailTarget = defaultCalloutTailTarget(for: annotations[index].bounds, fontSize: annotations[index].properties.fontSize)
  }

  /// The canvas records the undo checkpoint once before committing its local gesture.
  func updateCounterArrowTarget(id: UUID, target: CGPoint?) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .counter = annotations[index].type else { return }
    let resolved = annotations[index].normalizedCounterArrowTarget(target)
    guard annotations[index].properties.counterArrowTarget != resolved else { return }
    annotations[index].properties.counterArrowTarget = resolved
    hasUnsavedChanges = true
  }

  func updateTextCalloutTail(id: UUID, target: CGPoint) {
    guard let index = annotations.firstIndex(where: { $0.id == id }),
          case .text = annotations[index].type,
          annotations[index].properties.textPresentation == .callout else { return }
    annotations[index].properties.calloutTailTarget = TextBubbleGeometry.resolvedTailTarget(
      in: annotations[index].bounds,
      requestedTarget: target,
      fontSize: annotations[index].properties.fontSize
    )
    hasUnsavedChanges = true
  }

  private func defaultCalloutTailTarget(for bounds: CGRect, fontSize: CGFloat) -> CGPoint {
    TextBubbleGeometry.defaultTailTarget(for: bounds, fontSize: fontSize)
  }

  var quickTextFontSizeBinding: Binding<CGFloat> {
    Binding(
      get: { [weak self] in
        guard let self else { return 16 }
        return self.quickSelectionTargets(matching: {
          switch $0 {
          case .text, .watermark:
            return true
          default:
            return false
          }
        }).first?.properties.fontSize
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).fontSize
      },
      set: { [weak self] newSize in
        guard let self else { return }
        let clampedSize = min(max(newSize, 12), 72)
        if self.updateQuickSelectionProperties(
          fontSize: clampedSize,
          recordsUndo: true,
          matching: {
            switch $0 {
            case .text, .watermark:
              return true
            default:
              return false
            }
          }
        ) {
          // 改选中文字的字号也记为下次默认：字号记住上次的选择。
          if let tool = self.quickSelectedFontSizeTool {
            self.rememberAnnotationFontSize(clampedSize, for: tool)
          }
        } else {
          self.rememberAnnotationFontSize(clampedSize, for: self.quickPropertiesTool)
        }
      }
    )
  }

  /// 选中项里带字号的工具：有文字优先文字，其次水印。
  private var quickSelectedFontSizeTool: AnnotationToolType? {
    let selected = quickPropertiesSelectionAnnotations
    if selected.contains(where: { if case .text = $0.type { return true }; return false }) { return .text }
    if selected.contains(where: { if case .watermark = $0.type { return true }; return false }) { return .watermark }
    return nil
  }

  var quickTextBackgroundBinding: Binding<Color> {
    Binding(
      get: { [weak self] in
        guard let self else { return .clear }
        return self.quickSelectionTargets(matching: {
          if case .text = $0 { return true }
          return false
        }).first?.properties.fillColor
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).fillColor
      },
      set: { [weak self] newColor in
        guard let self else { return }
        _ = self.updateQuickSelectionProperties(
          fillColor: newColor,
          recordsUndo: true,
          matching: {
            if case .text = $0 { return true }
            return false
          }
        )
        let targetTool: AnnotationToolType? = !self.quickSelectionTargets(matching: {
          if case .text = $0 { return true }
          return false
        }).isEmpty ? .text : self.quickPropertiesTool
        if let tool = targetTool {
          self.updateDefaultAnnotationProperties(for: tool, fillColor: newColor)
        }
      }
    )
  }

  var quickTextBoldBinding: Binding<Bool> {
    Binding(
      get: { [weak self] in
        guard let self else { return false }
        return self.quickSelectionTargets(matching: {
          if case .text = $0 { return true }
          return false
        }).first?.properties.isBold
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).isBold
      },
      set: { [weak self] newValue in
        guard let self else { return }
        _ = self.updateQuickSelectionProperties(
          isBold: newValue,
          recordsUndo: true,
          matching: {
            if case .text = $0 { return true }
            return false
          }
        )
        self.rememberTextIsBold(newValue)
      }
    )
  }

  var quickTextOutlineBinding: Binding<Bool> {
    Binding(
      get: { [weak self] in
        guard let self else { return false }
        return self.quickSelectionTargets(matching: {
          if case .text = $0 { return true }
          return false
        }).first?.properties.hasTextOutline
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).hasTextOutline
      },
      set: { [weak self] newValue in
        guard let self else { return }
        _ = self.updateQuickSelectionProperties(
          hasTextOutline: newValue,
          recordsUndo: true,
          matching: {
            if case .text = $0 { return true }
            return false
          }
        )
        self.rememberTextHasOutline(newValue)
      }
    )
  }

  func toggleTextBold(id: UUID) {
    guard let annotation = annotations.first(where: { $0.id == id }),
          case .text = annotation.type else { return }
    let next = !annotation.properties.isBold
    updateAnnotationProperties(id: id, isBold: next, recordsUndo: true)
    rememberTextIsBold(next)
  }

  var quickPropertiesSupportsBlurType: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        if case .blur = $0.type { return true }
        return false
      }
    }

    return quickPropertiesTool == .blur
  }

  var quickBlurTypeBinding: Binding<BlurType> {
    Binding(
      get: { [weak self] in
        self?.activeBlurType ?? .pixelated
      },
      set: { [weak self] newType in
        self?.setActiveBlurType(newType)
      }
    )
  }

  var quickPropertiesSupportsWatermark: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else {
      return false
    }

    let selected = quickPropertiesSelectionAnnotations
    if !selected.isEmpty {
      return selected.contains {
        if case .watermark = $0.type { return true }
        return false
      }
    }

    return quickPropertiesTool == .watermark
  }

  var quickWatermarkTextBinding: Binding<String> {
    Binding(
      get: { [weak self] in
        guard let self else { return "Rockshot" }
        if let annotation = self.quickSelectionTargets(matching: {
          if case .watermark = $0 { return true }
          return false
        }).first,
           case .watermark(let text) = annotation.type {
          return text
        }
        return self.watermarkText
      },
      set: { [weak self] newText in
        guard let self else { return }
        let selected = self.quickSelectionTargets(matching: {
          if case .watermark = $0 { return true }
          return false
        })
        self.watermarkText = newText
        self.sharedAnnotationParameterDefaults.watermarkText = newText
        self.persistSharedAnnotationParameterDefaults()
        if !selected.isEmpty {
          selected.forEach { self.updateWatermarkText(id: $0.id, text: newText) }
        }
      }
    )
  }

  var quickWatermarkStyleBinding: Binding<WatermarkStyle> {
    Binding(
      get: { [weak self] in
        self?.activeWatermarkStyle ?? .diagonal
      },
      set: { [weak self] newStyle in
        self?.setActiveWatermarkStyle(newStyle)
      }
    )
  }

  var quickWatermarkOpacityBinding: Binding<CGFloat> {
    Binding(
      get: { [weak self] in
        guard let self else { return 0.22 }
        return self.quickSelectionTargets(matching: {
          if case .watermark = $0 { return true }
          return false
        }).first?.properties.opacity
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).opacity
      },
      set: { [weak self] newOpacity in
        guard let self else { return }
        let clampedOpacity = AnnotationProperties.clampedOpacity(newOpacity)
        _ = self.updateQuickSelectionProperties(
          opacity: clampedOpacity,
          recordsUndo: true,
          matching: {
            if case .watermark = $0 { return true }
            return false
          }
        )
        self.rememberWatermarkOpacity(clampedOpacity)
      }
    )
  }

  // MARK: - Annotation rotation

  /// Whether the user may rotate this annotation. Images placed by Combine are
  /// the canvas layout itself, so they never rotate.
  func canUserRotate(_ annotation: AnnotationItem) -> Bool {
    guard annotation.type.supportsRotation else { return false }
    if isCombineMode, case .embeddedImage = annotation.type { return false }
    return true
  }

  /// Selected items the quick bar angle field edits. Read from the raw
  /// selection so an inserted image, which has no other quick properties,
  /// still gets the field.
  private var quickRotatableSelection: [AnnotationItem] {
    quickPropertiesSelectionAnnotations.filter(canUserRotate)
  }

  var quickPropertiesSupportsAnnotationRotation: Bool {
    !quickRotatableSelection.isEmpty
  }

  /// Whole-degree angle shared by the rotatable selection; nil when they differ.
  var quickAnnotationRotationDegrees: CGFloat? {
    let angles = Set(quickRotatableSelection.map {
      AnnotationProperties.normalizedRotationDegrees($0.properties.rotationDegrees).rounded()
    })
    return angles.count == 1 ? angles.first : nil
  }

  /// Applies one angle to every rotatable selected item as a single undo step.
  func setQuickAnnotationRotation(_ degrees: CGFloat) {
    let angle = AnnotationProperties.normalizedRotationDegrees(degrees)
    let changed = quickRotatableSelection.filter { $0.properties.rotationDegrees != angle }
    guard !changed.isEmpty else { return }
    saveState()
    for annotation in changed {
      updateAnnotationProperties(id: annotation.id, rotationDegrees: angle)
    }
  }

  /// 旋转按钮：每个选中项在各自角度上再转 `step` 度（默认顺时针 90°），记一步撤销。
  /// 角度不一致的多选也能用，各自保持相对差。
  func rotateQuickAnnotations(by step: CGFloat = 90) {
    let targets = quickRotatableSelection
    guard !targets.isEmpty, step != 0 else { return }
    saveState()
    for annotation in targets {
      let angle = AnnotationProperties.normalizedRotationDegrees(annotation.properties.rotationDegrees + step)
      updateAnnotationProperties(id: annotation.id, rotationDegrees: angle)
    }
  }

  var quickWatermarkRotationBinding: Binding<CGFloat> {
    Binding(
      get: { [weak self] in
        guard let self else { return -24 }
        return self.quickSelectionTargets(matching: {
          if case .watermark = $0 { return true }
          return false
        }).first?.properties.rotationDegrees
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).rotationDegrees
      },
      set: { [weak self] newRotation in
        guard let self else { return }
        let clampedRotation = AnnotationProperties.clampedRotationDegrees(newRotation)
        _ = self.updateQuickSelectionProperties(
          rotationDegrees: clampedRotation,
          recordsUndo: true,
          matching: {
            if case .watermark = $0 { return true }
            return false
          }
        )
        self.rememberWatermarkRotation(clampedRotation)
      }
    )
  }

  var quickPropertiesAnnotation: AnnotationItem? {
    guard let annotation = quickPropertiesSelectionAnnotations.first,
          quickPropertiesSelectionAnnotations.count == 1,
          annotation.type.supportsQuickPropertiesBar else {
      return nil
    }
    return annotation
  }

  var quickPropertiesMode: QuickPropertiesMode {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return .selectedItem
    }
    if quickPropertiesTool != nil {
      return .toolDefaults
    }
    return .hidden
  }

  var quickPropertiesTool: AnnotationToolType? {
    if let annotation = quickPropertiesAnnotation {
      return annotation.type.toolType
    }

    if quickPropertiesSelectionAnnotations.count == 1 {
      return quickPropertiesSelectionAnnotations[0].type.toolType
    }

    if quickPropertiesSelectionAnnotations.count > 1 {
      return quickPropertiesCommonSelectedTool ?? .selection
    }

    guard editorMode == .annotate,
          selectedTool != .crop,
          selectedTool != .cutOut,
          selectedTool.supportsQuickPropertiesBar else {
      return nil
    }
    return selectedTool
  }

  var quickPropertiesSelectedAnnotationCount: Int {
    quickPropertiesSelectionAnnotations.count
  }

  var quickPropertiesShowsSelectionStyle: Bool {
    guard editorMode == .annotate,
          selectedTool != .crop, selectedTool != .cutOut else {
      return false
    }

    if quickPropertiesSelectionAnnotations.isEmpty {
      return selectedTool == .selection
    }

    return quickPropertiesSelectionAnnotations.allSatisfy { annotation in
      annotation.type.toolType == .selection || !annotation.type.supportsQuickPropertiesBar
    }
  }

  var showsQuickPropertiesBar: Bool {
    quickPropertiesMode != .hidden
  }

  var quickPropertiesContextTitle: String {
    switch quickPropertiesMode {
    case .selectedItem:
      if quickPropertiesSelectionAnnotations.count == 1,
         quickPropertiesSelectionAnnotations.first?.type.isTranslation == true {
        return L10n.AnnotateContext.selected(L10n.AnnotateTranslate.translationTitle)
      }
      if quickPropertiesSelectionAnnotations.count > 1 {
        return L10n.AnnotateContext.selected("\(quickPropertiesSelectionAnnotations.count)")
      }
      let tool = quickPropertiesCommonSelectedTool ?? quickPropertiesTool
      guard let tool, tool != .selection else {
        return L10n.AnnotateContext.selected(L10n.AnnotateUI.annotation)
      }
      return L10n.AnnotateContext.selected(tool.displayName)
    case .toolDefaults:
      guard let tool = quickPropertiesTool else { return "" }
      return L10n.AnnotateContext.defaults(tool.displayName)
    case .hidden:
      return ""
    }
  }

  var quickPropertiesSupportsStrokeColor: Bool {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return quickSelectionAnySupport { $0.supportsQuickStrokeColor }
    }
    return quickPropertiesTool?.supportsQuickStrokeColor ?? false
  }

  var quickPropertiesSupportsFill: Bool {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return quickSelectionAnySupport { $0.supportsQuickFillColor }
    }
    return quickPropertiesTool?.supportsQuickFillColor ?? false
  }

  var quickPropertiesSupportsStrokeWidth: Bool {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return quickSelectionAnySupport { $0.supportsQuickStrokeWidth }
    }
    return quickPropertiesTool?.supportsQuickStrokeWidth ?? false
  }

  /// Dash styles apply to stroked geometry only; the arrow tool qualifies just
  /// for the classic (stroked) display type.
  var quickPropertiesSupportsLineStyle: Bool {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return quickSelectionAnySupport { $0.supportsQuickLineStyle }
    }
    guard let tool = quickPropertiesTool, tool.supportsQuickLineStyle else { return false }
    return tool != .arrow || activeArrowType == .classic
  }

  /// Text snapping shapes new strokes, so it belongs to the highlighter's
  /// defaults context — a committed highlight's geometry is already fixed, and
  /// every control in the selected-item context edits that item.
  var quickPropertiesSupportsHighlighterTextSnapping: Bool {
    quickPropertiesMode == .toolDefaults && quickPropertiesTool == .highlighter
  }

  /// Axis shapes new measurements only, like text snapping; a pinned span keeps its axis.
  var quickPropertiesSupportsMeasureAxis: Bool {
    quickPropertiesMode == .toolDefaults && quickPropertiesTool == .measure
  }

  /// Unit applies to new measurements and converts selected ones.
  var quickPropertiesSupportsMeasureUnit: Bool {
    quickPropertiesTool == .measure
  }

  var quickMeasureAxisBinding: Binding<MeasureAxis> {
    Binding(
      get: { [weak self] in self?.measureAxis ?? .both },
      set: { [weak self] axis in self?.measureAxis = axis }
    )
  }

  /// The selected measurement's unit when one is selected, otherwise the tool's.
  var quickMeasureUnitBinding: Binding<MeasureUnit> {
    Binding(
      get: { [weak self] in
        guard let self else { return .points }
        for annotation in self.quickPropertiesSelectionTargets {
          if case .measurement(let geometry) = annotation.type { return geometry.unit }
        }
        return self.measureUnit
      },
      set: { [weak self] unit in self?.setMeasureUnit(unit) }
    )
  }

  var quickPropertiesSupportsMagnifier: Bool {
    quickPropertiesTool == .magnifier
  }

  /// The first selected magnifier's style when one is selected, otherwise the tool's.
  var quickMagnifierStyle: MagnifierStyle {
    for annotation in quickPropertiesSelectionTargets {
      if let geometry = annotation.type.magnifierGeometry { return geometry.style }
    }
    return magnifierStyle
  }

  var quickHighlighterTextSnappingBinding: Binding<Bool> {
    Binding(
      get: { [weak self] in self?.isHighlighterTextSnappingEnabled ?? true },
      set: { [weak self] isEnabled in self?.isHighlighterTextSnappingEnabled = isEnabled }
    )
  }

  var quickStrokeWidthLabel: String {
    quickStrokeWidthUsesSizeLabel ? L10n.Common.size : L10n.Common.stroke
  }

  var quickStrokeWidthIcon: String {
    quickStrokeWidthUsesSizeLabel ? "arrow.up.left.and.arrow.down.right" : "line.diagonal"
  }

  var quickStrokeWidthDisplayText: String {
    let controlValue = quickStrokeWidthValue

    switch quickStrokeWidthSemanticTool {
    case .counter:
      return "\(Int(AnnotationProperties.counterDiameter(for: controlValue).rounded()))"
    case .blur:
      let value: CGFloat
      switch activeBlurType {
      case .pixelated:
        value = AnnotationProperties.pixelatedBlurSize(for: controlValue)
      case .gaussian:
        value = AnnotationProperties.gaussianBlurRadius(for: controlValue)
      case .skeleton, .secureRedact:
        value = AnnotationProperties.clampedControlValue(controlValue)
      case .hexagonal:
        value = AnnotationProperties.hexagonalScale(for: controlValue)
      case .crystallized:
        value = AnnotationProperties.crystallizeRadius(for: controlValue)
      case .pointillism:
        value = AnnotationProperties.pointillismRadius(for: controlValue)
      case .halftone:
        value = AnnotationProperties.halftoneWidth(for: controlValue)
      case .tape:
        value = AnnotationProperties.tapePatternSpacing(for: controlValue)
      case .washi:
        value = AnnotationProperties.washiPatternSpacing(for: controlValue)
      }
      return "\(Int(value.rounded()))"
    default:
      return "\(Int(controlValue.rounded()))"
    }
  }

  private var quickStrokeWidthUsesSizeLabel: Bool {
    switch quickStrokeWidthSemanticTool {
    case .blur, .counter:
      return true
    default:
      return false
    }
  }

  private var quickStrokeWidthSemanticTool: AnnotationToolType? {
    let selectedStrokeTargets = quickSelectionTargets(matching: { $0.supportsQuickStrokeWidth })
    if !selectedStrokeTargets.isEmpty {
      let tools = Set(selectedStrokeTargets.map { $0.type.toolType })
      guard tools.count == 1 else { return nil }
      return tools.first
    }
    return quickPropertiesTool
  }

  private var quickStrokeWidthValue: CGFloat {
    quickSelectionTargets(matching: { $0.supportsQuickStrokeWidth }).first?.properties.strokeWidth
      ?? defaultAnnotationProperties(for: quickPropertiesTool).strokeWidth
  }

  var quickPropertiesSupportsCornerRadius: Bool {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return quickSelectionAnySupport { $0.toolType.supportsQuickCornerRadius }
    }
    return quickPropertiesTool?.supportsQuickCornerRadius ?? false
  }

  var quickPropertiesSupportsSpotlightOpacity: Bool {
    if !quickPropertiesSelectionAnnotations.isEmpty {
      return quickSelectionAnySupport { if case .spotlight = $0 { return true }; return false }
    }
    return quickPropertiesTool == .spotlight
  }

  var quickStrokeColorBinding: Binding<Color> {
    Binding(
      get: { [weak self] in
        guard let self else { return .red }
        return self.quickSelectionTargets(matching: { $0.supportsQuickStrokeColor }).first?.properties.strokeColor
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).strokeColor
      },
      set: { [weak self] newColor in
        guard let self else { return }
        let selectedStrokeTargets = self.quickSelectionTargets(matching: { $0.supportsQuickStrokeColor })
        let hasSpotlightTarget = selectedStrokeTargets.contains { $0.type.toolType == .spotlight }
        let hasCounterTarget = selectedStrokeTargets.contains { $0.type.toolType == .counter }
        let didUpdateSelection = self.updateQuickSelectionProperties(
          strokeColor: newColor,
          recordsUndo: true,
          matching: { $0.supportsQuickStrokeColor }
        )
        if didUpdateSelection {
          if hasSpotlightTarget {
            self.updateDefaultAnnotationProperties(for: .spotlight, strokeColor: newColor)
          }
          if hasCounterTarget {
            self.updateDefaultAnnotationProperties(for: .counter, strokeColor: newColor)
          }
          if self.isQuickPropertiesSyncEnabled && !(
            hasSpotlightTarget && self.isTransparentColor(newColor)
          ) {
            self.rememberSharedAnnotationColor(newColor)
          } else if !self.isQuickPropertiesSyncEnabled {
            for tool in Set(selectedStrokeTargets.map(\.type.toolType))
              where tool.supportsQuickStrokeColor && tool != .spotlight && tool != .counter {
              self.updateDefaultAnnotationProperties(for: tool, strokeColor: newColor)
            }
          }
        } else {
          self.rememberAnnotationPrimaryColor(newColor, for: self.quickPropertiesTool)
        }
        if !didUpdateSelection, self.quickPropertiesTool == nil {
          self.strokeColor = newColor
        }
      }
    )
  }

  var quickFillColorBinding: Binding<Color> {
    Binding(
      get: { [weak self] in
        guard let self else { return .clear }
        return self.quickSelectionTargets(matching: { $0.supportsQuickFillColor }).first?.properties.fillColor
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).fillColor
      },
      set: { [weak self] newColor in
        guard let self else { return }
        let targets = self.quickSelectionTargets(matching: { $0.supportsQuickFillColor })
        let didUpdate = self.updateQuickSelectionProperties(
          fillColor: newColor,
          recordsUndo: true,
          matching: { $0.supportsQuickFillColor }
        )
        if didUpdate {
          for tool in Set(targets.map(\.type.toolType)) {
            self.updateDefaultAnnotationProperties(for: tool, fillColor: newColor)
          }
        } else if let tool = self.quickPropertiesTool {
          self.updateDefaultAnnotationProperties(for: tool, fillColor: newColor)
        } else {
          self.fillColor = newColor
        }
      }
    )
  }

  var quickStrokeWidthBinding: Binding<CGFloat> {
    Binding(
      get: { [weak self] in
        guard let self else { return 3 }
        return self.quickSelectionTargets(matching: { $0.supportsQuickStrokeWidth }).first?.properties.strokeWidth
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).strokeWidth
      },
      set: { [weak self] newWidth in
        guard let self else { return }
        let targets = self.quickSelectionTargets(matching: { $0.supportsQuickStrokeWidth })
        let didUpdate = self.updateQuickSelectionProperties(
          strokeWidth: newWidth,
          recordsUndo: true,
          matching: { $0.supportsQuickStrokeWidth }
        )
        if didUpdate {
          for tool in Set(targets.map(\.type.toolType)) {
            self.rememberAnnotationStrokeWidth(newWidth, for: tool)
          }
        } else {
          self.rememberAnnotationStrokeWidth(newWidth, for: self.quickPropertiesTool)
        }
      }
    )
  }

  var quickCornerRadiusBinding: Binding<CGFloat> {
    Binding(
      get: { [weak self] in
        guard let self else { return 0 }
        return self.quickSelectionTargets(matching: { $0.toolType.supportsQuickCornerRadius }).first?.properties.cornerRadius
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).cornerRadius
      },
      set: { [weak self] newRadius in
        guard let self else { return }
        let clampedRadius = max(0, newRadius)
        let targets = self.quickSelectionTargets(matching: { $0.toolType.supportsQuickCornerRadius })
        let didUpdate = self.updateQuickSelectionProperties(
          cornerRadius: clampedRadius,
          recordsUndo: true,
          matching: { $0.toolType.supportsQuickCornerRadius }
        )
        if didUpdate {
          for tool in Set(targets.map(\.type.toolType)) {
            self.rememberAnnotationCornerRadius(clampedRadius, for: tool)
          }
        } else {
          self.rememberAnnotationCornerRadius(clampedRadius, for: self.quickPropertiesTool)
        }
      }
    )
  }

  var quickLineStyleBinding: Binding<LineDashStyle> {
    Binding(
      get: { [weak self] in
        guard let self else { return .solid }
        return self.quickSelectionTargets(matching: { $0.supportsQuickLineStyle }).first?.properties.lineStyle
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).lineStyle
      },
      set: { [weak self] newStyle in
        guard let self else { return }
        let targets = self.quickSelectionTargets(matching: { $0.supportsQuickLineStyle })
        let didUpdate = self.updateQuickSelectionProperties(
          lineStyle: newStyle,
          recordsUndo: true,
          matching: { $0.supportsQuickLineStyle }
        )
        if didUpdate {
          for tool in Set(targets.map(\.type.toolType)) {
            self.rememberAnnotationLineStyle(newStyle, for: tool)
          }
        } else {
          self.rememberAnnotationLineStyle(newStyle, for: self.quickPropertiesTool)
        }
      }
    )
  }

  var quickSpotlightOpacityBinding: Binding<CGFloat> {
    Binding(
      get: { [weak self] in
        guard let self else { return 0.5 }
        return self.quickSelectionTargets(matching: { if case .spotlight = $0 { return true }; return false }).first?.properties.spotlightOpacity
          ?? self.annotations.first(where: { if case .spotlight = $0.type { return true }; return false })?.properties.spotlightOpacity
          ?? self.defaultAnnotationProperties(for: self.quickPropertiesTool).spotlightOpacity
      },
      set: { [weak self] newOpacity in
        guard let self else { return }
        self.applySpotlightOpacity(newOpacity, recordsUndo: true)
      }
    )
  }

  /// Spotlight dimming is a single canvas-wide overlay sourced from committed spotlight regions.
  /// Keep all existing spotlight items and the default tool property synchronized so dragging
  /// Darkness updates the canvas immediately regardless of which (or whether any) spotlight is selected.
  private func applySpotlightOpacity(_ opacity: CGFloat, recordsUndo: Bool) {
    let clampedOpacity = AnnotationProperties.clampedSpotlightOpacity(opacity)
    rememberAnnotationSpotlightOpacity(clampedOpacity, for: .spotlight)

    let spotlightTargets = annotations.filter {
      if case .spotlight = $0.type { return true }
      return false
    }
    guard !spotlightTargets.isEmpty else { return }

    let shouldRecordUndo = recordsUndo && spotlightTargets.contains(where: {
      annotationPropertiesWillChange($0, spotlightOpacity: clampedOpacity)
    })
    if shouldRecordUndo {
      if let snapshot = quickPropertiesGestureUndoSnapshot {
        pushUndoSnapshot(snapshot, annotationCount: snapshot.annotations.count)
        quickPropertiesGestureUndoSnapshot = nil
      } else if !isQuickPropertiesGestureEditing {
        saveState()
      }
    }

    for annotation in spotlightTargets {
      updateAnnotationProperties(id: annotation.id, spotlightOpacity: clampedOpacity)
    }
  }

  func rememberAnnotationSpotlightOpacity(_ opacity: CGFloat, for tool: AnnotationToolType?) {
    let clampedOpacity = AnnotationProperties.clampedSpotlightOpacity(opacity)
    // Always sync the global published value so annotationCreationProperties picks it up for new regions.
    self.spotlightOpacity = clampedOpacity
    if let tool, tool == .spotlight {
      updateDefaultAnnotationProperties(for: tool, spotlightOpacity: clampedOpacity)
    }
  }

  func activateTool(_ tool: AnnotationToolType) {
    if isTranslateAreaSelecting {
      endTranslateAreaSelection()
    }
    if editingTextAnnotationId != nil {
      commitTextEditing()
    }
    if tool != .selection {
      // A selected combined-image layer must not keep its handles or consume
      // clicks after the user switches back to drawing annotations.
      deselectAnnotation()
    }
    selectedTool = tool
    onToolActivated?(tool)
  }

  func deleteSelectedAnnotation() {
    let selectedIds = selectedAnnotationIds
    guard !selectedIds.isEmpty else { return }
    DiagnosticLogger.shared.log(.debug, .annotate, "Delete annotation", context: [
      "count": "\(selectedIds.count)"
    ])
    saveState()
    removeAnnotationsWithoutUndo(selectedIds)
    deselectAnnotation()
  }

  /// Removes annotations and their bookkeeping. Callers own the undo checkpoint
  /// (AI prompt runs record one checkpoint for the whole run).
  func removeAnnotationsWithoutUndo(_ ids: Set<UUID>) {
    guard !ids.isEmpty else { return }
    annotations.removeAll { ids.contains($0.id) }
    autoSizingTextAnnotationIDs.subtract(ids)
    ids.forEach { freeCombineBoundsByAnnotationID.removeValue(forKey: $0) }
    pruneUnusedEmbeddedAssets()
    updateImportWarningIfNeeded()
    refreshCombineLayout()
    setSelectedAnnotationIds(selectedAnnotationIds.subtracting(ids))
    hasUnsavedChanges = true
  }

  /// Commit the current text editing and exit edit mode
  func commitTextEditing() {
    commitTextEditing(selectsCommittedText: false)
  }

  /// 点击编辑区外提交文字时用：非空文字提交后保持选中，可直接拖动、缩放、旋转。
  func commitTextEditing(selectsCommittedText: Bool) {
    guard let editingId = editingTextAnnotationId else { return }

    var keepsAnnotation = false
    if let annotation = annotations.first(where: { $0.id == editingId }),
       case .text(let text) = annotation.type {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        recordTextEditingUndoIfNeeded(id: editingId, newText: trimmed)
        annotations.removeAll { $0.id == editingId }
        selectedAnnotationId = nil
        hasUnsavedChanges = true
      } else {
        updateAnnotationText(id: editingId, text: trimmed)
        keepsAnnotation = true
      }
    }
    finishTextEditing()
    if selectsCommittedText {
      setSelectedAnnotationIds(keepsAnnotation ? [editingId] : [])
    }
  }

  /// Deselect current annotation
  func deselectAnnotation() {
    setSelectedAnnotationIds([])
    finishTextEditing()
  }

  /// Nudge selected annotation by delta
  func nudgeSelectedAnnotation(dx: CGFloat, dy: CGFloat) {
    let selectedIds = selectedAnnotationIds
    guard !selectedIds.isEmpty else { return }

    saveState()
    for index in annotations.indices where selectedIds.contains(annotations[index].id) {
      translateAnnotation(at: index, dx: dx, dy: dy)
      if isCombineMode, combineMode == .freeCanvas,
         case .embeddedImage = annotations[index].type {
        freeCombineBoundsByAnnotationID[annotations[index].id] = annotations[index].bounds
      }
    }
  }

  private func translateAnnotations(dx: CGFloat, dy: CGFloat) {
    guard dx != 0 || dy != 0 else { return }
    for index in annotations.indices {
      translateAnnotation(at: index, dx: dx, dy: dy)
    }
  }

  private func translateAnnotation(at index: Int, dx: CGFloat, dy: CGFloat) {
    annotations[index] = annotations[index].translatedBy(dx: dx, dy: dy)
  }
}

nonisolated enum AnnotateTextLayout {
  static let horizontalPadding: CGFloat = 4
  static let verticalPadding: CGFloat = 4
  static let minWidth: CGFloat = 30
  static let minContentWidth: CGFloat = 20
  static let defaultInitialWidth: CGFloat = 200
  static let maxWidth: CGFloat = 2000
  static let maxHeight: CGFloat = 2000
  /// 字号上下限。滑杆、缩放手柄与渲染共用，缩放到极限时框与字同时停住。
  static let minFontSize: CGFloat = 8
  static let maxFontSize: CGFloat = 144

  static func clampedFontSize(_ size: CGFloat) -> CGFloat {
    min(max(size, minFontSize), maxFontSize)
  }

  static func font(size: CGFloat, fontName: String? = nil) -> NSFont {
    let clampedSize = clampedFontSize(size)
    if let resolved = AnnotateTextFont.resolveFont(named: fontName, size: clampedSize) {
      return resolved
    }
    return NSFont.systemFont(ofSize: clampedSize)
  }

  /// Resolves a font with bold weight support; flags `needsSyntheticBold` if the
  /// underlying typeface lacks a native bold variant (common with bundled CJK webfonts).
  static func resolvedFont(size: CGFloat, fontName: String? = nil, isBold: Bool) -> (font: NSFont, needsSyntheticBold: Bool) {
    let base = font(size: size, fontName: fontName)
    guard isBold else { return (base, false) }
    let converted = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
    if NSFontManager.shared.traits(of: converted).contains(.boldFontMask) {
      return (converted, false)
    }
    return (converted, true)
  }

  /// Picks a high-contrast halo/outline color opposite to the text's relative luminance.
  static func outlineColor(for textColor: Color) -> NSColor {
    let nsColor = NSColor(textColor).usingColorSpace(.sRGB) ?? NSColor(textColor)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    nsColor.getRed(&r, green: &g, blue: &b, alpha: &a)
    let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    if luminance > 0.72 {
      return NSColor(srgbRed: 0.07, green: 0.09, blue: 0.14, alpha: 0.96)
    }
    return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.96)
  }

  static func displayFont(size: CGFloat, fontName: String? = nil, isBold: Bool = false, scale: CGFloat) -> NSFont {
    let resolved = resolvedFont(size: size, fontName: fontName, isBold: isBold).font
    let displaySize = max(resolved.pointSize * scale, 1)

    if let scaledFont = NSFont(descriptor: resolved.fontDescriptor, size: displaySize) {
      return scaledFont
    }

    return NSFont.systemFont(ofSize: displaySize, weight: isBold ? .bold : .regular)
  }

  static func bounds(
    text: String,
    font: NSFont,
    origin: CGPoint,
    constrainedWidth: CGFloat? = nil,
    maximumHeight: CGFloat = maxHeight,
    presentation: TextPresentation = .plain,
    minimumBoxHeight: CGFloat? = nil
  ) -> CGRect {
    let finalWidth: CGFloat

    if let constrainedWidth = constrainedWidth {
      finalWidth = clampedWidth(constrainedWidth)
    } else {
      finalWidth = preferredAutoWidth(text: text, font: font, presentation: presentation)
    }

    let insets = TextBubbleGeometry.contentInsets(for: presentation, fontSize: font.pointSize)
    let contentWidth = max(finalWidth - insets.width * 2, minContentWidth)
    let contentHeight = ceil(contentSize(for: text, font: font, constrainedWidth: contentWidth).height)
    let resolvedMaximumHeight = max(minimumHeight(for: font), min(maximumHeight, maxHeight))
    let resolvedMinHeight = max(minimumHeight(for: font, presentation: presentation), minimumBoxHeight ?? 0)
    let finalHeight = min(max(contentHeight + insets.height * 2, resolvedMinHeight), resolvedMaximumHeight)

    return CGRect(
      x: origin.x,
      y: origin.y,
      width: finalWidth,
      height: finalHeight
    )
  }

  static func textRect(for text: String, font: NSFont, in bounds: CGRect, presentation: TextPresentation = .plain) -> CGRect {
    let insets = TextBubbleGeometry.contentInsets(for: presentation, fontSize: font.pointSize)
    let contentWidth = max(bounds.width - insets.width * 2, minContentWidth)
    let contentHeight = ceil(contentSize(for: text, font: font, constrainedWidth: contentWidth).height)
    let drawHeight = min(contentHeight, max(bounds.height, 0))
    let verticalInset = max((bounds.height - drawHeight) / 2, 0)

    return CGRect(
      x: bounds.minX + insets.width,
      y: bounds.minY + verticalInset,
      width: contentWidth,
      height: drawHeight
    )
  }

  static func measuredHeight(text: String, font: NSFont, constrainedWidth: CGFloat) -> CGFloat {
    bounds(
      text: text,
      font: font,
      origin: .zero,
      constrainedWidth: constrainedWidth
    ).height
  }

  static func textEditorInset(scale: CGFloat, presentation: TextPresentation = .plain, fontSize: CGFloat = 16) -> NSSize {
    let resolvedScale = max(scale, 0.0001)
    let insets = TextBubbleGeometry.contentInsets(for: presentation, fontSize: fontSize)
    return NSSize(
      width: insets.width * resolvedScale,
      height: insets.height * resolvedScale
    )
  }

  static func clampedWidth(_ width: CGFloat, maximumWidth: CGFloat = maxWidth) -> CGFloat {
    let resolvedMaximumWidth = max(minWidth, min(maximumWidth, maxWidth))
    return min(max(width, minWidth), resolvedMaximumWidth)
  }

  static func preferredAutoWidth(
    text: String,
    font: NSFont,
    minimumWidth: CGFloat = defaultInitialWidth,
    maximumWidth: CGFloat = maxWidth,
    presentation: TextPresentation = .plain
  ) -> CGFloat {
    let insets = TextBubbleGeometry.contentInsets(for: presentation, fontSize: font.pointSize)
    let measuredWidth = ceil(singleLineSize(for: text, font: font).width) + insets.width * 2
    let resolvedMaximumWidth = max(minWidth, min(maximumWidth, maxWidth))
    let resolvedMinimumWidth = min(max(minimumWidth, minWidth), resolvedMaximumWidth)
    return min(max(measuredWidth, resolvedMinimumWidth), resolvedMaximumWidth)
  }

  static func minimumHeight(for font: NSFont, presentation: TextPresentation = .plain) -> CGFloat {
    let insets = TextBubbleGeometry.contentInsets(for: presentation, fontSize: font.pointSize)
    return ceil(font.ascender - font.descender + font.leading) + insets.height * 2
  }

  private static func singleLineSize(for text: String, font: NSFont) -> CGSize {
    (measurementText(for: text) as NSString).size(withAttributes: textAttributes(font: font))
  }

  private static func contentSize(for text: String, font: NSFont, constrainedWidth: CGFloat) -> CGSize {
    let rect = (measurementText(for: text) as NSString).boundingRect(
      with: CGSize(width: constrainedWidth, height: maxHeight),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: textAttributes(font: font)
    )
    return rect.size
  }

  private static func measurementText(for text: String) -> String {
    text.isEmpty ? " " : text
  }

  private static func textAttributes(font: NSFont) -> [NSAttributedString.Key: Any] {
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = .byWordWrapping

    return [
      .font: font,
      .paragraphStyle: paragraphStyle
    ]
  }
}

// MARK: - Zoom Display

/// Observable carrier for the bottom-bar zoom readout. Kept separate from `AnnotateState` so
/// fit-scale changes during a live resize re-render only the zoom pill, and only when the
/// rounded percentage or preset list changes.
@MainActor
final class AnnotateZoomDisplayModel: ObservableObject {
  struct Signature: Equatable {
    var displayedPercent: Int
    var presetPercents: [Int]
  }

  @Published private(set) var signature = Signature(displayedPercent: 100, presetPercents: [])

  func update(_ newSignature: Signature) {
    guard newSignature != signature else { return }
    signature = newSignature
  }
}
