//
//  ClipboardPanelViewModel+SmartActions.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel、ClipSmartIntentEngine、ClipboardHelper、ComposerWindowController、OCRService、TranslationCardManager、ColorPickerFormat、AppToastManager
//  [OUTPUT]: ClipboardPanelViewModel 灵动动作扩展（净链/脱敏/时间戳/JSON/OCR 即时提字/长图切片/Bento 拼图对比/即敲即算）与配套轻量 UI 组件
//  [POS]: Features/ClipboardLibrary 的高惊喜感交互层，将底层意图引擎、结构化 OCR 与 Composer 工作室无缝接入面板主循环。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import ImageIO
import SwiftUI

extension ClipboardPanelViewModel {
  var activeSearchHighlightWords: [String] {
    guard !queryText.isEmpty else { return [] }
    return ClipSmartQuery(queryText).base.highlightWords
  }

  var quickCalculation: ClipQuickCalculation? {
    ClipSmartIntentEngine.evaluateQuickQuery(queryText)
  }

  func copySmartString(_ value: String, toastMessage: String, markItem: ClipFeedItem? = nil) {
    guard !value.isEmpty else { return }
    ClipboardHelper.copyText(value, skipClipboardLibrary: true)
    if let markItem {
      markCopied(markItem)
    }
    AppToastManager.shared.show(
      message: toastMessage,
      style: .success,
      duration: 1.5,
      variant: .compact
    )
  }

  @discardableResult
  func activateQuickCalculation() -> Bool {
    guard let calc = quickCalculation else { return false }
    ClipboardHelper.copyText(calc.formattedResult, skipClipboardLibrary: false)
    AppToastManager.shared.show(
      message: "已复制计算结果：\(calc.formattedResult)",
      style: .success,
      duration: 1.5,
      variant: .compact
    )
    closeRequests.send()
    return true
  }

  @discardableResult
  func copyCleanURL(_ item: ClipFeedItem? = nil) -> Bool {
    guard let target = item ?? focusedItem else { return false }
    let insight = ClipSmartIntentEngine.analyze(target)
    guard let cleaned = insight.cleanedURL else { return false }
    copySmartString(
      cleaned.url,
      toastMessage: "已复制纯净链接（剥离 \(cleaned.strippedCount) 个追踪参数）",
      markItem: target
    )
    return true
  }

  @discardableResult
  func copyMaskedSecrets(_ item: ClipFeedItem? = nil) -> Bool {
    guard let target = item ?? focusedItem else { return false }
    let insight = ClipSmartIntentEngine.analyze(target)
    guard let masked = insight.maskedSecrets else { return false }
    copySmartString(
      masked.maskedText,
      toastMessage: "已脱敏复制（隐藏 \(masked.secretCount) 处敏感凭证）",
      markItem: target
    )
    return true
  }

  @discardableResult
  func copyFormattedJSON(_ item: ClipFeedItem? = nil) -> Bool {
    guard let target = item ?? focusedItem else { return false }
    let insight = ClipSmartIntentEngine.analyze(target)
    guard let json = insight.formattedJSON else { return false }
    copySmartString(
      json.output,
      toastMessage: json.isMinifying ? "已复制单行压缩 JSON" : "已复制格式化 JSON",
      markItem: target
    )
    return true
  }

  /// 一键提取图片或截图中的文字：已有索引 0ms 直拷；未识别时当场跑本机 Vision 识别、写回索引并复制。
  func extractAndCopyImageText(_ item: ClipFeedItem? = nil) {
    guard let target = item ?? focusedItem, ClipVisualStyle.isImage(target) else { return }

    let existingText: String?
    switch target {
    case .clip(let record):
      existingText = record.ocrText
    case .capture(_, let recognizedText, _, _):
      existingText = recognizedText
    }
    if let existingText, !existingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      copySmartString(existingText, toastMessage: "已复制图中文字（\(existingText.count) 字）", markItem: target)
      return
    }

    let payloads = ClipLibraryStore.shared.payloads
    Task { @MainActor in
      let cgImage: CGImage? = await Task.detached(priority: .userInitiated) {
        switch target {
        case .capture(let record, _, _, _):
          guard let source = CGImageSourceCreateWithURL(record.fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
          }
          return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        case .clip(let record):
          if let firstFile = record.fileURLs.first,
             let src = CGImageSourceCreateWithURL(firstFile as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
             let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) {
            return img
          }
          for url in payloads.imageRepresentationURLs(id: record.id) {
            if let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) {
              return img
            }
          }
          return nil
        }
      }.value

      guard let cgImage else {
        AppToastManager.shared.show(message: "无法读取该图片", style: .warning, duration: 1.6, variant: .compact)
        return
      }

      let recognized = (try? await OCRService.shared.recognizeWithVision(OCRRequest(image: cgImage)).text)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !recognized.isEmpty else {
        AppToastManager.shared.show(message: "图中未检测到可识别文字", style: .info, duration: 1.6, variant: .compact)
        return
      }

      switch target {
      case .clip(let record):
        ClipLibraryStore.shared.setOCRText(recognized, for: record.id)
      case .capture(let record, _, _, _):
        ClipLibraryStore.shared.setCaptureText(recognized, for: record.id)
      }
      self.copySmartString(recognized, toastMessage: "已提取并复制图中文字（\(recognized.count) 字）", markItem: target)
    }
  }

  func canTranslateClipItem(_ item: ClipFeedItem) -> Bool {
    if ClipVisualStyle.isImage(item) { return true }
    if ClipVisualStyle.isVideo(item) { return false }
    guard let plain = ClipPasteService.plainText(of: item)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
      return false
    }
    return !plain.isEmpty
  }

  /// 纯文字使用可编辑翻译卡片。图片使用原图和文字坐标，已有的 OCR 索引仅在原图不可读时回退使用。
  func translateClipItem(_ item: ClipFeedItem? = nil) {
    guard let target = item ?? focusedItem else { return }
    let pointer = NSEvent.mouseLocation
    let anchor = CGRect(x: pointer.x, y: pointer.y, width: 1, height: 1)
    let appName = target.sourceAppName

    if !ClipVisualStyle.isImage(target) {
      guard let plain = ClipPasteService.plainText(of: target)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !plain.isEmpty else { return }
      closeRequests.send()
      TranslationCardManager.shared.present(sourceText: plain, anchorRect: anchor, sourceAppName: appName)
      return
    }

    let existingText: String?
    switch target {
    case .clip(let record):
      existingText = record.ocrText
    case .capture(_, let recognizedText, _, _):
      existingText = recognizedText
    }
    let payloads = ClipLibraryStore.shared.payloads
    Task { @MainActor in
      let cgImage: CGImage? = await Task.detached(priority: .userInitiated) {
        switch target {
        case .capture(let record, _, _, _):
          guard let source = CGImageSourceCreateWithURL(record.fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
          }
          return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        case .clip(let record):
          if let firstFile = record.fileURLs.first,
             let src = CGImageSourceCreateWithURL(firstFile as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
             let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) {
            return img
          }
          for url in payloads.imageRepresentationURLs(id: record.id) {
            if let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) {
              return img
            }
          }
          return nil
        }
      }.value

      if let cgImage {
        self.closeRequests.send()
        let image = NSImage(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
        TranslationCardManager.shared.presentImage(image, anchorRect: anchor, sourceAppName: appName)
      } else if let text = existingText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
        self.closeRequests.send()
        TranslationCardManager.shared.present(sourceText: text, anchorRect: anchor, sourceAppName: appName)
      } else {
        AppToastManager.shared.show(message: L10n.AnnotateTranslate.imageUnavailable, style: .warning, duration: 1.6, variant: .compact)
      }
    }
  }

  /// 物化单条图片/截图的本地文件 URL（供 Bento 拼图对比与长图切片共用）。
  func materializedImageURL(for item: ClipFeedItem) -> URL? {
    switch item {
    case .capture(let record, _, _, _) where record.captureType != .video && record.fileExists:
      return record.fileURL
    case .clip(let record) where record.kind == .image:
      return store.payloads.materializeShareableImageURL(
        id: record.id,
        createdAt: record.createdAt,
        fallbackFileURL: record.fileURLs.first
      )
    default:
      return nil
    }
  }

  var bentoCandidateItems: [ClipFeedItem] {
    let candidates = !selectedIDs.isEmpty ? selectedItems : []
    return candidates.filter(ClipVisualStyle.isImage)
  }

  var canOpenSelectionInBento: Bool {
    bentoCandidateItems.count >= 2
  }

  var canCompareSelectedImages: Bool {
    bentoCandidateItems.count == 2
  }

  @discardableResult
  func compareSelectedImages() -> Bool {
    let candidates = bentoCandidateItems
    guard candidates.count == 2 else { return false }
    guard let firstURL = materializedImageURL(for: candidates[0]),
          let secondURL = materializedImageURL(for: candidates[1]) else {
      return false
    }
    closeRequests.send()
    ScreenshotComparisonWindowController.shared.open(
      first: ComparisonImageItem(url: firstURL, title: candidates[0].title),
      second: ComparisonImageItem(url: secondURL, title: candidates[1].title)
    )
    return true
  }

  @discardableResult
  func batchOCRSelectedImages() -> Bool {
    let candidates = bentoCandidateItems
    guard candidates.count >= 2 else { return false }
    let items = candidates.enumerated().compactMap { index, candidate -> BatchOCRPageItem? in
      guard let url = materializedImageURL(for: candidate) else { return nil }
      return BatchOCRPageItem(index: index, url: url, title: candidate.title)
    }
    guard items.count >= 2 else { return false }
    closeRequests.send()
    BatchOCRWindowController.shared.open(items: items)
    return true
  }

  @discardableResult
  func exportSelectedImagesAsPDF(fallbackItem: ClipFeedItem? = nil) -> Bool {
    let candidates: [ClipFeedItem]
    if !bentoCandidateItems.isEmpty {
      candidates = bentoCandidateItems
    } else if let fallbackItem, ClipVisualStyle.isImage(fallbackItem) {
      candidates = [fallbackItem]
    } else {
      return false
    }
    let items = candidates.compactMap { candidate -> SearchablePDFExportSourceItem? in
      guard let url = materializedImageURL(for: candidate) else { return nil }
      return SearchablePDFExportSourceItem(url: url, title: candidate.title, redactedPixelRects: [])
    }
    guard !items.isEmpty else { return false }
    closeRequests.send()
    SearchablePDFExportSheetController.shared.present(
      items: items,
      defaultFileName: items.count == 1 ? items[0].title : "Rockshot_Export"
    )
    return true
  }

  @discardableResult
  func openSelectionInBento() -> Bool {
    let urls = Array(bentoCandidateItems.prefix(5).compactMap(materializedImageURL(for:)))
    guard urls.count >= 2 else { return false }
    closeRequests.send()
    ComposerWindowController.shared.openBento(imageURLs: urls)
    return true
  }

  @discardableResult
  func openInSlicer(_ item: ClipFeedItem? = nil) -> Bool {
    guard let target = item ?? focusedItem,
          ClipVisualStyle.isImage(target),
          let url = materializedImageURL(for: target)
    else { return false }
    closeRequests.send()
    ComposerWindowController.shared.openSlicer(imageURL: url)
    return true
  }

  /// 随当前焦点内容自适应的底部轻量捷径提示（复用预计算 displayMeta，零正则扫描热路径）。
  var contextualShortcutsSummary: [(key: String, label: String)] {
    let item = focusedItem
    let isEmpty = (item == nil)
    if cachedContextualHintsEmpty == isEmpty,
       cachedContextualHintsKey == item?.id,
       cachedContextualHintsTitle == item?.title,
       !cachedContextualHints.isEmpty {
      return cachedContextualHints
    }

    let computed: [(key: String, label: String)]
    if let item {
      let meta = displayMeta(for: item)
      let revealable = canRevealInFinder(item)
      var hints: [(String, String)] = [("⏎", "粘贴"), ("␣", meta.isImage ? "大图" : "预览")]
      if meta.isImage {
        let isTall = item.pixelDimensions.map { $0.width > 0 && $0.height >= 900 && Double($0.height) / Double($0.width) >= 1.6 } ?? false
        hints.append(isTall ? ("⌘⇧K", "长图切片") : ("⌘E", "标注"))
        hints.append(("⌘⇧E", "中转架"))
        hints.append(revealable ? ("⌘R", "访达") : ("⌘⇧O", "提取文字"))
        computed = Array(hints.prefix(5))
      } else {
        if case .clip(let record) = item, let rawText = record.plainText {
          if record.kind == .link || rawText.hasPrefix("http://") || rawText.hasPrefix("https://") {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if ClipSmartIntentEngine.cleanTrackingURL(trimmed) != nil {
              hints.append(("⌘⇧U", "净化链接"))
            }
          }
          if meta.hasHighRiskSecret {
            hints.append(("⌘⇧D", "脱敏复制"))
          }
          let trimmedLead = rawText.drop(while: \.isWhitespace).first
          if trimmedLead == "{" || trimmedLead == "[" {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let json = ClipSmartIntentEngine.toggleJSONFormatting(trimmed) {
              hints.append(("⌘⇧J", json.isMinifying ? "压缩JSON" : "美化JSON"))
            }
          }
        }
        hints.append(("⌘⇧E", "中转架"))
        if revealable {
          hints.append(("⌘R", "访达"))
        }
        if hints.count < 5 {
          hints.append(("⌥⏎", "纯文本"))
        }
        if hints.count < 5 {
          hints.append(("⌘⇧S", "入粘贴栈"))
        }
        computed = Array(hints.prefix(5))
      }
    } else {
      computed = [("⏎", "复制结果"), ("/", "智能筛选"), ("Esc", "关闭")]
    }

    cachedContextualHintsEmpty = isEmpty
    cachedContextualHintsKey = item?.id
    cachedContextualHintsTitle = item?.title
    cachedContextualHints = computed
    return computed
  }
}

// ============================================================
// MARK: - Smart UI Components
// ============================================================

/// 搜索框下方的即敲即算结果条：点击或回车即可复制结果。
struct ClipQuickMathBanner: View {
  let calculation: ClipQuickCalculation
  let onCopy: () -> Void

  var body: some View {
    Button(action: onCopy) {
      HStack(spacing: 10) {
        Image(systemName: "function")
          .font(.system(size: 12.5, weight: .bold))
          .foregroundStyle(Color.accentColor)
          .frame(width: 22, height: 22)
          .background(Color.accentColor.opacity(0.14), in: Radius.controlRect(forHeight: 22))

        Text("\(calculation.expression) =")
          .font(.system(size: 12.5, design: .monospaced))
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Text(calculation.formattedResult)
          .font(.system(size: 15, weight: .bold, design: .monospaced))
          .foregroundStyle(.primary)

        if let hint = calculation.secondaryHint {
          Text(hint)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(.tertiary)
        }

        Spacer(minLength: 8)

        Text("点击或按 ⌘⏎ 复制")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(Color.primary.opacity(0.06), in: Capsule())
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 7)
      .contentShape(Rectangle())
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.99))
    .background(Color.accentColor.opacity(0.06))
  }
}

/// 截图/图片卡片命中 OCR 文字时的透视摘要胶囊。
struct ClipOCRMatchBadge: View {
  let snippet: String

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: "text.viewfinder")
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundStyle(.cyan)
      Text(snippet)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.white)
        .lineLimit(1)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 3)
    .background(Capsule(style: .continuous).fill(Color.black.opacity(0.72)))
    .padding(5)
    .allowsHitTesting(false)
  }
}

/// 预览面板中的灵动意图动作与透视信息条。
struct ClipSmartInsightView: View {
  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel

  var body: some View {
    let insight = ClipSmartIntentEngine.analyze(item)
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        if let cleaned = insight.cleanedURL {
          actionPill(icon: "link", title: "复制纯净链接 (-\(cleaned.strippedCount))", tint: .blue) {
            viewModel.copyCleanURL(item)
          }
        }
        if let masked = insight.maskedSecrets {
          actionPill(icon: "eye.slash", title: "脱敏复制 (\(masked.secretCount) 处凭证)", tint: .orange) {
            viewModel.copyMaskedSecrets(item)
          }
        }
        if let json = insight.formattedJSON {
          actionPill(icon: "curlybraces", title: json.isMinifying ? "压缩单行 JSON" : "格式化 JSON", tint: .purple) {
            viewModel.copyFormattedJSON(item)
          }
        }
        if ClipVisualStyle.isImage(item) {
          actionPill(icon: "translate", title: L10n.Translate.quickAccessActionTitle, tint: .indigo) {
            viewModel.translateClipItem(item)
          }
          actionPill(icon: "text.viewfinder", title: "提取图中文字", tint: .cyan) {
            viewModel.extractAndCopyImageText(item)
          }
        } else if viewModel.canTranslateClipItem(item) {
          actionPill(icon: "translate", title: L10n.Translate.quickAccessActionTitle, tint: .indigo) {
            viewModel.translateClipItem(item)
          }
        }
        if insight.isTallSlicableImage {
          actionPill(icon: "scissors", title: "长图智能切片", tint: .pink) {
            viewModel.openInSlicer(item)
          }
        }
      }

      if let ts = insight.decodedTimestamp {
        HStack(spacing: 8) {
          Image(systemName: "clock")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
          Text("本地时间：\(ts.localDisplay)")
            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
          Button("复制时间") {
            viewModel.copySmartString(ts.localDisplay, toastMessage: "已复制可读时间", markItem: item)
          }
          .controlSize(.mini)
          Button("复制 ISO8601") {
            viewModel.copySmartString(ts.iso8601, toastMessage: "已复制 ISO8601 时间", markItem: item)
          }
          .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: Radius.rect(Radius.tile))
      }

      if let jwt = insight.decodedJWTPayload {
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Label("JWT Payload（本地离线解析）", systemImage: "lock.open.display")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(.secondary)
            Spacer()
            Button("复制 Payload") {
              viewModel.copySmartString(jwt, toastMessage: "已复制 JWT Payload", markItem: item)
            }
            .controlSize(.mini)
          }
          Text(jwt)
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.primary.opacity(0.04), in: Radius.rect(Radius.tile))
        }
      }
    }
  }

  private func actionPill(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: icon)
          .font(.system(size: 11, weight: .semibold))
        Text(title)
          .font(.system(size: 11.5, weight: .semibold))
      }
      .foregroundStyle(tint)
      .padding(.horizontal, 9)
      .padding(.vertical, 4.5)
      .background(tint.opacity(0.13), in: Capsule(style: .continuous))
    }
    .buttonStyle(ClipPressStyle())
  }
}

/// 颜色预览面板的全色域一键复制工作台（复用 ColorPickerFormat）。
struct ClipColorFormatStudio: View {
  let rawColorString: String
  let item: ClipFeedItem
  @ObservedObject var viewModel: ClipboardPanelViewModel

  var body: some View {
    let nsColor = ClipColorParser.parse(rawColorString)?.usingColorSpace(.sRGB)
    HStack(alignment: .top, spacing: 16) {
      Radius.rect(Radius.card)
        .fill(Color(nsColor: nsColor ?? .clear))
        .frame(width: 108, height: 108)
        .overlay(Radius.rect(Radius.card).stroke(Color.primary.opacity(0.14)))

      if let nsColor {
        let pickerColor = ColorPickerColor(
          red: UInt8((nsColor.redComponent * 255).rounded().clamped(to: 0...255)),
          green: UInt8((nsColor.greenComponent * 255).rounded().clamped(to: 0...255)),
          blue: UInt8((nsColor.blueComponent * 255).rounded().clamped(to: 0...255))
        )
        VStack(alignment: .leading, spacing: 5) {
          ForEach([ColorPickerFormat.hex, .rgb, .hsl, .oklch, .swiftUI]) { fmt in
            let formatted = fmt.string(for: pickerColor)
            Button {
              viewModel.copySmartString(formatted, toastMessage: "已复制 \(fmt.title)：\(formatted)", markItem: item)
            } label: {
              HStack(spacing: 8) {
                Text(fmt.title)
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(.secondary)
                  .frame(width: 48, alignment: .leading)
                Text(formatted)
                  .font(.system(size: 12.5, design: .monospaced))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "doc.on.doc")
                  .font(.system(size: 10.5))
                  .foregroundStyle(.tertiary)
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 3.5)
              .background(Color.primary.opacity(0.045), in: Radius.rect(Radius.controlXS))
              .contentShape(Rectangle())
            }
            .buttonStyle(ClipPressStyle(pressedScale: 0.98))
          }
        }
      }
    }
  }
}

private extension Double {
  func clamped(to range: ClosedRange<Double>) -> Double {
    min(max(self, range.lowerBound), range.upperBound)
  }
}

/// 面板底部常驻状态栏右侧的自适应快捷键键帽提示条（Equatable 隔离 + 定高单叶子节点 Canvas 直绘，切焦点零父容器重排）。
struct ClipContextualShortcutHUD: View, Equatable {
  let hints: [(key: String, label: String)]

  static func == (lhs: ClipContextualShortcutHUD, rhs: ClipContextualShortcutHUD) -> Bool {
    guard lhs.hints.count == rhs.hints.count else { return false }
    for idx in lhs.hints.indices {
      if lhs.hints[idx].key != rhs.hints[idx].key || lhs.hints[idx].label != rhs.hints[idx].label {
        return false
      }
    }
    return true
  }

  var body: some View {
    Canvas(rendersAsynchronously: false) { context, size in
      let midY = size.height * 0.5
      var cursorRight = size.width
      for pair in hints.reversed() {
        let label = context.resolve(Text(pair.label).font(.system(size: 11)).foregroundColor(.secondary))
        let labelSize = label.measure(in: CGSize(width: 90, height: 18))
        let key = context.resolve(Text(pair.key).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundColor(.secondary))
        let keySize = key.measure(in: CGSize(width: 60, height: 16))
        let keyBoxWidth = keySize.width + 9
        let totalItemWidth = keyBoxWidth + 4 + labelSize.width
        guard cursorRight - totalItemWidth >= 0 else { break }

        context.draw(label, at: CGPoint(x: cursorRight, y: midY), anchor: .trailing)
        cursorRight -= (labelSize.width + 4)

        let keyRect = CGRect(x: cursorRight - keyBoxWidth, y: midY - 8, width: keyBoxWidth, height: 16)
        context.fill(Path(roundedRect: keyRect, cornerRadius: 4, style: .continuous), with: .color(Color.primary.opacity(0.075)))
        context.draw(key, at: CGPoint(x: keyRect.midX, y: midY), anchor: .center)
        cursorRight -= (keyBoxWidth + 10)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: 20)
    .allowsHitTesting(false)
  }
}
