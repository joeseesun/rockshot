//
//  ClipboardPanelViewModel+DragAndReveal.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanelViewModel、ClipPayloadStore（图片安全物化）、ClipThumbnailCache、ClipVisualStyle、
//           ClipPasteService、NativeDragPayload、UniformTypeIdentifiers
//  [OUTPUT]: ClipboardPanelViewModel 原生拖出与访达显示扩展（resolvableFileURLs / dragItems / dragPayload /
//            canRevealInFinder / reveal / revealFileURLs）
//  [POS]: Features/ClipboardLibrary 的外部文件交互层。将纯内存位图、外部沙盒容器临时图片、多文件/视频剪贴与多选集合
//         统一解析为保序实体文件列表，并在未置顶时先收起面板再唤起访达，防止高窗口层级面板遮挡访达。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

extension ClipboardPanelViewModel {
  func resolvableFileURLs(for item: ClipFeedItem) -> [URL] {
    switch item {
    case .capture(let record, _, _):
      return record.fileExists ? [record.fileURL] : []
    case .clip(let record):
      switch record.kind {
      case .image:
        return store.payloads.materializeShareableImageURLs(
          id: record.id,
          createdAt: record.createdAt,
          fileURLs: record.fileURLs
        )
      case .file:
        return record.fileURLs.filter { FileManager.default.isReadableFile(atPath: $0.path) }
      default:
        return []
      }
    }
  }

  func dragItems(startingFrom item: ClipFeedItem) -> [ClipFeedItem] {
    if selectedIDs.contains(item.id), selectedIDs.count > 1 {
      return selectedItems
    }
    return [item]
  }

  func dragPayload(startingFrom item: ClipFeedItem) -> NativeDragPayload {
    let targets = dragItems(startingFrom: item)
    var fileEntries: [NativeDragFileItem] = []
    for target in targets {
      let urls = resolvableFileURLs(for: target)
      guard !urls.isEmpty else { continue }
      let cachedThumb = ClipThumbnailCache.shared.thumbnail(for: target)
      for (index, url) in urls.enumerated() {
        let thumb: NSImage?
        if urls.count == 1, let cachedThumb {
          thumb = cachedThumb
        } else if index == 0, let cachedThumb, ClipVisualStyle.isVisualMedia(target) {
          thumb = cachedThumb
        } else if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
                  let decoded = ClipThumbnailCache.decodeImage(at: url, maxPixelSize: 240) {
          thumb = decoded
        } else {
          thumb = ClipThumbnailCache.shared.fileIcon(for: url)
        }
        fileEntries.append(NativeDragFileItem(url: url, thumbnail: thumb))
      }
    }
    if !fileEntries.isEmpty {
      return .files(fileEntries)
    }
    let joined = targets
      .compactMap { ClipPasteService.plainText(of: $0) ?? $0.title }
      .filter { !$0.isEmpty }
      .joined(separator: "\n")
    return .text(joined, previewTitle: item.title)
  }

  func canRevealInFinder(_ item: ClipFeedItem) -> Bool {
    switch item {
    case .capture(let record, _, _):
      return record.fileExists
    case .clip(let record):
      if record.kind == .image { return true }
      return record.fileURLs.contains { FileManager.default.fileExists(atPath: $0.path) }
    }
  }

  func reveal(_ item: ClipFeedItem? = nil) {
    let targets: [ClipFeedItem]
    if let item {
      targets = (selectedIDs.contains(item.id) && selectedIDs.count > 1) ? selectedItems : [item]
    } else if !selectedIDs.isEmpty {
      targets = selectedItems
    } else {
      targets = focusedItem.map { [$0] } ?? []
    }
    let urls = targets.flatMap { resolvableFileURLs(for: $0) }
    revealFileURLs(urls)
  }

  func revealFileURLs(_ urls: [URL]) {
    let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard !existing.isEmpty else { return }
    if !isPinned {
      closeRequests.send()
    }
    fileRevealer(existing)
  }
}
