//
//  PreferencesCaptureSettingsView.swift
//  Rockshot
//
/**
 * [INPUT]: Depends on PreferencesKeys (@AppStorage), RecordingUXPreferences, RecordingMicrophoneDeviceProvider, and PrefForm/PrefSection components.
 * [OUTPUT]: Exports CaptureSettingsView for General, Screenshot, Recording, and OCR delivery preferences.
 * [POS]: Capture tab inside Preferences window, syncing default-on microphone & Studio recording settings with the recording toolbar.
 * [PROTOCOL]: Update this header on change, then check GEMINI.md
 */

import AVFoundation
import ApplicationServices
import SwiftUI

/// rawValue 是跳转请求的 pane 名（例如翻译设置跳到 "ocr"）。
private enum CaptureSettingsPane: String, CaseIterable, Hashable, Identifiable {
  case general
  case screenshot
  case recording
  case ocr

  var id: Self {
    self
  }

  var title: String {
    switch self {
    case .general:
      L10n.Preferences.generalTab
    case .screenshot:
      CaptureType.screenshot.displayName
    case .recording:
      CaptureType.recording.displayName
    case .ocr:
      L10n.PreferencesCapture.ocrTab
    }
  }

}

struct CaptureSettingsView: View {
  // Screenshot behavior
  @AppStorage(PreferencesKeys.hideDesktopIcons) private var hideDesktopIcons = false
  @AppStorage(PreferencesKeys.hideDesktopWidgets) private var hideDesktopWidgets = false
  @AppStorage(PreferencesKeys.screenshotIncludeOwnApp) private var includeOwnAppInScreenshots = false
  @AppStorage(PreferencesKeys.screenshotShowCursor) private var screenshotShowCursor = false
  @AppStorage(PreferencesKeys.captureIncludeWindowShadow) private var captureIncludeWindowShadow = true
  @AppStorage(PreferencesKeys.screenshotFreezeArea) private var freezeAreaCapture = true
  @AppStorage(PreferencesKeys.screenshotDelayedCaptureSeconds)
  private var delayedCaptureSeconds = CaptureDelayOption.defaultValue.seconds
  @AppStorage(PreferencesKeys.screenshotLivePassthrough)
  private var livePassthrough = PreferencesKeys.screenshotLivePassthroughDefault
  @State private var livePassthroughAccessibilityGranted = true
  @AppStorage(PreferencesKeys.screenshotShowSelectionAreaOverlay) private var showSelectionAreaOverlay = true
  @AppStorage(PreferencesKeys.screenshotReverseMagnifierZoomDirection) private var reverseMagnifierZoomDirection = false
  @AppStorage(PreferencesKeys.screenshotAutoDetectWindowUnderCursor) private var autoDetectWindowUnderCursor = true
  @AppStorage(PreferencesKeys.screenshotAutoDetectElementUnderCursor) private var autoDetectElementUnderCursor = false
  @AppStorage(PreferencesKeys.screenshotShowMagnifierByDefault) private var showMagnifierByDefault = true
  @AppStorage(PreferencesKeys.screenshotShowMagnifierColorPanel) private var showMagnifierColorPanel = true
  @AppStorage(PreferencesKeys.screenshotMagnifierSize)
  private var magnifierSize = MagnifierSizeOption.defaultValue.rawValue
  @AppStorage(PreferencesKeys.screenshotShowShortcutTips) private var showShortcutTips = true
  @ObservedObject private var quickAccessManager = QuickAccessManager.shared

  @AppStorage(PreferencesKeys.screenshotFormat) private var screenshotFormat = "png"
  @AppStorage(PreferencesKeys.screenshotLossyQuality)
  private var screenshotLossyQuality: Double = Double(ImageEncoderSupport.defaultLossyQuality)
  @AppStorage(PreferencesKeys.screenshotAreaSelectionStyle)
  private var areaSelectionStyle = AreaSelectionStyleOption.defaultValue.rawValue
  @AppStorage(PreferencesKeys.clipboardImageContent)
  private var clipboardImageContent = ClipboardImageContentOption.defaultValue.rawValue
  @AppStorage(PreferencesKeys.scrollingCaptureShowHints) private var scrollingCaptureShowHints = true
  @AppStorage(PreferencesKeys.backgroundCutoutAutoCropEnabled) private var backgroundCutoutAutoCropEnabled = true
  @AppStorage(PreferencesKeys.ocrAfterAction) private var ocrAfterActionRaw = OCRAfterAction.defaultValue.rawValue
  @AppStorage(PreferencesKeys.ocrWindowAutoCopy) private var ocrWindowAutoCopy = false
  @AppStorage(PreferencesKeys.ocrSuccessNotificationEnabled) private var ocrSuccessNotification = true
  @AppStorage(PreferencesKeys.ocrLinkDetectionEnabled) private var ocrLinkDetection = true
  @AppStorage(PreferencesKeys.ocrEntityLinksEnabled) private var ocrEntityLinks = true
  @AppStorage(PreferencesKeys.ocrEntityQRCodesEnabled) private var ocrEntityQRCodes = true
  @AppStorage(PreferencesKeys.ocrEntityEmailsEnabled) private var ocrEntityEmails = true
  @AppStorage(PreferencesKeys.ocrEntityPhonesEnabled) private var ocrEntityPhones = true
  @AppStorage(PreferencesKeys.ocrPreferAccessibilityText) private var ocrPreferAccessibilityText = true
  @State private var isAccessibilityTrusted = AXIsProcessTrusted()
  /// Starts as `.authorized` so the hint never flashes before the async check resolves.
  @State private var notificationAuthorization: SystemNotificationAuthorization = .authorized
  @AppStorage(PreferencesKeys.screenshotFileNameTemplate)
  private var screenshotFileNameTemplate = CaptureOutputKind.screenshot.defaultTemplate

  /// Recording settings
  @AppStorage(PreferencesKeys.recordingFormat) private var format = "mov"
  @AppStorage(PreferencesKeys.recordingFileNameTemplate)
  private var recordingFileNameTemplate = CaptureOutputKind.recording.defaultTemplate
  @AppStorage(PreferencesKeys.recordingFPS) private var fps = 30
  @AppStorage(PreferencesKeys.recordingQuality) private var quality = "high"
  @AppStorage(PreferencesKeys.recordingGIFQuality) private var gifQuality = GIFQualityPreset.wechat.rawValue
  @AppStorage(PreferencesKeys.recordingMaxResolution) private var maxResolution = "auto"
  @AppStorage(PreferencesKeys.recordingCaptureAudio) private var captureAudio = true
  @AppStorage(PreferencesKeys.recordingCaptureMicrophone) private var captureMicrophone = true
  @AppStorage(PreferencesKeys.recordingMicrophoneDeviceID)
  private var microphoneDeviceID = RecordingMicrophoneDevice.systemDefaultID
  @AppStorage(PreferencesKeys.recordingRememberLastArea) private var rememberLastArea = true
  @AppStorage(PreferencesKeys.recordingIncludeOwnApp) private var includeOwnAppInRecordings = false
  @AppStorage(PreferencesKeys.recordingShowCursor) private var recordingShowCursor = true
  @AppStorage(PreferencesKeys.recordingStudioMode) private var recordingStudioMode = true
  @AppStorage(PreferencesKeys.recordingCountdownSeconds)
  private var recordingCountdownSeconds = RecordingCountdownOption.defaultOption.seconds
  @AppStorage(PreferencesKeys.recordingHideDesktopIcons) private var recordingHideDesktopIcons = false
  @AppStorage(PreferencesKeys.recordingDimNonSelectedArea) private var recordingDimNonSelectedArea = true
  @AppStorage(PreferencesKeys.recordingShowAreaBorder) private var recordingShowAreaBorder = true
  @AppStorage(PreferencesKeys.recordingStudioAfterCapture) private var recordingStudioAfterCapture = "open_editor"
  @AppStorage(PreferencesKeys.replayRecordingEnabled) private var replayEnabled = false
  @AppStorage(PreferencesKeys.replayRecordingDurationSeconds) private var replayDurationSeconds = 15
  @AppStorage(PreferencesKeys.replayRecordingQuality) private var replayQualityRaw = InstantReplayQuality.balanced.rawValue
  @AppStorage(PreferencesKeys.replayRecordingClearOnExcludedApp) private var replayClearOnExcludedApp = true
  @AppStorage(PreferencesKeys.replayRecordingPauseOnBattery) private var replayPauseOnBattery = true
  @AppStorage(PreferencesKeys.recordingHoverBarVisible) private var recordingHoverBarVisible = true
  @AppStorage(PreferencesKeys.recordingShowTimeOnMenuBar) private var recordingShowTimeOnMenuBar = true
  @AppStorage(PreferencesKeys.videoEditorAutoZoomEnabled)
  private var videoEditorAutoZoomEnabled = VideoEditorAutoPreparationPreferences.defaultAutoZoomEnabled
  @AppStorage(PreferencesKeys.videoEditorAutoZoomStyle)
  private var videoEditorAutoZoomStyle = VideoEditorAutoPreparationPreferences.defaultAutoZoomStyle.rawValue
  @AppStorage(PreferencesKeys.videoEditorDefaultZoomLevel)
  private var videoEditorDefaultZoomLevel: Double = Double(VideoEditorAutoPreparationPreferences.defaultAutoZoomStyle.baseZoom)
  @AppStorage(PreferencesKeys.videoEditorZoomTransitionDuration)
  private var videoEditorZoomTransitionDuration: Double = ZoomCalculator.defaultTransitionDuration
  @AppStorage(PreferencesKeys.videoEditorDefaultFollowSpeed)
  private var videoEditorDefaultFollowSpeed: Double = AutoFocusSettings.defaultFollowSpeed
  @AppStorage(PreferencesKeys.videoEditorDefaultFocusMargin)
  private var videoEditorDefaultFocusMargin: Double = Double(AutoFocusSettings.defaultFocusMargin)
  @State private var didResetAutoZoomDefaults = false
  @AppStorage(PreferencesKeys.videoEditorAutoCaptionsEnabled)
  private var videoEditorAutoCaptionsEnabled = VideoEditorAutoPreparationPreferences.defaultAutoCaptionsEnabled

  // Mouse Highlight settings
  @AppStorage(PreferencesKeys.mouseHighlightSize) private var mouseHighlightSize: Double = 50
  @AppStorage(PreferencesKeys.mouseHighlightAnimationDuration) private var mouseHighlightAnimDuration: Double = 0.7
  @AppStorage(PreferencesKeys.mouseHighlightRippleCount) private var mouseHighlightRippleCount: Int = 3
  @AppStorage(PreferencesKeys.mouseHighlightOpacity) private var mouseHighlightOpacity: Double = 0.5

  // Keystroke Overlay settings
  @AppStorage(PreferencesKeys.keystrokeFontSize) private var keystrokeFontSize: Double = 16
  @AppStorage(PreferencesKeys.keystrokePosition) private var keystrokePosition: String = KeystrokeOverlayPosition
    .bottomCenter.rawValue
  @AppStorage(PreferencesKeys.keystrokeDisplayDuration) private var keystrokeDisplayDuration: Double = 1.5

  @State private var showPermissionDeniedAlert = false
  @State private var selectedPane: CaptureSettingsPane = .general
  @State private var microphoneDevices: [RecordingMicrophoneDevice] = []

  /// SwiftUI Color binding backed by archived NSColor in UserDefaults
  private var mouseHighlightSwiftColor: Binding<Color> {
    Binding<Color>(
      get: {
        if let data = UserDefaults.standard.data(forKey: PreferencesKeys.mouseHighlightColor),
           let nsColor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data) {
          return Color(nsColor: nsColor)
        }
        return Color(nsColor: MouseHighlightConfiguration.defaultHighlightColor)
      },
      set: { newColor in
        let nsColor = NSColor(newColor)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: nsColor, requiringSecureCoding: true) {
          UserDefaults.standard.set(data, forKey: PreferencesKeys.mouseHighlightColor)
        }
      }
    )
  }

  var body: some View {
    VStack(spacing: 0) {
      PrefForm {
        // 分栏切换放在块顶；原先的动画预览常驻渲染、拖慢整页，已去掉。
        Picker("", selection: $selectedPane) {
          ForEach(CaptureSettingsPane.allCases) { pane in
            Text(pane.title).tag(pane)
          }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()

        if selectedPane == .general {
          PrefSection(L10n.PreferencesCapture.afterCaptureSection) {
            AfterCaptureMatrixView()
            AfterCaptureCustomizeRow()

            SettingRow(
              title: L10n.PreferencesQuickAccess.floatingOverlayTitle,
              description: quickAccessManager.autoDismissEnabled
                ? L10n.PreferencesQuickAccess.closesAfter(Int(quickAccessManager.autoDismissDelay))
                : L10n.PreferencesQuickAccess.keepOpenUntilDismissed
            ) {
              HStack(spacing: 8) {
                Toggle("", isOn: $quickAccessManager.autoDismissEnabled)
                  .labelsHidden()
                Button(L10n.PreferencesQuickAccess.closeAfter) {
                  PreferencesNavigationState.shared.reveal(tab: .quickAccess)
                }
                .controlSize(.small)
              }
            }
          }

          PrefSection(L10n.PreferencesCapture.selectionDesktopSection) {
            SettingRow(
              title: L10n.PreferencesCapture.autoDetectWindowUnderCursorTitle,
              description: L10n.PreferencesCapture.autoDetectWindowUnderCursorDescription
            ) {
              Toggle("", isOn: $autoDetectWindowUnderCursor)
                .labelsHidden()
                .onChange(of: autoDetectWindowUnderCursor) { isOn in
                  if !isOn {
                    autoDetectElementUnderCursor = false
                  }
                }
            }

            SettingRow(
              title: CaptureShortcutTipsL10n.preferenceTitle,
              description: CaptureShortcutTipsL10n.preferenceDescription
            ) {
              Toggle("", isOn: $showShortcutTips)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.hideDesktopIconsTitle,
              description: L10n.PreferencesCapture.hideDesktopIconsDescription
            ) {
              Toggle("", isOn: $hideDesktopIcons)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.hideDesktopWidgetsTitle,
              description: L10n.PreferencesCapture.hideDesktopWidgetsDescription
            ) {
              Toggle("", isOn: $hideDesktopWidgets)
                .labelsHidden()
            }
          }

          PrefAdvancedDisclosure(title: L10n.PreferencesCapture.moreGeneralOptions) {
            PrefSection(L10n.PreferencesCapture.overlaySection) {
              SettingRow(
                title: L10n.PreferencesCapture.showSelectionAreaOverlayTitle,
                description: L10n.PreferencesCapture.showSelectionAreaOverlayDescription
              ) {
                Toggle("", isOn: $showSelectionAreaOverlay)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.autoDetectElementUnderCursorTitle,
                description: L10n.PreferencesCapture.autoDetectElementUnderCursorDescription
              ) {
                Toggle("", isOn: $autoDetectElementUnderCursor)
                  .labelsHidden()
                  .disabled(!autoDetectWindowUnderCursor)
              }
            }

            PrefSection(L10n.PreferencesCapture.magnifierZoomSection) {
              SettingRow(
                title: L10n.PreferencesCapture.showMagnifierByDefaultTitle,
                description: L10n.PreferencesCapture.showMagnifierByDefaultDescription
              ) {
                Toggle("", isOn: $showMagnifierByDefault)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.reverseMagnifierZoomDirectionTitle,
                description: L10n.PreferencesCapture.reverseMagnifierZoomDirectionDescription
              ) {
                Toggle("", isOn: $reverseMagnifierZoomDirection)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.showMagnifierColorPanelTitle,
                description: L10n.PreferencesCapture.showMagnifierColorPanelDescription
              ) {
                Toggle("", isOn: $showMagnifierColorPanel)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.magnifierSizeTitle,
                description: L10n.PreferencesCapture.magnifierSizeDescription
              ) {
                Picker("", selection: $magnifierSize) {
                  ForEach(MagnifierSizeOption.allCases) { option in
                    Text(option.displayName).tag(option.rawValue)
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
              }
            }

            PrefSection(L10n.PreferencesCapture.outputNamingSection) {
              SettingRow(
                title: L10n.PreferencesCapture.screenshotTemplateTitle,
                description: L10n.PreferencesCapture.screenshotTemplateDescription
              ) {
                TextField("", text: $screenshotFileNameTemplate)
                  .textFieldStyle(.roundedBorder)
                  .frame(width: 260)
              }

              SettingRow(
                title: L10n.PreferencesCapture.recordingTemplateTitle,
                description: L10n.PreferencesCapture.recordingTemplateDescription
              ) {
                TextField("", text: $recordingFileNameTemplate)
                  .textFieldStyle(.roundedBorder)
                  .frame(width: 260)
              }

              HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                  .foregroundColor(.secondary)
                  .font(.system(size: 12))
                  .padding(.top, 1)
                Text(L10n.PreferencesCapture.availableTokens)
                  .font(.system(size: 11))
                  .foregroundColor(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 2)

              VStack(alignment: .leading, spacing: 2) {
                Text(L10n.PreferencesCapture.screenshotPreview(screenshotFilenamePreview))
                Text(L10n.PreferencesCapture.recordingPreview(recordingFilenamePreview))
              }
              .font(.system(size: 11))
              .foregroundColor(.secondary)
              .padding(.top, 2)

              HStack {
                Spacer()
                Button(L10n.PreferencesCapture.resetNamingDefaults) {
                  resetOutputNamingDefaults()
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .buttonStyle(.plain)
              }
            }

            PrefSection(L10n.PreferencesCapture.appWindowsSection) {
              SettingRow(
                title: L10n.PreferencesCapture.includeInScreenshotsTitle,
                description: L10n.PreferencesCapture.includeInScreenshotsDescription
              ) {
                Toggle("", isOn: $includeOwnAppInScreenshots)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.includeInRecordingsTitle,
                description: L10n.PreferencesCapture.includeInRecordingsDescription
              ) {
                Toggle("", isOn: $includeOwnAppInRecordings)
                  .labelsHidden()
              }
            }
          }
        }

        // MARK: - Screenshot

        if selectedPane == .screenshot {
          PreferencesInlineShortcutSection(
            kinds: [.area, .fullscreen, .scrollingCapture, .areaAnnotate, .translate]
          )

          PrefSection(L10n.PreferencesCapture.screenshotOptionsSection) {
            SettingRow(
              title: AreaSelectionStyleOption.prefersChinese
                ? "区域截图交互方式"
                : "Area Capture Mode",
              description: AreaSelectionStyleOption.prefersChinese
                ? "默认松手即刻完成截图（⇧⌘7 固定打开统一悬浮工具条）；也可将主区域截图设为悬浮工具条模式"
                : "Capture immediately on mouse release by default (⇧⌘7 always opens the unified floating toolbar), or use the floating toolbar for area capture"
            ) {
              Picker("", selection: $areaSelectionStyle) {
                ForEach(AreaSelectionStyleOption.allCases) { option in
                  Text(option.displayName).tag(option.rawValue)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.PreferencesCapture.imageFormatTitle,
              description: L10n.PreferencesCapture.imageFormatDescription
            ) {
              Picker("", selection: $screenshotFormat) {
                ForEach(ImageFormatOption.allCases, id: \.self) { option in
                  if option.isEncoderAvailable {
                    Text(option.displayName).tag(option.rawValue)
                  } else {
                    Text(L10n.PreferencesCapture.imageFormatUnavailableOption(option.displayName))
                      .tag(option.rawValue)
                      .disabled(true)
                  }
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            if let storedFormat = ImageFormatOption(rawValue: screenshotFormat), !storedFormat.isEncoderAvailable {
              HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundColor(.orange)
                  .font(.system(size: 12))
                  .padding(.top, 1)
                Text(L10n.PreferencesCapture.imageFormatUnavailableNote(storedFormat.displayName))
                  .font(.system(size: 11))
                  .foregroundColor(.orange)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 4)
            }

            if screenshotFormat != ImageFormatOption.png.rawValue {
              SettingRow(
                title: AreaSelectionStyleOption.prefersChinese ? "图像压缩质量" : "Image Quality",
                description: AreaSelectionStyleOption.prefersChinese
                  ? "控制 JPEG / WebP / HEIC / AVIF 截图的清晰度与体积平衡（PNG 固定为原生 Retina 无损原图；WebP 设为 100% 时启用真无损）"
                  : "Balance sharpness and file size for JPEG / WebP / HEIC / AVIF captures (PNG is always native Retina lossless; WebP at 100% uses lossless encoding)"
              ) {
                HStack(spacing: 10) {
                  Slider(
                    value: $screenshotLossyQuality,
                    in: ImageEncoderSupport.lossyQualityRange,
                    step: 0.05
                  )
                  .frame(width: 140)
                  Text("\(Int((screenshotLossyQuality * 100).rounded()))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 40, alignment: .trailing)
                }
              }
            }

            if screenshotFormat == ImageFormatOption.webp.rawValue {
              HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundColor(.orange)
                  .font(.system(size: 12))
                  .padding(.top, 1)
                Text(L10n.PreferencesCapture.webpWarning)
                  .font(.system(size: 11))
                  .foregroundColor(.orange)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 4)
            }

            if screenshotFormat == ImageFormatOption.jpeg.rawValue {
              HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle.fill")
                  .foregroundColor(.blue)
                  .font(.system(size: 12))
                  .padding(.top, 1)
                Text(L10n.PreferencesCapture.jpegCutoutNote)
                  .font(.system(size: 11))
                  .foregroundColor(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 4)
            }

            SettingRow(
              title: L10n.PreferencesCapture.includeWindowShadowTitle,
              description: L10n.PreferencesCapture.includeWindowShadowDescription
            ) {
              Toggle("", isOn: $captureIncludeWindowShadow)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.showCursorTitle,
              description: L10n.PreferencesCapture.showCursorDescription
            ) {
              Toggle("", isOn: $screenshotShowCursor)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.includeInScreenshotsTitle,
              description: L10n.PreferencesCapture.includeInScreenshotsDescription
            ) {
              Toggle("", isOn: $includeOwnAppInScreenshots)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.freezeAreaTitle,
              description: L10n.PreferencesCapture.freezeAreaDescription
            ) {
              Toggle("", isOn: $freezeAreaCapture)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.delayedCaptureTitle,
              description: L10n.PreferencesCapture.delayedCaptureDescription
            ) {
              Picker("", selection: $delayedCaptureSeconds) {
                ForEach(CaptureDelayOption.allCases) { option in
                  Text(option.displayName).tag(option.seconds)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }
          }

          PrefSection(L10n.PreferencesCapture.screenshotPresetSection) {
            PreferencesScreenshotDefaultPresetPicker()
          }

          PrefAdvancedDisclosure(title: L10n.PreferencesCapture.moreScreenshotOptions) {
            PrefSection {
              SettingRow(
                title: L10n.PreferencesCapture.clipboardContentTitle,
                description: L10n.PreferencesCapture.clipboardContentDescription
              ) {
                Picker("", selection: $clipboardImageContent) {
                  ForEach(ClipboardImageContentOption.allCases) { option in
                    Text(option.displayName).tag(option.rawValue)
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
              }

              SettingRow(
                title: L10n.PreferencesCapture.livePassthroughTitle,
                description: L10n.PreferencesCapture.livePassthroughDescription
              ) {
                Toggle("", isOn: $livePassthrough)
                  .labelsHidden()
              }

              if livePassthrough, !livePassthroughAccessibilityGranted {
                HStack(alignment: .top, spacing: 6) {
                  Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                    .font(.system(size: 12))
                    .padding(.top, 1)
                  Text(L10n.PreferencesCapture.livePassthroughPermissionHint)
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                  Spacer()
                  Button(L10n.Common.openSettings) {
                    if let url =
                      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                      NSWorkspace.shared.open(url)
                    }
                  }
                  .controlSize(.regular)
                }
                .padding(.vertical, 4)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                  livePassthroughAccessibilityGranted = AXIsProcessTrusted()
                }
              }

              SettingRow(
                title: L10n.PreferencesCapture.autoCropSubjectTitle,
                description: L10n.PreferencesCapture.autoCropSubjectDescription
              ) {
                Toggle("", isOn: $backgroundCutoutAutoCropEnabled)
                  .labelsHidden()
              }
            }

            PrefSection(L10n.PreferencesCapture.scrollingCaptureSection) {
              SettingRow(
                title: L10n.PreferencesCapture.showSessionHintsTitle,
                description: L10n.PreferencesCapture.showSessionHintsDescription
              ) {
                Toggle("", isOn: $scrollingCaptureShowHints)
                  .labelsHidden()
              }

              HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle.fill")
                  .foregroundColor(.blue)
                  .font(.system(size: 12))
                  .padding(.top, 1)
                Text(L10n.PreferencesCapture.scrollingCaptureInfo)
                  .font(.system(size: 11))
                  .foregroundColor(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.vertical, 4)
            }
          }
        }

        // MARK: - OCR

        if selectedPane == .ocr {
          PreferencesInlineShortcutSection(kinds: [.ocr])

          PrefSection {
            SettingRow(title: L10n.OCRResult.afterActionTitle, description: nil) {
              Picker(L10n.OCRResult.afterActionTitle, selection: $ocrAfterActionRaw) {
                Text(L10n.OCRResult.afterActionCopy).tag(OCRAfterAction.copy.rawValue)
                Text(L10n.OCRResult.afterActionWindow).tag(OCRAfterAction.window.rawValue)
              }
              .labelsHidden()
              .pickerStyle(.segmented)
              .fixedSize()
            }

            if ocrAfterActionRaw == OCRAfterAction.window.rawValue {
              SettingRow(
                title: L10n.OCRResult.windowAutoCopyTitle,
                description: L10n.OCRResult.windowAutoCopyDescription
              ) {
                Toggle(L10n.OCRResult.windowAutoCopyTitle, isOn: $ocrWindowAutoCopy)
                  .labelsHidden()
              }
            }
          } header: {
            Text(L10n.OCRResult.deliverySection)
          } footer: {
            Text(L10n.OCRResult.afterActionDescription)
          }

          PreferencesOCRModelListView()

          PrefSection(L10n.PreferencesCapture.ocrNotificationsSection) {
            SettingRow(
              title: L10n.PreferencesCapture.ocrSuccessNotificationTitle,
              description: L10n.PreferencesCapture.ocrSuccessNotificationDescription
            ) {
              Toggle("", isOn: $ocrSuccessNotification)
                .labelsHidden()
            }

            if ocrSuccessNotification {
              ocrNotificationPermissionHint
            }
          }

          PrefSection(L10n.PreferencesCapture.ocrTextActionsSection) {
            SettingRow(
              title: L10n.SmartOCR.preferAXTextTitle,
              description: L10n.SmartOCR.preferAXTextDescription
            ) {
              HStack(spacing: 8) {
                if ocrPreferAccessibilityText {
                  if isAccessibilityTrusted {
                    HStack(spacing: 4) {
                      Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                      Text(L10n.SmartOCR.axPermissionGranted)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                  } else {
                    Button(L10n.SmartOCR.axPermissionGrantAction) {
                      ClipPasteService.requestAccessibility()
                      DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        isAccessibilityTrusted = AXIsProcessTrusted()
                      }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                  }
                }
                Toggle("", isOn: $ocrPreferAccessibilityText)
                  .labelsHidden()
              }
            }

            SettingRow(
              title: L10n.PreferencesCapture.ocrLinkDetectionTitle,
              description: L10n.PreferencesCapture.ocrLinkDetectionDescription
            ) {
              Toggle("", isOn: $ocrLinkDetection)
                .labelsHidden()
            }

            if ocrLinkDetection {
              SettingRow(title: L10n.SmartOCR.entityKindLink, description: nil) {
                Toggle("", isOn: $ocrEntityLinks)
                  .labelsHidden()
              }
              SettingRow(title: L10n.SmartOCR.entityKindQR, description: nil) {
                Toggle("", isOn: $ocrEntityQRCodes)
                  .labelsHidden()
              }
              SettingRow(title: L10n.SmartOCR.entityKindEmail, description: nil) {
                Toggle("", isOn: $ocrEntityEmails)
                  .labelsHidden()
              }
              SettingRow(title: L10n.SmartOCR.entityKindPhone, description: nil) {
                Toggle("", isOn: $ocrEntityPhones)
                  .labelsHidden()
              }
            }
          }
          .onAppear {
            isAccessibilityTrusted = AXIsProcessTrusted()
          }
        }

        // MARK: - Recording

        if selectedPane == .recording {
          PreferencesInlineShortcutSection(
            kinds: [.recording, .pauseResumeRecording, .restartRecording, .deleteRecording]
          )

          PrefSection(L10n.PreferencesCapture.recordingFormatQualitySection) {
            SettingRow(
              title: L10n.PreferencesCapture.videoFormatTitle,
              description: L10n.PreferencesCapture.videoFormatDescription
            ) {
              Picker("", selection: $format) {
                Text(verbatim: "MOV").tag("mov")
                Text(verbatim: "MP4").tag("mp4")
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.PreferencesCapture.frameRateTitle,
              description: L10n.PreferencesCapture.frameRateDescription
            ) {
              Picker("", selection: $fps) {
                Text("30 FPS").tag(30)
                Text("60 FPS").tag(60)
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.PreferencesCapture.maxResolutionTitle,
              description: L10n.PreferencesCapture.maxResolutionDescription
            ) {
              Picker("", selection: $maxResolution) {
                ForEach(RecordingMaxResolution.allCases, id: \.self) { option in
                  Text(option.displayName).tag(option.rawValue)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.PreferencesCapture.qualityTitle,
              description: L10n.PreferencesCapture.qualityDescription
            ) {
              Picker("", selection: $quality) {
                ForEach(VideoQuality.allCases, id: \.self) { option in
                  Text(option.displayName).tag(option.rawValue)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.PreferencesCapture.gifQualityTitle,
              description: (GIFQualityPreset(rawValue: gifQuality) ?? .wechat).specSummary
            ) {
              Picker("", selection: $gifQuality) {
                ForEach(GIFQualityPreset.allCases) { option in
                  Text(option.displayName).tag(option.rawValue)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }
          }

          PrefSection(L10n.PreferencesCapture.recordingBehaviorSection) {
            SettingRow(
              title: L10n.PreferencesCapture.showCursorTitle,
              description: L10n.PreferencesCapture.recordingShowCursorDescription
            ) {
              Toggle("", isOn: $recordingShowCursor)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.recordingDimNonSelectedAreaTitle,
              description: L10n.PreferencesCapture.recordingDimNonSelectedAreaDescription
            ) {
              Toggle("", isOn: $recordingDimNonSelectedArea)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.recordingShowAreaBorderTitle,
              description: L10n.PreferencesCapture.recordingShowAreaBorderDescription
            ) {
              Toggle("", isOn: $recordingShowAreaBorder)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.rememberLastAreaTitle,
              description: L10n.PreferencesCapture.rememberLastAreaDescription
            ) {
              Toggle("", isOn: $rememberLastArea)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.RecordingUX.countdownTitle,
              description: L10n.RecordingUX.countdownDescription
            ) {
              Picker("", selection: $recordingCountdownSeconds) {
                ForEach(RecordingCountdownOption.allCases) { option in
                  Text(option.displayName).tag(option.seconds)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.RecordingUX.hideDesktopIconsTitle,
              description: L10n.RecordingUX.hideDesktopIconsDescription
            ) {
              Toggle("", isOn: $recordingHideDesktopIcons)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.includeInRecordingsTitle,
              description: L10n.PreferencesCapture.includeInRecordingsDescription
            ) {
              Toggle("", isOn: $includeOwnAppInRecordings)
                .labelsHidden()
            }
          }

          PrefSection(L10n.PreferencesCapture.smartEditingSection) {
            SettingRow(
              title: L10n.PreferencesCapture.autoZoomTitle,
              description: L10n.PreferencesCapture.autoZoomDescription
            ) {
              Toggle("", isOn: $videoEditorAutoZoomEnabled)
                .labelsHidden()
            }

            if videoEditorAutoZoomEnabled {
              SettingRow(
                title: L10n.PreferencesCapture.autoZoomStyleTitle,
                description: L10n.PreferencesCapture.autoZoomStyleDescription
              ) {
                Picker("", selection: $videoEditorAutoZoomStyle) {
                  ForEach(SmartAutoZoomStyle.allCases, id: \.rawValue) { style in
                    Text(style.displayName).tag(style.rawValue)
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .onChange(of: videoEditorAutoZoomStyle) { newRaw in
                  if let style = SmartAutoZoomStyle(rawValue: newRaw) {
                    videoEditorDefaultZoomLevel = Double(style.baseZoom)
                  }
                }
              }

              SettingRow(
                title: AreaSelectionStyleOption.prefersChinese ? "默认放大倍率" : "Default Zoom Scale",
                description: AreaSelectionStyleOption.prefersChinese
                  ? "录屏后自动生成智能缩放与新建缩放段的默认倍率（编辑器内修改后也会自动记住）"
                  : "Default magnification for Smart Auto-Zoom and new zoom segments (edits in Video Editor also auto-save)"
              ) {
                HStack(spacing: 10) {
                  Slider(
                    value: $videoEditorDefaultZoomLevel,
                    in: VideoEditorAutoPreparationPreferences.defaultZoomLevelRange,
                    step: 0.05
                  )
                  .frame(width: 140)
                  Text(String(format: "%.2fx", videoEditorDefaultZoomLevel))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .trailing)
                }
              }

              SettingRow(
                title: AreaSelectionStyleOption.prefersChinese ? "缩放过渡时长" : "Zoom Transition Duration",
                description: AreaSelectionStyleOption.prefersChinese
                  ? "推进与拉远镜头的弹簧平滑时长，数值越大越舒缓"
                  : "Spring transition duration when zooming in and out; larger values feel calmer"
              ) {
                HStack(spacing: 10) {
                  Slider(
                    value: $videoEditorZoomTransitionDuration,
                    in: ZoomCalculator.transitionDurationRange,
                    step: 0.05
                  )
                  .frame(width: 140)
                  Text(String(format: "%.2fs", videoEditorZoomTransitionDuration))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .trailing)
                }
              }

              SettingRow(
                title: L10n.VideoEditor.followSpeed,
                description: L10n.VideoEditor.followSpeedDescription
              ) {
                HStack(spacing: 10) {
                  Slider(
                    value: $videoEditorDefaultFollowSpeed,
                    in: AutoFocusSettings.followSpeedRange,
                    step: 0.05
                  )
                  .frame(width: 140)
                  Text("\(Int((videoEditorDefaultFollowSpeed * 100).rounded()))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .trailing)
                }
              }

              SettingRow(
                title: L10n.VideoEditor.focusMargin,
                description: L10n.VideoEditor.focusMarginDescription
              ) {
                HStack(spacing: 10) {
                  Slider(
                    value: $videoEditorDefaultFocusMargin,
                    in: Double(AutoFocusSettings.focusMarginRange.lowerBound) ... Double(AutoFocusSettings.focusMarginRange.upperBound),
                    step: 0.05
                  )
                  .frame(width: 140)
                  Text("\(Int((videoEditorDefaultFocusMargin * 100).rounded()))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .trailing)
                }
              }

              HStack {
                Spacer()
                Button {
                  VideoEditorAutoPreparationPreferences.resetAutoZoomDefaults()
                  didResetAutoZoomDefaults = true
                  Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    didResetAutoZoomDefaults = false
                  }
                } label: {
                  Text(
                    didResetAutoZoomDefaults
                      ? (AreaSelectionStyleOption.prefersChinese ? "✓ 已恢复推荐默认" : "✓ Defaults Restored")
                      : (AreaSelectionStyleOption.prefersChinese ? "恢复推荐缩放参数" : "Reset Recommended Zoom Defaults")
                  )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(didResetAutoZoomDefaults)
              }
            }

            SettingRow(
              title: L10n.InstantReplay.studioAfterCaptureTitle,
              description: L10n.InstantReplay.studioAfterCaptureDescription
            ) {
              Picker("", selection: $recordingStudioAfterCapture) {
                Text(L10n.InstantReplay.studioAfterCaptureOpenEditor).tag("open_editor")
                Text(L10n.InstantReplay.studioAfterCaptureAutoExport).tag("auto_export")
              }
              .labelsHidden()
              .pickerStyle(.menu)
            }

            SettingRow(
              title: L10n.PreferencesCapture.autoCaptionsTitle,
              description: L10n.PreferencesCapture.autoCaptionsDescription
            ) {
              Toggle("", isOn: $videoEditorAutoCaptionsEnabled)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.PreferencesCapture.configureSpeechModelsButton,
              description: L10n.PreferencesCapture.configureSpeechModelsDescription
            ) {
              Button(L10n.PreferencesCapture.configureSpeechModelsButton) {
                PreferencesNavigationState.shared.reveal(tab: .ai)
              }
              .controlSize(.regular)
            }
          }

          PrefSection(L10n.InstantReplay.sectionTitle) {
            SettingRow(
              title: L10n.InstantReplay.enableTitle,
              description: L10n.InstantReplay.enableDescription
            ) {
              HStack(spacing: 8) {
                if replayEnabled {
                  Button(L10n.InstantReplay.saveNowButton) {
                    Task { @MainActor in
                      _ = await InstantReplayService.shared.saveReplay()
                    }
                  }
                  .buttonStyle(.bordered)
                  .controlSize(.small)
                }
                Toggle("", isOn: $replayEnabled)
                  .labelsHidden()
              }
            }

            if replayEnabled {
              let currentDuration = InstantReplayDuration(rawValue: replayDurationSeconds) ?? .sec15
              let currentQuality = InstantReplayQuality(rawValue: replayQualityRaw) ?? .balanced

              SettingRow(title: L10n.InstantReplay.durationTitle, description: nil) {
                Picker("", selection: $replayDurationSeconds) {
                  ForEach(InstantReplayDuration.allCases) { option in
                    Text(L10n.InstantReplay.secondsLabel(option.rawValue)).tag(option.rawValue)
                  }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 180)
              }

              SettingRow(
                title: L10n.InstantReplay.qualityTitle,
                description: L10n.InstantReplay.memoryEstimate(currentQuality.estimatedMemoryMB(for: currentDuration))
              ) {
                Picker("", selection: $replayQualityRaw) {
                  ForEach(InstantReplayQuality.allCases) { option in
                    Text(option.displayName).tag(option.rawValue)
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
              }

              SettingRow(
                title: L10n.InstantReplay.privacyClearTitle,
                description: L10n.InstantReplay.privacyClearDescription
              ) {
                Toggle("", isOn: $replayClearOnExcludedApp)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.InstantReplay.pauseOnBatteryTitle,
                description: L10n.InstantReplay.pauseOnBatteryDescription
              ) {
                Toggle("", isOn: $replayPauseOnBattery)
                  .labelsHidden()
              }
            }
          }

          PrefSection(L10n.PreferencesCapture.audioSection) {
            SettingRow(
              title: L10n.PreferencesCapture.systemAudioTitle,
              description: L10n.PreferencesCapture.systemAudioDescription
            ) {
              Toggle("", isOn: $captureAudio)
                .labelsHidden()
            }

            SettingRow(
              title: L10n.Onboarding.microphone,
              description: L10n.PreferencesCapture.microphoneDescription
            ) {
              Toggle("", isOn: Binding(
                get: { captureMicrophone },
                set: { newValue in
                  if newValue {
                    handleMicrophoneEnable()
                  } else {
                    captureMicrophone = false
                    showPermissionDeniedAlert = false
                  }
                }
              ))
              .labelsHidden()
            }

            if showPermissionDeniedAlert {
              permissionHintRow(
                icon: "exclamationmark.triangle.fill",
                iconColor: .orange,
                textColor: .orange,
                message: L10n.RecordingUX.micPermissionFallbackBanner,
                actionTitle: L10n.Common.openSystemSettings
              ) {
                openMicrophoneSettings()
              }
            }

            SettingRow(
              title: L10n.PreferencesCapture.microphoneInputTitle,
              description: L10n.PreferencesCapture.microphoneInputDescription
            ) {
              Picker("", selection: $microphoneDeviceID) {
                ForEach(microphoneDevices) { device in
                  Text(device.displayName).tag(device.id)
                }
              }
              .labelsHidden()
              .frame(width: 220)
            }
          }

          PrefAdvancedDisclosure(title: L10n.PreferencesCapture.moreRecordingOptions) {
            PrefSection(L10n.PreferencesCapture.recordingControlsSection) {
              SettingRow(
                title: L10n.PreferencesCapture.recordingStudioModeTitle,
                description: L10n.PreferencesCapture.recordingStudioModeDescription
              ) {
                Toggle("", isOn: $recordingStudioMode)
                  .labelsHidden()
                  .disabled(!recordingShowCursor)
              }

              SettingRow(
                title: L10n.PreferencesCapture.hoverBarVisibleTitle,
                description: L10n.PreferencesCapture.hoverBarVisibleDescription
              ) {
                Toggle("", isOn: $recordingHoverBarVisible)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.menuBarTimeTitle,
                description: L10n.PreferencesCapture.menuBarTimeDescription
              ) {
                Toggle("", isOn: $recordingShowTimeOnMenuBar)
                  .labelsHidden()
              }
            }

            PrefSection(L10n.PreferencesCapture.mouseHighlightSection) {
              SettingRow(
                title: L10n.PreferencesCapture.highlightSizeTitle,
                description: L10n.PreferencesCapture.highlightSizeDescription(Int(mouseHighlightSize))
              ) {
                Slider(value: $mouseHighlightSize.stepped(by: 2, in: 30 ... 100), in: 30 ... 100)
                  .frame(width: 140)
              }

              SettingRow(
                title: L10n.PreferencesCapture.animationDurationTitle,
                description: L10n.PreferencesCapture.animationDurationDescription(
                  String(format: "%.1f", mouseHighlightAnimDuration)
                )
              ) {
                Slider(value: $mouseHighlightAnimDuration.stepped(by: 0.1, in: 0.3 ... 2.0), in: 0.3 ... 2.0)
                  .frame(width: 140)
              }

              SettingRow(
                title: L10n.PreferencesCapture.rippleCountTitle,
                description: L10n.PreferencesCapture.rippleCountDescription
              ) {
                Picker("", selection: $mouseHighlightRippleCount) {
                  ForEach(1 ... 5, id: \.self) { count in
                    Text("\(count)").tag(count)
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 80)
              }

              SettingRow(
                title: L10n.PreferencesCapture.highlightColorTitle,
                description: L10n.PreferencesCapture.highlightColorDescription
              ) {
                ColorPicker("", selection: mouseHighlightSwiftColor, supportsOpacity: false)
                  .labelsHidden()
              }

              SettingRow(
                title: L10n.PreferencesCapture.opacityTitle,
                description: L10n.PreferencesCapture.opacityDescription(Int(mouseHighlightOpacity * 100))
              ) {
                Slider(value: $mouseHighlightOpacity.stepped(by: 0.05, in: 0.2 ... 1.0), in: 0.2 ... 1.0)
                  .frame(width: 140)
              }

              HStack {
                Spacer()
                Button(L10n.Common.resetToDefault) {
                  resetMouseHighlightDefaults()
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .buttonStyle(.plain)
              }
            }

            PrefSection(L10n.PreferencesCapture.keystrokeOverlaySection) {
              SettingRow(
                title: L10n.PreferencesCapture.fontSizeTitle,
                description: L10n.PreferencesCapture.fontSizeDescription(Int(keystrokeFontSize))
              ) {
                Slider(value: $keystrokeFontSize.stepped(by: 1, in: 12 ... 32), in: 12 ... 32)
                  .frame(width: 140)
              }

              SettingRow(
                title: L10n.PreferencesCapture.positionTitle,
                description: L10n.PreferencesCapture.positionDescription
              ) {
                Picker("", selection: $keystrokePosition) {
                  ForEach(KeystrokeOverlayPosition.allCases) { pos in
                    Text(pos.displayName).tag(pos.rawValue)
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 140)
              }

              SettingRow(
                title: L10n.PreferencesCapture.displayDurationTitle,
                description: L10n.PreferencesCapture.displayDurationDescription(
                  String(format: "%.1f", keystrokeDisplayDuration)
                )
              ) {
                Slider(value: $keystrokeDisplayDuration.stepped(by: 0.5, in: 0.5 ... 5.0), in: 0.5 ... 5.0)
                  .frame(width: 140)
              }

              HStack {
                Spacer()
                Button(L10n.Common.resetToDefault) {
                  resetKeystrokeDefaults()
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .buttonStyle(.plain)
              }
            }
          }
        }
      }
      .onChange(of: includeOwnAppInScreenshots) { _ in
        CaptureChromeWindowRegistry.shared.refreshAppWindowSharingTypes()
      }
      .onChange(of: includeOwnAppInRecordings) { _ in
        CaptureChromeWindowRegistry.shared.refreshAppWindowSharingTypes()
      }
      .onAppear {
        if let pane = PreferencesNavigationState.shared.revealRequest?.pane.flatMap(CaptureSettingsPane.init(rawValue:)) {
          selectedPane = pane
        }
        if UserDefaults.standard.object(forKey: PreferencesKeys.videoEditorDefaultZoomLevel) == nil {
          videoEditorDefaultZoomLevel = Double(VideoEditorAutoPreparationPreferences.defaultZoomLevel())
        }
      }
      .onReceive(PreferencesNavigationState.shared.$revealRequest) { request in
        if let pane = request?.pane.flatMap(CaptureSettingsPane.init(rawValue:)) {
          selectedPane = pane
        }
      }
    }
    .task {
      livePassthroughAccessibilityGranted = AXIsProcessTrusted()
      await refreshNotificationAuthorization()
    }
    .task(id: selectedPane) {
      guard selectedPane == .recording, microphoneDevices.isEmpty else { return }
      await refreshMicrophoneDevicesAsync()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      // Picks up the change after the user flips the switch in System Settings.
      livePassthroughAccessibilityGranted = AXIsProcessTrusted()
      Task { await refreshNotificationAuthorization() }
    }
  }

  // MARK: - OCR notification permission

  /// Surfaces the macOS-level notification permission only when it would actually block
  /// the feature the user just turned on, so a healthy setup shows no clutter.
  @ViewBuilder
  private var ocrNotificationPermissionHint: some View {
    switch notificationAuthorization {
    case .notDetermined:
      permissionHintRow(
        icon: "bell.badge.circle.fill",
        iconColor: .accentColor,
        textColor: .secondary,
        message: L10n.PreferencesCapture.ocrNotificationAllowHint,
        actionTitle: L10n.PreferencesCapture.ocrNotificationAllowAction
      ) {
        Task {
          await SystemNotificationService.shared.requestAuthorization()
          await refreshNotificationAuthorization()
        }
      }
    case .denied:
      permissionHintRow(
        icon: "exclamationmark.triangle.fill",
        iconColor: .orange,
        textColor: .orange,
        message: L10n.PreferencesCapture.ocrNotificationDeniedHint,
        actionTitle: L10n.Common.openSettings
      ) {
        SystemNotificationService.shared.openSystemSettings()
      }
    case .authorized, .unavailable:
      EmptyView()
    }
  }

  private func permissionHintRow(
    icon: String,
    iconColor: Color,
    textColor: Color,
    message: String,
    actionTitle: String,
    action: @escaping () -> Void
  ) -> some View {
    HStack(alignment: .top, spacing: 6) {
      Image(systemName: icon)
        .foregroundColor(iconColor)
        .font(.system(size: 12))
        .padding(.top, 1)
      Text(message)
        .font(.system(size: 11))
        .foregroundColor(textColor)
        .fixedSize(horizontal: false, vertical: true)
      Spacer()
      Button(actionTitle, action: action)
        .controlSize(.regular)
    }
    .padding(.vertical, 4)
  }

  private func refreshNotificationAuthorization() async {
    notificationAuthorization = await SystemNotificationService.shared.authorizationStatus()
  }

  // MARK: - Helpers

  private var screenshotFilenamePreview: String {
    let sampleContext = CaptureContext(appName: "Safari", windowTitle: "GitHub")
    let baseName = CaptureOutputNaming.resolveTemplateBaseName(
      previewTemplate(screenshotFileNameTemplate, kind: .screenshot),
      kind: .screenshot,
      context: sampleContext
    )
    return "\(baseName).\(screenshotFileExtension)"
  }

  private var recordingFilenamePreview: String {
    let sampleContext = CaptureContext(appName: "Safari", windowTitle: "GitHub")
    let baseName = CaptureOutputNaming.resolveTemplateBaseName(
      previewTemplate(recordingFileNameTemplate, kind: .recording),
      kind: .recording,
      context: sampleContext
    )
    return "\(baseName).\(recordingFileExtension)"
  }

  private func previewTemplate(_ template: String, kind: CaptureOutputKind) -> String {
    template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? kind.defaultTemplate
      : template
  }

  private var screenshotFileExtension: String {
    ImageFormatOption.resolved(rawValue: screenshotFormat).format.fileExtension
  }

  private var recordingFileExtension: String {
    VideoFormat(rawValue: format)?.fileExtension ?? "mov"
  }

  private func handleMicrophoneEnable() {
    let status = AVCaptureDevice.authorizationStatus(for: .audio)

    switch status {
    case .notDetermined:
      Task {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        await MainActor.run {
          if granted {
            captureMicrophone = true
          } else {
            showPermissionDeniedAlert = true
          }
        }
      }
    case .authorized:
      captureMicrophone = true
    case .denied, .restricted:
      showPermissionDeniedAlert = true
    @unknown default:
      captureMicrophone = true
    }
  }

  private func openMicrophoneSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
      NSWorkspace.shared.open(url)
    }
  }

  private func refreshMicrophoneDevicesAsync() async {
    let selectedID = microphoneDeviceID
    let devices = await Task.detached(priority: .userInitiated) {
      RecordingMicrophoneDeviceProvider.availableDevices(selectedDeviceID: selectedID)
    }.value
    microphoneDevices = devices
  }

  // MARK: - Reset Defaults

  private func resetOutputNamingDefaults() {
    screenshotFileNameTemplate = CaptureOutputKind.screenshot.defaultTemplate
    recordingFileNameTemplate = CaptureOutputKind.recording.defaultTemplate
  }

  private func resetMouseHighlightDefaults() {
    mouseHighlightSize = MouseHighlightConfiguration.defaultHighlightSize
    mouseHighlightAnimDuration = MouseHighlightConfiguration.defaultAnimationDuration
    mouseHighlightRippleCount = MouseHighlightConfiguration.defaultRippleCount
    mouseHighlightOpacity = MouseHighlightConfiguration.defaultHighlightOpacity
    UserDefaults.standard.removeObject(forKey: PreferencesKeys.mouseHighlightColor)
  }

  private func resetKeystrokeDefaults() {
    keystrokeFontSize = KeystrokeOverlayConfiguration.defaultFontSize
    keystrokePosition = KeystrokeOverlayConfiguration.defaultPosition.rawValue
    keystrokeDisplayDuration = KeystrokeOverlayConfiguration.defaultDisplayDuration
  }
}

#Preview {
  CaptureSettingsView()
    .frame(width: 600, height: 550)
}
