//
//  TranslationComparisonView.swift
//  Rockshot
//
/**
 * [INPUT]: depends on SwiftUI, Translation, TranslationCardModel, TranslationCardView, TranslationCardSubviews, ScreenshotTranslationModel, LiquidGlassTokens, and L10n
 * [OUTPUT]: provides TranslationComparisonView (unified dual-pane screenshot translation workspace: collapsible left image pane with Original / In-Place Translated Image toggle + zoom + copy translated image, paired with right Bob-style multi-service translation card)
 * [POS]: Features/Capture/Translation unified visual shell matching OCRResultCardView; collapses smoothly to the 440pt compact card when left image pane is hidden
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import SwiftUI
import Translation

struct TranslationComparisonView: View {
  @ObservedObject var textModel: TranslationCardModel
  @ObservedObject var overlayModel: ScreenshotTranslationModel
  @ObservedObject private var streamSession = TextCaptureContinuousSession.translate
  let showsImagePane: Bool
  let initialShowsOverlayImage: Bool

  let onToggleImagePane: () -> Void
  let onShowsOverlayChanged: (Bool) -> Void
  let onClose: () -> Void
  let onTogglePin: () -> Void
  let onResnip: () -> Void
  var onRefreshLastRegion: (() -> Void)? = nil
  var onNavigateHistory: ((Int) -> Void)? = nil
  var onToggleMergedStream: (() -> Void)? = nil
  var onCopyAllStream: (() -> Void)? = nil
  var onClearStream: (() -> Void)? = nil
  var onRemoveStreamEntry: ((UUID) -> Void)? = nil
  let onCopyAndClose: () -> Void
  let onCopyTranslatedImage: () -> Void
  let onOpenSettings: () -> Void
  var onDesiredWindowHeightChange: ((CGFloat) -> Void)? = nil

  @State private var showsOverlayImage: Bool
  @State private var zoom: CGFloat = 1
  @State private var pinching: CGFloat = 1
  @State private var copiedImageFeedback = false

  init(
    textModel: TranslationCardModel,
    overlayModel: ScreenshotTranslationModel,
    showsImagePane: Bool,
    initialShowsOverlayImage: Bool,
    onToggleImagePane: @escaping () -> Void,
    onShowsOverlayChanged: @escaping (Bool) -> Void,
    onClose: @escaping () -> Void,
    onTogglePin: @escaping () -> Void,
    onResnip: @escaping () -> Void,
    onRefreshLastRegion: (() -> Void)? = nil,
    onNavigateHistory: ((Int) -> Void)? = nil,
    onToggleMergedStream: (() -> Void)? = nil,
    onCopyAllStream: (() -> Void)? = nil,
    onClearStream: (() -> Void)? = nil,
    onRemoveStreamEntry: ((UUID) -> Void)? = nil,
    onCopyAndClose: @escaping () -> Void,
    onCopyTranslatedImage: @escaping () -> Void,
    onOpenSettings: @escaping () -> Void,
    onDesiredWindowHeightChange: ((CGFloat) -> Void)? = nil
  ) {
    self.textModel = textModel
    self.overlayModel = overlayModel
    self.showsImagePane = showsImagePane
    self.initialShowsOverlayImage = initialShowsOverlayImage
    self.onToggleImagePane = onToggleImagePane
    self.onShowsOverlayChanged = onShowsOverlayChanged
    self.onClose = onClose
    self.onTogglePin = onTogglePin
    self.onResnip = onResnip
    self.onRefreshLastRegion = onRefreshLastRegion
    self.onNavigateHistory = onNavigateHistory
    self.onToggleMergedStream = onToggleMergedStream
    self.onCopyAllStream = onCopyAllStream
    self.onClearStream = onClearStream
    self.onRemoveStreamEntry = onRemoveStreamEntry
    self.onCopyAndClose = onCopyAndClose
    self.onCopyTranslatedImage = onCopyTranslatedImage
    self.onOpenSettings = onOpenSettings
    self.onDesiredWindowHeightChange = onDesiredWindowHeightChange
    _showsOverlayImage = State(initialValue: initialShowsOverlayImage)
  }

  private static let margin: CGFloat = 14

  var body: some View {
    VStack(spacing: 0) {
      topBar
        .padding(.horizontal, Self.margin)
        .frame(height: 48)
      Divider()

      if showsImagePane && !(streamSession.isStreamExpanded && streamSession.entries.count >= 2) {
        GeometryReader { proxy in
          let rightWidth = min(proxy.size.width * 0.54, max(390, proxy.size.width * 0.44))
          HStack(spacing: 0) {
            imagePane
              .frame(maxWidth: .infinity, maxHeight: .infinity)
              .clipped()
            Divider()
            rightTextPane
              .frame(width: rightWidth, height: proxy.size.height, alignment: .topLeading)
              .clipped()
          }
        }
      } else {
        rightTextPane
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .clipped()
      }
    }
    .background {
      if #available(macOS 15.0, *), let request = overlayModel.appleRequest {
        Color.clear
          .frame(width: 1, height: 1)
          .translationTask(TranslationSession.Configuration(source: request.source, target: request.target)) { @MainActor session in
            await overlayModel.runApple(request, session: session)
          }
          .id(request.id)
      }
    }
    .onChange(of: showsOverlayImage) { wantsOverlay in
      onShowsOverlayChanged(wantsOverlay)
      if wantsOverlay {
        startOverlayIfNeeded()
      }
    }
    .onAppear {
      if showsOverlayImage {
        startOverlayIfNeeded()
      }
    }
    .ignoresSafeArea()
  }

  private func startOverlayIfNeeded() {
    switch overlayModel.phase {
    case .ready, .nothingToTranslate:
      return
    case .recognizing, .translating:
      if overlayModel.translated == nil {
        overlayModel.start()
      }
    case .failed:
      overlayModel.start()
    }
  }

  // MARK: - Top Bar

  private var topBar: some View {
    TranslationCardTopBar(
      model: textModel,
      onTogglePin: onTogglePin,
      onResnip: onResnip,
      onRefreshLastRegion: onRefreshLastRegion,
      onNavigateHistory: onNavigateHistory,
      onToggleMergedStream: onToggleMergedStream,
      showsImagePaneToggle: true,
      isImagePaneExpanded: showsImagePane,
      onToggleImagePane: onToggleImagePane,
      onOpenSettings: onOpenSettings,
      onClose: onClose
    )
  }

  // MARK: - Left Image Pane

  private var imagePane: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Picker("", selection: $showsOverlayImage) {
          Text(L10n.Translate.imagePaneOriginalSegment).tag(false)
          Text(L10n.Translate.imagePaneOverlaySegment).tag(true)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()

        if showsOverlayImage {
          overlayStatusChip
        }

        Spacer(minLength: 4)

        if showsOverlayImage, overlayModel.translated != nil {
          Button {
            onCopyTranslatedImage()
            copiedImageFeedback = true
          } label: {
            HStack(spacing: 4) {
              Image(systemName: copiedImageFeedback ? "checkmark" : "photo.on.rectangle")
                .font(.system(size: 10, weight: .semibold))
              Text(copiedImageFeedback ? L10n.Translate.copied : L10n.Translate.imageCopy)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(copiedImageFeedback ? Color.green : LiquidGlassTokens.inkPrimary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
              Capsule(style: .continuous)
                .fill(copiedImageFeedback ? Color.green.opacity(0.14) : LiquidGlassTokens.veilFill.opacity(0.08))
            )
            .overlay(
              Capsule(style: .continuous)
                .strokeBorder(LiquidGlassTokens.veilFill.opacity(0.12), lineWidth: 0.5)
            )
          }
          .buttonStyle(.plain)
          .fixedSize(horizontal: true, vertical: false)
          .layoutPriority(1)
          .tip(L10n.Translate.imageCopy)
          .task(id: copiedImageFeedback) {
            guard copiedImageFeedback else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { copiedImageFeedback = false }
          }
        }
      }
      .padding(.horizontal, Self.margin)
      .frame(height: 40)

      imageCanvas
      Divider()
      zoomBar
    }
  }

  @ViewBuilder
  private var overlayStatusChip: some View {
    switch overlayModel.phase {
    case .recognizing, .translating:
      HStack(spacing: 5) {
        ProgressView().controlSize(.mini)
        Text(overlayModel.phase == .recognizing ? L10n.OCR.extractingContent : L10n.Translate.translating)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(LiquidGlassTokens.inkMuted)
          .lineLimit(1)
      }
    case .ready(let missing) where missing > 0:
      Button {
        overlayModel.start()
      } label: {
        Label("\(missing)", systemImage: "arrow.clockwise")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(Color.orange)
      }
      .buttonStyle(.plain)
      .tip(L10n.Translate.imageRetryMissing)
    case .failed(let message):
      Button {
        overlayModel.start()
      } label: {
        Label(L10n.Translate.retry, systemImage: "exclamationmark.circle")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(Color.orange)
      }
      .buttonStyle(.plain)
      .tip(message)
    case .nothingToTranslate:
      Text(L10n.Translate.alreadyInTarget(overlayModel.target.displayName))
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(LiquidGlassTokens.inkMuted)
        .lineLimit(1)
    case .ready:
      EmptyView()
    }
  }

  private var imageCanvas: some View {
    let displayedImage = showsOverlayImage
      ? (overlayModel.translated ?? overlayModel.original)
      : overlayModel.original
    let scale = min(6, max(0.25, zoom * pinching))

    return GeometryReader { proxy in
      let natural = displayedImage.size
      let fitScale = min(
        1,
        min(
          max(1, proxy.size.width - 24) / max(1, natural.width),
          max(1, proxy.size.height - 24) / max(1, natural.height)
        )
      )
      let width = max(1, natural.width * fitScale * scale)
      let height = max(1, natural.height * fitScale * scale)

      ScrollView([.horizontal, .vertical]) {
        Image(nsImage: displayedImage)
          .resizable()
          .interpolation(.high)
          .frame(width: width, height: height)
          .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
          .contentShape(Rectangle())
          .onTapGesture(count: 2) { zoom = zoom == 1 ? 2 : 1 }
          .simultaneousGesture(
            MagnificationGesture()
              .onChanged { pinching = $0 }
              .onEnded { zoom = min(6, max(0.25, zoom * $0)); pinching = 1 }
          )
      }
      .background(Color.black.opacity(0.06))
    }
  }

  private var zoomBar: some View {
    HStack(spacing: 6) {
      TranslationIconPillButton(systemName: "minus.magnifyingglass", size: 22, tipText: L10n.VideoEditorTimeline.zoomOut) {
        zoom = max(0.25, zoom / 1.25)
      }
      .disabled(zoom <= 0.25)
      Button("\(Int((zoom * 100).rounded()))%") { zoom = 1 }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .frame(width: 42)
        .tip(L10n.Automations.canvasActualSize)
      TranslationIconPillButton(systemName: "plus.magnifyingglass", size: 22, tipText: L10n.VideoEditorTimeline.zoomIn) {
        zoom = min(6, zoom * 1.25)
      }
      .disabled(zoom >= 6)
      Divider().frame(height: 12)
      TranslationIconPillButton(
        systemName: "arrow.up.left.and.arrow.down.right", size: 22, tipText: L10n.Automations.canvasZoomToFit
      ) { zoom = 1 }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 52)
  }

  // MARK: - Right Translation Pane

  private var rightTextPane: some View {
    TranslationCardView(
      model: textModel,
      showsTopBar: false,
      embedsInSplitPane: true,
      onClose: onClose,
      onTogglePin: onTogglePin,
      onResnip: onResnip,
      onRefreshLastRegion: onRefreshLastRegion,
      onNavigateHistory: onNavigateHistory,
      onToggleMergedStream: onToggleMergedStream,
      onCopyAllStream: onCopyAllStream,
      onClearStream: onClearStream,
      onRemoveStreamEntry: onRemoveStreamEntry,
      onCopyAndClose: onCopyAndClose,
      onOpenSettings: onOpenSettings,
      onHeightChange: { paneHeight in
        // Add 49pt for the comparison window's 48pt top bar + 1pt divider.
        onDesiredWindowHeightChange?(paneHeight + 49)
      }
    )
  }
}
