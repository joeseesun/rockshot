//
//  RockshotConfigurationExporter.swift
//  Rockshot
//
/**
 * [INPUT]: Depends on SimpleTOMLWriter, PreferencesKeys, ImageEncoderSupport, VideoEditorAutoPreparationPreferences, and feature configuration stores.
 * [OUTPUT]: Exports RockshotConfigurationExporter.exportTOML(defaults:) for deterministic config.toml serialization.
 * [POS]: Outbound TOML serializer in Services/Configuration, paired with RockshotConfigurationImporter and RockshotConfigurationDefaultDocument.
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import Foundation
import RockshotMeasureCore
import Sparkle

@MainActor
enum RockshotConfigurationExporter {
  static func exportTOML(defaults: UserDefaults = .standard) -> String {
    var writer = SimpleTOMLWriter()
    writer.root("schema_version", 1)
    writer.root("rockshot_min_version", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.20.0")

    writeGeneral(&writer, defaults: defaults)
    writeMenuBar(&writer)
    writeCapture(&writer, defaults: defaults)
    writeRecording(&writer, defaults: defaults)
    writeQuickAccess(&writer, defaults: defaults)
    writeHistory(&writer, defaults: defaults)
    writeCloud(&writer, defaults: defaults)
    writeAnnotate(&writer, defaults: defaults)
    writeShortcuts(&writer)
    // A default after-capture pipeline the `capture.after.*` keys can't express
    // is written as an automation too (milestone 6); simple ones stay keys only.
    let customDefaults = AutomationStore.shared.systemAutomations.filter(\.isCustomizedSystemDefault)
    RockshotConfigurationAutomationsCodec.write(AutomationStore.shared.automations + customDefaults, to: &writer)

    return writer.output
  }

  private static func writeGeneral(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    writer.section("general")
    writer.value("language", language(defaults: defaults))
    writer.value("appearance", appearance(defaults: defaults))
    writer.value("use_liquid_glass", defaults.object(forKey: PreferencesKeys.useLiquidGlass) as? Bool ?? true)
    writer.value("play_sounds", defaults.object(forKey: PreferencesKeys.playSounds) as? Bool ?? true)
    writer.value("url_scheme_enabled", defaults.object(forKey: PreferencesKeys.urlSchemeEnabled) as? Bool ?? true)
    writer.value("url_scheme_cleanshot_compat", defaults.object(forKey: PreferencesKeys.urlSchemeCleanShotCompatEnabled) as? Bool ?? true)
    writer.value("cli_enabled", defaults.object(forKey: PreferencesKeys.cliEnabled) as? Bool ?? true)
    writer.value("show_menu_bar_icon", defaults.object(forKey: PreferencesKeys.showMenuBarIcon) as? Bool ?? true)
    writer.value("start_at_login", LoginItemManager.isEnabled)
    writer.value("export_location", RockshotConfigurationPaths.collapsingHomePath(SandboxFileAccessManager.shared.exportLocationPath))

    writer.section("updates")
    let updater = UpdaterManager.shared.updater
    writer.value("check_automatically", updater.automaticallyChecksForUpdates)
    writer.value("download_automatically", updater.automaticallyDownloadsUpdates)
    writer.value("channel", UpdaterManager.channel.rawValue)

    writer.section("diagnostics")
    writer.value("enabled", defaults.object(forKey: PreferencesKeys.diagnosticsEnabled) as? Bool ?? true)
    writer.value(
      "retention_days",
      defaults.object(forKey: PreferencesKeys.diagnosticsRetentionDays) as? Int
        ?? LogCleanupScheduler.defaultRetentionDays
    )
  }

  private static func writeMenuBar(_ writer: inout SimpleTOMLWriter) {
    let store = MenuBarCustomizationStore.shared

    writer.section("menu_bar")
    writer.value("icon_style", store.iconStyle.rawValue)
    writer.value("show_item_icons", store.showItemIcons)
    writer.stringArray("item_order", store.itemOrder.map(\.rawValue))
    writer.stringArray("hidden_items", store.hiddenItems.map(\.rawValue).sorted())
  }

  private static func writeCapture(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    writer.section("capture")
    writer.value("hide_desktop_icons", defaults.boolValue(PreferencesKeys.hideDesktopIcons, default: false))
    writer.value("hide_desktop_widgets", defaults.boolValue(PreferencesKeys.hideDesktopWidgets, default: false))

    writer.section("capture.naming")
    writer.value("screenshot_template", CaptureOutputNaming.resolvedTemplate(for: .screenshot, defaults: defaults))
    writer.value("recording_template", CaptureOutputNaming.resolvedTemplate(for: .recording, defaults: defaults))

    writer.section("capture.screenshot")
    writer.value("format", defaults.string(forKey: PreferencesKeys.screenshotFormat) ?? ImageFormatOption.png.rawValue)
    writer.value("lossy_quality", Double(ImageEncoderSupport.configuredLossyQuality(defaults: defaults)))
    writer.value("area_selection_style", AreaSelectionStyleOption.current(defaults: defaults).rawValue)
    writer.value("clipboard_content", ClipboardImageContentOption.current(defaults: defaults).rawValue)
    writer.value("include_rockshot", defaults.boolValue(PreferencesKeys.screenshotIncludeOwnApp, default: false))
    writer.value("show_cursor", defaults.boolValue(PreferencesKeys.screenshotShowCursor, default: false))
    writer.value("freeze_area", defaults.boolValue(PreferencesKeys.screenshotFreezeArea, default: true))
    writer.value("delayed_capture_seconds", CaptureDelayOption.current(defaults: defaults).seconds)
    writer.value("show_selection_area_overlay", defaults.boolValue(PreferencesKeys.screenshotShowSelectionAreaOverlay, default: true))
    writer.value("reverse_magnifier_zoom_direction", defaults.boolValue(PreferencesKeys.screenshotReverseMagnifierZoomDirection, default: false))
    writer.value("show_magnifier_by_default", defaults.boolValue(PreferencesKeys.screenshotShowMagnifierByDefault, default: true))
    writer.value("show_magnifier_color_panel", defaults.boolValue(PreferencesKeys.screenshotShowMagnifierColorPanel, default: true))
    writer.value("magnifier_size", MagnifierSizeOption.current(defaults: defaults).rawValue)
    writer.value("show_shortcut_tips", defaults.boolValue(PreferencesKeys.screenshotShowShortcutTips, default: true))
    writer.value("include_window_shadow", defaults.boolValue(PreferencesKeys.captureIncludeWindowShadow, default: WindowShadowPreference.defaultIncludeShadow))

    writer.section("capture.scrolling")
    writer.value("show_hints", defaults.boolValue(PreferencesKeys.scrollingCaptureShowHints, default: true))

    writer.section("capture.ocr")
    writer.value("after_action", OCRAfterAction.current(defaults: defaults).rawValue)
    writer.value("window_auto_copy", OCRAfterAction.windowAutoCopy(defaults: defaults))
    writer.value("success_notification", defaults.boolValue(PreferencesKeys.ocrSuccessNotificationEnabled, default: true))
    writer.value("prefer_accessibility_text", defaults.boolValue(PreferencesKeys.ocrPreferAccessibilityText, default: true))
    writer.value("entity_prompt_enabled", defaults.boolValue(PreferencesKeys.ocrLinkDetectionEnabled, default: true))
    writer.value("entity_links", defaults.boolValue(PreferencesKeys.ocrEntityLinksEnabled, default: true))
    writer.value("entity_qr_codes", defaults.boolValue(PreferencesKeys.ocrEntityQRCodesEnabled, default: true))
    writer.value("entity_emails", defaults.boolValue(PreferencesKeys.ocrEntityEmailsEnabled, default: true))
    writer.value("entity_phones", defaults.boolValue(PreferencesKeys.ocrEntityPhonesEnabled, default: true))
    writer.value("selected_model", defaults.string(forKey: PreferencesKeys.ocrSelectedModel) ?? OCRModelSelection.builtIn.persistedValue)
    writer.value("custom_models", customModelsJSON(defaults: defaults))

    writer.section("capture.translate")
    let translateResolver = TranslationEngineResolver(defaults: defaults)
    writer.value("primary_language", TranslationLanguage.storedPrimaryRaw(defaults: defaults))
    writer.value("secondary_language", TranslationLanguage.storedSecondaryRaw(defaults: defaults))
    writer.value("target_language", defaults.string(forKey: PreferencesKeys.translateTargetLanguage) ?? "")
    writer.value("selected_engine", translateResolver.storedSelection().persistedValue)
    writer.stringArray("enabled_engines", translateResolver.enabledSelections().map(\.persistedValue))
    writer.value("presentation", TranslateCapturePresentation.current(defaults: defaults).rawValue)

    writer.section("capture.object_cutout")
    writer.value("auto_crop", defaults.boolValue(PreferencesKeys.backgroundCutoutAutoCropEnabled, default: true))

    writeAfterCapture(&writer, type: .screenshot)
    writeAfterCapture(&writer, type: .recording)
  }

  private static func writeRecording(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    writer.section("recording")
    writer.value("format", RecordingToolbarPreferences.selectedFormat(defaults: defaults).rawValue)
    writer.value("quality", RecordingToolbarPreferences.selectedQuality(defaults: defaults).rawValue)
    writer.value("gif_quality", RecordingToolbarPreferences.selectedGIFQuality(defaults: defaults).rawValue)
    writer.value("max_resolution", RecordingToolbarPreferences.selectedMaxResolution(defaults: defaults).rawValue)
    writer.value("fps", defaults.integerValue(PreferencesKeys.recordingFPS, default: 30))
    writer.value("output_mode", RecordingToolbarPreferences.outputMode(defaults: defaults).rawValue)
    writer.value("capture_system_audio", RecordingToolbarPreferences.captureAudio(defaults: defaults))
    writer.value("capture_microphone", RecordingToolbarPreferences.captureMicrophone(defaults: defaults))
    writer.value("microphone_device_id", RecordingToolbarPreferences.microphoneDeviceID(defaults: defaults))
    writer.value("remember_last_area", defaults.boolValue(PreferencesKeys.recordingRememberLastArea, default: true))
    writer.value("include_rockshot", defaults.boolValue(PreferencesKeys.recordingIncludeOwnApp, default: false))
    writer.value("show_cursor", RecordingToolbarPreferences.showCursor(defaults: defaults))
    writer.value("studio_mode", RecordingToolbarPreferences.studioRecording(defaults: defaults))
    writer.value("studio_after_capture", defaults.string(forKey: PreferencesKeys.recordingStudioAfterCapture) ?? "open_editor")
    writer.value("dim_non_selected_area", RecordingToolbarPreferences.dimNonSelectedArea(defaults: defaults))
    writer.value("highlight_clicks", RecordingToolbarPreferences.highlightClicks(defaults: defaults))
    writer.value("show_keystrokes", RecordingToolbarPreferences.showKeystrokes(defaults: defaults))
    writer.value(
      "video_editor_zoom_transition_duration",
      defaults.doubleValue(PreferencesKeys.videoEditorZoomTransitionDuration, default: ZoomCalculator.defaultTransitionDuration)
    )
    writer.value("video_editor_auto_zoom", VideoEditorAutoPreparationPreferences.isAutoZoomEnabled(defaults: defaults))
    writer.value("video_editor_auto_zoom_style", VideoEditorAutoPreparationPreferences.autoZoomStyle(defaults: defaults).rawValue)
    writer.value("video_editor_default_zoom_level", Double(VideoEditorAutoPreparationPreferences.defaultZoomLevel(defaults: defaults)))
    writer.value("video_editor_default_follow_speed", VideoEditorAutoPreparationPreferences.defaultFollowSpeed(defaults: defaults))
    writer.value("video_editor_default_focus_margin", Double(VideoEditorAutoPreparationPreferences.defaultFocusMargin(defaults: defaults)))
    writer.value("video_editor_auto_captions", VideoEditorAutoPreparationPreferences.isAutoCaptionsEnabled(defaults: defaults))
    writer.value(
      "video_editor_caption_recognizer",
      CaptionRecognizerSelection(persistedValue: defaults.string(forKey: PreferencesKeys.videoEditorCaptionRecognizer)).persistedValue
    )
    writer.value("video_editor_caption_language", defaults.string(forKey: PreferencesKeys.videoEditorCaptionLanguage) ?? "")

    writer.section("recording.mouse_highlight")
    let color = storedMouseColor(defaults: defaults)
    writer.value("size", defaults.doubleValue(PreferencesKeys.mouseHighlightSize, default: 50))
    writer.value("animation_duration", defaults.doubleValue(PreferencesKeys.mouseHighlightAnimationDuration, default: 0.7))
    writer.value("color", RockshotConfigurationColor.hexString(from: color))
    writer.value("opacity", defaults.doubleValue(PreferencesKeys.mouseHighlightOpacity, default: 0.5))
    writer.value("ripple_count", defaults.integerValue(PreferencesKeys.mouseHighlightRippleCount, default: 3))

    writer.section("recording.keystrokes")
    writer.value("font_size", defaults.doubleValue(PreferencesKeys.keystrokeFontSize, default: 16))
    writer.value("position", defaults.string(forKey: PreferencesKeys.keystrokePosition) ?? KeystrokeOverlayPosition.bottomCenter.rawValue)
    writer.value("display_duration", defaults.doubleValue(PreferencesKeys.keystrokeDisplayDuration, default: 1.5))

    writer.section("recording.annotation_shortcuts")
    writer.value(
      "modifier",
      defaults.string(forKey: PreferencesKeys.annotationShortcutModifier)
        ?? AnnotationShortcutModifier.shift.rawValue
    )
    writer.value("hold_duration", defaults.doubleValue(PreferencesKeys.annotationShortcutHoldDuration, default: 0.3))

    writer.section("recording.replay")
    let replayConfig = InstantReplayConfiguration.load(from: defaults)
    writer.value("enabled", replayConfig.enabled)
    writer.value("duration_seconds", replayConfig.duration.rawValue)
    writer.value("quality", replayConfig.quality.rawValue)
    writer.value("clear_on_excluded_app", replayConfig.clearOnExcludedApp)
    writer.value("pause_on_battery", replayConfig.pauseOnBattery)
  }

  private static func writeQuickAccess(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    let manager = QuickAccessManager.shared
    let actionStore = QuickAccessActionConfigurationStore.shared

    writer.section("quick_access")
    writer.value("enabled", manager.isEnabled)
    writer.value("play_sounds", defaults.boolValue(PreferencesKeys.quickAccessPlaySounds, default: true))
    writer.value("open_in_finder_after_save", defaults.boolValue(PreferencesKeys.quickAccessOpenInFinderAfterSave, default: true))
    writer.value("position", manager.position.rawValue)
    writer.value("auto_dismiss", manager.autoDismissEnabled)
    writer.value("auto_dismiss_delay", manager.autoDismissDelay)
    writer.value("pause_countdown_on_hover", manager.pauseCountdownOnHover)
    writer.value("overlay_scale", manager.overlayScale)
    writer.value("drag_drop", manager.dragDropEnabled)
    writer.value("two_finger_swipe_to_dismiss", manager.twoFingerSwipeToDismissEnabled)
    writer.value("swipe_toward_edge_collapses", manager.swipeTowardEdgeCollapses)
    writer.value("swipe_sensitivity", manager.swipeSensitivity)
    writer.value("trackpad_swipe_mode", QuickAccessTrackpadSwipeModeStore.shared.mode.rawValue)
    writer.value("pin_zoom_mode", QuickAccessPinZoomModeStore.shared.mode.rawValue)
    writer.value("pin_live_text", defaults.boolValue(PreferencesKeys.quickAccessPinLiveTextEnabled, default: true))
    writer.value("swipe_left_action", QuickAccessSwipeActionStore.shared.swipeLeftAction?.rawValue ?? "none")
    writer.value("swipe_right_action", QuickAccessSwipeActionStore.shared.swipeRightAction?.rawValue ?? "none")
    writer.value("hide_card_when_window_open", manager.hideCardWhenWindowOpen)
    writer.value("animation_style", manager.animationStyle.rawValue)
    writer.stringArray("actions_order", actionStore.actionOrder.map(\.rawValue))
    writer.stringArray("enabled_actions", actionStore.enabledActions.map(\.rawValue).sorted())

    writer.section("quick_access.slots")
    for slot in QuickAccessActionSlot.allCases {
      writer.value(slot.configKey, actionStore.slotAssignments[slot]?.rawValue ?? "")
    }
  }

  private static func writeHistory(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    let manager = HistoryFloatingManager.shared
    writer.section("history")
    writer.value("enabled", defaults.boolValue(PreferencesKeys.historyEnabled, default: true))
    writer.value("retention_days", defaults.integerValue(PreferencesKeys.historyRetentionDays, default: 30))
    writer.value("max_count", defaults.integerValue(PreferencesKeys.historyMaxCount, default: 500))
    writer.value("background_style", HistoryBackgroundStyle.currentStoredStyle(userDefaults: defaults).rawValue)
    writer.value("open_on_launch", defaults.boolValue(PreferencesKeys.historyOpenOnLaunch, default: false))

    writer.section("history.floating")
    writer.value("enabled", manager.isEnabled)
    writer.value("position", manager.position.rawValue)
    writer.value("default_filter", manager.defaultFilter?.rawValue ?? "all")
    writer.value("max_displayed_items", manager.maxDisplayedItems)
    writer.value("scale", manager.panelScale)
    writer.value("auto_clear_days", manager.autoClearDays)
  }

  private static func writeCloud(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    writer.section("cloud")
    let providerRaw = defaults.string(forKey: PreferencesKeys.cloudProviderType) ?? CloudProviderType.awsS3.rawValue
    writer.value("provider", providerRaw)

    if providerRaw == CloudProviderType.googleDrive.rawValue {
      writer.value("folder_name", defaults.string(forKey: PreferencesKeys.cloudBucket) ?? "Rockshot")
    } else if providerRaw == CloudProviderType.customHTTP.rawValue {
      // The uploader definitions stay on this Mac (Settings → Cloud); only the choice syncs.
      writer.value("custom_uploader", defaults.string(forKey: PreferencesKeys.cloudCustomUploaderID) ?? "")
    } else if providerRaw == CloudProviderType.imgbb.rawValue {
      // The imgbb API key stays in the Keychain; only the expiration is portable.
      writer.value("expire_time", defaults.string(forKey: PreferencesKeys.cloudExpireTime) ?? CloudExpireTime.day7.rawValue)
    } else {
      writer.value("bucket", defaults.string(forKey: PreferencesKeys.cloudBucket) ?? "")
      writer.value("region", defaults.string(forKey: PreferencesKeys.cloudRegion) ?? "us-east-1")
      writer.value("endpoint", defaults.string(forKey: PreferencesKeys.cloudEndpoint) ?? "")
      writer.value("custom_domain", defaults.string(forKey: PreferencesKeys.cloudCustomDomain) ?? "")
      writer.value("expire_time", defaults.string(forKey: PreferencesKeys.cloudExpireTime) ?? CloudExpireTime.day7.rawValue)
      writer.value("share_link_style", CloudShareLinkStyle.stored(userDefaults: defaults).rawValue)
    }
    writer.value("uploads_window_position", CloudUploadFloatingPosition.stored(userDefaults: defaults).rawValue)
  }

  private static func writeAnnotate(_ writer: inout SimpleTOMLWriter, defaults: UserDefaults) {
    writer.section("annotate")
    writer.value("clipboard_image_open_behavior", AnnotateClipboardImageBehavior.stored(userDefaults: defaults).rawValue)
    writer.value("default_tool", AnnotateToolPreference.defaultTool(userDefaults: defaults).rawValue)
    writer.value("remember_last_tool", AnnotateToolPreference.remembersLastTool(userDefaults: defaults))
    writer.value("show_ai_button", defaults.boolValue(PreferencesKeys.annotateShowsAIDock, default: false))
    writer.value("show_mode_switcher", defaults.boolValue(PreferencesKeys.annotateShowsModeSwitcher, default: false))
    writer.value("show_sidebar_on_open", defaults.boolValue(PreferencesKeys.annotateShowsSidebarOnOpen, default: true))
    writer.value("close_after_inline_copy", defaults.boolValue(PreferencesKeys.annotateCloseAfterInlineCopy, default: true))
    writer.value("close_after_drag", defaults.boolValue(PreferencesKeys.annotateCloseAfterDrag, default: true))
    writer.value("bring_forward_after_drag", defaults.boolValue(PreferencesKeys.annotateBringForwardAfterDrag, default: false))
    writer.value("quick_properties_sync", AnnotateQuickPropertiesSyncPreference.isEnabled(userDefaults: defaults))
    writer.value("combine_save_as_edit", CombineSaveAsEditPreference.isEnabled(userDefaults: defaults))
    writer.value("auto_expand_canvas", defaults.boolValue(PreferencesKeys.annotateAutoExpandCanvasEnabled, default: true))
    writer.value("crop_snap_to_edges", defaults.boolValue(PreferencesKeys.annotateCropSnapToEdgesEnabled, default: true))
    writer.value(
      "highlighter_text_snapping",
      defaults.boolValue(PreferencesKeys.annotateHighlighterTextSnappingEnabled, default: true)
    )
    writer.value(
      "scroll_wheel_adjust_enabled",
      AnnotateScrollWheelAdjustPreference.isEnabled(userDefaults: defaults)
    )
    writer.value(
      "measure_unit",
      defaults.string(forKey: PreferencesKeys.annotateMeasureUnit).flatMap(MeasureUnit.init(rawValue:))?.rawValue
        ?? MeasureUnit.points.rawValue
    )
    writer.value(
      "measure_axis",
      defaults.string(forKey: PreferencesKeys.annotateMeasureAxis).flatMap(MeasureAxis.init(rawValue:))?.rawValue
        ?? MeasureAxis.both.rawValue
    )
    writer.stringArray(
      "toolbar_pinned_slots",
      defaults.string(forKey: PreferencesKeys.annotateToolbarPinnedSlots)
        .flatMap(AnnotateToolbarLayout.init(rawValue:))?.rawIDs ?? AnnotateToolbarLayout.default.rawIDs
    )
    let inlineLayout = defaults.string(forKey: PreferencesKeys.annotateInlineToolbarLayout)
      .flatMap(InlineAnnotateToolbarLayout.init(rawValue:)) ?? .default
    writer.stringArray("inline_toolbar_pinned_tools", inlineLayout.rawIDs)
    writer.stringArray("inline_toolbar_pinned_actions", inlineLayout.actionRawIDs)
    writer.value(
      "inline_toolbar_side",
      defaults.string(forKey: PreferencesKeys.annotateInlineToolbarSide)
        .flatMap(InlineAreaVerticalSide.init(rawValue:))?.rawValue ?? InlineAreaVerticalSide.below.rawValue
    )

    writer.section("annotate.redaction")
    let redactionPolicy = AnnotateRedactionPolicy.load(from: defaults)
    writer.value("detect_credentials", redactionPolicy.detectCredentials)
    writer.value("detect_phone", redactionPolicy.detectPhone)
    writer.value("detect_email", redactionPolicy.detectEmail)
    writer.value("detect_card_and_id", redactionPolicy.detectCardAndID)
    writer.value("detect_person_name", redactionPolicy.detectPersonName)
    writer.value("detect_url_and_ip", redactionPolicy.detectURLAndIP)
    writer.value("default_style", redactionPolicy.defaultStyleRawValue)
    writer.stringArray("custom_terms", redactionPolicy.normalizedCustomTerms)

    writer.section("annotate.ai")
    writer.value("global_default_provider", AgentProviderSelection(
      persistedValue: defaults.string(forKey: PreferencesKeys.aiGlobalDefaultProvider)
    ).persistedValue)
    writer.value("provider", AgentProviderSelection(
      persistedValue: defaults.string(forKey: PreferencesKeys.annotateAgentProvider)
    ).persistedValue)
    writer.value("asr_align_words", defaults.boolValue(PreferencesKeys.asrAlignWordsEnabled, default: true))
    writer.value("asr_mirror_first", defaults.boolValue(PreferencesKeys.asrMirrorFirstEnabled, default: true))
    writer.value("send_image", defaults.boolValue(PreferencesKeys.annotateAgentSendImage, default: true))
    writer.value("cli_timeout", AnnotateAgentAISettings.cliTimeout(defaults: defaults))
    for kind in AnnotateAgentCLIKind.allCases {
      writer.value("\(kind.rawValue)_model", defaults.string(forKey: kind.modelDefaultsKey) ?? "")
      writer.value("\(kind.rawValue)_effort", defaults.string(forKey: kind.effortDefaultsKey) ?? "")
    }
  }

  private static func language(defaults: UserDefaults) -> String {
    guard
      let languages = defaults.array(forKey: "AppleLanguages") as? [String],
      let first = languages.first,
      let normalized = AppLanguageManager.normalizedLanguageIdentifier(from: first)
    else {
      return "system"
    }
    return normalized
  }

  private static func appearance(defaults: UserDefaults) -> String {
    switch defaults.string(forKey: PreferencesKeys.appearanceMode) {
    case AppearanceMode.light.rawValue: return "light"
    case AppearanceMode.dark.rawValue: return "dark"
    default: return "system"
    }
  }

  private static func writeAfterCapture(_ writer: inout SimpleTOMLWriter, type: CaptureType) {
    writer.section("capture.after.\(type.rawValue)")
    let manager = PreferencesManager.shared
    writer.value("save", manager.isActionEnabled(.save, for: type))
    writer.value("quick_access", manager.isActionEnabled(.showQuickAccess, for: type))
    writer.value("copy_file", manager.isActionEnabled(.copyFile, for: type))
    writer.value("open_annotate", manager.isActionEnabled(.openAnnotate, for: type))
  }

  /// Deterministic JSON of the stored custom OCR endpoints for TOML export.
  /// API keys are never exported — they never leave the Keychain.
  private static func customModelsJSON(defaults: UserDefaults) -> String {
    guard let data = defaults.data(forKey: PreferencesKeys.ocrCustomModels),
          let models = try? JSONDecoder().decode([CustomOCRModel].self, from: data) else {
      return "[]"
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let encoded = try? encoder.encode(models),
          let json = String(data: encoded, encoding: .utf8) else {
      return "[]"
    }
    return json
  }

  private static func storedMouseColor(defaults: UserDefaults) -> NSColor {
    guard let data = defaults.data(forKey: PreferencesKeys.mouseHighlightColor),
          let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data) else {
      return MouseHighlightConfiguration.defaultHighlightColor
    }
    return color
  }
}

private extension UserDefaults {
  func boolValue(_ key: String, default defaultValue: Bool) -> Bool {
    object(forKey: key) as? Bool ?? defaultValue
  }

  func integerValue(_ key: String, default defaultValue: Int) -> Int {
    object(forKey: key) as? Int ?? defaultValue
  }

  func doubleValue(_ key: String, default defaultValue: Double) -> Double {
    object(forKey: key) as? Double ?? defaultValue
  }
}
