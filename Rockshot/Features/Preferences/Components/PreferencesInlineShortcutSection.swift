//
//  PreferencesInlineShortcutSection.swift
//  Rockshot
//
//  [INPUT]: SwiftUI; KeyboardShortcutManager, ShortcutValidationService, PreferencesNavigationState, ShortcutRecorderView, PrefSection
//  [OUTPUT]: GlobalShortcutKind(shortcutDescription/shortcutFootnote), PreferencesInlineShortcutSection
//  [POS]: 嵌入式全局快捷键配置块：在「截图 / 屏幕录制 / OCR」标签页顶部直接展示并修改对应快捷键，并与 Shortcuts 总览页双向同步。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

extension Notification.Name {
  static let globalShortcutsDidChange = Notification.Name("Rockshot.globalShortcutsDidChange")
}

extension GlobalShortcutKind {
  var shortcutDescription: String {
    switch self {
    case .fullscreen: L10n.PreferencesShortcuts.captureFullscreenDescription
    case .area: L10n.PreferencesShortcuts.captureAreaDescription
    case .repeatArea: L10n.PreferencesShortcuts.captureRepeatAreaDescription
    case .delayedCapture: L10n.PreferencesShortcuts.captureDelayedDescription
    case .delayedFullscreen: L10n.PreferencesShortcuts.captureDelayedFullscreenDescription
    case .areaAnnotate: L10n.PreferencesShortcuts.captureAreaAnnotateDescription
    case .capturePin: L10n.PreferencesShortcuts.capturePinDescription
    case .pinClipboard: L10n.PreferencesShortcuts.pinClipboardDescription
    case .composeBento: "打开拼图与前后对比工作室，支持从剪贴板快选多图"
    case .activeWindow: L10n.PreferencesShortcuts.captureActiveWindowDescription
    case .scrollingCapture: L10n.PreferencesShortcuts.captureScrollingDescription
    case .objectCutout: L10n.PreferencesShortcuts.captureCutoutDescription
    case .ocr: L10n.PreferencesShortcuts.captureTextDescription
    case .translate: L10n.Translate.shortcutDescription
    case .translateSelection: L10n.Translate.selectionTranslateShortcutSubtitle
    case .smartElement: L10n.PreferencesShortcuts.smartElementCaptureDescription
    case .recording: L10n.PreferencesShortcuts.recordVideoDescription
    case .pauseResumeRecording: L10n.PreferencesShortcuts.pauseResumeRecordingDescription
    case .togglePenRecording: L10n.PreferencesShortcuts.togglePenRecordingDescription
    case .restartRecording: L10n.PreferencesShortcuts.restartRecordingDescription
    case .deleteRecording: L10n.PreferencesShortcuts.deleteRecordingDescription
    case .annotate: L10n.PreferencesShortcuts.openAnnotateDescription
    case .videoEditor: L10n.PreferencesShortcuts.openVideoEditorDescription
    case .cloudUploads: L10n.PreferencesShortcuts.cloudUploadsDescription
    case .pickColor: L10n.PreferencesShortcuts.pickColorDescription
    case .measureScreen: L10n.PreferencesShortcuts.measureScreenDescription
    case .shortcutList: L10n.PreferencesShortcuts.shortcutListDescription
    case .history: L10n.PreferencesShortcuts.openHistoryDescription
    case .clipboard: L10n.ClipboardLibrary.openActionDescription
    }
  }

  var shortcutFootnote: String? {
    switch self {
    case .pauseResumeRecording, .togglePenRecording, .restartRecording, .deleteRecording:
      return L10n.PreferencesShortcuts.activeOnlyWhileRecording
    default:
      return nil
    }
  }
}

struct PreferencesInlineShortcutSection: View {
  let kinds: [GlobalShortcutKind]

  @State private var shortcuts: [GlobalShortcutKind: ShortcutConfig?] = [:]
  @State private var enabledFlags: [GlobalShortcutKind: Bool] = [:]
  @State private var validationIssues: [GlobalShortcutKind: ShortcutValidationIssue] = [:]
  @State private var globalMasterEnabled: Bool = KeyboardShortcutManager.shared.isEnabled

  private let manager = KeyboardShortcutManager.shared
  private let validator = ShortcutValidationService.shared

  var body: some View {
    PrefSection(L10n.PreferencesShortcuts.inlineSectionTitle) {
      ForEach(kinds, id: \.self) { kind in
        ShortcutRecorderView(
          label: kind.displayName,
          description: kind.shortcutDescription,
          footnote: kind.shortcutFootnote,
          shortcut: shortcutBinding(for: kind),
          defaultShortcut: KeyboardShortcutManager.defaultBinding(for: kind),
          isEnabled: enabledBinding(for: kind),
          validationIssue: validationIssues[kind],
          onSwap: swapAction(for: kind),
          onShortcutChanged: { applyShortcut($0, for: kind) }
        )
        .disabled(!globalMasterEnabled)
        .opacity(globalMasterEnabled ? 1 : 0.5)
      }

      HStack {
        if !globalMasterEnabled {
          Text(L10n.PreferencesShortcuts.shortcutsOff)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .lineLimit(1)
        }
        Spacer()
        Button(L10n.PreferencesShortcuts.manageAllShortcuts) {
          PreferencesNavigationState.shared.select(.shortcuts)
        }
        .buttonStyle(.link)
        .controlSize(.small)
      }
      .padding(.top, 2)
    }
    .onAppear { syncFromManager() }
    .onReceive(NotificationCenter.default.publisher(for: .globalShortcutsDidChange)) { _ in
      syncFromManager()
    }
  }

  private func syncFromManager() {
    globalMasterEnabled = manager.isEnabled
    var nextShortcuts: [GlobalShortcutKind: ShortcutConfig?] = [:]
    var nextEnabled: [GlobalShortcutKind: Bool] = [:]
    for kind in kinds {
      nextShortcuts[kind] = manager.shortcut(for: kind)
      nextEnabled[kind] = manager.isShortcutEnabled(for: kind)
    }
    shortcuts = nextShortcuts
    enabledFlags = nextEnabled
  }

  private func shortcutBinding(for kind: GlobalShortcutKind) -> Binding<ShortcutConfig?> {
    Binding(
      get: { shortcuts[kind] ?? manager.shortcut(for: kind) },
      set: { shortcuts[kind] = $0 }
    )
  }

  private func enabledBinding(for kind: GlobalShortcutKind) -> Binding<Bool> {
    Binding(
      get: { enabledFlags[kind] ?? manager.isShortcutEnabled(for: kind) },
      set: { newValue in
        if newValue {
          switch validator.validateGlobalShortcut(manager.shortcut(for: kind), for: kind) {
          case .accept(let issue):
            validationIssues[kind] = issue
          case .reject(let issue):
            validationIssues[kind] = issue
            return
          }
        } else {
          validationIssues.removeValue(forKey: kind)
        }
        enabledFlags[kind] = newValue
        manager.setShortcutEnabled(newValue, for: kind)
      }
    )
  }

  private func swapAction(for kind: GlobalShortcutKind) -> (() -> Void)? {
    guard let proposal = validationIssues[kind]?.swapProposal,
          case .combo(let requested) = proposal.value,
          case .global(let ownerKind) = proposal.owner else { return nil }
    return {
      guard manager.shortcut(for: ownerKind) == requested else { return }
      let original = manager.shortcut(for: kind)
      guard applyShortcut(nil, for: ownerKind),
            applyShortcut(requested, for: kind) else {
        manager.setShortcut(requested, for: ownerKind)
        return
      }
      _ = applyShortcut(original, for: ownerKind)
      syncFromManager()
    }
  }

  @discardableResult
  private func applyShortcut(_ config: ShortcutConfig?, for kind: GlobalShortcutKind) -> Bool {
    switch validator.validateGlobalShortcut(config, for: kind) {
    case .accept(let issue):
      validationIssues[kind] = issue
      shortcuts[kind] = config
      manager.setShortcut(config, for: kind)
      return true
    case .reject(let issue):
      validationIssues[kind] = issue
      return false
    }
  }
}
