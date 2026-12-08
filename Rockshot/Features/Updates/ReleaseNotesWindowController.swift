//
//  ReleaseNotesWindowController.swift
//  Rockshot
//
//  [INPUT]: ReleaseNotesCatalog、PreferencesUpdateStatus、UpdaterManager
//  [OUTPUT]: ReleaseNotesWindowController、ReleaseNotesView
//  [POS]: Features/Updates 的自定义「版本更新说明」窗口，升级后轻提示、菜单栏与关于页共用入口；Snapzy 谱系说明只放在 GitHub README
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor
final class ReleaseNotesViewModel: ObservableObject {
  @Published private(set) var entries: [ReleaseNoteEntry] = ReleaseNotesCatalog.bundledEntries
  @Published private(set) var isRefreshing = false

  func refreshFromFeedIfAvailable() {
    guard !isRefreshing else { return }
    guard let feedString = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
          let feedURL = URL(string: feedString) else {
      return
    }
    isRefreshing = true
    Task {
      defer { self.isRefreshing = false }
      var request = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
      request.setValue("Rockshot/\(ReleaseNotesCatalog.currentShortVersion)", forHTTPHeaderField: "User-Agent")
      guard let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200 else {
        return
      }
      let merged = ReleaseNotesCatalog.mergedEntries(appcastData: data)
      if !merged.isEmpty {
        self.entries = merged
      }
    }
  }
}

@MainActor
final class ReleaseNotesWindowController: NSObject, NSWindowDelegate {
  static let shared = ReleaseNotesWindowController()

  private var window: NSWindow?
  private var viewModel: ReleaseNotesViewModel?

  private override init() {
    super.init()
  }

  func show() {
    let vm = viewModel ?? ReleaseNotesViewModel()
    viewModel = vm
    vm.refreshFromFeedIfAvailable()

    let window = self.window ?? makeWindow(viewModel: vm)
    self.window = window
    NSApp.setActivationPolicy(.regular)
    if !window.isVisible {
      window.center()
    }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func close() {
    window?.performClose(nil)
  }

  private func makeWindow(viewModel: ReleaseNotesViewModel) -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 580),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Rockshot · 更新说明"
    window.minSize = NSSize(width: 540, height: 460)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = false
    window.delegate = self
    CaptureChromeWindowRegistry.configureAppWindow(window)
    window.contentView = NSHostingView(
      rootView: ReleaseNotesView(viewModel: viewModel) { [weak self] in
        self?.close()
      }
    )
    window.center()
    return window
  }

  func windowWillClose(_ notification: Notification) {
    guard let closing = notification.object as? NSWindow, closing === window else { return }
    NSApp.revertActivationPolicyToAccessoryIfNeeded(excluding: closing)
    DispatchQueue.main.async { [weak self] in
      guard let self, self.window === closing, !closing.isVisible else { return }
      closing.contentView = nil
      closing.delegate = nil
      self.window = nil
      self.viewModel = nil
    }
  }
}

struct ReleaseNotesView: View {
  @ObservedObject var viewModel: ReleaseNotesViewModel
  @ObservedObject private var updateStatus = PreferencesUpdateStatus.shared
  let onClose: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(viewModel.entries) { entry in
            ReleaseNoteCard(
              entry: entry,
              badge: ReleaseNotesCatalog.badge(for: entry)
            )
          }
        }
        .padding(20)
      }
      Divider()
      footer
    }
    .frame(minWidth: 540, minHeight: 460)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 14) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .scaledToFit()
          .frame(width: 48, height: 48)

        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "Rockshot")
              .font(.system(size: 18, weight: .bold))
            Text(verbatim: "v\(ReleaseNotesCatalog.currentShortVersion) (\(ReleaseNotesCatalog.currentBuildNumber))")
              .font(.system(size: 12).monospacedDigit())
              .foregroundStyle(.secondary)
          }
          Text("macOS 截图、录屏、标注与剪贴板历史合一工具")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 8)

        Button(updateStatus.hasUpdate ? "立即更新" : "检查更新") {
          UpdaterManager.shared.checkForUpdates()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
      }

    }
    .padding(.horizontal, 20)
    .padding(.vertical, 16)
  }

  private var footer: some View {
    HStack {
      if let releases = URL(string: "https://github.com/joeseesun/rockshot/releases") {
        Link("GitHub 全部历史版本", destination: releases)
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
      }
      Spacer()
      Button("关闭") { onClose() }
        .keyboardShortcut(.cancelAction)
        .controlSize(.regular)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
  }
}

private struct ReleaseNoteCard: View {
  let entry: ReleaseNoteEntry
  let badge: ReleaseNoteBadge?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: "v\(entry.version)")
          .font(.system(size: 15, weight: .bold).monospacedDigit())
        if let badge {
          let label = badge == .current ? "当前版本" : "有新版本"
          let tint: Color = badge == .current ? Color.accentColor : Color.green
          Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.12)))
        }
        Spacer()
        if !entry.date.isEmpty {
          Text(verbatim: entry.date)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }

      if !entry.headline.isEmpty {
        Text(entry.headline)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(.primary.opacity(0.88))
      }

      VStack(alignment: .leading, spacing: 6) {
        ForEach(entry.highlights, id: \.self) { item in
          HStack(alignment: .top, spacing: 8) {
            Circle()
              .fill(Color.accentColor.opacity(0.75))
              .frame(width: 5, height: 5)
              .padding(.top, 6)
            Text(item)
              .font(.system(size: 12))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
  }
}
