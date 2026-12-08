//
//  AutomationFileTriggers.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit（NSPasteboard / NSStatusBarButton / NSDraggingDestination）、UniformTypeIdentifiers、
 *          AutomationStore / AutomationLauncher / AutomationPickerHUD、DropShelfIngestor 与 QuickAccessPinShelfController。
 * [OUTPUT]: 提供 AutomationFileTriggers、AutomationServicesProvider.shared 与 AutomationStatusItemDropTarget（菜单栏全格式拖入中转架，按住 ⌥ 触发自动化）。
 * [POS]: Features/Automations/Triggers 的外部文件入口层。Finder 服务直走自动化，菜单栏图标拖入默认零报错寄存至临时中转架（⇧ 合并为 Stack，⌥ 跑自动化）。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import UniformTypeIdentifiers

@MainActor
enum AutomationFileTriggers {
  /// Supported files (image, video, GIF) among `urls`, in order, without duplicates.
  nonisolated static func supportedFiles(_ urls: [URL]) -> [URL] {
    var seen = Set<String>()
    return urls.filter { url in
      url.isFileURL && AutomationFileKind.of(url) != nil && seen.insert(url.standardizedFileURL.path).inserted
    }
  }

  /// File URLs on a Services / drag pasteboard.
  nonisolated static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
    let urls = pasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    ) as? [URL] ?? []
    return supportedFiles(urls)
  }

  /// Automations offered for `files`: shown in Finder, and every file kind accepted.
  static func eligibleAutomations(for files: [URL], store: AutomationStore = .shared) -> [Automation] {
    let kinds = Set(files.compactMap(AutomationFileKind.of))
    guard !kinds.isEmpty else { return [] }
    return store.automations(for: .finder).filter { automation in
      kinds.allSatisfy(automation.acceptsFile(of:))
    }
  }

  /// Picker → launch. Rejections and "nothing to run" end as a toast.
  static func run(files rawFiles: [URL], invocation: AutomationInvocation) {
    let files = supportedFiles(rawFiles)
    guard !files.isEmpty else {
      AppToastManager.shared.show(message: L10n.Automations.fileTriggerNoSupportedFiles, style: .warning)
      return
    }
    let automations = eligibleAutomations(for: files)
    guard !automations.isEmpty else {
      AppToastManager.shared.show(message: L10n.Automations.fileTriggerNoAutomations, style: .warning)
      return
    }
    DiagnosticLogger.shared.log(
      .info,
      .action,
      "Automation file trigger",
      context: ["invocation": invocation.rawValue, "files": "\(files.count)", "eligible": "\(automations.count)"]
    )

    Task { @MainActor in
      // Sandbox: the drop / service grants access to these files; hold it for the run.
      let access = files.map { SandboxFileAccessManager.shared.beginAccessingURL($0) }
      defer { access.forEach { $0.stop() } }

      let automationID: UUID
      let runDirectly = UserDefaults.standard.bool(forKey: PreferencesKeys.automationsRunSingleFileTriggerDirectly)
      // Direct runs have no UI, so they never reach script steps (any app can call a Service).
      if automations.count == 1, runDirectly, let only = automations.first,
         only.effectiveMaxTrust(lookup: { AutomationStore.shared.automation(id: $0) }) != .code
      {
        automationID = only.id
      } else {
        let choices = automations.map {
          AutomationPickerChoice(value: .automation($0.id), title: $0.displayName, symbol: $0.symbol ?? $0.sourceSymbol)
        }
        let title = files.count == 1
          ? files[0].lastPathComponent
          : L10n.Automations.fileTriggerTitle(files.count)
        let thumbnail = files.first { AutomationFileKind.of($0) == .image }
        guard let picked = await AutomationPickerHUD.shared.present(title: title, thumbnail: thumbnail, choices: choices),
              case .automation(let id) = picked.value
        else { return }
        automationID = id
      }

      let input = AutomationInput(files: files, isAlreadyInHistory: false)
      let outcome = await AutomationLauncher.shared.launch(.id(automationID), invocation: invocation, input: input)
      if case .rejected(let rejection) = outcome {
        AppToastManager.shared.show(message: rejection.localizedMessage, style: .warning)
      }
    }
  }
}

// MARK: - Finder service

/// `NSApp.servicesProvider`: receives Finder's "Run Rockshot Automation…" (see
/// `NSServices` in Info.plist; `NSMessage = runAutomationService`).
@MainActor
final class AutomationServicesProvider: NSObject {
  static let shared = AutomationServicesProvider()

  /// Installs the provider and refreshes the Services menu once per app version
  /// (the system caches Services; an update may add or rename the entry).
  func install(defaults: UserDefaults = .standard) {
    NSApp.servicesProvider = self
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    if defaults.string(forKey: PreferencesKeys.automationsServicesRegisteredVersion) != version {
      NSUpdateDynamicServices()
      defaults.set(version, forKey: PreferencesKeys.automationsServicesRegisteredVersion)
    }
  }

  @objc func runAutomationService(
    _ pasteboard: NSPasteboard,
    userData _: String?,
    error: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    let files = AutomationFileTriggers.fileURLs(from: pasteboard)
    guard !files.isEmpty else {
      error.pointee = L10n.Automations.fileTriggerNoSupportedFiles as NSString
      return
    }
    AutomationFileTriggers.run(files: files, invocation: .finder)
  }
}

// MARK: - Menu bar drop

/// 叠加在 NSStatusBarButton 上的透明拖放接收层：参与拖放命中测试，
/// 点击事件透传给父按钮 NSStatusBarButton，彻底绕开 NSStatusBarWindow 系统 delegate 占用的坑。
private final class StatusItemDropOverlayView: NSView {
  weak var handler: AutomationStatusItemDropTarget?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    autoresizingMask = [.width, .height]
    registerForDraggedTypes(DropShelfIngestor.registeredDraggedTypes)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func mouseDown(with event: NSEvent) {
    superview?.mouseDown(with: event)
  }

  override func rightMouseDown(with event: NSEvent) {
    superview?.rightMouseDown(with: event)
  }

  override func otherMouseDown(with event: NSEvent) {
    superview?.otherMouseDown(with: event)
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    handler?.draggingEntered(sender) ?? []
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    handler?.draggingUpdated(sender) ?? []
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    handler?.draggingExited(sender)
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    handler?.draggingEnded(sender)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    handler?.performDragOperation(sender) ?? false
  }
}

/// Drop target for the status item button: accepts any stashed file, folder, image, URL,
/// or text into `QuickAccessPinShelfController` by default (⇧ groups multi-file drops
/// into a Stack), pops open the Dropzone drawer on hover, or runs eligible automations with ⌥.
@MainActor
final class AutomationStatusItemDropTarget: NSObject, NSWindowDelegate, NSDraggingDestination {
  private weak var button: NSStatusBarButton?
  private weak var overlayView: StatusItemDropOverlayView?
  private var cachedPasteboardChangeCount: Int?
  private var cachedCanAccept = false

  /// Registers an overlay drop view on `button` (and window fallback). Safe to call repeatedly.
  func attach(to button: NSStatusBarButton) {
    self.button = button
    if let existing = overlayView, existing.superview === button {
      existing.frame = button.bounds
    } else {
      overlayView?.removeFromSuperview()
      let overlay = StatusItemDropOverlayView(frame: button.bounds)
      overlay.handler = self
      button.addSubview(overlay)
      overlayView = overlay
    }
    if let window = button.window {
      window.registerForDraggedTypes(DropShelfIngestor.registeredDraggedTypes)
      if window.delegate == nil || window.delegate === self {
        window.delegate = self
      }
    }
  }

  private func statusButtonScreenFrame() -> CGRect? {
    guard let button, let window = button.window else { return nil }
    let inWindow = button.convert(button.bounds, to: nil)
    return window.convertToScreen(inWindow)
  }

  private func canAccept(_ sender: NSDraggingInfo) -> Bool {
    guard !QuickAccessPinShelfController.shared.store.isDraggingOut else { return false }
    let pb = sender.draggingPasteboard
    if cachedPasteboardChangeCount == pb.changeCount {
      return cachedCanAccept
    }
    let accepted = DropShelfIngestor.canAccept(pasteboard: pb)
    cachedPasteboardChangeCount = pb.changeCount
    cachedCanAccept = accepted
    return accepted
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard canAccept(sender) else { return [] }
    button?.highlight(true)
    let dropzoneEnabled = UserDefaults.standard.object(forKey: PreferencesKeys.dropShelfMenuBarDropzoneEnabled) as? Bool ?? true
    if dropzoneEnabled {
      DropShelfMenuBarDropzoneController.shared.presentForExternalDrag(anchorRect: statusButtonScreenFrame())
    }
    return .copy
  }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    canAccept(sender) ? .copy : []
  }

  func draggingExited(_: NSDraggingInfo?) {
    button?.highlight(false)
  }

  func draggingEnded(_: NSDraggingInfo) {
    button?.highlight(false)
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    button?.highlight(false)
    DropShelfMenuBarDropzoneController.shared.dismiss()
    let pasteboard = sender.draggingPasteboard
    let modifiers = NSEvent.modifierFlags
    if modifiers.contains(.option) {
      let supportedFiles = AutomationFileTriggers.fileURLs(from: pasteboard)
      if !supportedFiles.isEmpty, !AutomationFileTriggers.eligibleAutomations(for: supportedFiles).isEmpty {
        AutomationFileTriggers.run(files: supportedFiles, invocation: .menuBarDrop)
        return true
      }
    }
    let stashedCount = QuickAccessPinShelfController.shared.stashFromPasteboard(
      pasteboard,
      groupAsStack: modifiers.contains(.shift)
    )
    return stashedCount > 0
  }
}
