//
//  ClipItemContextMenu.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel（activate / copy / toggleSelection / toggleFavorite / requestDelete / openInEditor / reveal / addToDropShelf，
//           +PasteStack 的 addToPasteStack / copyAIOptimizedImage / copyMarkdown，以及 +CaptureGuard 的来源应用规则）；ClipPasteService.plainText；ClipTextTransform
//  [OUTPUT]: ClipItemContextMenu（卡片与列表行共用的右键菜单）
//  [POS]: 从 ClipboardPanelView.swift 拆出的右键菜单，行数腾给搜索令牌与粘贴栈入口。
//         菜单只描述意图并调用视图模型；右键落在多选内时，删除、入栈与放入中转架都作用于整组（同 Finder）。
//         图片与截图额外提供「复制为 AI 优化图」，非纯文本提供「复制为 Markdown」，外部剪贴提供来源应用就地拉黑与仅屏蔽图片。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

struct ClipItemContextMenu: View {
  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel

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
      if viewModel.canOpenSelectionInBento {
        Button("送入拼图对比工作室 (Bento)") {
          viewModel.openSelectionInBento()
        }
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
        if case .capture(let record, _, _) = item, record.fileExists {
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
    if case .clip(let record) = item {
      Button(L10n.ClipboardLibrary.editTags) { viewModel.tagEditorItem = item }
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
