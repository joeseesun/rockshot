//
//  ComposerMainView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 ComposerState、ThemeManager；依赖 ComposerSlicerView / ComposerBentoView / ComposerClipboardPicker；
 *          依赖 ComposerControls（ComposerStageBackdrop、ComposerStudioButton、ComposerDropLoader）。
 * [OUTPUT]: 提供 ComposerMainView（工作室根布局）与 ComposerEmptyState（空状态含最近剪贴板快选条）。
 * [POS]: 切片与拼图工作室窗口的根布局，风格与 AnnotateMainView / ClipboardPanelView 全面统一：
 *        浅/深色自适应顶栏（模式切换 + 剪贴板选图 + 复制/导出）+ 微点阵画布舞台 + 右侧 304pt 分组检查器。
 *        全窗口支持拖入本地文件或直接从剪贴板/浏览器拖出的图片。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ComposerMainView: View {
  @ObservedObject var state: ComposerState
  @ObservedObject private var themeManager = ThemeManager.shared
  @State private var isDropTargeted = false
  @State private var isClipboardPickerPresented = false

  private let sidebarWidth: CGFloat = 304

  var body: some View {
    VStack(spacing: 0) {
      studioToolbar
      Rectangle()
        .fill(Color(nsColor: .separatorColor))
        .frame(height: 0.5)

      HStack(spacing: 0) {
        ZStack {
          ComposerStageBackdrop()
          preview
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          if isDropTargeted {
            dropOverlay
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()

        Rectangle()
          .fill(Color(nsColor: .separatorColor))
          .frame(width: 0.5)

        inspectorSidebar
          .frame(width: sidebarWidth)
      }
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .preferredColorScheme(themeManager.systemAppearance)
    .ignoresSafeArea(.all, edges: .top)
    .onDrop(of: ComposerDropLoader.supportedDropTypes, isTargeted: $isDropTargeted) { providers in
      ComposerDropLoader.imageURLs(from: providers) { urls in handleDrop(urls) }
      return true
    }
    .sheet(isPresented: $isClipboardPickerPresented) {
      ComposerClipboardPickerSheet(
        allowsMultiple: state.mode == .bento,
        maxSelection: max(1, ComposerState.maxBentoImages - state.bentoImages.count),
        prioritizeTall: state.mode == .slicer,
        onCancel: { isClipboardPickerPresented = false },
        onConfirmURLs: { urls in
          isClipboardPickerPresented = false
          handlePickedURLs(urls)
        }
      )
      .preferredColorScheme(themeManager.systemAppearance)
    }
  }

  // ============================================================
  // MARK: - 统一原生工作室顶栏
  // ============================================================

  private var studioToolbar: some View {
    ZStack {
      HStack(spacing: 10) {
        // 左侧留出红黄绿窗口按钮安全区 + 当前状态摘要
        statusPill
          .padding(.leading, 76)

        Spacer(minLength: 12)

        // 右侧高频出口：剪贴板选图 + 复制 + 主导出
        ComposerStudioButton(
          title: L10n.Composer.clipboardButton,
          icon: "photo.on.rectangle.angled",
          emphasis: .secondary,
          isEnabled: state.mode == .slicer || state.bentoImages.count < ComposerState.maxBentoImages
        ) {
          isClipboardPickerPresented = true
        }
        .tip(L10n.Composer.clipboardButtonHelp)

        if state.mode == .slicer {
          ComposerStudioButton(
            title: L10n.Composer.copyPage,
            icon: "doc.on.doc",
            emphasis: .secondary,
            isEnabled: !state.pages.isEmpty
          ) {
            state.copyCurrentPage()
          }
          ComposerStudioButton(
            title: L10n.Composer.exportAll,
            icon: "square.and.arrow.down",
            emphasis: .primary,
            isEnabled: !state.pages.isEmpty
          ) {
            state.exportAllPages()
          }
        } else {
          ComposerStudioButton(
            title: L10n.Composer.openAnnotate,
            icon: "pencil.and.outline",
            emphasis: .secondary,
            isEnabled: state.bentoPreview != nil
          ) {
            state.openBentoInAnnotate()
          }
          ComposerStudioButton(
            title: L10n.Composer.copyImage,
            icon: "doc.on.doc",
            emphasis: .secondary,
            isEnabled: state.bentoPreview != nil
          ) {
            state.copyBento()
          }
          ComposerStudioButton(
            title: L10n.Composer.savePNG,
            icon: "square.and.arrow.down",
            emphasis: .primary,
            isEnabled: state.bentoPreview != nil
          ) {
            state.saveBentoPNG()
          }
        }
      }
      .padding(.horizontal, 14)

      // 居中模式切换胶囊
      modeSwitcher
    }
    .frame(height: 52)
    .background(Color(nsColor: .windowBackgroundColor))
  }

  @ViewBuilder
  private var statusPill: some View {
    if state.mode == .slicer, !state.pages.isEmpty {
      HStack(spacing: 5) {
        if state.isAnalyzing {
          ProgressView().controlSize(.mini)
        }
        Text(L10n.Composer.statusPagesRatio(state.pages.count, state.aspect.ratioLabel))
          .font(.system(size: 11.5, weight: .medium).monospacedDigit())
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 9)
      .frame(height: 24)
      .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.05)))
    } else if state.mode == .bento, !state.bentoImages.isEmpty {
      HStack(spacing: 5) {
        if state.isComposing {
          ProgressView().controlSize(.mini)
        }
        Text(L10n.Composer.statusBentoCount(state.bentoImages.count, ComposerState.maxBentoImages))
          .font(.system(size: 11.5, weight: .medium).monospacedDigit())
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 9)
      .frame(height: 24)
      .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.05)))
    }
  }

  private var modeSwitcher: some View {
    HStack(spacing: 2) {
      modeTab(mode: .slicer, title: L10n.Composer.modeSlicer, icon: "scissors")
      modeTab(mode: .bento, title: L10n.Composer.modeBento, icon: "rectangle.grid.2x2")
    }
    .padding(3)
    .background(
      Capsule(style: .continuous)
        .fill(Color.primary.opacity(0.065))
    )
    .overlay(
      Capsule(style: .continuous)
        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  private func modeTab(mode: ComposerState.Mode, title: String, icon: String) -> some View {
    let isSelected = state.mode == mode
    return Button {
      state.mode = mode
    } label: {
      HStack(spacing: 5) {
        Image(systemName: icon)
          .font(.system(size: 11, weight: .semibold))
        Text(title)
          .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
      }
      .foregroundStyle(isSelected ? .primary : .secondary)
      .padding(.horizontal, 12)
      .frame(height: 26)
      .background(
        Capsule(style: .continuous)
          .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
      )
      .shadow(color: .black.opacity(isSelected ? 0.10 : 0), radius: 2, y: 1)
      .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
  }

  // ============================================================
  // MARK: - 画布区 & 检查器
  // ============================================================

  @ViewBuilder
  private var preview: some View {
    switch state.mode {
    case .slicer:
      ComposerSlicerPreview(
        state: state,
        onOpenClipboardPicker: { isClipboardPickerPresented = true }
      )
    case .bento:
      ComposerBentoPreview(
        state: state,
        onOpenClipboardPicker: { isClipboardPickerPresented = true }
      )
    }
  }

  private var inspectorSidebar: some View {
    ScrollView(.vertical, showsIndicators: false) {
      Group {
        switch state.mode {
        case .slicer:
          ComposerSlicerSidebar(state: state)
        case .bento:
          ComposerBentoSidebar(
            state: state,
            onOpenClipboardPicker: { isClipboardPickerPresented = true }
          )
        }
      }
      .padding(14)
    }
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private var dropOverlay: some View {
    let remaining = max(0, ComposerState.maxBentoImages - state.bentoImages.count)
    let hintText: String = {
      if state.mode == .slicer {
        return L10n.Composer.dropSlicerHint
      }
      return remaining > 0
        ? L10n.Composer.dropBentoHint(remaining)
        : L10n.Composer.dropBentoLimit(ComposerState.maxBentoImages)
    }()

    return ZStack {
      Color.accentColor.opacity(0.08)
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(
          Color.accentColor.opacity(0.85),
          style: StrokeStyle(lineWidth: 2, dash: [8, 6])
        )
        .padding(14)
      HStack(spacing: 8) {
        Image(systemName: state.mode == .slicer ? "scissors" : "plus.rectangle.on.rectangle")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Color.accentColor)
        Text(hintText)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(.primary)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(.regularMaterial, in: Capsule(style: .continuous))
      .overlay(Capsule(style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
      .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }
    .allowsHitTesting(false)
  }

  private func handleDrop(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    switch state.mode {
    case .slicer:
      state.loadSlicerImage(at: urls[0])
    case .bento:
      state.appendBentoImages(urls: urls)
    }
  }

  private func handlePickedURLs(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    switch state.mode {
    case .slicer:
      state.loadSlicerImage(at: urls[0])
    case .bento:
      if state.bentoImages.isEmpty {
        state.setBentoImages(urls: urls)
      } else {
        state.appendBentoImages(urls: urls)
      }
    }
  }
}

// ============================================================
// MARK: - 工作室空状态（含最近剪贴板快选胶片条）
// ============================================================

struct ComposerEmptyState: View {
  let icon: String
  let title: String
  let subtitle: String
  let primaryButtonTitle: String
  let allowsMultiple: Bool
  let maxSelection: Int
  let prioritizeTall: Bool
  let onChooseFiles: () -> Void
  let onOpenClipboardPicker: () -> Void
  let onPickedFromFilmstrip: ([URL]) -> Void

  var body: some View {
    VStack(spacing: 22) {
      Spacer(minLength: 12)

      VStack(spacing: 14) {
        ZStack {
          RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.accentColor.opacity(0.10))
            .frame(width: 56, height: 56)
          Image(systemName: icon)
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(Color.accentColor)
        }

        VStack(spacing: 5) {
          Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.primary)
          Text(subtitle)
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
        }

        HStack(spacing: 10) {
          ComposerStudioButton(
            title: L10n.Composer.pickFromClipboard,
            icon: "photo.on.rectangle.angled",
            emphasis: .primary,
            controlHeight: 32,
            action: onOpenClipboardPicker
          )
          ComposerStudioButton(
            title: primaryButtonTitle,
            icon: "folder",
            emphasis: .secondary,
            controlHeight: 32,
            action: onChooseFiles
          )
        }
        .padding(.top, 2)
      }
      .padding(.horizontal, 32)
      .padding(.vertical, 26)
      .background(
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
      )
      .shadow(color: .black.opacity(0.06), radius: 14, y: 4)

      ComposerClipboardFilmstrip(
        allowsMultiple: allowsMultiple,
        maxSelection: maxSelection,
        prioritizeTall: prioritizeTall,
        onOpenFullPicker: onOpenClipboardPicker,
        onConfirmURLs: onPickedFromFilmstrip
      )

      Spacer(minLength: 12)
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
