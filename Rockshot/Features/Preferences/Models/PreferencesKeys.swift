//
//  PreferencesKeys.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation
 * [OUTPUT]: provides PreferencesKeys (centralized UserDefaults key constants across all app modules)
 * [POS]: single source of truth for UserDefaults key names in Features/Preferences/Models
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

/// Centralized keys for UserDefaults storage
enum PreferencesKeys {
  // Onboarding
  static let onboardingCompleted = "onboardingCompleted"
  static let onboardingActiveStep = "onboarding.activeStep"
  static let sponsorPromptSeen = "sponsorPromptSeen"
  static let splashSkipped = "splashSkipped"
  static let splashSkipOnceAfterOnboardingRelaunch = "splash.skipOnceAfterOnboardingRelaunch"
  static let legacyLicenseCleanupCompleted = "legacyLicenseCleanupCompleted"
  static let sandboxOffMigrationCompleted = "migration.sandboxOff.completed"

  // General
  static let playSounds = "playSounds"
  /// 截图快门声，ScreenshotSound 的 rawValue。
  static let screenshotSound = "screenshot.sound"
  static let urlSchemeEnabled = "urlSchemeEnabled"
  /// `rockshot` command line access (the CLI socket server). No dot in the key:
  /// CLIServer observes it with KVO, which treats dots as key paths.
  static let cliEnabled = "cliEnabled"
  /// JSON `[CLIApprovedCaller]`; machine-specific, never exported to config.toml.
  static let cliApprovedCallers = "cliApprovedCallers"
  static let showMenuBarIcon = "showMenuBarIcon"
  static let exportLocation = "exportLocation"
  static let exportLocationBookmark = "exportLocation.bookmark"
  static let configurationFileBookmark = "configuration.fileBookmark"
  static let configurationDirectoryBookmark = "configuration.directoryBookmark"
  static let configurationLastAppliedSignature = "configuration.lastAppliedSignature"
  static let configurationAccessOnboardingPrompted = "configuration.accessOnboardingPrompted"
  static let hideDesktopIcons = "hideDesktopIcons"
  static let hideDesktopWidgets = "hideDesktopWidgets"
  static let wallpaperDirectoryBookmark = "wallpaper.directoryBookmark"
  static let customWallpaperBookmarks = "wallpaper.customBookmarks"

  // Menu Bar
  static let menuBarItemOrder = "menuBar.itemOrder"
  static let menuBarHiddenItems = "menuBar.hiddenItems"
  static let menuBarIconStyle = "menuBar.iconStyle"
  static let menuBarShowItemIcons = "menuBar.showItemIcons"

  /// Appearance
  static let appearanceMode = "appearanceMode"
  static let useLiquidGlass = "appearance.useLiquidGlass"
  static let appIconStyle = "appearance.appIconStyle"
  static let appIconSyncMenuBar = "appearance.appIconSyncMenuBar"
  static let appIconProgressSnapshot = "appearance.appIconProgressSnapshot.v1"

  /// Updates
  static let updateChannel = "updates.channel"

  // Shortcuts
  static let shortcutsEnabled = "shortcutsEnabled"
  static let fullscreenShortcut = "fullscreenShortcut"
  static let areaShortcut = "areaShortcut"
  static let areaApplicationCaptureShortcut = "shortcuts.area.applicationCapture"
  static let recordingApplicationCaptureShortcut = "shortcuts.recording.applicationCapture"
  static let smartElementShortcut = "smartElementShortcut"
  static let shortcutListShortcut = "shortcutListShortcut"
  static let disabledGlobalShortcuts = "shortcuts.disabledGlobalActions"
  static let clearedGlobalShortcuts = "shortcuts.clearedGlobalActions"
  static let shortcutsOccamMigrationV1 = "shortcuts.occamMigrationV1"
  static let shortcutsTranslatePromotedV1 = "shortcuts.translatePromotedV1"
  static let shortcutsTranslateClaimedCmdShift1V1 = "shortcuts.translateClaimedCmdShift1V1"
  static let recommendedDefaultsProfileVersion = "defaults.recommendedProfileVersion"
  static let disabledAnnotateActionShortcuts = "shortcuts.disabledAnnotateActionShortcuts"
  static let disabledAnnotateToolShortcuts = "shortcuts.disabledAnnotateToolShortcuts"
  static let disabledVideoEditorActionShortcuts = "shortcuts.disabledVideoEditorActionShortcuts"

  // Screenshot
  static let screenshotFormat = "screenshot.format"
  nonisolated static let screenshotLossyQuality = "screenshot.lossyQuality"
  /// Area capture workflow style (`AreaSelectionStyleOption` rawValue: floating capsule toolbar vs instant capture).
  nonisolated static let screenshotAreaSelectionStyle = "screenshot.areaSelectionStyle"
  /// `ClipboardImageContentOption` raw value: image copies with or without a file reference.
  static let clipboardImageContent = "clipboard.imageContent"
  static let screenshotFileNameTemplate = "screenshot.fileNameTemplate"
  static let screenshotIncludeOwnApp = "screenshot.includeOwnApp"
  static let screenshotShowCursor = "screenshot.showCursor"
  static let captureIncludeWindowShadow = "capture.includeWindowShadow"
  static let screenshotFreezeArea = "screenshot.freezeArea"
  static let screenshotDelayedCaptureSeconds = "screenshot.delayedCaptureSeconds"
  static let screenshotLivePassthrough = "screenshot.livePassthrough"
  /// Off by default. The session event tap sometimes never receives real mouse-down
  /// events (macOS 27, third-party HID taps such as input methods), so the user cannot drag
  /// a selection. Window-event input always works; turning this on trades that for freezing
  /// hover UI under the selection.
  static let screenshotLivePassthroughDefault = false
  static let screenshotShowSelectionAreaOverlay = "screenshot.showSelectionAreaOverlay"
  static let screenshotReverseMagnifierZoomDirection = "screenshot.reverseMagnifierZoomDirection"
  static let screenshotAutoDetectWindowUnderCursor = "screenshot.autoDetectWindowUnderCursor"
  static let screenshotAutoDetectElementUnderCursor = "screenshot.autoDetectElementUnderCursor"
  static let screenshotShowMagnifierByDefault = "screenshot.showMagnifierByDefault"
  static let screenshotShowMagnifierColorPanel = "screenshot.showMagnifierColorPanel"
  static let screenshotMagnifierSize = "screenshot.magnifierSize"
  static let screenshotShowShortcutTips = "screenshot.showShortcutTips"
  /// Pick Color loupe zoom and size, remembered from the last session (indexes into
  /// `ColorPickerLoupe.cellSizes` / `.diameters`).
  static let colorPickerLoupeCellSizeIndex = "colorPicker.loupeCellSizeIndex"
  static let colorPickerLoupeDiameterIndex = "colorPicker.loupeDiameterIndex"
  /// `ColorPickerFormat` raw value copied when a color is picked (default HEX).
  static let colorPickerCopyFormat = "colorPicker.copyFormat"
  /// Recently picked colors, newest first, as hex strings.
  static let colorPickerRecentColors = "colorPicker.recentColors"
  /// Screen Ruler unit (`ScreenRulerUnit` raw value, default points).
  static let screenRulerUnit = "screenRuler.unit"
  /// Screen Ruler edge tolerance: smallest per-channel step (0–64) treated as an edge on
  /// noise-free UI (default 3); noisy backgrounds raise the threshold automatically.
  static let screenRulerEdgeTolerance = "screenRuler.edgeTolerance"
  static let screenshotLastAreaRect = "screenshot.lastAreaRect"
  static let scrollingCaptureShowHints = "scrollingCapture.showHints"
  static let backgroundCutoutAutoCropEnabled = "backgroundCutout.autoCropEnabled"
  static let annotateCanvasPresets = "annotate.canvasPresets.v1"
  static let annotateDefaultCanvasPresetId = "annotate.defaultCanvasPresetId.v1"
  /// Last backdrop the user picked in the editor, with the screenshot size it was tuned on
  /// (`AnnotateBeautifyStyle`). Read by Quick Access Beautify and the editor's first backdrop.
  static let annotateLastBackdrop = "annotate.lastBackdrop.v1"
  /// Last solid backdrop color explicitly chosen by the user (`RGBAColor` JSON).
  nonisolated static let annotateLastSolidColor = "annotate.lastSolidColor.v1"
  /// Last manual inset fill color explicitly chosen by the user (`RGBAColor` JSON).
  nonisolated static let annotateLastInsetColor = "annotate.lastInsetColor.v1"
  /// Default preset menu set to "Recent backdrop": bake the last backdrop into every screenshot.
  /// Exclusive with `annotateDefaultCanvasPresetId`.
  static let annotateAutoApplyRecentBackdrop = "annotate.autoApplyRecentBackdrop"
  static let annotateClipboardImageOpenBehavior = "annotate.clipboardImageOpenBehavior"
  static let annotateDefaultTool = "annotate.defaultTool"
  static let annotateRememberLastTool = "annotate.rememberLastTool"
  /// Show the AI orb at the bottom of the canvas. Default off: an entry earns its place only when used.
  static let annotateShowsAIDock = "annotate.showsAIDock"
  /// Show the Annotate / 3D / Preview switcher in the bottom bar. Default off for the same reason.
  static let annotateShowsModeSwitcher = "annotate.showsModeSwitcher"
  /// Open the left sidebar (background, mockup, combine) when the editor window opens. Default on.
  static let annotateShowsSidebarOnOpen = "annotate.showsSidebarOnOpen"
  static let annotateLastUsedTool = "annotate.lastUsedTool"
  /// Mosaic style used last (`BlurType` raw value, default pixelated).
  static let annotateLastBlurType = "annotate.lastBlurType"
  /// Vertical dock edge for the floating quick-properties inspector (`top` / `bottom`).
  static let annotateInspectorPlacement = "annotate.inspectorPlacement"
  /// Slots pinned to the annotate toolbar, in order (`AnnotateToolbarLayout.rawValue`). Absent = default.
  nonisolated static let annotateToolbarPinnedSlots = "annotate.toolbar.pinnedSlots.v1"
  /// Drawable tools pinned to the Capture Markup toolbar, in order (`InlineAnnotateToolbarLayout.rawValue`). Absent = default.
  nonisolated static let annotateInlineToolbarLayout = "annotate.inlineToolbarLayout.v1"
  /// Preferred side of the selection for the Capture Markup toolbar (`InlineAreaVerticalSide`).
  nonisolated static let annotateInlineToolbarSide = "annotate.inlineToolbarSide"
  /// Automatically exit Capture Markup after copying the rendered image to clipboard. Default on.
  nonisolated static let annotateCloseAfterInlineCopy = "annotate.closeAfterInlineCopy"
  static let annotateCloseAfterDrag = "annotate.closeAfterDrag"
  static let annotateBringForwardAfterDrag = "annotate.bringForwardAfterDrag"
  static let annotatePrimaryColor = "annotate.primaryColor.v1"
  static let annotateParameterDefaults = "annotate.parameterDefaults.v1"
  /// Annotate AI prompt provider: "automatic", "apple", "endpoint:<uuid>" or "cli:<kind>".
  static let annotateAgentProvider = "annotateAgent.provider"
  /// Provider ids ("endpoint:<uuid>@<origin>", "cli:<kind>") the user allowed to receive screenshots.
  static let annotateAgentConsentedProviders = "annotateAgent.consentedProviders"
  /// Send the screenshot image to endpoints and agent CLIs (scene text always goes). Default on.
  static let annotateAgentSendImage = "annotateAgent.sendImage"
  /// Seconds before an agent CLI run is stopped (default 180).
  static let annotateAgentCLITimeout = "annotateAgent.cliTimeout"
  static let annotateToolParameterDefaults = "annotate.toolParameterDefaults.v1"
  static let annotateQuickPropertiesSyncEnabled = "annotate.quickPropertiesSyncEnabled"
  static let annotateCropSnapToEdgesEnabled = "annotate.cropSnapToEdgesEnabled"
  static let annotateAutoExpandCanvasEnabled = "annotate.autoExpandCanvasEnabled"
  static let annotateHighlighterTextSnappingEnabled = "annotate.highlighterTextSnappingEnabled"
  nonisolated static let annotateScrollWheelAdjustEnabled = "annotate.scrollWheelAdjustEnabled"
  /// Annotate Measure tool unit (`MeasureUnit` raw value, default points). Edge tolerance is
  /// shared with Screen Ruler (`screenRulerEdgeTolerance`).
  static let annotateMeasureUnit = "annotate.measureUnit"
  /// Annotate Measure tool axis for click spans (`MeasureAxis` raw value, default both).
  static let annotateMeasureAxis = "annotate.measureAxis"
  /// Annotate Magnifier tool style for new loupes (JSON `MagnifierStyle`: zoom, shape,
  /// connector, shadow).
  static let annotateMagnifierStyle = "annotate.magnifierStyle"
  static let annotateCombineSaveAsEdit = "annotate.combineSaveAsEdit"
  static let annotateCustomColors = "annotate.customColors.v1"
  static let annotateFavoriteColors = "annotate.favoriteColors.v1"
  static let ocrSuccessNotificationEnabled = "ocr.successNotificationEnabled"
  static let ocrLinkDetectionEnabled = "ocr.linkDetectionEnabled"
  static let ocrSelectedModel = "ocr.selectedModel"
  static let ocrCustomModels = "ocr.customModels"
  /// Post-OCR delivery mode (`"copy"` or `"window"`, default `"copy"`).
  nonisolated static let ocrAfterAction = "ocr.afterAction"
  /// When `ocrAfterAction == "window"`, whether to also auto-copy recognized text on arrival (default `false`).
  nonisolated static let ocrWindowAutoCopy = "ocr.windowAutoCopy"
  /// Snip to Translate primary language (`"system"` or BCP-47 identifier).
  nonisolated static let translatePrimaryLanguage = "translate.primaryLanguage"
  /// Snip to Translate secondary language (BCP-47 identifier, default `"en"`).
  nonisolated static let translateSecondaryLanguage = "translate.secondaryLanguage"
  /// Snip to Translate target language (BCP-47). Empty/unset = auto bidirectional (`primary ⇄ secondary`).
  nonisolated static let translateTargetLanguage = "translate.targetLanguage"
  /// Snip to Translate primary engine: `free:google` (default), `free:bilibili`, `builtin`, `global`, `custom:<uuid>` or `cli:<kind>`.
  nonisolated static let translateSelectedEngine = "translate.selectedEngine"
  /// Parallel active engines for Bob-style multi-service comparison (`[String]` of persisted engine values).
  nonisolated static let translateEnabledEngines = "translate.enabledEngines"
  /// One-time migration marker moving untouched legacy `builtin` default to zero-config `free:google`.
  nonisolated static let translateMigratedDefaultToFreeGoogleV1 = "translate.migratedDefaultToFreeGoogle.v1"
  /// Remembers whether the collapsible Original Text editor on the floating translation card is expanded.
  nonisolated static let translateCardShowsOriginal = "translate.card.showsOriginal"
  /// Default presentation for Snip Translate (`textCard` or `inPlaceImage`; Option flips once at mouse-up).
  nonisolated static let translateCapturePresentation = "translate.capturePresentation"
  /// Whether the unified OCR/Translate comparison window expands its left image pane.
  nonisolated static let comparisonWindowShowsImagePane = "capture.comparisonWindow.showsImagePane"
  /// Remembered user-resized window dimensions (`[width, height]`) for compact and split OCR/Translate modes.
  nonisolated static let comparisonWindowCompactSize = "capture.comparisonWindow.compactSize"
  nonisolated static let comparisonWindowExpandedSize = "capture.comparisonWindow.expandedSize"
  // Per-CLI translation model override: `translate.cli.<kind>.model` (TranslationAgentCLISettings).

  // Floating Screenshot (Quick Access)
  static let floatingEnabled = "floatingScreenshot.enabled"
  static let floatingPosition = "floatingScreenshot.position"
  static let floatingAutoDismissEnabled = "floatingScreenshot.autoDismissEnabled"
  static let floatingAutoDismissDelay = "floatingScreenshot.autoDismissDelay"
  static let floatingOverlayScale = "floatingScreenshot.overlayScale"
  static let floatingDragDropEnabled = "floatingScreenshot.dragDropEnabled"
  static let floatingTwoFingerSwipeToDismissEnabled = "floatingScreenshot.twoFingerSwipeToDismissEnabled"
  static let floatingSwipeSensitivity = "floatingScreenshot.swipeSensitivity"
  static let quickAccessTrackpadSwipeMode = "quickAccess.trackpad.swipe.mode"
  static let quickAccessPinZoomMode = "quickAccess.pin.zoom.mode"
  /// 一次性迁移标记：把历史版本遗留的默认 fixedViewport 自动迁回窗口随图缩放。
  static let quickAccessPinZoomModeMigratedToWindowFollows = "quickAccess.pin.zoom.mode.migratedToWindowFollowsV1"
  /// 钉住卡片是否开启边框美化（默认关闭，记住上次选择）。
  static let quickAccessPinBeautifyEnabled = "quickAccess.pin.beautifyEnabled"
  static let quickAccessActionOrder = "quickAccess.actions.order.v1"
  static let quickAccessEnabledActions = "quickAccess.actions.enabled.v1"
  static let quickAccessKnownActions = "quickAccess.actions.known.v1"
  static let quickAccessActionSlotAssignments = "quickAccess.actions.slots.v1"
  static let quickAccessSwipeLeftAction = "quickAccess.swipe.action.left"
  static let quickAccessSwipeRightAction = "quickAccess.swipe.action.right"
  static let quickAccessHideCardWhenWindowOpen = "quickAccess.hideCardWhenWindowOpen"
  static let quickAccessAnimationStyle = "quickAccess.animationStyle"
  static let quickAccessPlaySounds = "quickAccess.playSounds"
  static let quickAccessOpenInFinderAfterSave = "quickAccess.openInFinderAfterSave"
  static let quickAccessOptimizePresets = "quickAccess.optimize.presets.v1"
  static let quickAccessOptimizeLastCustom = "quickAccess.optimize.lastCustom.v1"

  // Recording
  static let recordingFormat = "recording.format"
  static let recordingFileNameTemplate = "recording.fileNameTemplate"
  static let recordingFPS = "recording.fps"
  static let recordingQuality = "recording.quality"
  static let recordingGIFQuality = "recording.gifQuality"
  static let recordingMaxResolution = "recording.maxResolution"
  static let recordingCaptureAudio = "recording.captureAudio"
  static let recordingCaptureMicrophone = "recording.captureMicrophone"
  nonisolated static let recordingMicrophoneDeviceID = "recording.microphoneDeviceID"
  static let recordingCaptureCamera = "recording.captureCamera"
  static let recordingCameraDeviceID = "recording.cameraDeviceID"
  static let recordingCameraShape = "recording.cameraShape"
  static let recordingCameraSize = "recording.cameraSize"
  static let recordingCameraMirrored = "recording.cameraMirrored"
  static let recordingCameraPosition = "recording.cameraPosition"
  static let recordingShortcut = "recordingShortcut"
  static let recordingLastAreaRect = "recording.lastAreaRect"
  static let recordingRememberLastArea = "recording.rememberLastArea"
  static let recordingOutputMode = "recording.outputMode"
  static let recordingIncludeOwnApp = "recording.includeOwnApp"
  static let recordingShowCursor = "recording.showCursor"
  /// Studio recording: cursor captured as editable data, flattened after stop. Default false.
  static let recordingStudioMode = "recording.studioMode"
  static let recordingDimNonSelectedArea = "recording.dimNonSelectedArea"
  static let recordingShowAreaBorder = "recording.showAreaBorder"
  static let recordingHighlightClicks = "recording.highlightClicks"
  static let recordingShowKeystrokes = "recording.showKeystrokes"
  static let recordingHoverBarVisible = "recording.hoverBarVisible"
  static let recordingShowTimeOnMenuBar = "recording.showTimeOnMenuBar"
  static let recordingHoverBarFrameOrigin = "recording.hoverBarFrameOrigin"
  static let videoEditorZoomTransitionDuration = "videoEditor.zoom.transitionDuration"
  /// Video Editor AI assistant layout: "sidebar" (right panel, default) or "dock" (floating over the player).
  static let videoEditorAILayout = "videoEditor.ai.layout"
  /// Speech language for new captions (BCP-47); unset = app language, then the Mac's.
  nonisolated static let videoEditorCaptionLanguage = "videoEditor.captions.language"
  /// Automatically generate Smart Auto-Zoom segments when opening a new recording (default true).
  nonisolated static let videoEditorAutoZoomEnabled = "videoEditor.autoZoom.enabled"
  /// Preferred SmartAutoZoomStyle raw value for automatic & initial manual generation (default "balanced").
  nonisolated static let videoEditorAutoZoomStyle = "videoEditor.autoZoom.style"
  /// Preferred default zoom magnification scale for Smart Auto-Zoom & new zoom segments.
  nonisolated static let videoEditorDefaultZoomLevel = "videoEditor.autoZoom.defaultZoomLevel"
  /// Preferred default camera follow speed (0.2...1.0).
  nonisolated static let videoEditorDefaultFollowSpeed = "videoEditor.autoZoom.defaultFollowSpeed"
  /// Preferred default camera focus margin dead-zone (0.2...0.9).
  nonisolated static let videoEditorDefaultFocusMargin = "videoEditor.autoZoom.defaultFocusMargin"
  /// Preferred default camera/cursor motion blur settings.
  nonisolated static let videoEditorDefaultMotionBlurEnabled = "videoEditor.motionBlur.enabled"
  nonisolated static let videoEditorDefaultMotionBlurStrength = "videoEditor.motionBlur.strength"
  nonisolated static let videoEditorDefaultMotionBlurCursorEnabled = "videoEditor.motionBlur.cursorEnabled"
  /// Dedicated Translation comparison window remembered width (compact) and size (expanded image pane).
  nonisolated static let translationComparisonCompactWidth = "translation.comparison.compactWidth"
  nonisolated static let translationComparisonExpandedSize = "translation.comparison.expandedSize"
  /// Automatically transcribe speech into captions in the background when opening a new recording (default true).
  nonisolated static let videoEditorAutoCaptionsEnabled = "videoEditor.autoCaptions.enabled"
  /// Selected speech recognizer ("auto", "apple", "local:<id>", or "cloud:<id>").
  nonisolated static let videoEditorCaptionRecognizer = "videoEditor.captions.recognizer"
  /// Align Qwen3-ASR / chunked transcripts to word timestamps via Qwen3-Forced-Aligner when installed (default true).
  nonisolated static let asrAlignWordsEnabled = "asr.alignWords.enabled"
  /// Prefer hf-mirror.com before huggingface.co when downloading local speech models (default true).
  nonisolated static let asrMirrorFirstEnabled = "asr.mirrorFirst.enabled"
  /// JSON dictionary of cloud ASR service configurations (`[String: CloudASREndpointConfig]`).
  nonisolated static let cloudASRConfigurations = "asr.cloudConfigurations"
  /// Unified global default AI model selection (`automatic`, `apple`, `endpoint:<uuid>`, `cli:<kind>`).
  nonisolated static let aiGlobalDefaultProvider = "ai.globalDefaultProvider"
  /// Last selected segmented sub-pane in Settings › AI & Translate (`translate`, `models`, `speech`).
  nonisolated static let aiSelectedPane = "preferences.ai.selectedPane"

  // Mouse Highlight Customization
  static let mouseHighlightSize = "recording.mouseHighlight.size"
  static let mouseHighlightAnimationDuration = "recording.mouseHighlight.animationDuration"
  static let mouseHighlightColor = "recording.mouseHighlight.color"
  static let mouseHighlightOpacity = "recording.mouseHighlight.opacity"
  static let mouseHighlightRippleCount = "recording.mouseHighlight.rippleCount"

  // Keystroke Overlay Customization
  static let keystrokeFontSize = "recording.keystroke.fontSize"
  static let keystrokePosition = "recording.keystroke.position"
  static let keystrokeDisplayDuration = "recording.keystroke.displayDuration"

  // Recording Annotation Shortcuts
  static let annotationShortcutModifier = "recording.annotation.shortcutModifier"
  static let annotationShortcutHoldDuration = "recording.annotation.shortcutHoldDuration"

  // Diagnostics
  nonisolated static let diagnosticsEnabled = "diagnostics.enabled"
  static let diagnosticsRetentionDays = "diagnostics.retentionDays"
  static let diagnosticsSessionActive = "diagnostics.sessionActive"
  /// Hidden developer switch: writes scrolling-capture frame pairs that would
  /// not align to the log folder. Off unless set with `defaults write`, since
  /// the frames are raw screen content.
  static let diagnosticsDumpUnalignedScrollingFrames = "diagnostics.scrollingCapture.dumpUnalignedFrames"

  // History
  static let historyEnabled = "history.enabled"
  static let historyRetentionDays = "history.retentionDays"
  static let historyMaxCount = "history.maxCount"
  static let historyBackgroundStyle = "history.backgroundStyle"
  static let historyFloatingScale = "history.floating.scale"
  static let historyOpenOnLaunch = "history.openOnLaunch"

  // Clipboard Library（剪贴板历史；与截图历史共用 rockshot.db）
  static let clipboardLibraryEnabled = "clipboardLibrary.enabled"
  static let clipboardLibraryCaptureMode = "clipboardLibrary.captureMode"
  static let clipboardLibraryCaptureText = "clipboardLibrary.captureText"
  static let clipboardLibraryCaptureImages = "clipboardLibrary.captureImages"
  static let clipboardLibraryCaptureFiles = "clipboardLibrary.captureFiles"
  static let clipboardLibraryMaxItemMB = "clipboardLibrary.maxItemMB"
  static let clipboardLibraryMaxStorageMB = "clipboardLibrary.maxStorageMB"
  static let clipboardLibraryIgnoreSmallImages = "clipboardLibrary.ignoreSmallImages"
  static let clipboardLibraryStripCompanionImages = "clipboardLibrary.stripCompanionImages"
  static let clipboardLibraryAppFilterMode = "clipboardLibrary.appFilterMode"
  static let clipboardLibraryMaxCount = "clipboardLibrary.maxCount"
  static let clipboardLibraryRetentionDays = "clipboardLibrary.retentionDays"
  /// JSON `[String]`：这些 App 复制的内容永不入库（默认是密码管理器）。
  static let clipboardLibraryExcludedBundleIDs = "clipboardLibrary.excludedBundleIDs"
  /// JSON `[String]`：白名单模式（`appFilterMode == include`）下允许收录的 App。
  static let clipboardLibraryAllowedBundleIDs = "clipboardLibrary.allowedBundleIDs"
  /// JSON `[String]`：仅跳过这些 App 复制的图片，仍正常收录其文本、链接与颜色。
  static let clipboardLibraryImageExcludedBundleIDs = "clipboardLibrary.imageExcludedBundleIDs"
  /// 回车时把选中项粘贴到前台 App（需要辅助功能权限），否则只复制。
  static let clipboardLibraryPasteOnSelect = "clipboardLibrary.pasteOnSelect"
  static let clipboardLibraryRecognizeImageText = "clipboardLibrary.recognizeImageText"
  /// 剪贴板面板是否同时列出截图历史。
  static let clipboardLibraryIncludeCaptures = "clipboardLibrary.includeCaptures"
  static let clipboardLibraryPanelLayout = "clipboardLibrary.panelLayout"
  static let clipboardLibraryShowListInspector = "clipboardLibrary.showListInspector"
  /// 剪贴板面板最近一次的位置与大小（NSStringFromRect）。
  static let clipboardLibraryPanelFrame = "clipboardLibrary.panelFrame"

  // Cloud
  static let cloudProviderType = "cloud.providerType"
  static let cloudBucket = "cloud.bucket"
  static let cloudRegion = "cloud.region"
  static let cloudEndpoint = "cloud.endpoint"
  static let cloudCustomDomain = "cloud.customDomain"
  static let cloudExpireTime = "cloud.expireTime"
  static let cloudConfigured = "cloud.configured"
  static let cloudPasswordEnabled = "cloud.passwordEnabled"
  static let cloudPasswordSkipped = "cloud.passwordSkipped"
  static let cloudUsageStatsCache = "cloud.usageStatsCache"
  nonisolated static let cloudUploadsFloatingPosition = "cloud.uploads.floatingPosition"
  nonisolated static let cloudShareLinkStyle = "cloud.shareLinkStyle"
  static let cloudGoogleFolderId = "cloud.google.folderId"
  /// JSON array of `CustomUploader` definitions (no secret values, only `{secret:NAME}` references).
  nonisolated static let cloudCustomUploaders = "cloud.customUploaders"
  /// UUID of the custom uploader used when the Cloud provider is `custom_http`.
  nonisolated static let cloudCustomUploaderID = "cloud.customUploaderID"

  // Automations
  /// JSON `[Automation]`.
  static let automations = "automations.items"
  /// Built-in presets were seeded once; deleting them must not re-seed.
  static let automationsSeeded = "automations.seeded"
  /// Milestone 6: the two default after-capture automations (JSON array).
  static let automationsSystemDefaults = "automations.systemDefaults"
  /// JSON `[UUID: {bookmark, path}]` of folders picked for Save to Folder steps.
  static let automationFolders = "automations.folders"
  /// Keep the Activity run log (on by default).
  static let automationsActivityLogEnabled = "automations.activityLogEnabled"
  /// Allow shell script and Apple Shortcut steps to run (off by default). Never
  /// imported from a configuration file.
  static let automationsAllowCodeSteps = "automations.allowCodeSteps"
  /// Name → Keychain account index for automation secrets (values live in the Keychain).
  static let automationSecrets = "automations.secrets"
  /// Finder service / menu bar drop: skip the picker when only one automation fits (off by default).
  static let automationsRunSingleFileTriggerDirectly = "automations.runSingleFileTriggerDirectly"
  /// Last app version that refreshed the Services menu (Finder "Run Rockshot Automation…").
  static let automationsServicesRegisteredVersion = "automations.servicesRegisteredVersion"
  /// Which editor Edit / New opens: `list` (sheet) or `canvas` (node window).
  static let automationsEditorStyle = "automations.editorStyle"
  /// Milestone 7: stop every event trigger (capture saved, image copied, folder watch). Off by default.
  static let automationsEventTriggersPaused = "automations.eventTriggersPaused"

  // Updates & Release Notes
  /// Last CFBundleShortVersionString whose post-update banner was recorded or shown.
  nonisolated static let lastSeenAppVersion = "updates.lastSeenAppVersion"
  /// One-time bootstrap marker for enabling Sparkle silent background update downloads.
  nonisolated static let autoDownloadDefaultApplied = "defaults.defaultOn.autoDownloadApplied"

  // Annotate Smart Redaction Policy
  nonisolated static let annotateRedactionDetectCredentials = "annotate.redaction.detectCredentials"
  nonisolated static let annotateRedactionDetectPhone = "annotate.redaction.detectPhone"
  nonisolated static let annotateRedactionDetectEmail = "annotate.redaction.detectEmail"
  nonisolated static let annotateRedactionDetectCardAndID = "annotate.redaction.detectCardAndID"
  nonisolated static let annotateRedactionDetectPersonName = "annotate.redaction.detectPersonName"
  nonisolated static let annotateRedactionDetectURLAndIP = "annotate.redaction.detectURLAndIP"
  nonisolated static let annotateRedactionDefaultStyle = "annotate.redaction.defaultStyle"
  nonisolated static let annotateRedactionCustomTerms = "annotate.redaction.customTerms"

  // OCR Entity Prompt & Accessibility Direct Read
  nonisolated static let ocrPreferAccessibilityText = "ocr.preferAccessibilityText"
  nonisolated static let ocrEntityLinksEnabled = "ocr.entity.linksEnabled"
  nonisolated static let ocrEntityQRCodesEnabled = "ocr.entity.qrCodesEnabled"
  nonisolated static let ocrEntityEmailsEnabled = "ocr.entity.emailsEnabled"
  nonisolated static let ocrEntityPhonesEnabled = "ocr.entity.phonesEnabled"

  // CleanShot X URL Scheme Compatibility
  nonisolated static let urlSchemeCleanShotCompatEnabled = "urlScheme.cleanShotCompatEnabled"
  nonisolated static let urlSchemeAllowFilePath = "urlScheme.allowFilePath"

  // QuickAccess Pin Live Text
  nonisolated static let quickAccessPinLiveTextEnabled = "quickAccess.pinLiveTextEnabled"

  // Drop Shelf (Temporary File Staging Shelf)
  nonisolated static let dropShelfDefaultLocked = "dropShelf.defaultLocked"
  nonisolated static let dropShelfAutoShowOnDragEnabled = "dropShelf.autoShowOnDragEnabled"
  nonisolated static let dropShelfEdgeWakeEnabled = "dropShelf.edgeWakeEnabled"
  nonisolated static let dropShelfShakeToWakeEnabled = "dropShelf.shakeToWakeEnabled"
  nonisolated static let dropShelfSpaceToWakeEnabled = "dropShelf.spaceToWakeEnabled"
  nonisolated static let dropShelfMenuBarDropzoneEnabled = "dropShelf.menuBarDropzoneEnabled"
  nonisolated static let dropShelfIslandAutoDockEnabled = "dropShelf.islandAutoDockEnabled"

  // WebDAV Cloud Provider
  nonisolated static let cloudWebDAVRemoteDirectory = "cloud.webdav.remoteDirectory"
  nonisolated static let cloudWebDAVUsername = "cloud.webdav.username"

  // Instant Replay (Retroactive Recording)
  nonisolated static let replayRecordingEnabled = "recording.replay.enabled"
  nonisolated static let replayRecordingDurationSeconds = "recording.replay.durationSeconds"
  nonisolated static let replayRecordingQuality = "recording.replay.quality"
  nonisolated static let replayRecordingClearOnExcludedApp = "recording.replay.clearOnExcludedApp"
  nonisolated static let replayRecordingPauseOnBattery = "recording.replay.pauseOnBattery"
  nonisolated static let replayRecordingShortcut = "recording.replay.shortcut"

  // Studio Post-Recording Behavior
  nonisolated static let recordingStudioAfterCapture = "recording.studio.afterCapture"

  // Clipboard / History Video Text Indexing
  nonisolated static let clipboardLibraryIndexVideoText = "clipboardLibrary.indexVideoText"
}

nonisolated enum AreaSelectionStyleOption: String, CaseIterable, Identifiable, Sendable {
  case instant = "instant"
  case floating = "floating"

  var id: String { rawValue }

  static let defaultValue: Self = .instant

  static func current(defaults: UserDefaults = .standard) -> Self {
    guard let raw = defaults.string(forKey: PreferencesKeys.screenshotAreaSelectionStyle),
          let option = Self(rawValue: raw) else {
      return .defaultValue
    }
    return option
  }

  static var prefersChinese: Bool {
    (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en")
      .lowercased()
      .hasPrefix("zh")
  }

  var displayName: String {
    let isChinese = Self.prefersChinese
    switch self {
    case .instant:
      return isChinese ? "松手即拍（直接截图，⇧⌘7 为悬浮工具条）" : "Instant Capture on Release (⇧⌘7 Uses Floating Toolbar)"
    case .floating:
      return isChinese ? "悬浮工具条（截图 / 标注 / 录屏合一）" : "Floating Toolbar (Screenshot, Markup & Record)"
    }
  }
}
