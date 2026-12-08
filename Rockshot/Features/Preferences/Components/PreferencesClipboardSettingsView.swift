//
//  PreferencesClipboardSettingsView.swift
//  Rockshot
//
//  [INPUT]: PreferencesKeys.clipboardLibrary*（@AppStorage）；ClipboardLibraryPreferences / ClipboardRetentionTier；
//           ClipLibraryStore（占用统计、实时过期淘汰、清理图片与全部历史）；ClipboardMonitor.readAccess + ClipboardAccess（读取授权）；
//           PreferencesClipboardAppFilterSection；SettingRow
//  [OUTPUT]: ClipboardSettingsView（偏好设置 ▸ 剪贴板）
//  [POS]: 剪贴板历史的设置页，与 HistorySettingsView 并列；路由见 PreferencesView。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

struct ClipboardSettingsView: View {
  private enum PendingClearKind: Identifiable {
    case imagesOnly
    case allHistory

    var id: Self { self }
  }

  @AppStorage(PreferencesKeys.clipboardLibraryEnabled) private var enabled = true
  @AppStorage(PreferencesKeys.clipboardLibraryCaptureMode) private var captureModeRaw = ClipboardCaptureMode.all.rawValue
  @AppStorage(PreferencesKeys.clipboardLibraryCaptureText) private var captureText = true
  @AppStorage(PreferencesKeys.clipboardLibraryCaptureImages) private var captureImages = true
  @AppStorage(PreferencesKeys.clipboardLibraryCaptureFiles) private var captureFiles = true
  @AppStorage(PreferencesKeys.clipboardLibraryStripCompanionImages) private var stripCompanionImages = true
  @AppStorage(PreferencesKeys.clipboardLibraryIgnoreSmallImages) private var ignoreSmallImages = false
  @AppStorage(PreferencesKeys.clipboardLibraryMaxItemMB) private var maxItemMB = ClipboardLibraryPreferences.defaultMaxItemMB
  @AppStorage(PreferencesKeys.clipboardLibraryMaxStorageMB) private var maxStorageMB = ClipboardLibraryPreferences.defaultMaxStorageMB
  @AppStorage(PreferencesKeys.clipboardLibraryMaxCount) private var maxCount = ClipboardLibraryPreferences.defaultMaxCount
  @AppStorage(PreferencesKeys.clipboardLibraryRetentionDays) private var retentionDays = ClipboardLibraryPreferences.defaultRetentionDays
  @AppStorage(PreferencesKeys.clipboardLibraryPasteOnSelect) private var pasteOnSelect = true
  @AppStorage(PreferencesKeys.clipboardLibraryRecognizeImageText) private var recognizeText = true
  @AppStorage(PreferencesKeys.clipboardLibraryIndexVideoText) private var indexVideoText = true
  @AppStorage(PreferencesKeys.clipboardLibraryIncludeCaptures) private var includeCaptures = true

  @State private var storageText = L10n.PreferencesGeneral.calculating
  @State private var pendingClear: PendingClearKind?
  @ObservedObject private var monitor = ClipboardMonitor.shared

  private static let countOptions = [200, 500, 1000, 2000, 5000, 0]
  private static let maxItemMBOptions = [2, 5, 10, 15, 25, 50, 0]
  private static let maxStorageMBOptions = [100, 250, 500, 1024, 2048, 0]

  private var normalizedRetentionDays: Int {
    max(0, retentionDays)
  }

  private var retentionSelectionBinding: Binding<Int> {
    Binding(
      get: { normalizedRetentionDays },
      set: { retentionDays = max(0, $0) }
    )
  }

  private var captureMode: ClipboardCaptureMode {
    ClipboardCaptureMode(rawValue: captureModeRaw) ?? .all
  }

  private var captureModeHint: String {
    switch captureMode {
    case .all: return L10n.ClipboardLibrary.guardModeAllHint
    case .light: return L10n.ClipboardLibrary.guardModeLightHint
    case .collectOnly: return L10n.ClipboardLibrary.guardModeCollectOnlyHint
    }
  }

  var body: some View {
    form
      .onAppear { monitor.refreshReadAccess() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        monitor.refreshReadAccess()
      }
  }

  private var form: some View {
    PrefForm {
      PrefSection {
        SettingRow(title: L10n.ClipboardLibrary.prefsEnable, description: L10n.ClipboardLibrary.prefsEnableHint) {
          Toggle("", isOn: $enabled).labelsHidden()
        }
        SettingRow(title: L10n.ClipboardLibrary.guardModeTitle, description: captureModeHint) {
          Picker("", selection: $captureModeRaw) {
            Text(L10n.ClipboardLibrary.guardModeAll).tag(ClipboardCaptureMode.all.rawValue)
            Text(L10n.ClipboardLibrary.guardModeLight).tag(ClipboardCaptureMode.light.rawValue)
            Text(L10n.ClipboardLibrary.guardModeCollectOnly).tag(ClipboardCaptureMode.collectOnly.rawValue)
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
        }
        SettingRow(title: L10n.RockshotSetup.nameClipboard, description: L10n.RockshotSetup.clipboardHint) {
          if monitor.readAccess.canCapture {
            Label(L10n.RockshotSetup.prefsAccessAllowed, systemImage: "checkmark.circle.fill")
              .foregroundStyle(.green)
          } else {
            Button(L10n.RockshotSetup.bannerAction) { ClipboardAccess.requestOrOpenSettings() }
          }
        }
        SettingRow(title: L10n.ClipboardLibrary.prefsShortcut, description: L10n.ClipboardLibrary.openActionDescription) {
          Text(KeyboardShortcutManager.shared.shortcut(for: .clipboard)?.displayString ?? "—")
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
        }
        SettingRow(title: L10n.ClipboardLibrary.prefsPasteOnSelect, description: L10n.ClipboardLibrary.prefsPasteOnSelectHint) {
          Toggle("", isOn: $pasteOnSelect).labelsHidden()
        }
        SettingRow(title: L10n.ClipboardLibrary.prefsOCR, description: L10n.ClipboardLibrary.prefsOCRHint) {
          Toggle("", isOn: $recognizeText).labelsHidden()
        }
        if recognizeText {
          SettingRow(
            title: L10n.string("clipboard-library.prefs.index-video-text", defaultValue: "Index Video Frames & Captions for Search", comment: "Toggle to OCR keyframes and index subtitles of recorded videos"),
            description: L10n.string("clipboard-library.prefs.index-video-text-hint", defaultValue: "Samples keyframes and reuses generated captions locally so recordings appear in text search.", comment: "Description for indexing video text locally")
          ) {
            Toggle("", isOn: $indexVideoText).labelsHidden()
          }
        }
        SettingRow(title: L10n.ClipboardLibrary.prefsIncludeCaptures, description: nil) {
          Toggle("", isOn: $includeCaptures).labelsHidden()
        }
      }

      PrefSection(L10n.ClipboardLibrary.guardSectionContent) {
        SettingRow(title: L10n.ClipboardLibrary.guardCaptureText, description: nil) {
          Toggle("", isOn: $captureText)
            .labelsHidden()
            .disabled(captureMode == .collectOnly)
        }
        SettingRow(title: L10n.ClipboardLibrary.guardCaptureImages, description: L10n.ClipboardLibrary.guardCaptureImagesHint) {
          Toggle("", isOn: Binding(
            get: { captureMode == .all && captureImages },
            set: { captureImages = $0 }
          ))
          .labelsHidden()
          .disabled(captureMode != .all)
        }
        SettingRow(title: L10n.ClipboardLibrary.guardCaptureFiles, description: L10n.ClipboardLibrary.guardCaptureFilesHint) {
          Toggle("", isOn: Binding(
            get: { captureMode == .all && captureFiles },
            set: { captureFiles = $0 }
          ))
          .labelsHidden()
          .disabled(captureMode != .all)
        }
        SettingRow(title: L10n.ClipboardLibrary.guardStripCompanion, description: L10n.ClipboardLibrary.guardStripCompanionHint) {
          Toggle("", isOn: $stripCompanionImages).labelsHidden()
        }
        SettingRow(title: L10n.ClipboardLibrary.guardIgnoreSmallImages, description: L10n.ClipboardLibrary.guardIgnoreSmallImagesHint) {
          Toggle("", isOn: $ignoreSmallImages).labelsHidden()
        }
        SettingRow(title: L10n.ClipboardLibrary.guardMaxItemSize, description: nil) {
          Picker("", selection: $maxItemMB) {
            ForEach(Self.maxItemMBOptions, id: \.self) { value in
              Text(value == 0 ? L10n.ClipboardLibrary.prefsUnlimited : L10n.ClipboardLibrary.guardMegabytes(value))
                .tag(value)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
        }
      }

      PrefSection {
        SettingRow(title: L10n.ClipboardLibrary.prefsMaxCount, description: nil) {
          Picker("", selection: $maxCount) {
            ForEach(Self.countOptions, id: \.self) { value in
              Text(value == 0 ? L10n.ClipboardLibrary.prefsUnlimited : L10n.ClipboardLibrary.itemCount(value)).tag(value)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
        }
        SettingRow(
          title: L10n.ClipboardLibrary.prefsRetention,
          description: L10n.ClipboardLibrary.retentionPrefsSubtitle,
          descriptionStyle: .subtitle
        ) {
          Picker("", selection: retentionSelectionBinding) {
            ForEach(ClipboardRetentionTier.allCases) { tier in
              Text(L10n.ClipboardLibrary.retentionSegmentLabel(for: tier))
                .tag(tier.rawValue)
            }
            if ClipboardLibraryPreferences.retentionTier(for: normalizedRetentionDays) == nil {
              Text(L10n.ClipboardLibrary.prefsDays(normalizedRetentionDays))
                .tag(normalizedRetentionDays)
            }
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
        }
        SettingRow(title: L10n.ClipboardLibrary.guardMaxStorage, description: L10n.ClipboardLibrary.guardMaxStorageHint) {
          Picker("", selection: $maxStorageMB) {
            ForEach(Self.maxStorageMBOptions, id: \.self) { value in
              Text(value == 0 ? L10n.ClipboardLibrary.prefsUnlimited : L10n.ClipboardLibrary.guardMegabytes(value))
                .tag(value)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
        }
        SettingRow(title: L10n.ClipboardLibrary.prefsStorage, description: nil) {
          HStack(spacing: 8) {
            Text(storageText).foregroundStyle(.secondary).monospacedDigit()
            Button(L10n.ClipboardLibrary.guardClearImages) { pendingClear = .imagesOnly }
            Button(L10n.ClipboardLibrary.clearHistory) { pendingClear = .allHistory }
          }
        }
      }

      PreferencesClipboardAppFilterSection()
    }
    .onAppear(perform: refreshStorage)
    .onChange(of: maxCount) { _ in ClipLibraryStore.shared.enforceMaxCount(); refreshStorage() }
    .onChange(of: retentionDays) { _ in
      ClipLibraryStore.shared.enforceRetentionDays()
      ClipLibraryStore.shared.sweep()
      refreshStorage()
    }
    .onChange(of: maxStorageMB) { _ in ClipLibraryStore.shared.enforceStorageQuota(); refreshStorage() }
    .sheet(item: $pendingClear) { kind in
      confirmClearSheet(for: kind)
    }
  }

  private func confirmClearSheet(for kind: PendingClearKind) -> some View {
    let isImagesOnly = (kind == .imagesOnly)
    return VStack(alignment: .leading, spacing: 14) {
      Text(isImagesOnly ? L10n.ClipboardLibrary.guardClearImagesTitle : L10n.ClipboardLibrary.clearConfirmTitle)
        .font(.system(size: 15, weight: .semibold))
      Text(isImagesOnly ? L10n.ClipboardLibrary.guardClearImagesMessage : L10n.ClipboardLibrary.clearConfirmMessage)
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 10) {
        Spacer()
        Button(L10n.ClipboardLibrary.cancel) {
          pendingClear = nil
        }
        .keyboardShortcut(.cancelAction)
        Button(
          isImagesOnly ? L10n.ClipboardLibrary.guardClearImagesConfirm : L10n.ClipboardLibrary.clearConfirm,
          role: .destructive
        ) {
          if isImagesOnly {
            ClipLibraryStore.shared.clearImageClips(keepFavorites: true)
          } else {
            ClipLibraryStore.shared.clearAll(keepFavorites: true)
          }
          pendingClear = nil
          refreshStorage()
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 380)
  }

  private func refreshStorage() {
    let payloads = ClipLibraryStore.shared.payloads
    DispatchQueue.global(qos: .utility).async {
      let bytes = payloads.diskUsageBytes()
      let text = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
      DispatchQueue.main.async { storageText = text }
    }
  }
}
