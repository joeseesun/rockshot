//
//  AppIconStatsCardSheet.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppIconManager、RockshotStatsCardRenderer、Radius、AppKit、UniformTypeIdentifiers
 * [OUTPUT]: 对外提供 AppIconStatsCardSheet（个人战绩海报预览、复制图片、保存 PNG、发到 X 与复制推荐文案，
 *           完成任一分享动作后立即解锁「工程蓝图」图标并支持一键换上）
 * [POS]: Features/Preferences/Components 的弹窗组件，由 PreferencesAppIconPickerSection 打开。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppIconStatsCardSheet: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var iconManager = AppIconManager.shared

  @State private var renderedImage: NSImage?
  @State private var feedbackMessage: String?
  @State private var unlockedDuringSession = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center) {
        VStack(alignment: .leading, spacing: 2) {
          Text("我的 Rockshot 战绩卡")
            .font(.system(size: 16, weight: .bold))
          Text("所有数据均来自本机统计，不上传服务器。分享或保存后立即解锁「工程蓝图」图标。")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 12)
        Button("完成") {
          dismiss()
        }
        .buttonStyle(.bordered)
        .keyboardShortcut(.cancelAction)
      }

      // 战绩卡高清预览
      Group {
        if let renderedImage {
          Image(nsImage: renderedImage)
            .resizable()
            .aspectRatio(1200.0 / 630.0, contentMode: .fit)
            .clipShape(Radius.rect(Radius.controlM))
            .overlay(
              Radius.rect(Radius.controlM)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
        } else {
          RoundedRectangle(cornerRadius: 12)
            .fill(Color.primary.opacity(0.05))
            .aspectRatio(1200.0 / 630.0, contentMode: .fit)
            .overlay(ProgressView())
        }
      }

      // 分享动作组
      HStack(spacing: 10) {
        Button {
          copyCardImage()
        } label: {
          Label("复制战绩卡图片", systemImage: "doc.on.doc")
        }
        .buttonStyle(.borderedProminent)

        Button {
          saveCardPNG()
        } label: {
          Label("保存 PNG", systemImage: "arrow.down.to.line")
        }
        .buttonStyle(.bordered)

        Button {
          shareToX()
        } label: {
          Label("分享到 X", systemImage: "paperplane")
        }
        .buttonStyle(.bordered)

        Button {
          copyRecommendationText()
        } label: {
          Label("复制安利文案", systemImage: "text.quote")
        }
        .buttonStyle(.bordered)

        Spacer(minLength: 0)
      }

      // 就近反馈条（含解锁庆典与一键换上）
      if let feedbackMessage {
        HStack(spacing: 10) {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .font(.system(size: 14))
          Text(feedbackMessage)
            .font(.system(size: 12.5, weight: .medium))
          Spacer(minLength: 8)
          if iconManager.isUnlocked(.blueprintR), iconManager.selectedIcon != .blueprintR {
            Button("立即换上「工程蓝图」") {
              _ = iconManager.selectIcon(.blueprintR)
              self.feedbackMessage = "已切换为「工程蓝图」图标"
              refreshPreview()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Radius.rect(Radius.controlS).fill(Color.green.opacity(0.09)))
        .overlay(Radius.rect(Radius.controlS).strokeBorder(Color.green.opacity(0.25), lineWidth: 1))
      }
    }
    .padding(20)
    .frame(width: 660)
    .onAppear {
      refreshPreview()
    }
  }

  private func refreshPreview() {
    renderedImage = RockshotStatsCardRenderer.renderImage(
      snapshot: iconManager.progress,
      activeIcon: iconManager.selectedIcon,
      iconImageProvider: { iconManager.previewImage(for: $0) }
    )
  }

  private func completeShareAction(message: String) {
    let wasUnlocked = iconManager.isUnlocked(.blueprintR)
    iconManager.recordStatsCardShared()
    if !wasUnlocked && iconManager.isUnlocked(.blueprintR) {
      unlockedDuringSession = true
      feedbackMessage = "\(message) · 已解锁「工程蓝图」图标"
    } else {
      feedbackMessage = message
    }
    refreshPreview()
  }

  private func copyCardImage() {
    guard let image = renderedImage ?? currentRenderedImage() else { return }
    writeImageToPasteboard(image)
    completeShareAction(message: "已复制战绩卡图片，可直接 ⌘V 粘贴到微信群、小红书或 X")
  }

  private func saveCardPNG() {
    guard let image = renderedImage ?? currentRenderedImage(),
          let pngData = RockshotStatsCardRenderer.pngData(for: image) else {
      return
    }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Rockshot-Stats-Card.png"
    panel.canCreateDirectories = true
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try pngData.write(to: url, options: .atomic)
      completeShareAction(message: "已保存至 \(url.lastPathComponent)")
    } catch {
      feedbackMessage = "保存失败：\(error.localizedDescription)"
    }
  }

  private func shareToX() {
    if let image = renderedImage ?? currentRenderedImage() {
      writeImageToPasteboard(image)
    }
    if let url = RockshotStatsCardRenderer.xShareURL(for: iconManager.progress) {
      NSWorkspace.shared.open(url)
    }
    completeShareAction(message: "已打开 X 发推页，战绩卡图片也已复制到剪贴板")
  }

  private func copyRecommendationText() {
    let text = RockshotStatsCardRenderer.recommendationCopy(for: iconManager.progress)
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    completeShareAction(message: "已复制推荐文案与官网链接")
  }

  private func currentRenderedImage() -> NSImage? {
    let image = RockshotStatsCardRenderer.renderImage(
      snapshot: iconManager.progress,
      activeIcon: iconManager.selectedIcon,
      iconImageProvider: { iconManager.previewImage(for: $0) }
    )
    renderedImage = image
    return image
  }

  private func writeImageToPasteboard(_ image: NSImage) {
    let pb = NSPasteboard.general
    pb.clearContents()
    if let pngData = RockshotStatsCardRenderer.pngData(for: image) {
      pb.setData(pngData, forType: .png)
    }
    if let tiff = image.tiffRepresentation {
      pb.setData(tiff, forType: .tiff)
    }
  }
}
