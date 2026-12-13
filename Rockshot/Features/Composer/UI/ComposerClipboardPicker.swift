//
//  ComposerClipboardPicker.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 ClipLibraryStore、CaptureHistoryStore、ClipThumbnailCache 与 ClipVisualStyle（只读读取近期截图与剪贴板图片）；
 *          依赖 ComposerImageIO/ClipPayloadStore 物化本地文件 URL。
 * [OUTPUT]: 提供 ComposerClipboardImageSource（近期图片查询与物化）、ComposerClipboardFilmstrip（空状态快选胶片条）
 *           与 ComposerClipboardPickerSheet（剪贴板与截图历史多选画廊弹层）。
 * [POS]: 打通剪贴板资料库与拼图/切图工作室的桥梁层。用户在拼图对比与智能切图中无需离开窗口，
 *        即可一键点选或搜索最近截图与复制的图片。遵循零悬停抖动原则。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

// ============================================================
// MARK: - 剪贴板与截图图片数据源
// ============================================================

@MainActor
enum ComposerClipboardImageSource {
  enum Filter: String, CaseIterable, Identifiable {
    case all
    case captures
    case clips

    var id: String { rawValue }

    var title: String {
      switch self {
      case .all: return L10n.Composer.clipboardFilterAll
      case .captures: return L10n.Composer.clipboardFilterCaptures
      case .clips: return L10n.Composer.clipboardFilterClips
      }
    }
  }

  /// 读取最近的可用图片条目（合并截图历史与剪贴板图片，按时间倒序去重）。
  static func recentImages(
    limit: Int = 60,
    filter: Filter = .all,
    query: String = "",
    prioritizeTall: Bool = false
  ) -> [ClipFeedItem] {
    let store = ClipLibraryStore.shared
    let captures = CaptureHistoryStore.shared
    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    var items: [ClipFeedItem] = []

    if filter != .clips {
      for record in captures.records where record.captureType != .video && record.fileExists {
        let item = ClipFeedItem.capture(
          record,
          recognizedText: store.captureTexts[record.id],
          isFavorite: store.favoriteCaptureIDs.contains(record.id)
        )
        items.append(item)
      }
    }

    if filter != .captures {
      for record in store.records where record.kind == .image {
        items.append(.clip(record))
      }
    }

    if !trimmedQuery.isEmpty {
      items = items.filter { item in
        if item.title.lowercased().contains(trimmedQuery) { return true }
        if let app = item.sourceAppName?.lowercased(), app.contains(trimmedQuery) { return true }
        if case .capture(_, let text, _, _) = item, let text, text.lowercased().contains(trimmedQuery) {
          return true
        }
        if case .clip(let record) = item, let ocr = record.ocrText, ocr.lowercased().contains(trimmedQuery) {
          return true
        }
        return false
      }
    }

    items.sort { lhs, rhs in
      if prioritizeTall {
        let lhsTall = isTallScreenshot(lhs)
        let rhsTall = isTallScreenshot(rhs)
        if lhsTall != rhsTall { return lhsTall }
      }
      return lhs.date > rhs.date
    }

    return Array(items.prefix(limit))
  }

  /// 将剪贴板或截图条目物化为可供 Composer 加载的本地文件 URL。
  static func materializeURL(for item: ClipFeedItem) -> URL? {
    switch item {
    case .capture(let record, _, _, _) where record.captureType != .video && record.fileExists:
      return record.fileURL
    case .clip(let record) where record.kind == .image:
      return ClipLibraryStore.shared.payloads.materializeEditorImageURL(
        id: record.id,
        fallbackFileURL: record.fileURLs.first
      )
    default:
      return nil
    }
  }

  static func isTallScreenshot(_ item: ClipFeedItem) -> Bool {
    let dims: (Int?, Int?)
    switch item {
    case .clip(let r): dims = (r.imageWidth, r.imageHeight)
    case .capture(let r, _, _, _): dims = (r.width, r.height)
    }
    guard let w = dims.0, let h = dims.1, w > 0, h > 0 else { return false }
    return Double(h) / Double(w) >= 1.75
  }
}

// ============================================================
// MARK: - 空状态内联快选胶片条
// ============================================================

struct ComposerClipboardFilmstrip: View {
  let allowsMultiple: Bool
  let maxSelection: Int
  let prioritizeTall: Bool
  let onOpenFullPicker: () -> Void
  let onConfirmURLs: ([URL]) -> Void

  @State private var recentItems: [ClipFeedItem] = []
  @State private var selectedOrder: [UUID] = []

  var body: some View {
    if !recentItems.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "clock.arrow.circlepath")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
          Text(allowsMultiple ? L10n.Composer.filmstripMultiHeader(maxSelection) : L10n.Composer.filmstripSingleHeader)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
          Spacer(minLength: 8)
          if allowsMultiple, !selectedOrder.isEmpty {
            Button {
              commitSelection()
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "checkmark")
                  .font(.system(size: 10.5, weight: .bold))
                Text(L10n.Composer.filmstripAddToCanvas(selectedOrder.count))
                  .font(.system(size: 11.5, weight: .semibold))
              }
              .foregroundStyle(.white)
              .padding(.horizontal, 10)
              .frame(height: 24)
              .background(Capsule(style: .continuous).fill(Color.accentColor))
            }
            .buttonStyle(.plain)
          }
          Button {
            onOpenFullPicker()
          } label: {
            Text(L10n.Composer.browseAll)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(Color.accentColor)
          }
          .buttonStyle(.plain)
        }

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            ForEach(recentItems) { item in
              let badgeIndex = selectedOrder.firstIndex(of: item.id).map { $0 + 1 }
              ComposerClipboardTile(
                item: item,
                selectionNumber: badgeIndex,
                tileWidth: 116,
                tileHeight: 82
              ) {
                handleTap(item)
              }
            }
          }
          .padding(.vertical, 2)
        }
      }
      .padding(14)
      .frame(maxWidth: 660)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(Color(nsColor: .controlBackgroundColor).opacity(0.68))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
      )
      .onAppear { reload() }
    } else {
      Color.clear
        .frame(height: 0)
        .onAppear { reload() }
    }
  }

  private func reload() {
    recentItems = ComposerClipboardImageSource.recentImages(
      limit: 10,
      filter: .all,
      prioritizeTall: prioritizeTall
    )
  }

  private func handleTap(_ item: ClipFeedItem) {
    if !allowsMultiple {
      if let url = ComposerClipboardImageSource.materializeURL(for: item) {
        onConfirmURLs([url])
      }
      return
    }
    if let existing = selectedOrder.firstIndex(of: item.id) {
      selectedOrder.remove(at: existing)
    } else if selectedOrder.count < maxSelection {
      selectedOrder.append(item.id)
    }
  }

  private func commitSelection() {
    let lookup = Dictionary(uniqueKeysWithValues: recentItems.map { ($0.id, $0) })
    let urls = selectedOrder.compactMap { id in
      lookup[id].flatMap(ComposerClipboardImageSource.materializeURL(for:))
    }
    guard !urls.isEmpty else { return }
    selectedOrder.removeAll()
    onConfirmURLs(urls)
  }
}

// ============================================================
// MARK: - 剪贴板图片选择弹层（全功能画廊）
// ============================================================

struct ComposerClipboardPickerSheet: View {
  let allowsMultiple: Bool
  let maxSelection: Int
  let prioritizeTall: Bool
  var confirmTitle: String = L10n.Composer.pickerConfirmBento
  let onCancel: () -> Void
  let onConfirmURLs: ([URL]) -> Void

  @State private var filter: ComposerClipboardImageSource.Filter = .all
  @State private var queryText = ""
  @State private var items: [ClipFeedItem] = []
  @State private var selectedOrder: [UUID] = []
  @State private var selectedItemsByID: [UUID: ClipFeedItem] = [:]

  private let columns = [
    GridItem(.adaptive(minimum: 122, maximum: 150), spacing: 10)
  ]

  var body: some View {
    VStack(spacing: 0) {
      headerBar
      Divider().opacity(0.45)
      filterBar
      Divider().opacity(0.3)
      galleryBody
      Divider().opacity(0.45)
      footerBar
    }
    .frame(width: 600, height: 480)
    .background(Color(nsColor: .windowBackgroundColor))
    .onAppear { reload() }
    .onChange(of: filter) { _ in reload() }
    .onChange(of: queryText) { _ in reload() }
  }

  private var headerBar: some View {
    HStack(spacing: 10) {
      Image(systemName: "photo.on.rectangle.angled")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(Color.accentColor)
      VStack(alignment: .leading, spacing: 1) {
        Text(allowsMultiple ? L10n.Composer.pickerSheetMultiTitle : L10n.Composer.pickerSheetSingleTitle)
          .font(.system(size: 14, weight: .semibold))
        Text(allowsMultiple ? L10n.Composer.pickerSheetMultiSubtitle(maxSelection) : L10n.Composer.pickerSheetSingleSubtitle)
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
      }
      Spacer()
      Button(action: onCancel) {
        Image(systemName: "xmark")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(.secondary)
          .frame(width: 26, height: 26)
          .background(Circle().fill(Color.primary.opacity(0.06)))
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  private var filterBar: some View {
    HStack(spacing: 10) {
      HStack(spacing: 2) {
        ForEach(ComposerClipboardImageSource.Filter.allCases) { tab in
          let isSelected = filter == tab
          Button {
            filter = tab
          } label: {
            Text(tab.title)
              .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
              .foregroundStyle(isSelected ? .primary : .secondary)
              .padding(.horizontal, 10)
              .frame(height: 24)
              .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
              )
              .shadow(color: .black.opacity(isSelected ? 0.08 : 0), radius: 1.5, y: 0.5)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(2)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.primary.opacity(0.06))
      )

      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
        TextField(L10n.Composer.pickerSearchPlaceholder, text: $queryText)
          .textFieldStyle(.plain)
          .font(.system(size: 12))
        if !queryText.isEmpty {
          Button { queryText = "" } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 11.5))
              .foregroundStyle(.tertiary)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 9)
      .frame(height: 28)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
      )
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
  }

  @ViewBuilder
  private var galleryBody: some View {
    if items.isEmpty {
      VStack(spacing: 8) {
        Image(systemName: "photo.stack")
          .font(.system(size: 28, weight: .light))
          .foregroundStyle(.secondary)
        Text(L10n.Composer.pickerEmpty)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView {
        LazyVGrid(columns: columns, spacing: 10) {
          ForEach(items) { item in
            let badgeIndex = selectedOrder.firstIndex(of: item.id).map { $0 + 1 }
            ComposerClipboardTile(
              item: item,
              selectionNumber: badgeIndex,
              tileWidth: nil,
              tileHeight: 96
            ) {
              handleTap(item)
            }
          }
        }
        .padding(14)
      }
    }
  }

  private var footerBar: some View {
    HStack(spacing: 10) {
      if allowsMultiple {
        Text(
          selectedOrder.isEmpty
            ? L10n.Composer.pickerClickOrderHint
            : L10n.Composer.pickerSelectedCount(selectedOrder.count, maxSelection)
        )
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
      } else {
        Text(L10n.Composer.pickerAvailableCount(items.count))
          .font(.system(size: 12).monospacedDigit())
          .foregroundStyle(.secondary)
      }
      Spacer()
      Button(L10n.Common.cancel, action: onCancel)
        .controlSize(.regular)
      if allowsMultiple {
        Button {
          commitSelection()
        } label: {
          Text(selectedOrder.isEmpty ? confirmTitle : "\(confirmTitle) (\(selectedOrder.count))")
        }
        .buttonStyle(.borderedProminent)
        .disabled(selectedOrder.isEmpty)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private func reload() {
    items = ComposerClipboardImageSource.recentImages(
      limit: 60,
      filter: filter,
      query: queryText,
      prioritizeTall: prioritizeTall
    )
  }

  private func handleTap(_ item: ClipFeedItem) {
    if !allowsMultiple {
      if let url = ComposerClipboardImageSource.materializeURL(for: item) {
        onConfirmURLs([url])
      }
      return
    }
    if let existing = selectedOrder.firstIndex(of: item.id) {
      selectedOrder.remove(at: existing)
      selectedItemsByID.removeValue(forKey: item.id)
    } else if selectedOrder.count < maxSelection {
      selectedOrder.append(item.id)
      selectedItemsByID[item.id] = item
    }
  }

  private func commitSelection() {
    let fallbackLookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    let urls = selectedOrder.compactMap { id in
      (selectedItemsByID[id] ?? fallbackLookup[id]).flatMap(ComposerClipboardImageSource.materializeURL(for:))
    }
    guard !urls.isEmpty else { return }
    onConfirmURLs(urls)
  }
}

// ============================================================
// MARK: - 单张剪贴板缩略卡片（零悬停抖动）
// ============================================================

private struct ComposerClipboardTile: View {
  let item: ClipFeedItem
  let selectionNumber: Int?
  let tileWidth: CGFloat?
  let tileHeight: CGFloat
  let action: () -> Void

  @State private var isHovering = false

  private var isSelected: Bool { selectionNumber != nil }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    Button(action: action) {
      VStack(alignment: .leading, spacing: 4) {
        ZStack(alignment: .topLeading) {
          ClipImageThumbnail(item: item, cornerRadius: 8, inset: 4)
            .frame(height: tileHeight)

          if let selectionNumber {
            Text("\(selectionNumber)")
              .font(.system(size: 11, weight: .bold).monospacedDigit())
              .foregroundStyle(.white)
              .frame(width: 21, height: 21)
              .background(Circle().fill(Color.accentColor))
              .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
              .padding(6)
          } else {
            Image(systemName: item.isCapture ? "camera.viewfinder" : "doc.on.clipboard")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 5)
              .frame(height: 17)
              .background(Capsule(style: .continuous).fill(Color.black.opacity(0.5)))
              .padding(6)
          }
        }

        HStack(spacing: 4) {
          Text(ClipVisualStyle.pixelSize(of: item) ?? ClipVisualStyle.timeLabel(for: item.date))
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 2)
          Text(ClipVisualStyle.timeLabel(for: item.date))
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .padding(.horizontal, 2)
      }
      .padding(6)
      .frame(width: tileWidth)
      .background(
        shape.fill(
          isSelected
            ? Color.accentColor.opacity(0.14)
            : Color(nsColor: .controlBackgroundColor).opacity(isHovering ? 0.92 : 0.7)
        )
      )
      .overlay(
        shape.strokeBorder(
          isSelected
            ? Color.accentColor.opacity(0.9)
            : Color.primary.opacity(isHovering ? 0.2 : 0.08),
          lineWidth: isSelected ? 1.5 : 0.75
        )
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
  }
}

private extension ClipFeedItem {
  var isCapture: Bool {
    if case .capture = self { return true }
    return false
  }
}
