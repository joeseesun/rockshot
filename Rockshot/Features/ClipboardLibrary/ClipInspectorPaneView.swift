//
//  ClipInspectorPaneView.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel、ClipPanelFocusState、ClipFeedItem、ClipDisplayMeta、
//           ClipThumbnailCache（纯内存读取与后台解码）、ClipSmartIntentEngine、ColorPickerFormat、
//           ClipCardAccessoriesView（ClipTagChips / ClipPressStyle）
//  [OUTPUT]: ClipInspectorPaneContainerView（焦点隔离订阅容器）、ClipInspectorPaneView（列表模式右侧 Raycast 式实时分栏预览）
//  [POS]: 剪贴板面板列表模式的右侧实时检视栏（宽 276pt）。
//         仅 ClipInspectorPaneContainerView 订阅 focusState，上下键切焦点时左侧列表与分类栏 0 次重算；
//         头部与元数据表采用定高单叶子节点 Canvas 直绘，底部快捷动作栏按 canReveal Equatable 隔离，
//         内部挂载 0 个 NSTrackingArea、0 个嵌套 NSScrollView、禁用 .textSelection(.enabled)；
//         高清图解码与灵动意图分析经 45ms DispatchWorkItem 防抖在连按方向键时零 Task 分配自动取消，守住 < 5ms/step 硬门禁。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import SwiftUI
@MainActor
private final class ClipInspectorEnrichmentLoader: ObservableObject {
  struct Snapshot {
    let itemID: UUID
    var thumbnail: NSImage?, hiResImage: NSImage?, durationText: String?, insight: ClipSmartInsight?, ocrSnippet: String?
  }

  @Published private(set) var snapshot: Snapshot?
  private var requestedID: UUID?
  private var debounceWork: DispatchWorkItem?
  private var activeTask: Task<Void, Never>?
  func schedule(item: ClipFeedItem, meta: ClipDisplayMeta, payloads: ClipPayloadStore) -> Bool {
    guard requestedID != item.id else { return true }
    requestedID = item.id
    debounceWork?.cancel()
    activeTask?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.requestedID == item.id else { return }
        self.activeTask = Task { @MainActor [weak self] in await self?.load(item: item, meta: meta, payloads: payloads) }
      }
    }
    debounceWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: work)
    return true
  }

  func cancelAll() {
    debounceWork?.cancel(); debounceWork = nil
    activeTask?.cancel(); activeTask = nil
  }
  private func load(item: ClipFeedItem, meta: ClipDisplayMeta, payloads: ClipPayloadStore) async {
    var thumb: NSImage?
    var hiRes: NSImage?
    var durationText: String?
    if meta.isVisualMedia {
      let loaded = await ClipThumbnailCache.shared.loadThumbnailIfNeeded(for: item)
      guard !Task.isCancelled, requestedID == item.id else { return }
      thumb = loaded.thumbnail
      if meta.isVideo {
        durationText = ClipThumbnailCache.shared.videoDuration(for: item).map(ClipVisualStyle.formatDuration)
      } else if meta.isImage {
        hiRes = await Self.decodeHiResImage(for: item, payloads: payloads)
        guard !Task.isCancelled, requestedID == item.id else { return }
      }
    }
    let insight = ClipSmartIntentEngine.analyze(item)
    let rawOCR: String? = switch item {
    case .clip(let r): r.ocrText
    case .capture(_, let text, _, _): text
    }
    let trimmed = rawOCR?.trimmingCharacters(in: .whitespacesAndNewlines)
    let snippet = (trimmed?.isEmpty == false) ? String(trimmed!.prefix(240)) : nil
    guard !Task.isCancelled, requestedID == item.id else { return }
    snapshot = Snapshot(itemID: item.id, thumbnail: thumb, hiResImage: hiRes, durationText: durationText, insight: insight, ocrSnippet: snippet)
  }
  private static func decodeHiResImage(for item: ClipFeedItem, payloads: ClipPayloadStore) async -> NSImage? {
    switch item {
    case .capture(let record, _, _, _):
      let url = record.fileURL
      return await Task.detached(priority: .utility) { ClipThumbnailCache.decodeImage(at: url, maxPixelSize: 960) }.value
    case .clip(let record) where record.kind == .image:
      let clipID = record.id
      let fallbackURL = record.fileURLs.first
      return await Task.detached(priority: .utility) {
        if let repURL = payloads.imageRepresentationURLs(id: clipID).first,
           let decoded = ClipThumbnailCache.decodeImage(at: repURL, maxPixelSize: 960) {
          return decoded
        }
        return fallbackURL.flatMap { ClipThumbnailCache.decodeImage(at: $0, maxPixelSize: 960) }
      }.value
    default:
      return nil
    }
  }
}

struct ClipInspectorPaneContainerView: View {
  let viewModel: ClipboardPanelViewModel
  @ObservedObject var focusState: ClipPanelFocusState
  @ObservedObject var inspectorSync: ClipInspectorSyncState
  var body: some View {
    let _ = inspectorSync.revision
    if let item = focusState.focusedID.flatMap(viewModel.item(for:)) ?? viewModel.flatItems.first {
      ClipInspectorPaneView(item: item, meta: viewModel.displayMeta(for: item), isJustCopied: inspectorSync.lastCopiedID == item.id, canReveal: viewModel.canRevealInFinder(item), viewModel: viewModel)
    } else {
      Color.clear
    }
  }
}

struct ClipInspectorPaneView: View {
  let item: ClipFeedItem
  let meta: ClipDisplayMeta
  let isJustCopied: Bool
  let canReveal: Bool
  let viewModel: ClipboardPanelViewModel

  @StateObject private var loader = ClipInspectorEnrichmentLoader()
  private var activeDeferred: ClipInspectorEnrichmentLoader.Snapshot? { loader.snapshot?.itemID == item.id ? loader.snapshot : nil }

  var body: some View {
    let _ = loader.schedule(item: item, meta: meta, payloads: viewModel.store.payloads)
    VStack(spacing: 0) {
      inspectorHeaderCanvas
      hairline(0.07)
      VStack(alignment: .leading, spacing: 10) {
        previewContent
        if let insight = activeDeferred?.insight, insight.hasAnyInsight || meta.isImage {
          deferredSmartPills(insight: insight)
        }
        if let ocr = activeDeferred?.ocrSnippet, !ocr.isEmpty {
          ocrPreviewCard(ocr)
        }
        Spacer(minLength: 0)
        metadataSection
      }
      .padding(12)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      hairline(0.07)
      ClipInspectorQuickActionsBar(canReveal: canReveal, viewModel: viewModel).equatable()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onDisappear { loader.cancelAll() }
  }

  private func hairline(_ opacity: Double) -> some View {
    Rectangle().fill(Color.primary.opacity(opacity)).frame(height: 0.5)
  }

  private var inspectorHeaderCanvas: some View {
    Canvas(rendersAsynchronously: false) { context, size in
      let midY = size.height * 0.5
      let badge = ClipThumbnailCache.shared.kindBadge(iconName: meta.iconName, nsTint: meta.badgeNSTint, size: 22)
      context.draw(Image(nsImage: badge), in: CGRect(x: 12, y: midY - 11, width: 22, height: 22))
      var cursorX: CGFloat = 41
      let titleText = context.resolve(Text(meta.typeTitle).font(.system(size: 13, weight: .semibold)).foregroundColor(.primary))
      let titleSize = titleText.measure(in: CGSize(width: 140, height: 20))
      context.draw(titleText, at: CGPoint(x: cursorX, y: midY), anchor: .leading)
      cursorX += titleSize.width + 6
      if item.isFavorite {
        let star = context.resolve(Text(Image(systemName: "star.fill")).font(.system(size: 10.5)).foregroundColor(.yellow))
        context.draw(star, at: CGPoint(x: cursorX, y: midY), anchor: .leading)
        cursorX += 15
      }
      if case .clip(let record) = item, record.useCount > 0 {
        let reuse = context.resolve(Text(L10n.ClipboardLibrary.compactUseCount(record.useCount + 1)).font(.system(size: 10.5, weight: .medium, design: .rounded)).foregroundColor(.secondary))
        let rSize = reuse.measure(in: CGSize(width: 48, height: 16))
        let pill = CGRect(x: cursorX, y: midY - 7.5, width: rSize.width + 9, height: 15)
        context.fill(Path(roundedRect: pill, cornerRadius: 7.5, style: .continuous), with: .color(Color.primary.opacity(0.06)))
        context.draw(reuse, at: CGPoint(x: pill.midX, y: midY), anchor: .center)
        cursorX += pill.width + 5
      }
      if meta.hasHighRiskSecret, let warn = ClipThumbnailCache.shared.cachedSecretWarningIcon() {
        context.draw(Image(nsImage: warn), in: CGRect(x: cursorX, y: midY - 6, width: 13, height: 12))
      }
      if isJustCopied {
        let copied = context.resolve(Text(L10n.ClipboardLibrary.copied).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.green))
        let cSize = copied.measure(in: CGSize(width: 80, height: 18))
        let pill = CGRect(x: size.width - 12 - (cSize.width + 12), y: midY - 9, width: cSize.width + 12, height: 18)
        context.fill(Path(roundedRect: pill, cornerRadius: 9, style: .continuous), with: .color(Color.green.opacity(0.14)))
        context.draw(copied, at: CGPoint(x: pill.midX, y: midY), anchor: .center)
      }
    }
    .frame(height: 40)
  }

  @ViewBuilder
  private var previewContent: some View {
    if meta.isVisualMedia { visualMediaPreview }
    else if case .clip(let record) = item {
      switch record.kind {
      case .color: colorSwatchPreview
      case .file: fileListPreview(record)
      case .text, .code, .richText, .link: textBlockPreview(record)
      case .image: visualMediaPreview
      }
    }
  }

  private func textBlockPreview(_ record: ClipRecord) -> some View {
    let raw = record.plainText ?? record.title
    let probe = meta.isWhitespaceOnly ? Substring(meta.cardTitle) : raw.prefix(2001)
    let exceedsLimit = !meta.isWhitespaceOnly && probe.count > 2000
    let displaySlice = meta.isWhitespaceOnly ? meta.cardTitle : String(probe.prefix(2000))
    let totalCount: Int = {
      guard exceedsLimit else { return raw.count }
      if raw.unicodeScalars.count < ClipRecord.inMemoryPlainTextMaxScalars {
        return raw.count
      }
      return ClipLibraryStore.shared.fullPlainText(for: record.id)?.count ?? raw.count
    }()
    return VStack(alignment: .leading, spacing: 5) {
      Text(displaySlice)
        .font(.system(size: 12.5, design: (record.kind == .code && !meta.isWhitespaceOnly) ? .monospaced : .default))
        .foregroundStyle(meta.isWhitespaceOnly ? .secondary : .primary)
        .lineSpacing(3.5).lineLimit(14).frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
      if exceedsLimit {
        Text("共 \(totalCount) 字 · 按空格查看全文").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
      }
    }
  }

  private var colorSwatchPreview: some View {
    VStack(alignment: .leading, spacing: 8) {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(meta.parsedColor?.swiftUIColor ?? .clear)
        .frame(maxWidth: .infinity).frame(height: 60)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
      if let pickerColor = meta.parsedColor?.pickerColor {
        VStack(alignment: .leading, spacing: 4) {
          ForEach([ColorPickerFormat.hex, .rgb, .hsl, .oklch, .swiftUI]) { fmt in
            let formatted = fmt.string(for: pickerColor)
            Button {
              viewModel.copySmartString(formatted, toastMessage: "已复制 \(fmt.title)：\(formatted)", markItem: item)
            } label: {
              HStack(spacing: 6) {
                Text(fmt.title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                Text(formatted).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "doc.on.doc").font(.system(size: 10)).foregroundStyle(.tertiary)
              }
              .padding(.horizontal, 8).padding(.vertical, 4)
              .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.045)))
              .contentShape(Rectangle())
            }
            .buttonStyle(ClipPressStyle(pressedScale: 0.98))
          }
        }
      }
    }
  }

  private var visualMediaPreview: some View {
    let image = activeDeferred?.hiResImage ?? ClipThumbnailCache.shared.cachedThumbnail(for: item.id) ?? activeDeferred?.thumbnail
    let durationLabel = meta.isVideo
      ? (ClipThumbnailCache.shared.videoDuration(for: item).map(ClipVisualStyle.formatDuration) ?? activeDeferred?.durationText)
      : nil
    return ZStack {
      RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045))
      if let image {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: 190).padding(6)
      } else {
        Image(systemName: meta.iconName).font(.system(size: 26, weight: .light)).foregroundStyle(.secondary).frame(height: 128)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 116)
    .overlay(alignment: .bottomLeading) {
      if meta.isVideo {
        HStack(spacing: 4) {
          Image(systemName: "play.fill").font(.system(size: 8.5, weight: .bold))
          if let durationLabel { Text(durationLabel).font(.system(size: 10.5, weight: .semibold).monospacedDigit()) }
        }
        .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.65))).padding(8)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
  }

  private func fileListPreview(_ record: ClipRecord) -> some View {
    let urls = record.fileURLs
    return VStack(alignment: .leading, spacing: 5) {
      ForEach(Array(urls.prefix(6)), id: \.self) { url in
        HStack(spacing: 8) {
          Image(nsImage: ClipThumbnailCache.shared.fileIcon(for: url)).resizable().frame(width: 32, height: 32)
          VStack(alignment: .leading, spacing: 1.5) {
            Text(url.lastPathComponent).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.primary).lineLimit(1)
            Text(url.deletingLastPathComponent().path).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
      }
      if urls.count > 6 {
        Text("+\(urls.count - 6) 个文件").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.secondary).padding(.leading, 4)
      }
    }
  }

  @ViewBuilder
  private func deferredSmartPills(insight: ClipSmartInsight) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      if let cleaned = insight.cleanedURL {
        smartActionButton(icon: "link", title: "复制纯净链接 (-\(cleaned.strippedCount))", tint: .blue) { _ = viewModel.copyCleanURL(item) }
      }
      if let masked = insight.maskedSecrets {
        smartActionButton(icon: "eye.slash", title: "脱敏复制 (\(masked.secretCount) 处凭证)", tint: .orange) { _ = viewModel.copyMaskedSecrets(item) }
      }
      if let json = insight.formattedJSON {
        smartActionButton(icon: "curlybraces", title: json.isMinifying ? "压缩单行 JSON" : "格式化 JSON", tint: .purple) { _ = viewModel.copyFormattedJSON(item) }
      }
      if meta.isImage {
        HStack(spacing: 6) {
          smartActionButton(icon: "text.viewfinder", title: "提取文字", tint: .cyan) { viewModel.extractAndCopyImageText(item) }
          smartActionButton(icon: "doc.richtext", title: "导出 PDF", tint: .indigo) { _ = viewModel.exportSelectedImagesAsPDF(fallbackItem: item) }
          if insight.isTallSlicableImage {
            smartActionButton(icon: "scissors", title: "长图切片", tint: .pink) { _ = viewModel.openInSlicer(item) }
          }
        }
      }
      if let ts = insight.decodedTimestamp {
        smartActionButton(icon: "clock", title: "时间：\(ts.localDisplay)", tint: .secondary) {
          viewModel.copySmartString(ts.localDisplay, toastMessage: "已复制可读时间", markItem: item)
        }
      }
    }
  }

  private func smartActionButton(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
        Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
      }
      .foregroundStyle(tint).padding(.horizontal, 8).padding(.vertical, 4)
      .background(tint.opacity(0.12), in: Capsule(style: .continuous))
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.97))
  }

  private func ocrPreviewCard(_ text: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(L10n.ClipboardLibrary.recognizedText).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
      Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).padding(8)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.04)))
    }
  }

  private var metadataSection: some View {
    let rows = metadataRows
    return VStack(alignment: .leading, spacing: 4) {
      Canvas(rendersAsynchronously: false) { context, size in
        let rowH: CGFloat = 25
        for (idx, row) in rows.enumerated() {
          let y0 = CGFloat(idx) * rowH
          let midY = y0 + rowH * 0.5
          if idx > 0 {
            context.fill(Path(CGRect(x: 0, y: y0, width: size.width, height: 0.5)), with: .color(Color.primary.opacity(0.06)))
          }
          context.draw(context.resolve(Text(row.label).font(.system(size: 11.5)).foregroundColor(.secondary)), at: CGPoint(x: 0, y: midY), anchor: .leading)
          let valText = context.resolve(Text(row.value).font(.system(size: 11.5, weight: row.isSource ? .medium : .regular).monospacedDigit()).foregroundColor(.primary))
          let valSize = valText.measure(in: CGSize(width: max(60, size.width - 62), height: 18))
          context.draw(valText, at: CGPoint(x: size.width, y: midY), anchor: .trailing)
          if row.isSource, let icon = ClipThumbnailCache.shared.smallAppIcon(bundleID: item.sourceAppBundleID) {
            context.draw(Image(nsImage: icon), in: CGRect(x: max(44, size.width - valSize.width - 18), y: midY - 6.5, width: 13, height: 13))
          }
        }
      }
      .frame(height: CGFloat(rows.count) * 25)
      hairline(0.06)
      HStack(spacing: 6) {
        Text("标签").font(.system(size: 11.5)).foregroundStyle(.secondary)
        Spacer(minLength: 6)
        if !item.tags.isEmpty {
          ClipTagChips(tags: item.tags, limit: 4)
        }
        Button {
          viewModel.tagEditorItem = item
        } label: {
          HStack(spacing: 3) {
            Image(systemName: "tag")
              .font(.system(size: 9.5, weight: .semibold))
            if item.tags.isEmpty {
              Text(L10n.ClipboardLibrary.editTags)
                .font(.system(size: 10.5, weight: .medium))
            }
          }
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6)
          .frame(height: 20)
          .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .tip(L10n.ClipboardLibrary.editTags)
      }
      .frame(minHeight: 24)
    }
  }

  private var metadataRows: [(label: String, value: String, isSource: Bool)] {
    let timeVal = meta.isOlderThanOneMinuteAtIndex ? meta.clockTimeText : ClipVisualStyle.fastTimeLabel(for: item.date, preformattedClock: meta.clockTimeText)
    var list: [(String, String, Bool)] = [("来源", item.sourceAppName ?? "系统剪贴板", true), ("时间", timeVal, false), ("规格", specSummaryText, false)]
    if case .clip(let record) = item, record.useCount > 0 { list.append(("复用", L10n.ClipboardLibrary.cumulativeUseCount(record.useCount + 1), false)) }
    return list
  }

  private var specSummaryText: String {
    if meta.isVisualMedia { return !meta.staticMediaCaption.isEmpty ? meta.staticMediaCaption : meta.typeTitle }
    switch item {
    case .capture(let record, _, _, _): return record.formattedFileSize
    case .clip(let record):
      if record.kind == .file { return "\(max(1, record.fileURLs.count)) 个文件" }
      if let text = record.plainText, text.utf8.count <= 16_384 { return L10n.ClipboardLibrary.charCount(text.count) }
      return "\(max(1, record.byteSize / 1024)) KB"
    }
  }
}

private struct ClipInspectorQuickActionsBar: View, Equatable {
  let canReveal: Bool
  let viewModel: ClipboardPanelViewModel
  static func == (lhs: ClipInspectorQuickActionsBar, rhs: ClipInspectorQuickActionsBar) -> Bool {
    lhs.canReveal == rhs.canReveal && lhs.viewModel === rhs.viewModel
  }

  var body: some View {
    HStack(spacing: 6) {
      actionButton(title: L10n.ClipboardLibrary.paste, isPrimary: true) { viewModel.activate() }
      actionButton(title: L10n.ClipboardLibrary.copy, isPrimary: false) { _ = viewModel.copy() }
      actionButton(title: "中转架", isPrimary: false) { _ = viewModel.addToDropShelf() }
      if canReveal { actionButton(title: "访达", isPrimary: false) { viewModel.reveal() } }
    }
    .padding(.horizontal, 10).frame(height: 38)
  }

  private func actionButton(title: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 11.5, weight: isPrimary ? .semibold : .medium))
        .foregroundStyle(isPrimary ? Color.white : Color.primary).lineLimit(1)
        .frame(maxWidth: .infinity).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isPrimary ? Color.accentColor : Color.primary.opacity(0.07)))
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(ClipPressStyle(pressedScale: 0.96))
  }
}
