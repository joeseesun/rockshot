//
//  OCRResultCardView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、OCRResultCardModel、OCRResultTextEditor、OCRImageSelectionView、TranslationIconPillButton、LiquidGlassActionButton、OCRStructuredDelivery、OCRActionableEntity 与 L10n
 * [OUTPUT]: 导出 OCRResultCardView（双栏截图识别与可编辑 OCR 结果视图，含选区感知复制/翻译、合并换行、还原原文、表格/代码一键复制及链接/二维码实体条）
 * [POS]: Features/Capture/OCR 的根 SwiftUI 视图，嵌入 OCRResultCardWindow 并随窗口调整两侧工作区
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct OCRResultCardView: View {
  @ObservedObject var model: OCRResultCardModel
  @ObservedObject private var streamSession = TextCaptureContinuousSession.ocr
  @Binding var showsImagePane: Bool
  let onToggleImagePane: () -> Void
  let onClose: () -> Void
  let onTogglePin: () -> Void
  let onResnip: () -> Void
  var onRefreshLastRegion: () -> Void = {}
  var onNavigateHistory: (Int) -> Void = { _ in }
  var onToggleMergedStream: () -> Void = {}
  var onCopyAllStream: () -> Void = {}
  var onClearStream: () -> Void = {}
  var onRemoveStreamEntry: (UUID) -> Void = { _ in }
  let onCopyPrimary: () -> Void
  let onTranslate: () -> Void
  let onOpenSettings: () -> Void

  @State private var copiedPrimaryFeedback = false
  @State private var copiedPrimaryResetTask: Task<Void, Never>?
  @State private var copiedStructuredAction: OCRStructuredAction?
  @State private var copiedStructuredResetTask: Task<Void, Never>?
  @State private var showAllEntities = false

  private static let margin: CGFloat = 14
  private static let wellShape = Radius.rect(Radius.tile)
  private static let collapsedEntityLimit = 3

  var body: some View {
    VStack(spacing: 0) {
      topBar
        .padding(.horizontal, Self.margin)
        .frame(height: 48)
        .layoutPriority(1)
      Divider()
      if streamSession.isStreamExpanded && streamSession.entries.count >= 2 {
        TextCaptureStreamListView(
          session: streamSession,
          showsTranslation: false,
          onCopyEntry: { entry in
            ClipboardHelper.copyText(entry.sourceText)
            QuickAccessSound.complete.play()
          },
          onRemoveEntry: onRemoveStreamEntry
        )
        .padding(.horizontal, Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if showsImagePane {
        GeometryReader { proxy in
          let rightWidth = min(proxy.size.width * 0.54, max(320, proxy.size.width * 0.44))
          HStack(spacing: 0) {
            imagePane
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            transcriptPane
              .frame(width: rightWidth, height: proxy.size.height)
          }
        }
      } else {
        transcriptPane
          .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
          .clipped()
      }
      Divider()
      footerBar
        .padding(.horizontal, Self.margin)
        .frame(height: 54)
        .layoutPriority(1)
    }
    .onDisappear {
      copiedPrimaryResetTask?.cancel()
      copiedStructuredResetTask?.cancel()
    }
    .onChange(of: model.copyFeedbackGeneration) { _ in flashPrimaryCopied() }
    .ignoresSafeArea()
  }

  private func paneLabel(_ title: String, icon: String) -> some View {
    Label(title, systemImage: icon)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(LiquidGlassTokens.inkBody)
      .lineLimit(1)
  }

  private var imagePane: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        paneLabel(L10n.OCRResult.imagePaneTitle, icon: "photo")
        Spacer(minLength: 0)
        if let image = model.image {
          Text(verbatim: "\(image.width) × \(image.height)")
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(LiquidGlassTokens.inkMuted)
        }
      }
      .padding(.horizontal, Self.margin)
      .frame(height: 38)

      if let image = model.image {
        OCRImageSelectionView(
          image: image,
          lines: model.lines,
          text: model.originalText,
          selection: model.imageSelection,
          onSelect: { model.selectInImage($0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ZStack {
          Color.black.opacity(0.06)
          if model.phase == .recognizing {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
          }
        }
      }
    }
  }

  private var transcriptPane: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        paneLabel(L10n.OCRResult.textPaneTitle, icon: "text.alignleft")
        Spacer(minLength: 0)
        if model.phase == .ready {
          if model.imageOnlyRange != nil {
            badgePill(text: L10n.OCRResult.originalSelectionBadge, tint: Color.accentColor)
          } else {
            countBadge
          }
        }
      }
      .frame(height: 38)

      switch model.phase {
      case .recognizing:
        recognizingSkeletonSection
        Spacer()
      case .failed(let message):
        recognitionFailureSection(message: message)
        Spacer()
      case .ready:
        readyContentSection
      }
    }
    .padding(.horizontal, Self.margin)
    .padding(.bottom, 10)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .textBackgroundColor).opacity(0.68))
  }

  // MARK: - Top Bar

  private var topBar: some View {
    HStack(spacing: 7) {
      Image(systemName: "text.viewfinder")
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(Color.accentColor)
      Text(L10n.OCRResult.windowTitle)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(LiquidGlassTokens.inkPrimary)
        .lineLimit(1)
      statusBadge
      Spacer(minLength: 4)
      HStack(spacing: 7) {
        TextCaptureStreamTopBarControls(
          session: streamSession,
          onNavigatePrevious: { onNavigateHistory(-1) },
          onNavigateNext: { onNavigateHistory(1) },
          onToggleMerged: onToggleMergedStream,
          onRefreshLastRegion: onRefreshLastRegion
        )
        TranslationIconPillButton(
          systemName: "sidebar.left",
          isActive: showsImagePane,
          tipText: showsImagePane
            ? L10n.Translate.toggleImagePaneHideTip
            : L10n.Translate.toggleImagePaneShowTip,
          action: onToggleImagePane
        )
        TranslationIconPillButton(
          systemName: "pin",
          activeSystemName: "pin.fill",
          isActive: model.isPinned,
          tipText: model.isPinned ? L10n.Translate.unpinWindowTip : L10n.Translate.pinWindowTip,
          action: onTogglePin
        )

        TranslationIconPillButton(
          systemName: "viewfinder",
          tipText: L10n.OCRResult.resnipTip,
          action: onResnip
        )
        .disabled(model.phase == .recognizing)
        TranslationIconPillButton(
          systemName: "gearshape",
          tipText: L10n.OCRResult.settingsTip,
          action: onOpenSettings
        )
        TranslationIconPillButton(
          systemName: "xmark",
          iconSize: 10.5,
          tipText: L10n.Translate.closeTip,
          action: onClose
        )
      }
      .fixedSize(horizontal: true, vertical: false)
      .layoutPriority(1)
    }
  }

  @ViewBuilder
  private var statusBadge: some View {
    if model.isPinned {
      badgePill(text: L10n.Translate.pinnedBadge, tint: Color.accentColor)
    } else if model.hasUnsavedEdits {
      badgePill(text: L10n.OCRResult.editedBadge, tint: Color.orange)
    } else if model.phase == .ready && model.autoCopiedOnArrival && !model.isDirty {
      badgePill(text: L10n.OCRResult.autoCopiedBadge, tint: Color.green)
    }
  }

  private func badgePill(text: String, tint: Color) -> some View {
    Text(text)
      .font(.system(size: 10, weight: .semibold))
      .foregroundStyle(tint)
      .lineLimit(1)
      .fixedSize(horizontal: true, vertical: false)
      .padding(.horizontal, 6)
      .frame(height: 18)
      .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
      .allowsHitTesting(false)
  }

  // MARK: - Recognizing & Failure States

  private var recognizingSkeletonSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ProgressView()
          .controlSize(.small)
        Text(L10n.OCR.extractingContent)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(LiquidGlassTokens.inkBody)
      }

      VStack(alignment: .leading, spacing: 7) {
        skeletonBar(widthRatio: 0.92)
        skeletonBar(widthRatio: 0.76)
        skeletonBar(widthRatio: 0.54)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.05)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
  }

  private func skeletonBar(widthRatio: CGFloat) -> some View {
    GeometryReader { proxy in
      RoundedRectangle(cornerRadius: 4, style: .continuous)
        .fill(LiquidGlassTokens.veilFill.opacity(0.11))
        .frame(width: proxy.size.width * widthRatio)
    }
    .frame(height: 10)
  }

  private func recognitionFailureSection(message: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "exclamationmark.circle")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Color.orange)
      Text(message)
        .font(.system(size: 12))
        .foregroundStyle(LiquidGlassTokens.inkBody)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      TranslationIconPillButton(
        systemName: "viewfinder",
        tipText: L10n.OCRResult.resnipTip,
        action: onResnip
      )
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.05)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
  }

  // MARK: - Ready Content

  private var readyContentSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      OCRResultTextEditor(
        text: Binding(
          get: { model.currentText },
          set: { model.updateText($0) }
        ),
        selectedRange: Binding(
          get: { model.selectedRange },
          set: { model.updateSelection($0) }
        ),
        isCode: isCodeStructuredContent,
        requestInitialFocus: true,
        onEditorClick: {
          if model.imageOnlyRange != nil { model.updateSelection(nil) }
        }
      )
      .frame(minHeight: 64, maxHeight: .infinity)
      .background(Self.wellShape.fill(Color(nsColor: .textBackgroundColor)))
      .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
      .clipShape(Self.wellShape)

      if model.structuredContent != nil || !model.entities.isEmpty {
        ScrollView(.vertical) {
          VStack(spacing: 6) {
            if let structured = model.structuredContent {
              structuredContentSection(structured)
            }
            if !model.entities.isEmpty { entitiesSection }
          }
        }
        .frame(minHeight: 0, maxHeight: supplementalHeight)
      }
      editingUtilityRow
    }
  }

  private var isCodeStructuredContent: Bool {
    if case .code = model.structuredContent { return true }
    return false
  }

  private var supplementalHeight: CGFloat {
    let structured: CGFloat = model.structuredContent == nil ? 0 : 92
    let entities = CGFloat(min(4, model.entities.count)) * 30
    return min(156, structured + entities + 16)
  }

  private var editingUtilityRow: some View {
    HStack(spacing: 6) {
      Spacer(minLength: 4)

      if model.isDirty {
        OCRUtilityCapsuleButton(
          title: L10n.OCRResult.restoreOriginal,
          systemImage: "arrow.uturn.backward",
          isActive: false,
          tipText: L10n.OCRResult.restoreOriginalTip
        ) {
          model.restoreOriginal()
        }
      }

      OCRUtilityCapsuleButton(
        title: L10n.Translate.mergeLineBreaks,
        systemImage: "text.alignleft",
        isActive: false,
        tipText: L10n.Translate.mergeLineBreaksTip
      ) {
        model.mergeLineBreaks()
      }
    }
  }

  private var countBadge: some View {
    let label: String = {
      if let selected = model.selectedText {
        return L10n.OCRResult.selectionCountBadge(selected: selected.count, total: model.currentText.count)
      }
      return L10n.Translate.characterCountBadge(model.currentText.count)
    }()

    return Text(label)
      .font(.system(size: 10.5, weight: .medium).monospacedDigit())
      .foregroundStyle(model.isSelectionActive ? Color.accentColor : LiquidGlassTokens.inkMuted)
      .padding(.horizontal, 7)
      .frame(height: 20)
      .background(
        Capsule(style: .continuous)
          .fill(model.isSelectionActive ? Color.accentColor.opacity(0.12) : LiquidGlassTokens.veilFill.opacity(0.06))
      )
  }

  // MARK: - Structured Content (Table / Code)

  private func structuredContentSection(_ content: OCRStructuredContent) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 6) {
        Image(systemName: content.headerIcon)
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(Color.accentColor)
        Text(content.cardSummary)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(LiquidGlassTokens.inkBody)
          .lineLimit(1)
        Spacer(minLength: 0)
      }

      PreferencesFlowLayout(horizontalSpacing: 6, verticalSpacing: 6, alignment: .leading) {
        ForEach(content.actions, id: \.self) { action in
          let isCopied = copiedStructuredAction == action
          OCRUtilityCapsuleButton(
            title: isCopied ? L10n.OCRResult.copiedFeedback : action.title,
            systemImage: isCopied ? "checkmark" : action.systemImage,
            isActive: isCopied,
            tipText: action.title
          ) {
            if OCRStructuredDelivery.write(action, content: content) {
              QuickAccessSound.complete.play()
              model.markCopiedCurrentEdit()
              flashStructuredCopied(action)
            }
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.045)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
  }

  // MARK: - Actionable Entities (Links / QR / Email / Phone)

  private var entitiesSection: some View {
    let visible = showAllEntities
      ? model.entities
      : Array(model.entities.prefix(Self.collapsedEntityLimit))
    let hiddenCount = max(0, model.entities.count - Self.collapsedEntityLimit)

    return VStack(alignment: .leading, spacing: 5) {
      ForEach(visible) { entity in
        OCRResultEntityRow(entity: entity) { url in
          NSWorkspace.shared.open(url)
        }
      }

      if hiddenCount > 0 {
        Button {
          showAllEntities.toggle()
        } label: {
          HStack(spacing: 4) {
            Text(showAllEntities ? L10n.SmartOCR.entityCollapse : L10n.SmartOCR.entityShowMore(hiddenCount))
              .font(.system(size: 10.5, weight: .medium))
            Image(systemName: showAllEntities ? "chevron.up" : "chevron.down")
              .font(.system(size: 8.5, weight: .semibold))
          }
          .foregroundStyle(LiquidGlassTokens.inkMuted)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.045)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
  }

  // MARK: - Footer Action Bar

  private var footerBar: some View {
    let hasCopyableText = model.phase == .ready
      && !model.effectiveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

    return HStack(spacing: 8) {
      footerHint
        .frame(minWidth: 0, alignment: .leading)

      Spacer(minLength: 4)

      if streamSession.isStreamExpanded && streamSession.entries.count >= 2 {
        TextCaptureStreamFooterActions(
          count: streamSession.entries.count,
          onClear: onClearStream,
          onCopyAll: onCopyAllStream
        )
        .layoutPriority(1)
      } else if hasCopyableText {
        HStack(spacing: 8) {
          LiquidGlassActionButton(
            title: model.isSelectionActive ? L10n.OCRResult.translateSelectionAction : L10n.OCRResult.translateAction,
            icon: "character.book.closed",
            trailingKey: "⌘T",
            emphasis: .secondary,
            action: onTranslate
          )
          .tip(L10n.OCRResult.translateTip)

          LiquidGlassActionButton(
            title: primaryCopyButtonTitle,
            icon: copiedPrimaryFeedback ? "checkmark" : "doc.on.doc",
            trailingKey: copiedPrimaryFeedback ? nil : "⌘↩",
            emphasis: .primary,
            action: onCopyPrimary
          )
          .tip(model.isSelectionActive ? L10n.OCRResult.copySelectionTip : L10n.OCRResult.copyTip)
        }
        .layoutPriority(1)
      }
    }
  }

  private var primaryCopyButtonTitle: String {
    if copiedPrimaryFeedback {
      return L10n.OCRResult.copiedFeedback
    }
    return model.isSelectionActive ? L10n.OCRResult.copySelectionAction : L10n.OCRResult.copyAction
  }

  static func resolvedFooterHint(
    isPinned: Bool,
    hasUnsavedEdits: Bool,
    showsImagePane: Bool,
    hasImage: Bool,
    hasLines: Bool
  ) -> (icon: String, text: String) {
    if isPinned {
      return ("pin.fill", L10n.Translate.footerPinnedHint)
    }
    if hasUnsavedEdits {
      return ("pencil", L10n.OCRResult.footerUnsavedHint)
    }
    if showsImagePane, hasImage, hasLines {
      return ("cursorarrow.rays", L10n.OCRResult.imageSelectionHint)
    }
    return ("hand.tap", L10n.Translate.footerEphemeralHint)
  }

  private var footerHint: some View {
    let (icon, text) = Self.resolvedFooterHint(
      isPinned: model.isPinned,
      hasUnsavedEdits: model.hasUnsavedEdits,
      showsImagePane: showsImagePane,
      hasImage: model.image != nil,
      hasLines: !model.lines.isEmpty
    )

    return Label {
      Text(text)
        .lineLimit(1)
        .truncationMode(.tail)
    } icon: {
      Image(systemName: icon)
        .font(.system(size: 9.5, weight: .semibold))
    }
    .font(.system(size: 10.5))
    .foregroundStyle(LiquidGlassTokens.inkMuted)
  }

  private func flashPrimaryCopied() {
    copiedPrimaryResetTask?.cancel()
    copiedPrimaryFeedback = true
    copiedPrimaryResetTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      guard !Task.isCancelled else { return }
      copiedPrimaryFeedback = false
    }
  }

  private func flashStructuredCopied(_ action: OCRStructuredAction) {
    copiedStructuredResetTask?.cancel()
    copiedStructuredAction = action
    copiedStructuredResetTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      guard !Task.isCancelled else { return }
      copiedStructuredAction = nil
    }
  }
}

// MARK: - Subviews (Zero Hover Jitter)

private struct OCRUtilityCapsuleButton: View {
  let title: String
  let systemImage: String
  let isActive: Bool
  let tipText: String
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: systemImage)
          .font(.system(size: 9.5, weight: .semibold))
        Text(title)
          .font(.system(size: 10.5, weight: .medium))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .foregroundStyle(isActive ? Color.accentColor : (isHovered ? LiquidGlassTokens.inkPrimary : LiquidGlassTokens.inkBody))
      .padding(.horizontal, 8)
      .frame(height: 22)
      .background(
        Capsule(style: .continuous)
          .fill(
            isActive
              ? Color.accentColor.opacity(isHovered ? 0.22 : 0.16)
              : LiquidGlassTokens.veilFill.opacity(isHovered ? 0.11 : 0.055)
          )
      )
      .overlay(
        Capsule(style: .continuous)
          .strokeBorder(
            isActive
              ? Color.accentColor.opacity(0.42)
              : LiquidGlassTokens.veilFill.opacity(isHovered ? 0.18 : 0.09),
            lineWidth: 0.5
          )
      )
      .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
    .fixedSize(horizontal: true, vertical: false)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.14), value: isHovered)
    .tip(tipText)
    .accessibilityLabel(tipText)
  }
}

private struct OCRResultEntityRow: View {
  let entity: OCRActionableEntity
  let onOpen: (URL) -> Void

  @State private var isHoveringRow = false
  @State private var isHoveringCopy = false
  @State private var isHoveringOpen = false
  @State private var isCopied = false

  private var iconName: String {
    switch entity.kind {
    case .link: return "globe"
    case .email: return "envelope"
    case .phone: return "phone"
    case .qrCode: return "qrcode"
    }
  }

  private var openLabel: String {
    switch entity.kind {
    case .link, .qrCode: return L10n.Common.open
    case .email: return L10n.SmartOCR.entityActionEmail
    case .phone: return L10n.SmartOCR.entityActionCall
    }
  }

  var body: some View {
    HStack(spacing: 7) {
      Image(systemName: iconName)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(isHoveringRow ? Color.accentColor : LiquidGlassTokens.inkMuted)
        .frame(width: 14)

      Text(entity.displayValue)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(LiquidGlassTokens.inkPrimary)
        .lineLimit(1)
        .truncationMode(.middle)

      Spacer(minLength: 4)

      Button {
        copyEntity()
      } label: {
        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
          .font(.system(size: 9.5, weight: .semibold))
          .foregroundStyle(isCopied ? Color.green : (isHoveringCopy ? LiquidGlassTokens.inkPrimary : LiquidGlassTokens.inkMuted))
          .frame(width: 20, height: 20)
          .background(Circle().fill(LiquidGlassTokens.veilFill.opacity(isHoveringCopy ? 0.12 : 0)))
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .onHover { isHoveringCopy = $0 }
      .tip(L10n.Common.copy)

      if let url = entity.actionURL {
        Button {
          onOpen(url)
        } label: {
          HStack(spacing: 3) {
            Text(openLabel)
              .font(.system(size: 10.5, weight: .medium))
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
            Image(systemName: "arrow.up.right")
              .font(.system(size: 8.5, weight: .bold))
          }
          .foregroundStyle(isHoveringOpen ? Color.white : LiquidGlassTokens.inkPrimary)
          .padding(.horizontal, 7)
          .frame(height: 20)
          .background(
            Capsule(style: .continuous)
              .fill(isHoveringOpen ? Color.accentColor : LiquidGlassTokens.veilFill.opacity(0.09))
          )
          .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
        .onHover { isHoveringOpen = $0 }
        .tip(L10n.OCR.openLinkAccessibility(entity.rawValue))
      }
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 4)
    .background(
      Radius.controlRect(forHeight: 28)
        .fill(LiquidGlassTokens.veilFill.opacity(isHoveringRow ? 0.06 : 0))
    )
    .onHover { isHoveringRow = $0 }
    .animation(.easeOut(duration: 0.12), value: isHoveringRow)
  }

  private func copyEntity() {
    ClipboardHelper.copyText(entity.rawValue)
    QuickAccessSound.complete.play()
    isCopied = true
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_400_000_000)
      isCopied = false
    }
  }
}
