//
//  ComposerState+Export.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 ComposerState 的页面与拼图结果；依赖 ComposerImageIO 写 PNG；依赖 ClipboardHelper（复制图片与文件）、
 *          AppToastManager（反馈）、DiagnosticLogger（日志）、AppKit 的 NSOpenPanel / NSSavePanel / NSWorkspace。
 * [OUTPUT]: 提供 ComposerState 的导出动作：exportAllPages、copyCurrentPage、copyAllPages、saveBentoPNG、copyBento、openBentoInAnnotate。
 * [POS]: 状态源的出口层。只做「选位置 → 写文件或剪贴板 → 提示」，不碰渲染。
 *        导出全部时在所选目录下新建「<原图名>-slices」子文件夹，里面是 01.png、02.png…，不会覆盖已有文件。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

extension ComposerState {
  // ============================================================
  // MARK: - 切片导出
  // ============================================================

  func exportAllPages() {
    guard !pages.isEmpty else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = L10n.Composer.exportMessage
    panel.prompt = L10n.Composer.exportChoose
    guard panel.runModal() == .OK, let parent = panel.url else { return }

    let baseName = sourceURL?.deletingPathExtension().lastPathComponent ?? "slices"
    let folder = uniqueFolder(named: "\(baseName)-slices", in: parent)
    do {
      try ComposerImageIO.writeNumberedPNGs(pages, to: folder)
      toast(L10n.Composer.exportedPages(pages.count), style: .success)
      NSWorkspace.shared.activateFileViewerSelecting([folder])
      DiagnosticLogger.shared.log(
        .info, .export, "Composer exported slice pages",
        context: ["pages": "\(pages.count)", "aspect": aspect.ratioLabel]
      )
    } catch {
      toast(L10n.Composer.exportFailed, style: .error)
      DiagnosticLogger.shared.log(
        .error, .export, "Composer slice export failed", context: ["error": "\(error)"]
      )
    }
  }

  func copyCurrentPage() {
    guard pages.indices.contains(selectedPageIndex) else { return }
    copy(image: pages[selectedPageIndex])
  }

  func copyAllPages() {
    guard !pages.isEmpty else { return }
    guard pages.count > 1 else { return copy(image: pages[0]) }
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-composer-\(UUID().uuidString)", isDirectory: true)
    do {
      let urls = try ComposerImageIO.writeNumberedPNGs(pages, to: folder)
      ClipboardHelper.copyFileURLs(urls)
      toast(L10n.Composer.copiedPages(urls.count), style: .success)
    } catch {
      toast(L10n.Composer.exportFailed, style: .error)
    }
  }

  // ============================================================
  // MARK: - 拼图导出
  // ============================================================

  func saveBentoPNG() {
    guard let image = bentoPreview else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = defaultBentoFileName()
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard let data = ComposerImageIO.pngData(from: image), (try? data.write(to: url, options: .atomic)) != nil else {
      toast(L10n.Composer.exportFailed, style: .error)
      return
    }
    toast(L10n.Composer.saved, style: .success)
  }

  func copyBento() {
    guard let image = bentoPreview else { return }
    copy(image: image)
  }

  /// 将当前高分辨率拼图成品写入临时 PNG 并一键送入标注窗口（可继续画箭头、马赛克、批注文字）。
  func openBentoInAnnotate() {
    guard let image = bentoPreview,
          let data = ComposerImageIO.pngData(from: image) else {
      toast(L10n.Composer.exportFailed, style: .error)
      return
    }
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("rockshot-collage", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let fileURL = dir.appendingPathComponent("collage-\(UUID().uuidString).png")
      try data.write(to: fileURL, options: .atomic)
      AnnotateManager.shared.openAnnotation(url: fileURL)
    } catch {
      toast(L10n.Composer.exportFailed, style: .error)
      DiagnosticLogger.shared.log(
        .error, .export, "Composer open in Annotate failed", context: ["error": "\(error)"]
      )
    }
  }

  /// 从系统剪贴板粘贴图片（支持本地图片文件 URL 或直接复制的位图）。
  @discardableResult
  func pasteImageFromClipboard(pasteboard: NSPasteboard = .general) -> Bool {
    var urls: [URL] = []
    if let fileURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
      urls = fileURLs
        .map(\.standardizedFileURL)
        .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }
    if urls.isEmpty,
       let image = NSImage(pasteboard: pasteboard),
       let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
       let pngData = ComposerImageIO.pngData(from: cgImage) {
      let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("rockshot-composer-paste", isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let fileURL = dir.appendingPathComponent("paste-\(UUID().uuidString).png")
      if (try? pngData.write(to: fileURL, options: .atomic)) != nil {
        urls = [fileURL]
      }
    }
    guard !urls.isEmpty else { return false }
    switch mode {
    case .slicer:
      loadSlicerImage(at: urls[0])
    case .bento:
      if bentoImages.isEmpty {
        setBentoImages(urls: urls)
      } else {
        appendBentoImages(urls: urls)
      }
    }
    return true
  }

  // ============================================================
  // MARK: - 内部
  // ============================================================

  private func copy(image: CGImage) {
    let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    ClipboardHelper.copyImage(nsImage, format: .png)
    toast(L10n.Common.copiedToClipboard, style: .success)
  }

  private func toast(_ message: String, style: AppToastStyle) {
    _ = AppToastManager.shared.show(message: message, style: style, duration: 1.8, variant: .compact)
  }

  private func defaultBentoFileName() -> String {
    let stem = bentoURLs.first?.deletingPathExtension().lastPathComponent ?? "bento"
    return "\(stem)-\(layoutKind.rawValue).png"
  }

  private func uniqueFolder(named name: String, in parent: URL) -> URL {
    var candidate = parent.appendingPathComponent(name, isDirectory: true)
    var suffix = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
      candidate = parent.appendingPathComponent("\(name)-\(suffix)", isDirectory: true)
      suffix += 1
    }
    return candidate
  }
}
