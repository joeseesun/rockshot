//
//  ClipItemContextMenu.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（activate / copy / toggleSelection / toggleFavorite / requestDelete / openInEditor / reveal / addToDropShelf，
//           +PasteStack 的 addToPasteStack / copyAIOptimizedImage / copyMarkdown，以及 +CaptureGuard 的来源应用规则）；ClipPasteService.plainText；ClipTextTransform
//  [OUTPUT]: ClipItemContextMenu（按需 AppKit NSMenu 构建器 makeMenu(for:viewModel:) 与 SwiftUI 兼容视图）
//  [POS]: 剪贴板卡片与列表行共用的右键菜单。通过 NativeFileDragSourceNSView.menu(for:) 在用户真正右键时才按需构建 NSMenu，
//         彻底消除列表挂载、滚动与方向键切焦点期间 SwiftUI .contextMenu 宿主 NSView 包装开销与逐行意图扫描。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import SwiftUI

@MainActor
private final class ClipMenuActionTarget: NSObject {
  static let shared = ClipMenuActionTarget()

  @objc func invoke(_ sender: NSMenuItem) {
    (sender.representedObject as? ClipMenuActionBox)?.action()
  }
}

private final class ClipMenuActionBox {
  let action: @MainActor () -> Void

  init(_ action: @escaping @MainActor () -> Void) {
    self.action = action
  }
}

struct ClipItemContextMenu: View {
  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel

  /// 仅在用户右键点击某一行/卡片时按需生成原生 NSMenu，滚动与焦点切换期间零调用。
  @MainActor
  static func makeMenu(for item: ClipFeedItem, viewModel: ClipboardPanelViewModel) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false

    func addItem(_ title: String, symbol: String? = nil, action: @escaping @MainActor () -> Void) {
      let mi = NSMenuItem(title: title, action: #selector(ClipMenuActionTarget.invoke(_:)), keyEquivalent: "")
      mi.target = ClipMenuActionTarget.shared
      mi.representedObject = ClipMenuActionBox(action)
      if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
        mi.image = img
      }
      menu.addItem(mi)
    }

    func addSubmenu(_ title: String, build: (NSMenu) -> Void) {
      let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let sub = NSMenu(title: title)
      sub.autoenablesItems = false
      build(sub)
      parent.submenu = sub
      menu.addItem(parent)
    }

    func addSubItem(to sub: NSMenu, _ title: String, action: @escaping @MainActor () -> Void) {
      let mi = NSMenuItem(title: title, action: #selector(ClipMenuActionTarget.invoke(_:)), keyEquivalent: "")
      mi.target = ClipMenuActionTarget.shared
      mi.representedObject = ClipMenuActionBox(action)
      sub.addItem(mi)
    }

    let isSelected = viewModel.selectedIDs.contains(item.id)
    let batchCount = (isSelected && viewModel.selectedIDs.count > 1) ? viewModel.selectedIDs.count : nil
    let insight = ClipSmartIntentEngine.analyze(item)

    addItem(L10n.ClipboardLibrary.paste) { viewModel.activate(item) }
    if ClipVisualStyle.isImage(item) {
      addItem(L10n.ClipboardLibrary.viewLarge) { viewModel.openLightbox(item) }
    } else if ClipVisualStyle.isVideo(item) {
      addItem(L10n.ClipboardLibrary.preview) {
        viewModel.focusedID = item.id
        viewModel.previewItem = item
      }
    }
    addItem(L10n.ClipboardLibrary.pastePlain) { viewModel.activate(item, plainText: true) }
    menu.addItem(.separator())

    addItem(L10n.ClipboardLibrary.copy) { viewModel.copy(item) }
    addItem(L10n.ClipboardLibrary.copyPlain) { viewModel.copy(item, plainText: true) }
    if let cleaned = insight.cleanedURL {
      addItem("复制纯净链接（剥离 \(cleaned.strippedCount) 个追踪参数）") {
        viewModel.copyCleanURL(item)
      }
    }
    if let masked = insight.maskedSecrets {
      addItem("脱敏复制（隐藏 \(masked.secretCount) 处敏感凭证）") {
        viewModel.copyMaskedSecrets(item)
      }
    }
    if let json = insight.formattedJSON {
      addItem(json.isMinifying ? "复制压缩单行 JSON" : "复制格式化 JSON") {
        viewModel.copyFormattedJSON(item)
      }
    }

    if ClipVisualStyle.isImage(item) {
      addItem(L10n.Translate.quickAccessActionTitle, symbol: "translate") {
        viewModel.translateClipItem(item)
      }
      addItem("提取图中文字并复制") {
        viewModel.extractAndCopyImageText(item)
      }
      if insight.isTallSlicableImage {
        addItem("长图智能切片（小红书/社交比例）") {
          viewModel.openInSlicer(item)
        }
      }
      if viewModel.canCompareSelectedImages {
        addItem("找茬对比两张图片", symbol: "square.split.2x1") {
          viewModel.compareSelectedImages()
        }
      }
      if viewModel.canOpenSelectionInBento {
        addItem("合并提取图中文字", symbol: "doc.text.viewfinder") {
          viewModel.batchOCRSelectedImages()
        }
        addItem("送入拼图对比工作室 (Bento)") {
          viewModel.openSelectionInBento()
        }
      }
      addItem("导出为 PDF…", symbol: "doc.richtext") {
        viewModel.exportSelectedImagesAsPDF(fallbackItem: item)
      }
    } else if viewModel.canTranslateClipItem(item) {
      addItem(L10n.Translate.quickAccessActionTitle, symbol: "translate") {
        viewModel.translateClipItem(item)
      }
    }

    if viewModel.canCopyAIImage(item) {
      addItem(L10n.ClipboardLibrary.aiCopyImage) { viewModel.copyAIOptimizedImage(item) }
      addSubmenu("发送到 AI") { sub in
        for target in AISendService.installedTargets() {
          addSubItem(to: sub, "发送至 \(target.displayName)") {
            AISendService.sendClipItem(item, to: target) {
              ClipboardPanelController.shared.hide()
            }
          }
        }
        if case .capture(let record, _, _, _) = item, record.fileExists {
          sub.addItem(.separator())
          addSubItem(to: sub, "复制 Agent 读图路径 (@path)") {
            AISendService.copyAgentCLIReference(for: record.fileURL)
          }
        } else if case .clip(let record) = item {
          sub.addItem(.separator())
          addSubItem(to: sub, "复制 Agent 读图路径 (@path)") {
            if let materialized = viewModel.store.payloads.materializeShareableImageURL(
              id: record.id,
              createdAt: record.createdAt,
              fallbackFileURL: record.fileURLs.first
            ) {
              AISendService.copyAgentCLIReference(for: materialized)
            }
          }
        }
      }
    }

    if Self.offersMarkdown(item) {
      addItem(L10n.ClipboardLibrary.aiCopyMarkdown) { viewModel.copyMarkdown(item) }
    }
    if ClipPasteService.plainText(of: item)?.isEmpty == false {
      addSubmenu(L10n.ClipboardLibrary.transform) { sub in
        for transform in ClipTextTransform.allCases {
          addSubItem(to: sub, transform.title) { viewModel.copy(item, transform: transform) }
        }
      }
    }

    menu.addItem(.separator())
    addItem(batchCount.map { "\(L10n.ClipboardLibrary.stackAdd) (\($0))" } ?? L10n.ClipboardLibrary.stackAdd) {
      viewModel.addToPasteStack(item)
    }
    addItem(batchCount.map { "\(L10n.ClipboardLibrary.dropShelfAdd) (\($0))" } ?? L10n.ClipboardLibrary.dropShelfAdd) {
      viewModel.addToDropShelf(item)
    }
    addItem(isSelected ? L10n.ClipboardLibrary.deselect : L10n.ClipboardLibrary.select) {
      viewModel.toggleSelection(item)
    }
    addItem(item.isFavorite ? L10n.ClipboardLibrary.unfavorite : L10n.ClipboardLibrary.favorite) {
      viewModel.toggleFavorite(item)
    }
    addItem(L10n.ClipboardLibrary.editTags, symbol: "tag") { viewModel.tagEditorItem = item }

    if case .clip(let record) = item {
      if record.kind == .image || ClipVisualStyle.isVideo(item) {
        addItem(L10n.ClipboardLibrary.openInEditor) { viewModel.openInEditor(item) }
      }
      if record.kind == .link {
        addItem(L10n.ClipboardLibrary.openLink) { viewModel.openLink(item) }
      }
      if viewModel.canRevealInFinder(item) {
        addItem(L10n.ClipboardLibrary.revealInFinder) { viewModel.reveal(item) }
      }
    }
    if case .capture = item {
      addItem(L10n.ClipboardLibrary.openInEditor) { viewModel.openInEditor(item) }
      if viewModel.canRevealInFinder(item) {
        addItem(L10n.ClipboardLibrary.revealInFinder) { viewModel.reveal(item) }
      }
    }

    if let source = viewModel.manageableSourceApp(of: item) {
      menu.addItem(.separator())
      addSubmenu(L10n.ClipboardLibrary.guardAppRuleMenu(source.appName)) { sub in
        let imageBlocked = viewModel.isSourceAppImageExcluded(source.bundleID)
        let allBlocked = viewModel.isSourceAppExcluded(source.bundleID)
        addSubItem(
          to: sub,
          imageBlocked
            ? L10n.ClipboardLibrary.guardAllowImagesFromApp(source.appName)
            : L10n.ClipboardLibrary.guardIgnoreImagesFromApp(source.appName)
        ) {
          viewModel.toggleSourceAppImageExcluded(source)
        }
        addSubItem(
          to: sub,
          allBlocked
            ? L10n.ClipboardLibrary.guardAllowAllFromApp(source.appName)
            : L10n.ClipboardLibrary.guardIgnoreAllFromApp(source.appName)
        ) {
          viewModel.toggleSourceAppExcluded(source)
        }
      }
    }

    menu.addItem(.separator())
    addItem(batchCount.map(L10n.ClipboardLibrary.deleteCount) ?? L10n.ClipboardLibrary.delete) {
      viewModel.requestDelete(item)
    }
    return menu
  }

  var body: some View {
    let isSelected = viewModel.selectedIDs.contains(item.id)
    let batchCount = (isSelected && viewModel.selectedIDs.count > 1) ? viewModel.selectedIDs.count : nil
    let insight = ClipSmartIntentEngine.analyze(item)

    Button(L10n.ClipboardLibrary.paste) { viewModel.activate(item) }
    if ClipVisualStyle.isImage(item) {
      Button(L10n.ClipboardLibrary.viewLarge) { viewModel.openLightbox(item) }
    } else if ClipVisualStyle.isVideo(item) {
      Button(L10n.ClipboardLibrary.preview) {
        viewModel.focusedID = item.id
        viewModel.previewItem = item
      }
    }
    Button(L10n.ClipboardLibrary.pastePlain) { viewModel.activate(item, plainText: true) }
    Divider()
    Button(L10n.ClipboardLibrary.copy) { viewModel.copy(item) }
    Button(L10n.ClipboardLibrary.copyPlain) { viewModel.copy(item, plainText: true) }
    if let cleaned = insight.cleanedURL {
      Button("复制纯净链接（剥离 \(cleaned.strippedCount) 个追踪参数）") {
        viewModel.copyCleanURL(item)
      }
    }
    if let masked = insight.maskedSecrets {
      Button("脱敏复制（隐藏 \(masked.secretCount) 处敏感凭证）") {
        viewModel.copyMaskedSecrets(item)
      }
    }
    if let json = insight.formattedJSON {
      Button(json.isMinifying ? "复制压缩单行 JSON" : "复制格式化 JSON") {
        viewModel.copyFormattedJSON(item)
      }
    }
    if ClipVisualStyle.isImage(item) {
      Button {
        viewModel.translateClipItem(item)
      } label: {
        Label(L10n.Translate.quickAccessActionTitle, systemImage: "translate")
      }
      Button("提取图中文字并复制") {
        viewModel.extractAndCopyImageText(item)
      }
      if insight.isTallSlicableImage {
        Button("长图智能切片（小红书/社交比例）") {
          viewModel.openInSlicer(item)
        }
      }
      if viewModel.canCompareSelectedImages {
        Button {
          viewModel.compareSelectedImages()
        } label: {
          Label("找茬对比两张图片", systemImage: "square.split.2x1")
        }
      }
      if viewModel.canOpenSelectionInBento {
        Button {
          viewModel.batchOCRSelectedImages()
        } label: {
          Label("合并提取图中文字", systemImage: "doc.text.viewfinder")
        }
        Button("送入拼图对比工作室 (Bento)") {
          viewModel.openSelectionInBento()
        }
      }
      Button {
        viewModel.exportSelectedImagesAsPDF(fallbackItem: item)
      } label: {
        Label("导出为 PDF…", systemImage: "doc.richtext")
      }
    } else if viewModel.canTranslateClipItem(item) {
      Button {
        viewModel.translateClipItem(item)
      } label: {
        Label(L10n.Translate.quickAccessActionTitle, systemImage: "translate")
      }
    }
    if viewModel.canCopyAIImage(item) {
      Button(L10n.ClipboardLibrary.aiCopyImage) { viewModel.copyAIOptimizedImage(item) }
      Menu("发送到 AI") {
        ForEach(AISendService.installedTargets()) { target in
          Button("发送至 \(target.displayName)") {
            AISendService.sendClipItem(item, to: target) {
              ClipboardPanelController.shared.hide()
            }
          }
        }
        if case .capture(let record, _, _, _) = item, record.fileExists {
          Divider()
          Button("复制 Agent 读图路径 (@path)") {
            AISendService.copyAgentCLIReference(for: record.fileURL)
          }
        } else if case .clip(let record) = item,
                  let materialized = viewModel.store.payloads.materializeShareableImageURL(
                    id: record.id,
                    createdAt: record.createdAt,
                    fallbackFileURL: record.fileURLs.first
                  ) {
          Divider()
          Button("复制 Agent 读图路径 (@path)") {
            AISendService.copyAgentCLIReference(for: materialized)
          }
        }
      }
    }
    if Self.offersMarkdown(item) {
      Button(L10n.ClipboardLibrary.aiCopyMarkdown) { viewModel.copyMarkdown(item) }
    }
    if ClipPasteService.plainText(of: item)?.isEmpty == false {
      Menu(L10n.ClipboardLibrary.transform) {
        ForEach(ClipTextTransform.allCases) { transform in
          Button(transform.title) { viewModel.copy(item, transform: transform) }
        }
      }
    }
    Divider()
    Button(batchCount.map { "\(L10n.ClipboardLibrary.stackAdd) (\($0))" } ?? L10n.ClipboardLibrary.stackAdd) {
      viewModel.addToPasteStack(item)
    }
    Button(batchCount.map { "\(L10n.ClipboardLibrary.dropShelfAdd) (\($0))" } ?? L10n.ClipboardLibrary.dropShelfAdd) {
      viewModel.addToDropShelf(item)
    }
    Button(isSelected ? L10n.ClipboardLibrary.deselect : L10n.ClipboardLibrary.select) {
      viewModel.toggleSelection(item)
    }
    Button(item.isFavorite ? L10n.ClipboardLibrary.unfavorite : L10n.ClipboardLibrary.favorite) {
      viewModel.toggleFavorite(item)
    }
    Button(L10n.ClipboardLibrary.editTags) { viewModel.tagEditorItem = item }
    if case .clip(let record) = item {
      if record.kind == .image || ClipVisualStyle.isVideo(item) {
        Button(L10n.ClipboardLibrary.openInEditor) { viewModel.openInEditor(item) }
      }
      if record.kind == .link {
        Button(L10n.ClipboardLibrary.openLink) { viewModel.openLink(item) }
      }
      if viewModel.canRevealInFinder(item) {
        Button(L10n.ClipboardLibrary.revealInFinder) { viewModel.reveal(item) }
      }
    }
    if case .capture = item {
      Button(L10n.ClipboardLibrary.openInEditor) { viewModel.openInEditor(item) }
      if viewModel.canRevealInFinder(item) {
        Button(L10n.ClipboardLibrary.revealInFinder) { viewModel.reveal(item) }
      }
    }
    if let source = viewModel.manageableSourceApp(of: item) {
      Divider()
      Menu(L10n.ClipboardLibrary.guardAppRuleMenu(source.appName)) {
        let imageBlocked = viewModel.isSourceAppImageExcluded(source.bundleID)
        let allBlocked = viewModel.isSourceAppExcluded(source.bundleID)
        Button(
          imageBlocked
            ? L10n.ClipboardLibrary.guardAllowImagesFromApp(source.appName)
            : L10n.ClipboardLibrary.guardIgnoreImagesFromApp(source.appName)
        ) {
          viewModel.toggleSourceAppImageExcluded(source)
        }
        Button(
          allBlocked
            ? L10n.ClipboardLibrary.guardAllowAllFromApp(source.appName)
            : L10n.ClipboardLibrary.guardIgnoreAllFromApp(source.appName)
        ) {
          viewModel.toggleSourceAppExcluded(source)
        }
      }
    }
    Divider()
    // 右键落在多选内时删整组（同 Finder），先确认。
    Button(
      batchCount.map(L10n.ClipboardLibrary.deleteCount) ?? L10n.ClipboardLibrary.delete,
      role: .destructive
    ) {
      viewModel.requestDelete(item)
    }
  }

  /// 纯文本与富文本的 Markdown 就是它自己，不重复提供。
  static func offersMarkdown(_ item: ClipFeedItem) -> Bool {
    switch item {
    case .capture: return true
    case .clip(let record):
      switch record.kind {
      case .text, .richText: return false
      case .link, .code, .color, .image, .file: return true
      }
    }
  }
}
