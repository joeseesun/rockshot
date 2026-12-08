//
//  RockshotDeepLinkHandler.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 ScreenCaptureViewModel、AnnotateManager、CombineImagesCoordinator、ComposerWindowController、VideoEditorManager、ClipboardPanelController、HistoryFloatingManager、AppStatusBarController 与 AutomationLauncher。
 * [OUTPUT]: 提供 RockshotDeepLinkHandler 与 RockshotDeepLinkAction（解析并分发 rockshot:// URL scheme 路由）。
 * [POS]: Rockshot/App 外部 URL 自动化路由层，供 CLI、Raycast/Alfred 与系统链接调用截图、标注、长图切片、Bento 拼图、剪贴板与自动化工作流。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Foundation

@MainActor
struct RockshotDeepLinkHandler {
  private let screenCaptureViewModel: ScreenCaptureViewModel

  init(screenCaptureViewModel: ScreenCaptureViewModel) {
    self.screenCaptureViewModel = screenCaptureViewModel
  }

  func handle(_ url: URL) {
    guard UserDefaults.standard.object(forKey: PreferencesKeys.urlSchemeEnabled) as? Bool ?? true else {
      DiagnosticLogger.shared.log(
        .info,
        .action,
        "Ignored deeplink because URL scheme is disabled in preferences",
        context: ["url": url.absoluteString]
      )
      return
    }

    let allowCleanShotCompat = UserDefaults.standard
      .object(forKey: PreferencesKeys.urlSchemeCleanShotCompatEnabled) as? Bool ?? true

    guard let action = RockshotDeepLinkAction(url: url, allowCleanShotCompat: allowCleanShotCompat) else {
      DiagnosticLogger.shared.log(
        .warning,
        .action,
        "Ignored unsupported deeplink",
        context: [
          "scheme": url.scheme ?? "",
          "host": url.host ?? "",
          "path": url.path,
        ]
      )
      return
    }

    DiagnosticLogger.shared.log(
      .info,
      .action,
      "Handling deeplink",
      context: ["action": action.logName]
    )

    switch action {
    case .captureFullscreen:
      screenCaptureViewModel.captureFullscreen()
    case .captureArea:
      screenCaptureViewModel.captureArea()
    case .captureRepeatArea:
      screenCaptureViewModel.captureRepeatArea()
    case .captureDelayed:
      screenCaptureViewModel.captureDelayed()
    case .captureDelayedFullscreen:
      screenCaptureViewModel.captureDelayedFullscreen()
    case .captureApplication:
      screenCaptureViewModel.captureApplication()
    case .captureActiveWindow:
      screenCaptureViewModel.captureActiveWindow()
    case .captureAreaAnnotate:
      screenCaptureViewModel.captureAreaAnnotate()
    case .capturePin:
      screenCaptureViewModel.capturePin()
    case .pinClipboard:
      screenCaptureViewModel.pinClipboard()
    case .captureScrolling:
      screenCaptureViewModel.captureScrolling()
    case .captureOCR:
      screenCaptureViewModel.captureOCR()
    case .captureTranslate:
      screenCaptureViewModel.captureTranslate()
    case .captureSmartElement:
      SmartElementCaptureController.shared.startCapture()
    case .captureObjectCutout:
      screenCaptureViewModel.captureObjectCutout()
    case .recordScreen:
      screenCaptureViewModel.startRecordingFlow()
    case .recordApplication:
      screenCaptureViewModel.startApplicationRecordingFlow()
    case .saveInstantReplay:
      Task { @MainActor in
        _ = await InstantReplayService.shared.saveReplay()
      }
    case .openAnnotate:
      AnnotateManager.shared.openEmptyAnnotation()
      NSApp.activate(ignoringOtherApps: true)
    case .openAnnotateFile(let fileURL):
      guard isURLFilePathAllowed() else {
        notifyFilePathBlocked()
        return
      }
      AnnotateManager.shared.openAnnotation(url: fileURL)
      NSApp.activate(ignoringOtherApps: true)
    case .openAnnotateFromClipboard:
      openAnnotateFromClipboard()
    case .pinFile(let fileURL):
      if let fileURL {
        guard isURLFilePathAllowed() else {
          notifyFilePathBlocked()
          return
        }
        Task { @MainActor in
          _ = await QuickAccessManager.shared.pinScreenshot(url: fileURL)
        }
      } else {
        screenCaptureViewModel.capturePin()
      }
    case .addQuickAccessOverlay(let fileURL):
      guard let fileURL else { return }
      guard isURLFilePathAllowed() else {
        notifyFilePathBlocked()
        return
      }
      Task { @MainActor in
        _ = await QuickAccessManager.shared.addScreenshot(url: fileURL)
      }
    case .setDesktopIconsHidden(let explicitValue):
      let current = UserDefaults.standard.bool(forKey: PreferencesKeys.hideDesktopIcons)
      let next = explicitValue ?? !current
      UserDefaults.standard.set(next, forKey: PreferencesKeys.hideDesktopIcons)
      AppToastManager.shared.show(
        message: next ? L10n.CleanShotCompat.desktopIconsHiddenToast : L10n.CleanShotCompat.desktopIconsShownToast,
        style: .info,
        duration: 1.8,
        variant: .compact
      )
    case .restoreRecentlyClosed:
      restoreMostRecentCapture()
    case .openCombine(let fileURLs):
      if fileURLs.count >= 2 {
        AnnotateManager.shared.openCombineImages(urls: fileURLs)
      } else {
        CombineImagesCoordinator.shared.presentPicker()
      }
      NSApp.activate(ignoringOtherApps: true)
    case .openSlicer(let fileURL):
      if let fileURL {
        ComposerWindowController.shared.openSlicer(imageURL: fileURL)
      } else {
        ComposerWindowController.shared.show(mode: .slicer)
      }
    case .openBento(let fileURLs):
      if !fileURLs.isEmpty {
        ComposerWindowController.shared.openBento(imageURLs: fileURLs)
      } else {
        ComposerWindowController.shared.show(mode: .bento)
      }
    case .openVideoEditor:
      VideoEditorManager.shared.openEmptyEditor()
      NSApp.activate(ignoringOtherApps: true)
    case .openCloudUploads:
      if CloudUploadHistoryWindowController.shared.toggleWindow() {
        NSApp.activate(ignoringOtherApps: true)
      }
    case .openHistory:
      ClipboardPanelController.shared.toggle(category: .captures)
    case .openClipboard:
      ClipboardPanelController.shared.toggle()
    case .pickColor:
      screenCaptureViewModel.pickColor()
    case .measureScreen:
      screenCaptureViewModel.measureScreen()
    case .showShortcuts:
      ShortcutOverlayManager.shared.toggle()
    case .openSettings(let tab):
      AppStatusBarController.shared.openPreferencesWindow(tab: tab)
    case .openReleaseNotes(let evolution):
      if evolution, let lineage = URL(string: ReleaseNotesCatalog.snapzyLineageReadmeURL) {
        NSWorkspace.shared.open(lineage)
      } else {
        ReleaseNotesWindowController.shared.show()
      }
    case .runAutomation(let ref):
      runAutomation(ref, url: url)
    case .importAutomation(let remote):
      // Downloads (https, ≤ 256 KB) into the import sheet; nothing is added or enabled on its own.
      AutomationImportCoordinator.shared.open(remoteURL: remote)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  private func isURLFilePathAllowed() -> Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.urlSchemeAllowFilePath) as? Bool ?? false
  }

  private func notifyFilePathBlocked() {
    DiagnosticLogger.shared.log(.warning, .action, "Blocked deeplink filepath parameter by security policy")
    AppToastManager.shared.show(
      message: L10n.CleanShotCompat.filePathBlockedToast,
      style: .warning,
      duration: 3.0,
      variant: .compact
    )
  }

  private func openAnnotateFromClipboard() {
    guard let image = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage,
          let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:])
    else {
      AppToastManager.shared.show(
        message: L10n.CleanShotCompat.clipboardNoImageToast,
        style: .warning,
        duration: 2.0,
        variant: .compact
      )
      return
    }
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("Rockshot_Clipboard_\(UUID().uuidString.prefix(8)).png")
    do {
      try png.write(to: tempURL, options: .atomic)
      AnnotateManager.shared.openAnnotation(url: tempURL)
      NSApp.activate(ignoringOtherApps: true)
    } catch {
      AppToastManager.shared.show(
        message: error.localizedDescription,
        style: .error,
        duration: 2.5,
        variant: .compact
      )
    }
  }

  private func restoreMostRecentCapture() {
    guard let latest = CaptureHistoryStore.shared.records.first(where: { FileManager.default.fileExists(atPath: $0.filePath) }) else {
      AppToastManager.shared.show(
        message: L10n.CleanShotCompat.restoreHistoryEmptyToast,
        style: .warning,
        duration: 2.0,
        variant: .compact
      )
      return
    }
    let url = URL(fileURLWithPath: latest.filePath)
    Task { @MainActor in
      if latest.captureType == .video {
        _ = await QuickAccessManager.shared.addVideo(url: url)
      } else {
        _ = await QuickAccessManager.shared.addScreenshot(url: url)
      }
    }
  }

  /// Runs only automations that allow other apps. Files are never taken from a
  /// URL: any page could otherwise upload a local file.
  private func runAutomation(_ ref: AutomationRef, url: URL) {
    if RockshotDeepLinkAction.hasFileParameter(url) {
      DiagnosticLogger.shared.log(.warning, .action, "Automation deeplink file parameter ignored")
    }
    Task { @MainActor in
      let outcome = await AutomationLauncher.shared.launch(ref, invocation: .urlScheme)
      guard case .rejected(let rejection) = outcome else { return }
      AppToastManager.shared.show(message: rejection.localizedMessage, style: .warning)
    }
  }
}

enum RockshotDeepLinkAction: Equatable {
  case captureFullscreen
  case captureArea
  case captureRepeatArea
  case captureDelayed
  case captureDelayedFullscreen
  case captureApplication
  case captureActiveWindow
  case captureAreaAnnotate
  case capturePin
  case pinClipboard
  case captureScrolling
  case captureOCR
  case captureTranslate
  case captureSmartElement
  case captureObjectCutout
  case recordScreen
  case recordApplication
  case saveInstantReplay
  case openAnnotate
  case openAnnotateFile(URL)
  case openAnnotateFromClipboard
  case pinFile(URL?)
  case addQuickAccessOverlay(URL?)
  case setDesktopIconsHidden(Bool?)
  case restoreRecentlyClosed
  case openCombine([URL])
  case openSlicer(URL?)
  case openBento([URL])
  case openVideoEditor
  case openCloudUploads
  case openHistory
  case openClipboard
  case pickColor
  case measureScreen
  case showShortcuts
  case openSettings(PreferencesTab?)
  case openReleaseNotes(Bool)
  case runAutomation(AutomationRef)
  /// `rockshot://automation/import?url=https://…` (milestone 6).
  case importAutomation(URL)

  init?(url: URL, allowCleanShotCompat: Bool = true) {
    guard url.scheme?.lowercased() == "rockshot" else { return nil }

    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let host = url.host?.lowercased()
    let pathParts = url.path.split(separator: "/").map { $0.lowercased() }
    let parts = ([host] + pathParts).compactMap { $0 }
    let command = parts.joined(separator: "/")

    switch command {
    case "capture/fullscreen", "capture-screen", "capture-fullscreen", "fullscreen", "screenshot/fullscreen":
      self = .captureFullscreen
    case "capture/area", "capture-area", "area", "screenshot/area":
      self = .captureArea
    case "all-in-one":
      guard allowCleanShotCompat else { return nil }
      self = .captureArea
    case "capture/repeat-area", "repeat-area", "capture-repeat-area", "screenshot/repeat-area":
      self = .captureRepeatArea
    case "capture-previous-area":
      guard allowCleanShotCompat else { return nil }
      self = .captureRepeatArea
    case "capture/delayed", "delayed-capture", "capture-delayed", "screenshot/delayed":
      self = Self.delayedCaptureAction(from: components)
    case "self-timer":
      guard allowCleanShotCompat else { return nil }
      self = Self.delayedCaptureAction(from: components)
    case "capture/delayed-fullscreen", "delayed-fullscreen", "capture-delayed-fullscreen",
      "screenshot/delayed-fullscreen":
      self = .captureDelayedFullscreen
    case "capture/application", "capture/window", "application-capture", "window-capture", "screenshot/window":
      self = .captureApplication
    case "capture-window":
      guard allowCleanShotCompat else { return nil }
      self = .captureApplication
    case "capture/active-window", "capture/focused-window", "active-window-capture",
      "active-window", "screenshot/active-window":
      self = .captureActiveWindow
    case "capture/area-annotate", "capture-area-annotate", "area-annotate", "screenshot/area-annotate":
      self = .captureAreaAnnotate
    case "capture/pin", "capture-pin", "screenshot/pin":
      self = .capturePin
    case "pin":
      guard allowCleanShotCompat else { return nil }
      self = .pinFile(Self.singleFilePathURL(from: components))
    case "pin/clipboard", "pin-clipboard", "tools/pin-clipboard":
      self = .pinClipboard
    case "capture/scrolling", "scrolling-capture", "capture-scrolling", "scrolling", "screenshot/scrolling":
      self = .captureScrolling
    case "capture/ocr", "capture/text", "capture-text", "ocr", "text":
      self = .captureOCR
    case "capture/translate", "translate", "capture-translate", "translate-text":
      self = .captureTranslate
    case "capture/smart-element", "smart-element", "capture-smart-element", "smart":
      self = .captureSmartElement
    case "capture/object-cutout", "object-cutout", "capture-object-cutout", "cutout":
      self = .captureObjectCutout
    case "record/screen", "record-screen", "screen-recording", "recording", "record":
      self = .recordScreen
    case "record/application", "record/window", "application-recording", "window-recording", "recording/window":
      self = .recordApplication
    case "replay/save", "save-replay", "instant-replay":
      self = .saveInstantReplay
    case "open/annotate", "annotate", "open-annotate":
      if allowCleanShotCompat, let fileURL = Self.singleFilePathURL(from: components) {
        self = .openAnnotateFile(fileURL)
      } else {
        self = .openAnnotate
      }
    case "open-from-clipboard":
      guard allowCleanShotCompat else { return nil }
      self = .openAnnotateFromClipboard
    case "add-quick-access-overlay":
      guard allowCleanShotCompat else { return nil }
      self = .addQuickAccessOverlay(Self.singleFilePathURL(from: components))
    case "toggle-desktop-icons":
      guard allowCleanShotCompat else { return nil }
      self = .setDesktopIconsHidden(nil)
    case "hide-desktop-icons":
      guard allowCleanShotCompat else { return nil }
      self = .setDesktopIconsHidden(true)
    case "show-desktop-icons":
      guard allowCleanShotCompat else { return nil }
      self = .setDesktopIconsHidden(false)
    case "restore-recently-closed":
      guard allowCleanShotCompat else { return nil }
      self = .restoreRecentlyClosed
    case "open/combine", "combine", "combine-images", "open-combine":
      self = .openCombine(Self.combineFileURLs(from: components))
    case "open/slicer", "slicer", "slice", "open-slicer":
      self = .openSlicer(Self.combineFileURLs(from: components).first)
    case "open/bento", "bento", "before-after", "open-bento":
      self = .openBento(Self.combineFileURLs(from: components))
    case "open/video-editor", "video-editor", "edit-video", "open-video-editor":
      self = .openVideoEditor
    case "open/cloud-uploads", "cloud-uploads", "uploads", "open-uploads":
      self = .openCloudUploads
    case "open/history", "history", "capture-history":
      self = .openHistory
    case "open-history":
      guard allowCleanShotCompat else { return nil }
      self = .openHistory
    case "open/clipboard", "clipboard", "clipboard-history":
      self = .openClipboard
    case "tools/pick-color", "pick-color", "color-picker":
      self = .pickColor
    case "tools/measure", "tools/ruler", "measure", "ruler", "screen-ruler", "measure-screen":
      self = .measureScreen
    case "show/shortcuts", "shortcuts", "keyboard-shortcuts", "show-shortcuts":
      self = .showShortcuts
    case "release-notes", "whats-new", "changelog", "open/release-notes":
      let evolution = components?.queryItems?.first(where: { $0.name == "tab" })?.value == "snapzy"
      self = .openReleaseNotes(evolution)
    case "automation/run", "automations/run", "workflow/run":
      guard let ref = Self.automationRef(from: components) else { return nil }
      self = .runAutomation(ref)
    case "automation/import", "automations/import":
      guard let raw = components?.queryItems?.first(where: { $0.name == "url" })?.value,
            let remote = URL(string: raw), remote.scheme?.lowercased() == "https"
      else { return nil }
      self = .importAutomation(remote)
    case "automations", "automation", "workflows":
      self = .openSettings(.automations)
    case "settings", "preferences":
      self = .openSettings(Self.preferencesTab(from: components, pathParts: pathParts))
    case "open-settings":
      guard allowCleanShotCompat else { return nil }
      self = .openSettings(Self.preferencesTab(from: components, pathParts: pathParts))
    case let value where value.hasPrefix("settings/"):
      self = .openSettings(Self.preferencesTab(from: components, pathParts: pathParts))
    case let value where value.hasPrefix("preferences/"):
      self = .openSettings(Self.preferencesTab(from: components, pathParts: pathParts))
    default:
      return nil
    }
  }

  var logName: String {
    switch self {
    case .captureFullscreen: return "captureFullscreen"
    case .captureArea: return "captureArea"
    case .captureRepeatArea: return "captureRepeatArea"
    case .captureDelayed: return "captureDelayed"
    case .captureDelayedFullscreen: return "captureDelayedFullscreen"
    case .captureApplication: return "captureApplication"
    case .captureActiveWindow: return "captureActiveWindow"
    case .captureAreaAnnotate: return "captureAreaAnnotate"
    case .capturePin: return "capturePin"
    case .pinClipboard: return "pinClipboard"
    case .captureScrolling: return "captureScrolling"
    case .captureOCR: return "captureOCR"
    case .captureTranslate: return "captureTranslate"
    case .captureSmartElement: return "captureSmartElement"
    case .captureObjectCutout: return "captureObjectCutout"
    case .recordScreen: return "recordScreen"
    case .recordApplication: return "recordApplication"
    case .saveInstantReplay: return "saveInstantReplay"
    case .openAnnotate: return "openAnnotate"
    case .openAnnotateFile: return "openAnnotateFile"
    case .openAnnotateFromClipboard: return "openAnnotateFromClipboard"
    case .pinFile(let fileURL): return fileURL == nil ? "pinFile" : "pinFile(file)"
    case .addQuickAccessOverlay: return "addQuickAccessOverlay"
    case .setDesktopIconsHidden: return "setDesktopIconsHidden"
    case .restoreRecentlyClosed: return "restoreRecentlyClosed"
    case .openCombine(let fileURLs): return "openCombine(\(fileURLs.count))"
    case .openSlicer(let fileURL): return fileURL == nil ? "openSlicer" : "openSlicer(1)"
    case .openBento(let fileURLs): return "openBento(\(fileURLs.count))"
    case .openVideoEditor: return "openVideoEditor"
    case .openCloudUploads: return "openCloudUploads"
    case .openHistory: return "openHistory"
    case .openClipboard: return "openClipboard"
    case .pickColor: return "pickColor"
    case .measureScreen: return "measureScreen"
    case .showShortcuts: return "showShortcuts"
    case .openSettings(let tab): return "openSettings(\(String(describing: tab)))"
    case .openReleaseNotes: return "openReleaseNotes"
    case .runAutomation: return "runAutomation"
    case .importAutomation: return "importAutomation"
    }
  }

  /// `?id=<uuid>` wins over `?name=<name>`.
  private static func automationRef(from components: URLComponents?) -> AutomationRef? {
    let items = components?.queryItems ?? []
    func value(_ name: String) -> String? {
      let raw = items.first(where: { $0.name.lowercased() == name })?
        .value?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return raw?.isEmpty == false ? raw : nil
    }
    if let id = value("id") {
      return UUID(uuidString: id).map(AutomationRef.id) ?? .name(id)
    }
    return value("name").map(AutomationRef.name)
  }

  static func hasFileParameter(_ url: URL) -> Bool {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?
      .queryItems?
      .contains { $0.name.lowercased() == "file" } ?? false
  }

  /// `rockshot://capture/delayed?mode=fullscreen` captures the whole display.
  /// Any other mode, including a missing query, keeps area selection.
  private static func delayedCaptureAction(from components: URLComponents?) -> RockshotDeepLinkAction {
    let mode = components?.queryItems?
      .first(where: { $0.name.lowercased() == "mode" })?
      .value?
      .lowercased()
    return mode == "fullscreen" ? .captureDelayedFullscreen : .captureDelayed
  }

  private static func singleFilePathURL(from components: URLComponents?) -> URL? {
    guard let raw = components?.queryItems?.first(where: {
      let name = $0.name.lowercased()
      return name == "filepath" || name == "file"
    })?.value, !raw.isEmpty else {
      return nil
    }
    if let url = URL(string: raw), url.isFileURL {
      return url.standardizedFileURL
    }
    return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
  }

  private static func combineFileURLs(from components: URLComponents?) -> [URL] {
    components?.queryItems?
      .filter { $0.name.lowercased() == "file" }
      .compactMap { item in
        guard let value = item.value, !value.isEmpty else { return nil }
        if let url = URL(string: value), url.isFileURL {
          return url.standardizedFileURL
        }
        return URL(fileURLWithPath: (value as NSString).expandingTildeInPath).standardizedFileURL
      } ?? []
  }

  private static func preferencesTab(from components: URLComponents?, pathParts: [String]) -> PreferencesTab? {
    let queryTab = components?.queryItems?
      .first(where: { $0.name.lowercased() == "tab" })?
      .value?
      .lowercased()

    let pathTab = pathParts.first
    return preferencesTab(named: queryTab ?? pathTab)
  }

  private static func preferencesTab(named name: String?) -> PreferencesTab? {
    switch name {
    case "general":
      return .general
    case "menubar", "menu-bar":
      return .menuBar
    case "capture", "screenshots", "screenshot":
      return .capture
    case "annotate", "annotation", "annotations":
      return .annotate
    case "ai", "ask", "ask-ai":
      return .ai
    case "translate", "translation", "translations":
      return .translate
    case "quick-access", "quickaccess":
      return .quickAccess
    case "history":
      return .history
    case "clipboard", "clips":
      return .clipboard
    case "dropshelf", "drop-shelf", "shelf":
      return .dropShelf
    case "shortcuts", "keyboard-shortcuts":
      return .shortcuts
    case "automations", "automation", "workflows":
      return .automations
    case "permissions", "privacy":
      return .permissions
    case "command-line", "commandline", "cli":
      return .commandLine
    case "cloud", "uploads":
      return .cloud
    case "advanced", "configuration", "config", "toml":
      return .advanced
    case "about":
      return .about
    default:
      return nil
    }
  }
}
