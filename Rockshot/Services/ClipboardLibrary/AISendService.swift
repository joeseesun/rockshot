//
//  AISendService.swift
//  Rockshot
//
//  [INPUT]: NSWorkspace、ClipAIImageDownscaler（≤1568px 压缩图）、ClipPasteService（postCommandV / canPostKeystrokes）、
//           RockshotPasteboardWrites、AppToastManager
//  [OUTPUT]: AIDesktopTarget、AISendService（自动发现已安装 AI 应用、一键复制 AI 优化图并激活粘贴、复制终端 Agent 读图指令）
//  [POS]: Services/ClipboardLibrary 的截图一键送 AI 出口，供 QuickAccess 卡片右键菜单、剪贴板面板菜单与自动化预设共用
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Foundation
import UniformTypeIdentifiers

nonisolated struct AIDesktopTarget: Identifiable, Equatable, Sendable {
  let id: String
  let displayName: String
  let bundleID: String
  let appURL: URL
}

enum AISendService {

  nonisolated struct CandidateSpec: Sendable {
    let id: String
    let displayName: String
    let bundleIDs: [String]
    let fallbackAppNames: [String]
  }

  nonisolated static let knownCandidates: [CandidateSpec] = [
    CandidateSpec(
      id: "claude",
      displayName: "Claude",
      bundleIDs: ["com.anthropic.claudefordesktop"],
      fallbackAppNames: ["Claude.app"]
    ),
    CandidateSpec(
      id: "chatgpt",
      displayName: "ChatGPT",
      bundleIDs: ["com.openai.chat", "com.openai.codex"],
      fallbackAppNames: ["ChatGPT.app"]
    ),
    CandidateSpec(
      id: "antigravity",
      displayName: "Antigravity",
      bundleIDs: ["com.google.antigravity"],
      fallbackAppNames: ["Antigravity.app"]
    ),
    CandidateSpec(
      id: "cursor",
      displayName: "Cursor",
      bundleIDs: ["com.todesktop.230313mzl4w4u92"],
      fallbackAppNames: ["Cursor.app"]
    ),
    CandidateSpec(
      id: "cherry-studio",
      displayName: "Cherry Studio",
      bundleIDs: ["com.kangfenmao.CherryStudio"],
      fallbackAppNames: ["Cherry Studio.app"]
    ),
    CandidateSpec(
      id: "windsurf",
      displayName: "Windsurf",
      bundleIDs: ["com.exafunction.windsurf"],
      fallbackAppNames: ["Windsurf.app"]
    ),
    CandidateSpec(
      id: "doubao",
      displayName: "豆包",
      bundleIDs: ["com.bytedance.doubao.desktop", "com.larus.nova.desktop"],
      fallbackAppNames: ["Doubao.app", "豆包.app"]
    ),
  ]

  /// 按优先级探测当前 Mac 已安装的桌面 AI / Agent 应用（纯本地查询，零网络开销）。
  @MainActor
  static func installedTargets(
    applicationDirectories: [URL] = [
      URL(fileURLWithPath: "/Applications", isDirectory: true),
      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
    ],
    workspace: NSWorkspace = .shared
  ) -> [AIDesktopTarget] {
    var targets: [AIDesktopTarget] = []
    var seenURLs: Set<URL> = []

    for spec in knownCandidates {
      var matchedURL: URL?
      var matchedBundleID: String?

      for bundleID in spec.bundleIDs {
        if let url = workspace.urlForApplication(withBundleIdentifier: bundleID) {
          matchedURL = url
          matchedBundleID = bundleID
          break
        }
      }

      if matchedURL == nil {
        for dir in applicationDirectories {
          for appName in spec.fallbackAppNames {
            let candidate = dir.appendingPathComponent(appName, isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) {
              matchedURL = candidate
              matchedBundleID = Bundle(url: candidate)?.bundleIdentifier ?? spec.bundleIDs.first
              break
            }
          }
          if matchedURL != nil { break }
        }
      }

      if let url = matchedURL, let bundleID = matchedBundleID {
        let standardized = url.standardizedFileURL
        if seenURLs.insert(standardized).inserted {
          targets.append(AIDesktopTarget(
            id: spec.id,
            displayName: spec.displayName,
            bundleID: bundleID,
            appURL: url
          ))
        }
      }
    }
    return targets
  }

  /// 默认自动化预设选用的首选 AI 应用（优先取本机已装的第一个，否则回退 Claude）。
  @MainActor
  static func preferredPresetApp() -> (bundleID: String, name: String) {
    if let first = installedTargets().first {
      return (first.bundleID, first.displayName)
    }
    return ("com.anthropic.claudefordesktop", "Claude")
  }

  /// 将图片压缩为 ≤1568px AI 优化图写入剪贴板，激活目标 AI 应用，并在具备辅助功能权限时自动发送 ⌘V。
  @MainActor
  static func sendImage(from candidateURLs: [URL], to target: AIDesktopTarget) {
    guard !candidateURLs.isEmpty else { return }
    Task { @MainActor in
      let optimized = await Task.detached(priority: .userInitiated) {
        ClipAIImageDownscaler.optimized(fromFiles: candidateURLs)
      }.value

      guard let optimized else {
        AppToastManager.shared.show(message: "无法读取截图图片", style: .error, variant: .compact)
        return
      }

      writeAIImageToPasteboard(optimized, fileURL: candidateURLs.first)

      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      do {
        _ = try await NSWorkspace.shared.openApplication(at: target.appURL, configuration: config)
      } catch {
        AppToastManager.shared.show(
          message: "已复制图片，但未能打开 \(target.displayName)",
          style: .warning,
          variant: .compact
        )
        return
      }

      if ClipPasteService.canPostKeystrokes {
        try? await Task.sleep(nanoseconds: 260_000_000)
        ClipPasteService.postCommandV()
        AppToastManager.shared.show(
          message: "已发送截图至 \(target.displayName)",
          style: .success,
          duration: 2.0,
          variant: .compact
        )
      } else {
        AppToastManager.shared.show(
          message: "已复制截图并打开 \(target.displayName)，按 ⌘V 即可粘贴",
          style: .info,
          duration: 3.2,
          variant: .compact
        )
      }
    }
  }

  /// 供剪贴板条目直接调用：收集候选图片路径（含历史载荷），关闭剪贴板浮窗后送入目标 AI 应用。
  @MainActor
  static func sendClipItem(_ item: ClipFeedItem, to target: AIDesktopTarget, beforeActivate: (() -> Void)? = nil) {
    let urls = candidateImageURLs(for: item)
    guard !urls.isEmpty else { return }
    beforeActivate?()
    sendImage(from: urls, to: target)
  }

  /// 复制 `@"/path/to/image.png" ` 形式，粘贴进 Claude Code / Codex / Gemini CLI 终端即可直接挂载图片。
  @MainActor
  static func copyAgentCLIReference(for url: URL) {
    let escaped = url.path.contains(" ") ? "\"\(url.path)\"" : url.path
    ClipboardHelper.copyText("@\(escaped) ", skipClipboardLibrary: true)
    AppToastManager.shared.show(
      message: "已复制 @图片路径，可粘入 Claude Code / Codex 终端",
      style: .success,
      duration: 2.4,
      variant: .compact
    )
  }

  @MainActor
  static func candidateImageURLs(for item: ClipFeedItem) -> [URL] {
    switch item {
    case .capture(let record, _, _, _):
      return record.captureType == .screenshot && record.fileExists ? [record.fileURL] : []
    case .clip(let record):
      guard record.kind == .image else { return [] }
      let files = record.fileURLs.filter {
        UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
          && FileManager.default.fileExists(atPath: $0.path)
      }
      return files + ClipLibraryStore.shared.payloads.imageRepresentationURLs(id: record.id)
    }
  }

  @MainActor
  private static func writeAIImageToPasteboard(_ image: ClipAIImage, fileURL: URL?) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    let entry = NSPasteboardItem()
    entry.setData(image.pngData, forType: .png)
    if let tiff = NSBitmapImageRep(data: image.pngData)?.tiffRepresentation {
      entry.setData(tiff, forType: .tiff)
    }
    if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
      entry.setString(fileURL.absoluteString, forType: .fileURL)
    }
    pasteboard.writeObjects([entry])
    RockshotPasteboardWrites.record(pasteboard, skipClipboardLibrary: true)
  }
}
