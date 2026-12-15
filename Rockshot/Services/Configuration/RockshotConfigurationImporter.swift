//
//  RockshotConfigurationImporter.swift
//  Rockshot
//
/**
 * [INPUT]: Depends on RockshotConfigurationReader, PreferencesKeys, ImageEncoderSupport, ZoomCalculator, AutoFocusSettings, and feature configuration stores.
 * [OUTPUT]: Exports RockshotConfigurationImporter.importTOML(...) for validated config.toml application into UserDefaults and stores.
 * [POS]: Inbound TOML validator and applier in Services/Configuration, paired with RockshotConfigurationExporter.
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import Foundation
import RockshotMeasureCore
import Sparkle

@MainActor
enum RockshotConfigurationImporter {
  private struct PreparedImport {
    let issues: [RockshotConfigurationIssue]
    let mutations: [() -> Void]
  }

  static func validateTOML(
    _ source: String,
    defaults: UserDefaults = .standard,
    keychainStore: OCRKeychainStoring = OCRKeychainStore()
  ) -> [RockshotConfigurationIssue] {
    prepareImport(source, defaults: defaults, keychainStore: keychainStore).issues
  }

  static func importTOML(
    _ source: String,
    defaults: UserDefaults = .standard,
    keychainStore: OCRKeychainStoring = OCRKeychainStore()
  ) -> RockshotConfigurationImportResult {
    let preparedImport = prepareImport(source, defaults: defaults, keychainStore: keychainStore)

    guard !preparedImport.issues.contains(where: { $0.severity == .error }) else {
      return RockshotConfigurationImportResult(appliedChangeCount: 0, issues: preparedImport.issues)
    }

    preparedImport.mutations.forEach { $0() }
    KeyboardShortcutManager.shared.refreshShortcutRegistration()
    CloudManager.shared.reloadStateFromDefaults()
    // Guard mirrors the AppStatusBarController pattern: shared stores track
    // the standard defaults only; skipping avoids pruning real user state
    // when tests import into isolated defaults.
    if defaults == UserDefaults.standard {
      CustomOCRModelStore.shared.reloadFromDefaults()
    }
    defaults.synchronize()

    return RockshotConfigurationImportResult(
      appliedChangeCount: preparedImport.mutations.count,
      issues: preparedImport.issues
    )
  }

  private static func prepareImport(
    _ source: String,
    defaults: UserDefaults,
    keychainStore: OCRKeychainStoring
  ) -> PreparedImport {
    let document: SimpleTOMLDocument
    do {
      document = try SimpleTOMLParser.parse(source)
    } catch {
      return PreparedImport(
        issues: [RockshotConfigurationIssue(severity: .error, message: error.localizedDescription)],
        mutations: []
      )
    }

    var reader = RockshotConfigurationReader(document: document)
    var mutations: [() -> Void] = []

    validateSchema(&reader)
    collectGeneral(&reader, defaults: defaults, mutations: &mutations)
    collectMenuBar(&reader, mutations: &mutations)
    collectCapture(&reader, defaults: defaults, keychainStore: keychainStore, mutations: &mutations)
    collectRecording(&reader, defaults: defaults, mutations: &mutations)
    collectQuickAccess(&reader, defaults: defaults, mutations: &mutations)
    collectHistory(&reader, defaults: defaults, mutations: &mutations)
    collectCloud(&reader, defaults: defaults, mutations: &mutations)
    collectAnnotate(&reader, defaults: defaults, mutations: &mutations)
    collectShortcuts(&reader, mutations: &mutations)
    collectAutomations(&reader, defaults: defaults, mutations: &mutations)

    return PreparedImport(issues: reader.issues, mutations: mutations)
  }

  private static func collectAutomations(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    let result = RockshotConfigurationAutomationsCodec.parse(reader.document)
    result.warnings.forEach { reader.warning($0) }
    // AutomationStore tracks the standard defaults only; tests importing into
    // isolated defaults must not rewrite the user's automations.
    guard let automations = result.automations, defaults == UserDefaults.standard else { return }
    mutations.append {
      AutomationStore.shared.replaceAll(automations)
    }
  }

  private static func validateSchema(_ reader: inout RockshotConfigurationReader) {
    guard let schemaVersion = reader.int("schema_version") else { return }
    if schemaVersion != 1 {
      reader.error("Unsupported schema_version \(schemaVersion). Rockshot currently supports schema_version 1.")
    }
  }

  private static func collectGeneral(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    if let language = reader.string("general", "language") {
      let normalized = language == "system" ? "" : AppLanguageManager.normalizedLanguageIdentifier(from: language)
      if normalized == nil, language != "system" {
        reader.error("general.language must be system or a supported language identifier")
      } else {
        mutations.append { AppLanguageManager.shared.selectLanguage(normalized ?? "") }
      }
    }
    if let appearance = reader.string("general", "appearance") {
      guard let mode = appearanceMode(from: appearance) else {
        reader.error("general.appearance must be system, light, or dark")
        return
      }
      mutations.append { ThemeManager.shared.preferredAppearance = mode }
    }
    collectBool(&reader, "general", "use_liquid_glass", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.useLiquidGlass)
    }
    collectBool(&reader, "general", "play_sounds", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.playSounds)
    }
    collectBool(&reader, "general", "url_scheme_enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.urlSchemeEnabled)
    }
    collectBool(&reader, "general", "url_scheme_cleanshot_compat", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.urlSchemeCleanShotCompatEnabled)
    }
    // The CLI server follows this key; approved apps are machine-specific and never imported.
    collectBool(&reader, "general", "cli_enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cliEnabled)
    }
    collectBool(&reader, "general", "show_menu_bar_icon", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.showMenuBarIcon)
      if defaults == UserDefaults.standard {
        AppStatusBarController.shared.setMenuBarIconVisible($0)
      }
    }
    if let startAtLogin = reader.bool("general", "start_at_login") {
      mutations.append { LoginItemManager.setEnabled(startAtLogin) }
    }
    if let exportLocation = reader.string("general", "export_location") {
      mutations.append { defaults.set(expandedPath(exportLocation), forKey: PreferencesKeys.exportLocation) }
    }
    collectBool(&reader, "updates", "check_automatically", mutations: &mutations) {
      UpdaterManager.shared.updater.automaticallyChecksForUpdates = $0
    }
    collectBool(&reader, "updates", "download_automatically", mutations: &mutations) {
      UpdaterManager.shared.updater.automaticallyDownloadsUpdates = $0
    }
    collectEnumString(&reader, "updates", "channel", allowed: UpdateChannel.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.updateChannel)
    }
    collectBool(&reader, "diagnostics", "enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.diagnosticsEnabled)
    }
    collectInt(&reader, "diagnostics", "retention_days", range: LogCleanupScheduler.retentionDaysRange, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.diagnosticsRetentionDays)
    }
  }

  private static func collectMenuBar(
    _ reader: inout RockshotConfigurationReader,
    mutations: inout [() -> Void]
  ) {
    if let iconStyleStr = reader.string("menu_bar", "icon_style") {
      guard let style = MenuBarIconStyle(rawValue: iconStyleStr) else {
        reader.error("menu_bar.icon_style is invalid")
        return
      }
      mutations.append {
        // The custom PNG file is not portable across machines; fall back to
        // the bundled default when no custom icon exists locally.
        let resolved = (style == .custom && !MenuBarIconRenderer.shared.hasCustomIcon) ? .default : style
        MenuBarCustomizationStore.shared.setIconStyle(resolved)
      }
    }

    // macOS 27 "Show icons in menus" opt-in; reader.bool reports a
    // non-boolean value as an error, which rejects the whole import.
    let showItemIcons = reader.bool("menu_bar", "show_item_icons")
    let order = reader.stringArray("menu_bar", "item_order")?.compactMap(MenuBarItemKind.init(rawValue:))
    let hidden = reader.stringArray("menu_bar", "hidden_items")?.compactMap(MenuBarItemKind.init(rawValue:))
    if order != nil || hidden != nil || showItemIcons != nil {
      mutations.append {
        MenuBarCustomizationStore.shared.applyConfiguration(
          order: order,
          hiddenItems: hidden.map(Set.init),
          iconStyle: nil,
          showItemIcons: showItemIcons
        )
      }
    }
  }

  private static func collectCapture(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    keychainStore: OCRKeychainStoring,
    mutations: inout [() -> Void]
  ) {
    collectBool(&reader, "capture", "hide_desktop_icons", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.hideDesktopIcons)
    }
    collectBool(&reader, "capture", "hide_desktop_widgets", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.hideDesktopWidgets)
    }
    collectString(&reader, "capture", "naming", "screenshot_template", mutations: &mutations) {
      defaults.set(CaptureOutputKind.screenshot.replacingLegacyDefault($0), forKey: PreferencesKeys.screenshotFileNameTemplate)
    }
    collectString(&reader, "capture", "naming", "recording_template", mutations: &mutations) {
      defaults.set(CaptureOutputKind.recording.replacingLegacyDefault($0), forKey: PreferencesKeys.recordingFileNameTemplate)
    }
    if let format = reader.string("capture", "screenshot", "format") {
      guard let option = ImageFormatOption(rawValue: format) else {
        reader.error("capture.screenshot.format must be png, jpeg, webp, heic, or avif")
        return
      }
      if !option.isEncoderAvailable {
        // Keep the value so a config synced from a newer Mac round-trips; captures fall back to PNG here.
        reader.warning("capture.screenshot.format \(format) can't be encoded on this macOS; screenshots save as PNG")
      }
      mutations.append { defaults.set(format, forKey: PreferencesKeys.screenshotFormat) }
    }
    collectDouble(
      &reader, "capture", "screenshot", "lossy_quality",
      range: ImageEncoderSupport.lossyQualityRange,
      mutations: &mutations
    ) {
      defaults.set($0, forKey: PreferencesKeys.screenshotLossyQuality)
    }
    collectEnumString(
      &reader, "capture", "screenshot", "clipboard_content",
      allowed: ClipboardImageContentOption.allCases.map(\.rawValue),
      mutations: &mutations
    ) {
      defaults.set($0, forKey: PreferencesKeys.clipboardImageContent)
    }
    collectBool(&reader, "capture", "screenshot", "include_rockshot", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotIncludeOwnApp)
    }
    collectBool(&reader, "capture", "screenshot", "show_cursor", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotShowCursor)
    }
    collectBool(&reader, "capture", "screenshot", "freeze_area", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotFreezeArea)
    }
    if let seconds = reader.int("capture", "screenshot", "delayed_capture_seconds") {
      guard let option = CaptureDelayOption(rawValue: seconds) else {
        reader.error("capture.screenshot.delayed_capture_seconds must be 3, 5, or 10")
        return
      }
      mutations.append { defaults.set(option.seconds, forKey: PreferencesKeys.screenshotDelayedCaptureSeconds) }
    }
    collectBool(&reader, "capture", "screenshot", "show_selection_area_overlay", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotShowSelectionAreaOverlay)
    }
    collectBool(&reader, "capture", "screenshot", "reverse_magnifier_zoom_direction", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotReverseMagnifierZoomDirection)
    }
    collectBool(&reader, "capture", "screenshot", "show_magnifier_by_default", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotShowMagnifierByDefault)
    }
    collectBool(&reader, "capture", "screenshot", "show_magnifier_color_panel", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotShowMagnifierColorPanel)
    }
    collectEnumString(&reader, "capture", "screenshot", "magnifier_size", allowed: MagnifierSizeOption.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotMagnifierSize)
    }
    collectBool(&reader, "capture", "screenshot", "show_shortcut_tips", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.screenshotShowShortcutTips)
    }
    collectBool(&reader, "capture", "screenshot", "include_window_shadow", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.captureIncludeWindowShadow)
    }
    collectEnumString(
      &reader,
      "capture",
      "screenshot",
      "area_selection_style",
      allowed: AreaSelectionStyleOption.allCases.map(\.rawValue),
      mutations: &mutations
    ) {
      defaults.set($0, forKey: PreferencesKeys.screenshotAreaSelectionStyle)
    }
    collectBool(&reader, "capture", "scrolling", "show_hints", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.scrollingCaptureShowHints)
    }
    collectEnumString(
      &reader,
      "capture",
      "ocr",
      "after_action",
      allowed: OCRAfterAction.allCases.map(\.rawValue),
      mutations: &mutations
    ) {
      defaults.set($0, forKey: PreferencesKeys.ocrAfterAction)
    }
    collectBool(&reader, "capture", "ocr", "window_auto_copy", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrWindowAutoCopy)
    }
    collectBool(&reader, "capture", "ocr", "success_notification", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrSuccessNotificationEnabled)
    }
    collectBool(&reader, "capture", "ocr", "prefer_accessibility_text", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrPreferAccessibilityText)
    }
    collectBool(&reader, "capture", "ocr", "entity_prompt_enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrLinkDetectionEnabled)
    }
    collectBool(&reader, "capture", "ocr", "entity_links", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrEntityLinksEnabled)
    }
    collectBool(&reader, "capture", "ocr", "entity_qr_codes", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrEntityQRCodesEnabled)
    }
    collectBool(&reader, "capture", "ocr", "entity_emails", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrEntityEmailsEnabled)
    }
    collectBool(&reader, "capture", "ocr", "entity_phones", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrEntityPhonesEnabled)
    }
    collectString(&reader, "capture", "ocr", "selected_model", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.ocrSelectedModel)
    }
    collectCustomOCRModels(&reader, defaults: defaults, keychainStore: keychainStore, mutations: &mutations)
    collectString(&reader, "capture", "translate", "primary_language", mutations: &mutations) {
      TranslationLanguage.storePrimaryRaw($0, defaults: defaults)
    }
    collectString(&reader, "capture", "translate", "secondary_language", mutations: &mutations) {
      TranslationLanguage.storeSecondaryRaw($0, defaults: defaults)
    }
    collectString(&reader, "capture", "translate", "target_language", mutations: &mutations) {
      if $0.isEmpty {
        defaults.removeObject(forKey: PreferencesKeys.translateTargetLanguage)
      } else {
        defaults.set($0, forKey: PreferencesKeys.translateTargetLanguage)
      }
    }
    let hasExplicitSelectedEngine = reader.document.value(at: "capture", "translate", "selected_engine") != nil
    collectString(&reader, "capture", "translate", "selected_engine", mutations: &mutations) {
      defaults.set(true, forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1)
      defaults.set($0, forKey: PreferencesKeys.translateSelectedEngine)
    }
    if let enabledEngines = reader.stringArray("capture", "translate", "enabled_engines") {
      mutations.append {
        defaults.set(true, forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1)
        let cleaned = enabledEngines
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
        if cleaned.isEmpty {
          defaults.removeObject(forKey: PreferencesKeys.translateEnabledEngines)
        } else {
          defaults.set(cleaned, forKey: PreferencesKeys.translateEnabledEngines)
          if !hasExplicitSelectedEngine {
            defaults.set(cleaned[0], forKey: PreferencesKeys.translateSelectedEngine)
          }
        }
      }
    }
    collectEnumString(
      &reader,
      "capture",
      "translate",
      "presentation",
      allowed: TranslateCapturePresentation.allCases.map(\.rawValue),
      mutations: &mutations
    ) {
      defaults.set($0, forKey: PreferencesKeys.translateCapturePresentation)
    }
    collectBool(&reader, "capture", "object_cutout", "auto_crop", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.backgroundCutoutAutoCropEnabled)
    }
    collectAfterCapture(&reader, type: .screenshot, mutations: &mutations)
    collectAfterCapture(&reader, type: .recording, mutations: &mutations)
  }

  private static func collectRecording(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    collectEnumString(&reader, "recording", "format", allowed: VideoFormat.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingFormat)
    }
    collectEnumString(&reader, "recording", "quality", allowed: VideoQuality.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingQuality)
    }
    collectEnumString(&reader, "recording", "gif_quality", allowed: GIFQualityPreset.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingGIFQuality)
    }
    collectEnumString(&reader, "recording", "max_resolution", allowed: RecordingMaxResolution.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingMaxResolution)
    }
    collectInt(&reader, "recording", "fps", range: 1...120, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingFPS)
    }
    collectEnumString(&reader, "recording", "output_mode", allowed: RecordingOutputMode.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingOutputMode)
    }
    collectBool(&reader, "recording", "capture_system_audio", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingCaptureAudio)
    }
    collectBool(&reader, "recording", "capture_microphone", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingCaptureMicrophone)
    }
    collectString(&reader, "recording", "microphone_device_id", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingMicrophoneDeviceID)
    }
    collectBool(&reader, "recording", "remember_last_area", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingRememberLastArea)
    }
    collectBool(&reader, "recording", "include_rockshot", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingIncludeOwnApp)
    }
    collectBool(&reader, "recording", "show_cursor", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingShowCursor)
    }
    collectBool(&reader, "recording", "studio_mode", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingStudioMode)
    }
    collectBool(&reader, "recording", "dim_non_selected_area", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingDimNonSelectedArea)
    }
    collectBool(&reader, "recording", "highlight_clicks", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingHighlightClicks)
    }
    collectBool(&reader, "recording", "show_keystrokes", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingShowKeystrokes)
    }
    collectDouble(&reader, "recording", "mouse_highlight", "size", range: 20...120, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.mouseHighlightSize)
    }
    collectDouble(&reader, "recording", "mouse_highlight", "animation_duration", range: 0.1...3, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.mouseHighlightAnimationDuration)
    }
    if let colorHex = reader.string("recording", "mouse_highlight", "color") {
      guard let color = RockshotConfigurationColor.color(from: colorHex),
            let data = try? NSKeyedArchiver.archivedData(
              withRootObject: color,
              requiringSecureCoding: false
            ) else {
        reader.error("recording.mouse_highlight.color must be #RRGGBB or #RRGGBBAA")
        return
      }
      mutations.append { defaults.set(data, forKey: PreferencesKeys.mouseHighlightColor) }
    }
    collectDouble(&reader, "recording", "mouse_highlight", "opacity", range: 0...1, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.mouseHighlightOpacity)
    }
    collectInt(&reader, "recording", "mouse_highlight", "ripple_count", range: 1...6, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.mouseHighlightRippleCount)
    }
    collectDouble(&reader, "recording", "keystrokes", "font_size", range: 10...48, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.keystrokeFontSize)
    }
    collectEnumString(&reader, "recording", "keystrokes", "position", allowed: KeystrokeOverlayPosition.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.keystrokePosition)
    }
    collectDouble(&reader, "recording", "keystrokes", "display_duration", range: 0.3...10, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.keystrokeDisplayDuration)
    }
    collectEnumString(&reader, "recording", "annotation_shortcuts", "modifier", allowed: AnnotationShortcutModifier.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotationShortcutModifier)
      RecordingAnnotationShortcutConfig.shared.modifier = AnnotationShortcutModifier(rawValue: $0) ?? .shift
    }
    collectDouble(&reader, "recording", "annotation_shortcuts", "hold_duration", range: 0.1...5, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotationShortcutHoldDuration)
      RecordingAnnotationShortcutConfig.shared.holdDuration = $0
    }
    collectDouble(
      &reader, "recording", "video_editor_zoom_transition_duration",
      range: ZoomCalculator.transitionDurationRange,
      mutations: &mutations
    ) {
      defaults.set($0, forKey: PreferencesKeys.videoEditorZoomTransitionDuration)
    }
    collectBool(&reader, "recording", "video_editor_auto_zoom", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.videoEditorAutoZoomEnabled)
    }
    collectEnumString(&reader, "recording", "video_editor_auto_zoom_style", allowed: SmartAutoZoomStyle.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.videoEditorAutoZoomStyle)
    }
    collectDouble(
      &reader, "recording", "video_editor_default_zoom_level",
      range: VideoEditorAutoPreparationPreferences.defaultZoomLevelRange.lowerBound ... Double(ZoomSegment.maxZoomLevel),
      mutations: &mutations
    ) {
      VideoEditorAutoPreparationPreferences.setDefaultZoomLevel(CGFloat($0), defaults: defaults)
    }
    collectDouble(
      &reader, "recording", "video_editor_default_follow_speed",
      range: AutoFocusSettings.followSpeedRange,
      mutations: &mutations
    ) {
      VideoEditorAutoPreparationPreferences.setDefaultFollowSpeed($0, defaults: defaults)
    }
    collectDouble(
      &reader, "recording", "video_editor_default_focus_margin",
      range: Double(AutoFocusSettings.focusMarginRange.lowerBound) ... Double(AutoFocusSettings.focusMarginRange.upperBound),
      mutations: &mutations
    ) {
      VideoEditorAutoPreparationPreferences.setDefaultFocusMargin(CGFloat($0), defaults: defaults)
    }
    collectBool(&reader, "recording", "video_editor_auto_captions", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.videoEditorAutoCaptionsEnabled)
    }
    collectString(&reader, "recording", "video_editor_caption_recognizer", mutations: &mutations) {
      defaults.set(CaptionRecognizerSelection(persistedValue: $0).persistedValue, forKey: PreferencesKeys.videoEditorCaptionRecognizer)
    }
    collectString(&reader, "recording", "video_editor_caption_language", mutations: &mutations) {
      let value = $0.trimmingCharacters(in: .whitespaces)
      if value.isEmpty {
        defaults.removeObject(forKey: PreferencesKeys.videoEditorCaptionLanguage)
      } else {
        defaults.set(value, forKey: PreferencesKeys.videoEditorCaptionLanguage)
      }
    }
    collectEnumString(&reader, "recording", "studio_after_capture", allowed: ["open_editor", "auto_export"], mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.recordingStudioAfterCapture)
    }
    collectBool(&reader, "recording", "replay", "enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.replayRecordingEnabled)
    }
    collectInt(&reader, "recording", "replay", "duration_seconds", range: 15...60, mutations: &mutations) {
      let normalized = InstantReplayDuration(rawValue: $0)?.rawValue ?? 15
      defaults.set(normalized, forKey: PreferencesKeys.replayRecordingDurationSeconds)
    }
    collectEnumString(&reader, "recording", "replay", "quality", allowed: InstantReplayQuality.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.replayRecordingQuality)
    }
    collectBool(&reader, "recording", "replay", "clear_on_excluded_app", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.replayRecordingClearOnExcludedApp)
    }
    collectBool(&reader, "recording", "replay", "pause_on_battery", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.replayRecordingPauseOnBattery)
    }
  }

  private static func collectQuickAccess(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    let manager = QuickAccessManager.shared
    collectBool(&reader, "quick_access", "enabled", mutations: &mutations) { manager.isEnabled = $0 }
    collectBool(&reader, "quick_access", "play_sounds", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.quickAccessPlaySounds)
    }
    collectBool(&reader, "quick_access", "open_in_finder_after_save", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.quickAccessOpenInFinderAfterSave)
    }
    if let position = reader.string("quick_access", "position") {
      guard let value = QuickAccessPosition(rawValue: position) else {
        reader.error("quick_access.position is invalid")
        return
      }
      mutations.append { manager.position = value }
    }
    collectBool(&reader, "quick_access", "auto_dismiss", mutations: &mutations) { manager.autoDismissEnabled = $0 }
    collectDouble(&reader, "quick_access", "auto_dismiss_delay", range: 3...30, mutations: &mutations) { manager.autoDismissDelay = $0 }
    collectBool(&reader, "quick_access", "pause_countdown_on_hover", mutations: &mutations) { manager.pauseCountdownOnHover = $0 }
    collectDouble(&reader, "quick_access", "overlay_scale", range: 0.75...1.5, mutations: &mutations) { manager.overlayScale = $0 }
    collectBool(&reader, "quick_access", "drag_drop", mutations: &mutations) { manager.dragDropEnabled = $0 }
    collectBool(&reader, "quick_access", "two_finger_swipe_to_dismiss", mutations: &mutations) { manager.twoFingerSwipeToDismissEnabled = $0 }
    collectBool(&reader, "quick_access", "swipe_toward_edge_collapses", mutations: &mutations) { manager.swipeTowardEdgeCollapses = $0 }
    collectDouble(&reader, "quick_access", "swipe_sensitivity", range: 0.5...3.0, mutations: &mutations) { manager.swipeSensitivity = $0 }

    if let swipeModeStr = reader.string("quick_access", "trackpad_swipe_mode") {
      guard let mode = QuickAccessTrackpadSwipeMode(rawValue: swipeModeStr) else {
        reader.error("quick_access.trackpad_swipe_mode must be natural or inverted")
        return
      }
      mutations.append {
        QuickAccessTrackpadSwipeModeStore.shared.setMode(mode)
      }
    }

    if let zoomModeString = reader.string("quick_access", "pin_zoom_mode") {
      guard let mode = QuickAccessPinZoomMode(rawValue: zoomModeString) else {
        reader.error("quick_access.pin_zoom_mode must be fixedViewport or windowFollowsImage")
        return
      }
      mutations.append {
        QuickAccessPinZoomModeStore.shared.setMode(mode)
        QuickAccessPinWindowManager.shared.setPinZoomMode(mode)
      }
    }
    collectBool(&reader, "quick_access", "pin_live_text", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.quickAccessPinLiveTextEnabled)
    }

    if let actionStr = reader.string("quick_access", "swipe_left_action") {
      if actionStr == "none" {
        mutations.append {
          QuickAccessSwipeActionStore.shared.setAction(.left, action: nil)
        }
      } else if let action = QuickAccessActionKind(rawValue: actionStr) {
        mutations.append {
          QuickAccessSwipeActionStore.shared.setAction(.left, action: action)
        }
      } else {
        reader.error("quick_access.swipe_left_action is invalid")
      }
    }

    if let actionStr = reader.string("quick_access", "swipe_right_action") {
      if actionStr == "none" {
        mutations.append {
          QuickAccessSwipeActionStore.shared.setAction(.right, action: nil)
        }
      } else if let action = QuickAccessActionKind(rawValue: actionStr) {
        mutations.append {
          QuickAccessSwipeActionStore.shared.setAction(.right, action: action)
        }
      } else {
        reader.error("quick_access.swipe_right_action is invalid")
      }
    }

    collectBool(&reader, "quick_access", "hide_card_when_window_open", mutations: &mutations) {
      manager.hideCardWhenWindowOpen = $0
    }

    if let styleStr = reader.string("quick_access", "animation_style") {
      guard let style = QuickAccessAnimationStyle(rawValue: styleStr) else {
        reader.error("quick_access.animation_style must be slide or scale")
        return
      }
      mutations.append {
        manager.animationStyle = style
      }
    }

    let order = reader.stringArray("quick_access", "actions_order")?.compactMap(QuickAccessActionKind.init(rawValue:))
    let enabled = reader.stringArray("quick_access", "enabled_actions")?.compactMap(QuickAccessActionKind.init(rawValue:))
    let slots = quickAccessSlots(from: &reader)
    if order != nil || enabled != nil || slots != nil {
      mutations.append {
        QuickAccessActionConfigurationStore.shared.applyConfiguration(
          order: order,
          enabledActions: enabled.map(Set.init),
          slotAssignments: slots
        )
      }
    }
  }

  private static func collectHistory(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    collectBool(&reader, "history", "enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.historyEnabled)
    }
    collectInt(&reader, "history", "retention_days", range: 0...90, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.historyRetentionDays)
    }
    collectInt(&reader, "history", "max_count", range: 0...1000, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.historyMaxCount)
    }
    collectEnumString(&reader, "history", "background_style", allowed: HistoryBackgroundStyle.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.historyBackgroundStyle)
    }
    collectBool(&reader, "history", "open_on_launch", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.historyOpenOnLaunch)
    }

    let manager = HistoryFloatingManager.shared
    collectBool(&reader, "history", "floating", "enabled", mutations: &mutations) { manager.isEnabled = $0 }
    collectEnumString(&reader, "history", "floating", "position", allowed: ["topCenter", "bottomCenter", "center"], mutations: &mutations) {
      manager.position = HistoryPanelPosition(rawValue: $0) ?? .topCenter
    }
    if let filter = reader.string("history", "floating", "default_filter") {
      let value = filter == "all" ? nil : CaptureHistoryType(rawValue: filter)
      if value == nil, filter != "all" {
        reader.error("history.floating.default_filter is invalid")
      } else {
        mutations.append { manager.defaultFilter = value }
      }
    }
    collectInt(&reader, "history", "floating", "max_displayed_items", range: 3...20, mutations: &mutations) {
      manager.maxDisplayedItems = $0
    }
    collectDouble(&reader, "history", "floating", "scale", range: HistoryFloatingLayout.scaleRange, mutations: &mutations) {
      manager.panelScale = $0
    }
    collectInt(&reader, "history", "floating", "auto_clear_days", range: 0...365, mutations: &mutations) {
      manager.autoClearDays = $0
    }
  }

  private static func collectCloud(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    collectEnumString(&reader, "cloud", "provider", allowed: CloudProviderType.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudProviderType)
    }
    collectString(&reader, "cloud", "bucket", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudBucket)
    }
    collectString(&reader, "cloud", "folder_name", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudBucket)
    }
    collectString(&reader, "cloud", "region", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudRegion)
    }
    collectString(&reader, "cloud", "endpoint", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudEndpoint)
    }
    collectString(&reader, "cloud", "custom_domain", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudCustomDomain)
    }
    collectEnumString(&reader, "cloud", "expire_time", allowed: CloudExpireTime.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudExpireTime)
    }
    collectEnumString(&reader, "cloud", "share_link_style", allowed: CloudShareLinkStyle.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudShareLinkStyle)
    }
    collectEnumString(&reader, "cloud", "uploads_window_position", allowed: CloudUploadFloatingPosition.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.cloudUploadsFloatingPosition)
    }
    // Only which custom uploader is active; definitions are never imported.
    collectString(&reader, "cloud", "custom_uploader", mutations: &mutations) { raw in
      guard let id = UUID(uuidString: raw) else {
        if raw.isEmpty { defaults.removeObject(forKey: PreferencesKeys.cloudCustomUploaderID) }
        return
      }
      defaults.set(id.uuidString, forKey: PreferencesKeys.cloudCustomUploaderID)
    }
  }

  private static func collectAnnotate(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    mutations: inout [() -> Void]
  ) {
    collectEnumString(&reader, "annotate", "clipboard_image_open_behavior", allowed: AnnotateClipboardImageBehavior.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateClipboardImageOpenBehavior)
    }
    collectEnumString(&reader, "annotate", "default_tool", allowed: AnnotationToolType.inlineAnnotateTools.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateDefaultTool)
    }
    collectBool(&reader, "annotate", "remember_last_tool", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRememberLastTool)
    }
    collectBool(&reader, "annotate", "show_ai_button", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateShowsAIDock)
    }
    collectBool(&reader, "annotate", "show_mode_switcher", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateShowsModeSwitcher)
    }
    collectBool(&reader, "annotate", "show_sidebar_on_open", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateShowsSidebarOnOpen)
    }
    collectBool(&reader, "annotate", "close_after_inline_copy", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateCloseAfterInlineCopy)
    }
    collectBool(&reader, "annotate", "close_after_drag", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateCloseAfterDrag)
    }
    collectBool(&reader, "annotate", "bring_forward_after_drag", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateBringForwardAfterDrag)
    }
    collectBool(&reader, "annotate", "quick_properties_sync", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateQuickPropertiesSyncEnabled)
    }
    collectBool(&reader, "annotate", "combine_save_as_edit", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateCombineSaveAsEdit)
    }
    collectBool(&reader, "annotate", "auto_expand_canvas", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateAutoExpandCanvasEnabled)
    }
    collectBool(&reader, "annotate", "crop_snap_to_edges", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateCropSnapToEdgesEnabled)
    }
    collectBool(&reader, "annotate", "highlighter_text_snapping", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateHighlighterTextSnappingEnabled)
    }
    collectBool(&reader, "annotate", "scroll_wheel_adjust_enabled", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateScrollWheelAdjustEnabled)
    }
    collectEnumString(&reader, "annotate", "measure_unit", allowed: MeasureUnit.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateMeasureUnit)
    }
    collectEnumString(&reader, "annotate", "measure_axis", allowed: MeasureAxis.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateMeasureAxis)
    }
    if let slots = reader.stringArray("annotate", "toolbar_pinned_slots") {
      mutations.append {
        defaults.set(AnnotateToolbarLayout(rawIDs: slots).rawValue, forKey: PreferencesKeys.annotateToolbarPinnedSlots)
      }
    }
    let inlineTools = reader.stringArray("annotate", "inline_toolbar_pinned_tools")
    let inlineActions = reader.stringArray("annotate", "inline_toolbar_pinned_actions")
    if inlineTools != nil || inlineActions != nil {
      mutations.append {
        let current = defaults.string(forKey: PreferencesKeys.annotateInlineToolbarLayout)
          .flatMap(InlineAnnotateToolbarLayout.init(rawValue:)) ?? .default
        defaults.set(
          InlineAnnotateToolbarLayout(
            rawIDs: inlineTools ?? current.rawIDs,
            actionRawIDs: inlineActions ?? current.actionRawIDs
          ).rawValue,
          forKey: PreferencesKeys.annotateInlineToolbarLayout
        )
      }
    }
    collectEnumString(&reader, "annotate", "inline_toolbar_side", allowed: InlineAreaVerticalSide.allCases.map(\.rawValue), mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateInlineToolbarSide)
    }
    collectBool(&reader, "annotate", "redaction", "detect_credentials", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDetectCredentials)
    }
    collectBool(&reader, "annotate", "redaction", "detect_phone", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDetectPhone)
    }
    collectBool(&reader, "annotate", "redaction", "detect_email", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDetectEmail)
    }
    collectBool(&reader, "annotate", "redaction", "detect_card_and_id", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDetectCardAndID)
    }
    collectBool(&reader, "annotate", "redaction", "detect_person_name", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDetectPersonName)
    }
    collectBool(&reader, "annotate", "redaction", "detect_url_and_ip", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDetectURLAndIP)
    }
    collectEnumString(&reader, "annotate", "redaction", "default_style", allowed: AnnotateRedactionPolicy.supportedStyleRawValues, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateRedactionDefaultStyle)
    }
    if let terms = reader.stringArray("annotate", "redaction", "custom_terms") {
      mutations.append {
        defaults.set(AnnotateRedactionPolicy.formatCustomTerms(terms), forKey: PreferencesKeys.annotateRedactionCustomTerms)
      }
    }
    collectString(&reader, "annotate", "ai", "global_default_provider", mutations: &mutations) {
      defaults.set(AgentProviderSelection(persistedValue: $0).persistedValue, forKey: PreferencesKeys.aiGlobalDefaultProvider)
    }
    collectString(&reader, "annotate", "ai", "provider", mutations: &mutations) {
      // Unknown or malformed values read as automatic, like a removed endpoint.
      defaults.set(AgentProviderSelection(persistedValue: $0).persistedValue, forKey: PreferencesKeys.annotateAgentProvider)
    }
    collectBool(&reader, "annotate", "ai", "asr_align_words", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.asrAlignWordsEnabled)
    }
    collectBool(&reader, "annotate", "ai", "asr_mirror_first", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.asrMirrorFirstEnabled)
    }
    collectBool(&reader, "annotate", "ai", "send_image", mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateAgentSendImage)
    }
    collectDouble(&reader, "annotate", "ai", "cli_timeout", range: AnnotateAgentAISettings.cliTimeoutRange, mutations: &mutations) {
      defaults.set($0, forKey: PreferencesKeys.annotateAgentCLITimeout)
    }
    for kind in AnnotateAgentCLIKind.allCases {
      collectString(&reader, "annotate", "ai", "\(kind.rawValue)_model", mutations: &mutations) {
        let model = $0.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.isEmpty {
          defaults.removeObject(forKey: kind.modelDefaultsKey)
        } else {
          defaults.set(model, forKey: kind.modelDefaultsKey)
        }
      }
      collectString(&reader, "annotate", "ai", "\(kind.rawValue)_effort", mutations: &mutations) {
        let effort = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if effort.isEmpty {
          defaults.removeObject(forKey: kind.effortDefaultsKey)
        } else {
          defaults.set(effort, forKey: kind.effortDefaultsKey)
        }
      }
    }
  }

  /// Imports the custom OCR endpoint list as a whole (replace semantics, like
  /// other list-like settings). API keys never travel in config files, so
  /// `hasAPIKey` is reconciled against the local Keychain at apply time: a key
  /// stored for an id that survives the replace stays valid, and keys of ids
  /// dropped by the replace are deleted.
  private static func collectCustomOCRModels(
    _ reader: inout RockshotConfigurationReader,
    defaults: UserDefaults,
    keychainStore: OCRKeychainStoring,
    mutations: inout [() -> Void]
  ) {
    guard let json = reader.string("capture", "ocr", "custom_models") else { return }
    guard let data = json.data(using: .utf8),
          let decoded = try? JSONDecoder().decode([CustomOCRModel].self, from: data) else {
      reader.error("capture.ocr.custom_models must be a JSON array of custom model objects")
      return
    }
    let hasInvalidEntry = decoded.contains {
      $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || $0.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || $0.modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    guard !hasInvalidEntry else {
      reader.error("capture.ocr.custom_models entries must have non-empty name, baseURL, and modelIdentifier")
      return
    }
    mutations.append {
      let stored = defaults.data(forKey: PreferencesKeys.ocrCustomModels)
        .flatMap { try? JSONDecoder().decode([CustomOCRModel].self, from: $0) } ?? []
      let importedIDs = Set(decoded.map(\.id))
      for dropped in stored where !importedIDs.contains(dropped.id) {
        keychainStore.deleteKey(for: dropped.id)
      }
      let reconciled = decoded.map { model -> CustomOCRModel in
        var copy = model
        copy.hasAPIKey = keychainStore.readKey(for: model.id) != nil
        return copy
      }
      guard let encoded = try? JSONEncoder().encode(reconciled) else { return }
      defaults.set(encoded, forKey: PreferencesKeys.ocrCustomModels)
    }
  }

  private static func collectAfterCapture(
    _ reader: inout RockshotConfigurationReader,
    type: CaptureType,
    mutations: inout [() -> Void]
  ) {
    let mapping: [(String, AfterCaptureAction)] = [
      ("save", .save),
      ("quick_access", .showQuickAccess),
      ("copy_file", .copyFile),
      ("open_annotate", .openAnnotate),
    ]

    for (key, action) in mapping {
      collectBool(&reader, "capture", "after", type.rawValue, key, mutations: &mutations) {
        PreferencesManager.shared.setAction(action, for: type, enabled: $0)
      }
    }
  }

  private static func collectBool(
    _ reader: inout RockshotConfigurationReader,
    _ path: String...,
    mutations: inout [() -> Void],
    apply: @escaping (Bool) -> Void
  ) {
    guard let value = reader.bool(path) else { return }
    mutations.append { apply(value) }
  }

  private static func collectString(
    _ reader: inout RockshotConfigurationReader,
    _ path: String...,
    mutations: inout [() -> Void],
    apply: @escaping (String) -> Void
  ) {
    guard let value = reader.string(path) else { return }
    mutations.append { apply(value) }
  }

  private static func collectEnumString(
    _ reader: inout RockshotConfigurationReader,
    _ path: String...,
    allowed: [String],
    mutations: inout [() -> Void],
    apply: @escaping (String) -> Void
  ) {
    guard let value = reader.string(path) else { return }
    guard allowed.contains(value) else {
      reader.error("\(path.joined(separator: ".")) must be one of: \(allowed.joined(separator: ", "))")
      return
    }
    mutations.append { apply(value) }
  }

  private static func collectInt(
    _ reader: inout RockshotConfigurationReader,
    _ path: String...,
    range: ClosedRange<Int>,
    mutations: inout [() -> Void],
    apply: @escaping (Int) -> Void
  ) {
    guard let value = reader.int(path) else { return }
    guard range.contains(value) else {
      reader.error("\(path.joined(separator: ".")) must be in \(range.lowerBound)...\(range.upperBound)")
      return
    }
    mutations.append { apply(value) }
  }

  private static func collectDouble(
    _ reader: inout RockshotConfigurationReader,
    _ path: String...,
    range: ClosedRange<Double>,
    mutations: inout [() -> Void],
    apply: @escaping (Double) -> Void
  ) {
    guard let value = reader.double(path) else { return }
    guard range.contains(value) else {
      reader.error("\(path.joined(separator: ".")) must be in \(range.lowerBound)...\(range.upperBound)")
      return
    }
    mutations.append { apply(value) }
  }

  private static func appearanceMode(from value: String) -> AppearanceMode? {
    switch value.lowercased() {
    case "system": return .system
    case "light": return .light
    case "dark": return .dark
    default: return AppearanceMode(rawValue: value)
    }
  }

  private static func expandedPath(_ path: String) -> String {
    RockshotConfigurationPaths.expandedUserPath(path)
  }
}
