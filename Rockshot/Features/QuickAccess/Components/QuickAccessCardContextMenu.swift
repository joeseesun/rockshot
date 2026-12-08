//
//  QuickAccessCardContextMenu.swift
//  Rockshot
//
/**
 * [INPUT]: depends on AppKit, SwiftUI, QuickAccessItem, QuickAccessManager, ComposerWindowController, AISendService, AutomationStore, and QuickAccessOptimizeStore
 * [OUTPUT]: provides QuickAccessContextMenuEntry, QuickAccessContextMenuPresenter, and context menu builders for QuickAccessCardView
 * [POS]: context-menu presentation and menu-item builders extracted from QuickAccessCardView in Features/QuickAccess/Components to keep card view focused and <800 lines
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import SwiftUI

enum QuickAccessContextMenuEntry {
  case action(
    title: String,
    systemImage: String,
    isEnabled: Bool = true,
    action: () -> Void
  )
  case submenu(
    title: String,
    systemImage: String,
    isEnabled: Bool,
    makeEntries: () -> [QuickAccessContextMenuEntry]
  )
  case option(
    title: String,
    detail: String?,
    isChecked: Bool,
    action: () -> Void
  )
  case separator
}

struct QuickAccessContextMenuPresenter: NSViewRepresentable {
  let entries: [QuickAccessContextMenuEntry]

  func makeCoordinator() -> Coordinator {
    Coordinator(entries: entries)
  }

  func makeNSView(context: Context) -> ContextMenuHostView {
    let view = ContextMenuHostView()
    view.coordinator = context.coordinator
    return view
  }

  func updateNSView(_ nsView: ContextMenuHostView, context: Context) {
    context.coordinator.entries = entries
    nsView.coordinator = context.coordinator
  }

  final class Coordinator: NSObject {
    var entries: [QuickAccessContextMenuEntry]

    init(entries: [QuickAccessContextMenuEntry]) {
      self.entries = entries
    }

    var hasMenuItems: Bool {
      entries.contains { entry in
        switch entry {
        case .action, .submenu, .option: return true
        case .separator: return false
        }
      }
    }

    func showMenu(for event: NSEvent, in view: NSView) {
      guard hasMenuItems else { return }
      guard let window = view.window else { return }

      let menu = NSMenu()
      menu.autoenablesItems = false

      populate(menu, with: entries)
      menu.update()

      let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
      let menuLocation = menuTopLeftLocationWithCursorNearTailItem(
        from: screenPoint,
        menu: menu,
        window: window
      )
      menu.popUp(positioning: nil, at: menuLocation, in: nil)
    }

    private func populate(_ menu: NSMenu, with entries: [QuickAccessContextMenuEntry]) {
      for entry in entries {
        switch entry {
        case .action(let title, let systemImage, let isEnabled, let action):
          let item = NSMenuItem(title: title, action: #selector(performMenuAction(_:)), keyEquivalent: "")
          item.target = self
          item.isEnabled = isEnabled
          item.image = NSImage.glyph(systemImage, accessibilityDescription: title)
          item.representedObject = QuickAccessContextMenuAction(action)
          menu.addItem(item)
        case .submenu(let title, let systemImage, let isEnabled, let makeEntries):
          let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
          item.image = NSImage.glyph(systemImage, accessibilityDescription: title)
          let children = isEnabled ? makeEntries() : []
          item.isEnabled = isEnabled && !children.isEmpty
          if item.isEnabled {
            let submenu = NSMenu(title: title)
            submenu.autoenablesItems = false
            populate(submenu, with: children)
            item.submenu = submenu
          }
          menu.addItem(item)
        case .option(let title, let detail, let isChecked, let action):
          let item = NSMenuItem(title: title, action: #selector(performMenuAction(_:)), keyEquivalent: "")
          item.target = self
          item.isEnabled = true
          item.state = isChecked ? .on : .off
          item.representedObject = QuickAccessContextMenuAction(action)
          if let detail {
            item.attributedTitle = Self.optionTitle(title, detail: detail)
          }
          menu.addItem(item)
        case .separator:
          menu.addItem(.separator())
        }
      }
    }

    private static func optionTitle(_ title: String, detail: String) -> NSAttributedString {
      let font = NSFont.menuFont(ofSize: 0)
      let result = NSMutableAttributedString(string: title, attributes: [.font: font])
      result.append(NSAttributedString(
        string: "   \(detail)",
        attributes: [
          .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize - 1, weight: .regular),
          .foregroundColor: NSColor.secondaryLabelColor,
        ]
      ))
      return result
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
      guard let action = sender.representedObject as? QuickAccessContextMenuAction else { return }
      action.perform()
    }

    private func menuTopLeftLocationWithCursorNearTailItem(
      from point: NSPoint,
      menu: NSMenu,
      window: NSWindow
    ) -> NSPoint {
      let targetIndex = menuItemIndexNearCursor(in: menu)
      let targetCenterY = verticalOffsetToItemCenter(at: targetIndex, in: menu)
      let menuSize = menuSize(for: menu)
      let preferredPoint = NSPoint(
        x: point.x - 28,
        y: point.y + targetCenterY
      )
      let screen = window.screen ?? NSScreen.screens.first

      guard let visibleFrame = screen?.visibleFrame else {
        return preferredPoint
      }

      return NSPoint(
        x: min(max(preferredPoint.x, visibleFrame.minX + 8), visibleFrame.maxX - menuSize.width - 8),
        y: min(max(preferredPoint.y, visibleFrame.minY + menuSize.height + 8), visibleFrame.maxY - 8)
      )
    }

    private func menuItemIndexNearCursor(in menu: NSMenu) -> Int {
      let candidateIndex = max(0, menu.items.count - 2)
      if !menu.items[candidateIndex].isSeparatorItem {
        return candidateIndex
      }
      return menu.items.lastIndex { !$0.isSeparatorItem } ?? 0
    }

    private func verticalOffsetToItemCenter(at targetIndex: Int, in menu: NSMenu) -> CGFloat {
      let rowsAbove = menu.items.prefix(targetIndex).reduce(6) { partial, item in
        partial + menuItemHeight(item)
      }
      return rowsAbove + menuItemHeight(menu.items[targetIndex]) / 2
    }

    private func menuItemHeight(_ item: NSMenuItem) -> CGFloat {
      item.isSeparatorItem ? 9 : 22
    }

    private func menuSize(for menu: NSMenu) -> NSSize {
      let measured = menu.size
      guard measured.width > 0, measured.height > 0 else {
        let height = menu.items.reduce(12) { partial, item in
          partial + menuItemHeight(item)
        }
        return NSSize(width: 220, height: height)
      }
      return measured
    }
  }

  final class ContextMenuHostView: NSView {
    weak var coordinator: Coordinator?
    private var eventMonitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      updateEventMonitor()
    }

    deinit {
      if let eventMonitor {
        NSEvent.removeMonitor(eventMonitor)
      }
    }

    private func updateEventMonitor() {
      if let eventMonitor {
        NSEvent.removeMonitor(eventMonitor)
        self.eventMonitor = nil
      }

      guard window != nil else { return }

      eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
        guard let self else { return event }
        return self.handleMouseDown(event)
      }
    }

    private func handleMouseDown(_ event: NSEvent) -> NSEvent? {
      guard event.window === window else { return event }
      guard isContextClick(event) else { return event }
      guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return event }
      guard coordinator?.hasMenuItems == true else { return event }

      coordinator?.showMenu(for: event, in: self)
      return nil
    }

    private func isContextClick(_ event: NSEvent) -> Bool {
      event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    }
  }
}

private final class QuickAccessContextMenuAction: NSObject {
  private let action: () -> Void

  init(_ action: @escaping () -> Void) {
    self.action = action
    super.init()
  }

  func perform() {
    action()
  }
}

enum QuickAccessContextMenuBuilder {
  @MainActor
  static func buildEntries(
    for item: QuickAccessItem,
    manager: QuickAccessManager,
    orderedEnabledActions: [QuickAccessActionKind],
    isActionAvailable: (QuickAccessActionKind) -> Bool,
    isActionEnabled: (QuickAccessActionKind) -> Bool,
    actionTitle: (QuickAccessActionKind) -> String,
    actionIcon: (QuickAccessActionKind) -> String,
    cardAnchor: QuickAccessCardAnchor,
    performAction: @escaping (QuickAccessActionKind) -> Void
  ) -> [QuickAccessContextMenuEntry] {
    let contextActions = orderedEnabledActions.filter(isActionAvailable)
    var entries: [QuickAccessContextMenuEntry] = []
    var insertedDestructiveSeparator = false

    for action in contextActions {
      if action.isContextMenuDestructiveGroup && !insertedDestructiveSeparator {
        if !entries.isEmpty {
          entries.append(.separator)
        }
        insertedDestructiveSeparator = true
      }

      if action == .optimize {
        entries.append(
          optimizeEntry(
            for: item,
            title: actionTitle(.optimize),
            icon: actionIcon(.optimize),
            isEnabled: isActionEnabled(.optimize),
            cardAnchor: cardAnchor
          )
        )
        continue
      }

      entries.append(
        .action(
          title: actionTitle(action),
          systemImage: actionIcon(action),
          isEnabled: isActionEnabled(action),
          action: { performAction(action) }
        )
      )

      if action == .edit, !item.isVideo {
        entries.append(contentsOf: composerEntries(for: item, manager: manager))
        entries.append(sendToAIEntry(for: item))
      }

      if action == .uploadToCloud, let automationsEntry = runAutomationEntry(for: item) {
        entries.append(automationsEntry)
      }
    }

    if !contextActions.contains(.edit), !item.isVideo {
      let destructiveIndex = entries.firstIndex { if case .separator = $0 { return true } else { return false } }
      let extras = composerEntries(for: item, manager: manager) + [sendToAIEntry(for: item)]
      entries.insert(contentsOf: extras, at: destructiveIndex ?? entries.endIndex)
    }

    if !contextActions.contains(.uploadToCloud), let automationsEntry = runAutomationEntry(for: item) {
      let destructiveIndex = entries.firstIndex { if case .separator = $0 { return true } else { return false } }
      entries.insert(automationsEntry, at: destructiveIndex ?? entries.endIndex)
    }

    return entries
  }

  @MainActor
  static func runCloudUpload(
    item: QuickAccessItem,
    manager: QuickAccessManager,
    reduceMotion: Bool,
    setUploading: @escaping (Bool) -> Void,
    setProgress: @escaping (Double) -> Void
  ) {
    setUploading(true)
    setProgress(0)
    manager.pauseCountdownForActivity(item.id)
    let uploadStartTime = Date()
    DiagnosticLogger.shared.log(
      .info,
      .cloud,
      "Quick access cloud upload started",
      context: [
        "fileName": item.url.lastPathComponent,
        "hasOldCloudKey": item.cloudKey == nil ? "false" : "true",
      ]
    )

    withAnimation(.easeOut(duration: 0.4)) {
      setProgress(0.8)
    }

    Task { @MainActor in
      defer {
        manager.resumeCountdownForActivity(item.id)
      }

      do {
        try await QuickAccessActionPerformer.shared.upload(item)
        let elapsed = Date().timeIntervalSince(uploadStartTime)
        let remainingDelay = max(0, 0.6 - elapsed)

        withAnimation(.easeIn(duration: 0.15)) {
          setProgress(1.0)
        }

        if remainingDelay > 0 {
          try? await Task.sleep(nanoseconds: UInt64(remainingDelay * 1_000_000_000))
        }

        setUploading(false)
        QuickAccessSound.copy.play(reduceMotion: reduceMotion)
        DiagnosticLogger.shared.log(
          .info,
          .cloud,
          "Quick access cloud upload completed",
          context: ["fileName": item.url.lastPathComponent]
        )
      } catch {
        setUploading(false)
        setProgress(0)
        DiagnosticLogger.shared.logError(
          .cloud,
          error,
          "Quick access cloud upload failed",
          context: ["fileName": item.url.lastPathComponent]
        )
      }
    }
  }

  @MainActor
  static func composerEntries(for item: QuickAccessItem, manager: QuickAccessManager) -> [QuickAccessContextMenuEntry] {
    let primaryURL = item.url
    let allImageURLs: [URL] = {
      var seen: Set<URL> = [primaryURL.standardizedFileURL]
      var ordered: [URL] = [primaryURL]
      for candidate in manager.items where !candidate.isVideo {
        let std = candidate.url.standardizedFileURL
        if seen.insert(std).inserted {
          ordered.append(candidate.url)
        }
        if ordered.count >= ComposerState.maxBentoImages { break }
      }
      return ordered
    }()
    return [
      .action(
        title: L10n.Composer.openSlicer,
        systemImage: "scissors",
        isEnabled: true,
        action: { ComposerWindowController.shared.openSlicer(imageURL: primaryURL) }
      ),
      .action(
        title: L10n.Composer.openBento,
        systemImage: "square.grid.2x2",
        isEnabled: true,
        action: { ComposerWindowController.shared.openBento(imageURLs: allImageURLs) }
      ),
    ]
  }

  @MainActor
  static func sendToAIEntry(for item: QuickAccessItem) -> QuickAccessContextMenuEntry {
    let imageURL = item.url
    return .submenu(
      title: "发送到 AI",
      systemImage: "cpu",
      isEnabled: true,
      makeEntries: {
        let targets = AISendService.installedTargets()
        var subEntries: [QuickAccessContextMenuEntry] = targets.map { target in
          .action(
            title: "发送至 \(target.displayName)",
            systemImage: "arrow.up.forward.app",
            isEnabled: true,
            action: { AISendService.sendImage(from: [imageURL], to: target) }
          )
        }
        if !subEntries.isEmpty {
          subEntries.append(.separator)
        }
        subEntries.append(
          .action(
            title: "复制 Agent 读图路径 (@path)",
            systemImage: "terminal",
            isEnabled: true,
            action: { AISendService.copyAgentCLIReference(for: imageURL) }
          )
        )
        return subEntries
      }
    )
  }

  @MainActor
  static func runAutomationEntry(for item: QuickAccessItem) -> QuickAccessContextMenuEntry? {
    guard let fileKind = AutomationFileKind.of(item.url) else { return nil }
    let automations = AutomationStore.shared.automations(for: .quickAccess, fileKind: fileKind)
    guard !automations.isEmpty else { return nil }
    return .submenu(
      title: L10n.Automations.runAutomationMenu,
      systemImage: "bolt",
      isEnabled: true,
      makeEntries: {
        automations.map { automation in
          .action(
            title: automation.displayName,
            systemImage: automation.symbol ?? "bolt",
            isEnabled: true,
            action: { AutomationTriggerActions.runFromQuickAccess(automation.id, item: item) }
          )
        }
      }
    )
  }

  @MainActor
  static func optimizeEntry(
    for item: QuickAccessItem,
    title: String,
    icon: String,
    isEnabled: Bool,
    cardAnchor: QuickAccessCardAnchor
  ) -> QuickAccessContextMenuEntry {
    .submenu(
      title: title,
      systemImage: icon,
      isEnabled: isEnabled,
      makeEntries: {
        let store = QuickAccessOptimizeStore.shared
        guard let plan = store.plan(for: item) else { return [] }
        var entries: [QuickAccessContextMenuEntry] = plan.levels.map { level in
          .option(
            title: QuickAccessOptimizeMenuFormatting.title(for: level),
            detail: level.dimensionsLabel,
            isChecked: level.fraction == plan.currentFraction,
            action: { store.applyReportingFailure(.level(level), to: item.id) }
          )
        }
        let presets = QuickAccessOptimizePresetStore.shared.presets
        if !presets.isEmpty {
          entries.append(.separator)
          entries += presets.map { preset in
            .option(
              title: preset.name,
              detail: preset.settings.summary(originalExtension: plan.fileExtension),
              isChecked: false,
              action: { store.applyReportingFailure(.custom(preset.settings), to: item.id) }
            )
          }
        }
        entries.append(.separator)
        entries.append(.option(
          title: L10n.QuickAccess.optimizeCustom,
          detail: nil,
          isChecked: false,
          action: {
            QuickAccessOptimizePanelController.shared.presentCustom(for: item, anchor: cardAnchor.screenFrame)
          }
        ))
        return entries
      }
    )
  }
}

extension QuickAccessItem {
  /// Creates NSItemProvider for drag & drop to external apps
  func dragItemProvider() -> NSItemProvider {
    let fileURL = self.url
    let provider = NSItemProvider(contentsOf: fileURL) ?? NSItemProvider()
    provider.suggestedName = fileURL.lastPathComponent
    return provider
  }
}

extension View {
  /// Conditionally applies a transformation to the view
  @ViewBuilder
  func `if`<Transform: View>(
    _ condition: Bool,
    transform: (Self) -> Transform
  ) -> some View {
    if condition {
      transform(self)
    } else {
      self
    }
  }
}
