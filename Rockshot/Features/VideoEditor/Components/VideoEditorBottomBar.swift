//
//  VideoEditorBottomBar.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、VideoEditorState、CloudShareService、ClipboardHelper、QuickAccessManager 与 SoundManager。
 * [OUTPUT]: 提供 VideoEditorBottomBar（取消、云端上传并复制链接、导出转换主操作栏）。
 * [POS]: VideoEditor/Components 的底栏操作组件，与 VideoEditorWindowController 协同管理导出状态与云端链接同步。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

/// Bottom bar for video editor with Cancel, Cloud Upload, and Convert buttons
struct VideoEditorBottomBar: View {
  @ObservedObject var state: VideoEditorState
  var primaryActionTitle: String = L10n.VideoEditor.convert
  var onCancel: () -> Void
  var onConvert: () -> Void

  @ObservedObject private var cloudManager = CloudManager.shared

  @State private var isCloudUploading = false
  @State private var cloudUploadProgress: Double = 0
  @State private var cloudUploadError: String?
  @State private var showCloudNotConfiguredAlert = false
  @State private var showOverwriteConfirmation = false
  @State private var expandedSettingsTab: VideoEditorExportSettingsTab?

  private var shouldShowCloudButton: Bool {
    cloudManager.isConfigured && QuickAccessActionConfigurationStore.shared.isEnabled(.uploadToCloud)
  }

  private var alreadyUploadedToCloud: Bool {
    state.cloudURL != nil
  }

  private var effectivePrimaryActionTitle: String {
    if !state.isGIF, !state.isStudioBackedGIF, state.exportSettings.outputFormat == .gif {
      return L10n.VideoEditor.exportAsGIF
    }
    return primaryActionTitle
  }

  private var targetFileSizeTab: VideoEditorExportSettingsTab {
    state.isGIF ? .gifCompression : .quality
  }

  var body: some View {
    VStack(spacing: 0) {
      Divider()

      VStack(spacing: 0) {
        // Settings drawer — expands above the pill row. It renders OUTSIDE the row's
        // glass group: a conditional insert inside a `GlassEffectContainer` re-composites
        // the merged glass pass and erases the sibling buttons' labels during the animation.
        // Top gap matches the row's bottom padding so the block is vertically balanced.
        if let settingsTab = expandedSettingsTab {
          VideoEditorExportSettingsDrawer(
            state: state,
            tab: settingsTab,
            onClose: {
              withAnimation(LiquidGlassTokens.settleSpring) {
                expandedSettingsTab = nil
              }
            }
          )
          .padding(.horizontal, WindowSpacingConfiguration.default.toolbarHPadding)
          .padding(.top, 12)
          .transition(
            .opacity
              .combined(with: .move(edge: .bottom))
          )
        }

        HStack(spacing: 12) {
          // Cancel button (left)
          Button(L10n.Common.cancel, action: onCancel)
            .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))

          // Export settings pills (Quality / Dimensions / Audio for video,
          // Compress / Dimensions / GIF Info for GIF) — each toggles its drawer section.
          VideoEditorExportSettingsBar(state: state, expandedTab: $expandedSettingsTab)

          Spacer(minLength: 8)

          VideoEditorFileSizeBadge(
            state: state,
            isActive: expandedSettingsTab == targetFileSizeTab
          ) {
            withAnimation(LiquidGlassTokens.settleSpring) {
              expandedSettingsTab = expandedSettingsTab == targetFileSizeTab ? nil : targetFileSizeTab
            }
          }

          if shouldShowCloudButton {
            let tooltip = alreadyUploadedToCloud
              ? L10n.AnnotateUI.uploadedToCloud
              : (state.cloudKey != nil ? L10n.AnnotateUI.reuploadToCloud : L10n.AnnotateUI.uploadToCloud)

            BottomBarButton(
              icon: alreadyUploadedToCloud ? "checkmark.icloud" : "icloud.and.arrow.up",
              tooltip: tooltip
            ) {
              if state.cloudKey != nil, !alreadyUploadedToCloud {
                showOverwriteConfirmation = true
              } else {
                handleCloudUpload()
              }
            }
            .disabled(isCloudUploading || alreadyUploadedToCloud)
          }

          // Primary action button (right) - always enabled
          Button(effectivePrimaryActionTitle, action: onConvert)
            .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))
            .keyboardShortcut("s", modifiers: [.command])
        }
        .padding(.horizontal, WindowSpacingConfiguration.default.toolbarHPadding)
        .padding(.vertical, 12)
        // One effect container for the row, so the glass is evaluated in a single pass.
        // Stable content only — the drawer stays outside it (see comment above).
        .liquidGlassGroup(spacing: Spacing.sm)
      }

      // Cloud upload progress bar (always present to avoid layout shift)
      ProgressView(value: cloudUploadProgress)
        .progressViewStyle(.linear)
        .frame(height: 3)
        .opacity(isCloudUploading ? 1 : 0)
    }
    .alert(L10n.AnnotateUI.cloudNotConfiguredTitle, isPresented: $showCloudNotConfiguredAlert) {
      Button(L10n.Common.ok, role: .cancel) {}
    } message: {
      Text(L10n.AnnotateUI.cloudNotConfiguredMessage)
    }
    .alert(L10n.AnnotateUI.overwriteCloudFileTitle, isPresented: $showOverwriteConfirmation) {
      Button(L10n.Common.overwrite) {
        handleCloudUpload(overwrite: true)
      }
      .keyboardShortcut(.defaultAction)
      Button(L10n.Common.cancel, role: .cancel) {}
    } message: {
      Text(L10n.AnnotateUI.overwriteCloudFileMessage)
    }
    .onReceive(NotificationCenter.default.publisher(for: .videoEditorCloudUpload)) { _ in
      // ⌘U keyboard shortcut triggers cloud upload
      guard shouldShowCloudButton, !isCloudUploading, !alreadyUploadedToCloud else { return }
      if state.cloudKey != nil {
        showOverwriteConfirmation = true
      } else {
        handleCloudUpload()
      }
    }
    .onChange(of: state.exportSettings.outputFormat) { format in
      if format == .gif, expandedSettingsTab == .audio {
        withAnimation(LiquidGlassTokens.settleSpring) {
          expandedSettingsTab = nil
        }
      }
    }
  }

  // MARK: - Cloud Upload Flow

  private func handleCloudUpload(overwrite: Bool = false) {
    guard cloudManager.isConfigured else {
      showCloudNotConfiguredAlert = true
      return
    }

    let sourceURL = state.sourceURL

    isCloudUploading = true
    cloudUploadProgress = 0
    let uploadStartTime = Date()
    let oldCloudKey = overwrite ? nil : state.cloudKey // If not overwriting, save old key for cleanup

    // Animate progress to 80% quickly to show activity
    withAnimation(.easeOut(duration: 0.4)) {
      cloudUploadProgress = 0.8
    }

    Task {
      do {
        let fileAccess = SandboxFileAccessManager.shared.beginAccessingURL(sourceURL)
        defer { fileAccess.stop() }

        // Use old key if overwriting to replace the object, otherwise upload with fresh key
        let uploadKey = overwrite ? state.cloudKey : nil
        let result = try await cloudManager.upload(fileURL: sourceURL, existingKey: uploadKey)

        // Delete old cloud file if we generated a fresh one and had a previous one
        if let oldKey = oldCloudKey {
          Task.detached(priority: .utility) {
            do {
              try await CloudManager.shared.deleteByKey(key: oldKey)
            } catch {
              DiagnosticLogger.shared.logError(.cloud, error, "Video editor old cloud object cleanup failed")
            }
          }
        }

        // Store cloud URL and key on state
        state.cloudURL = result.publicURL
        state.cloudKey = result.key

        // Copy cloud link to pasteboard
        ClipboardHelper.copyText(result.publicURL.absoluteString)

        // Ensure minimum visual duration (~600ms total)
        let elapsed = Date().timeIntervalSince(uploadStartTime)
        let remainingDelay = max(0, 0.6 - elapsed)

        withAnimation(.easeIn(duration: 0.15)) {
          cloudUploadProgress = 1.0
        }

        if remainingDelay > 0 {
          try? await Task.sleep(nanoseconds: UInt64(remainingDelay * 1_000_000_000))
        }

        isCloudUploading = false
        SoundManager.playCopy()

        // Sync with Quick Access item if linked
        if let itemId = state.quickAccessItemId {
          QuickAccessManager.shared.setCloudURL(id: itemId, url: result.publicURL, key: result.key)
        }

        DiagnosticLogger.shared.log(
          .info,
          .cloud,
          "Video editor cloud upload completed",
          context: ["fileName": sourceURL.lastPathComponent]
        )

        // Auto-close window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
          NSApp.keyWindow?.close()
        }
      } catch {
        isCloudUploading = false
        cloudUploadProgress = 0
        cloudUploadError = error.localizedDescription
        DiagnosticLogger.shared.logError(
          .cloud,
          error,
          "Video editor cloud upload failed",
          context: ["fileName": sourceURL.lastPathComponent]
        )
      }
    }
  }
}

// MARK: - File Size Summary Badge

/// Always-visible compact file size readout showing current file size and live
/// estimated output size when edits, compression, or Video→GIF conversion are active.
private struct VideoEditorFileSizeBadge: View {
  @ObservedObject var state: VideoEditorState
  let isActive: Bool
  let action: () -> Void

  @State private var isHovered = false

  private var showsEstimate: Bool {
    state.hasSizeImpactingChanges && state.estimatedFileSize > 0
  }

  private var deltaText: String? {
    guard showsEstimate, let delta = state.fileSizeDeltaPercent, abs(delta) >= 2 else {
      return nil
    }
    return delta < 0 ? "−\(abs(delta))%" : "+\(delta)%"
  }

  private var deltaColor: Color {
    guard let delta = state.fileSizeDeltaPercent else { return .secondary }
    return delta <= 0 ? .green : .orange
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if !state.isGIF, state.exportSettings.outputFormat == .gif {
          Text("GIF")
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.accentColor.opacity(0.14), in: Capsule(style: .continuous))
        } else {
          Image(systemName: "doc")
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(.secondary)
        }

        Text(state.fileSizeString)
          .font(.system(size: 11, weight: .medium))
          .foregroundColor(showsEstimate ? .secondary : .primary)

        if showsEstimate {
          Image(systemName: "arrow.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(.secondary)

          Text(state.formattedEstimatedFileSize)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.primary)

          if let deltaText {
            Text(deltaText)
              .font(.system(size: 10, weight: .semibold))
              .foregroundColor(deltaColor)
          }
        }
      }
      .monospacedDigit()
      .lineLimit(1)
      .fixedSize(horizontal: true, vertical: false)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .liquidGlassChrome(
        shape: Capsule(style: .continuous),
        isVisible: isHovered || isActive,
        isActive: isActive
      )
      .animation(LiquidGlassTokens.hoverSpring, value: isHovered)
      .animation(LiquidGlassTokens.hoverSpring, value: isActive)
      .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(LiquidGlassTokens.hoverSpring) { isHovered = hovering }
    }
    .tip(
      L10n.VideoEditor.fileSizeBadgeTooltip(
        current: state.fileSizeString,
        estimated: state.formattedEstimatedFileSize,
        hasChanges: showsEstimate
      )
    )
  }
}

// MARK: - Preview

#Preview {
  VideoEditorBottomBar(
    state: VideoEditorState(url: URL(fileURLWithPath: "/tmp/test-video.mp4")),
    onCancel: {},
    onConvert: {}
  )
  .frame(width: 600)
  .background(Color(NSColor.windowBackgroundColor))
}
