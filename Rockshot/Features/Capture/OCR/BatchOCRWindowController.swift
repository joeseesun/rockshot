//
//  BatchOCRWindowController.swift
//  Rockshot
//
//  Window for reviewing, retrying, and copying combined OCR text from multiple screenshots
//  in grid order. Releases all image/window state on close.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class BatchOCRViewModel: ObservableObject {
  @Published var items: [BatchOCRPageItem]
  @Published var separator: BatchOCRSeparator = .blankLine
  @Published var isRunning = false
  @Published var didCopyFeedback = false

  private var runTask: Task<Void, Never>?

  init(items: [BatchOCRPageItem]) {
    self.items = items
    startAll()
  }

  var combinedText: String {
    BatchOCRService.combineText(
      items: items.map { ($0.title, $0.editableText) },
      separator: separator
    )
  }

  var completedCount: Int {
    items.filter {
      switch $0.status {
      case .succeeded, .failed: return true
      case .pending, .running: return false
      }
    }.count
  }

  func startAll() {
    runTask?.cancel()
    isRunning = true
    runTask = Task { @MainActor [weak self] in
      guard let self else { return }
      for idx in self.items.indices {
        guard !Task.isCancelled else { break }
        await self.recognizeItem(at: idx)
      }
      self.isRunning = false
      self.runTask = nil
    }
  }

  func retry(itemID: UUID) {
    guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
    Task { @MainActor [weak self] in
      await self?.recognizeItem(at: idx)
    }
  }

  private func recognizeItem(at index: Int) async {
    guard items.indices.contains(index) else { return }
    items[index].status = .running
    let url = items[index].url
    do {
      let text = try await BatchOCRService.recognizePage(at: url)
      guard items.indices.contains(index) else { return }
      items[index].editableText = text
      items[index].status = .succeeded
    } catch {
      guard items.indices.contains(index) else { return }
      items[index].status = .failed(error.localizedDescription)
    }
  }

  func copyAll() {
    let text = combinedText
    guard !text.isEmpty else { return }
    ClipboardHelper.copyText(text)
    didCopyFeedback = true
    AppToastManager.shared.show(
      message: AreaSelectionStyleOption.prefersChinese ? "已复制全部合并文字" : "Copied combined text",
      style: .success,
      duration: 1.5,
      variant: .compact
    )
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      self?.didCopyFeedback = false
    }
  }

  func cancel() {
    runTask?.cancel()
    runTask = nil
    isRunning = false
  }
}

private struct BatchOCRWindowView: View {
  @ObservedObject var viewModel: BatchOCRViewModel
  private var isChinese: Bool { AreaSelectionStyleOption.prefersChinese }

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      ScrollView {
        LazyVStack(spacing: 12) {
          ForEach($viewModel.items) { $item in
            pageCard(item: $item)
          }
        }
        .padding(16)
      }
      Divider()
      footer
    }
    .frame(minWidth: 640, minHeight: 460)
  }

  private var header: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(isChinese ? "合并识别文字" : "Combined OCR")
          .font(.system(size: 14, weight: .semibold))
        Text(
          isChinese
            ? "已完成 \(viewModel.completedCount) / \(viewModel.items.count) 张（顺序按勾选排列）"
            : "\(viewModel.completedCount) of \(viewModel.items.count) recognized"
        )
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .monospacedDigit()
      }

      Spacer()

      Picker(isChinese ? "分隔符" : "Separator", selection: $viewModel.separator) {
        ForEach(BatchOCRSeparator.allCases) { sep in
          Text(sep.title).tag(sep)
        }
      }
      .pickerStyle(.menu)
      .frame(width: 170)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  private func pageCard(item: Binding<BatchOCRPageItem>) -> some View {
    let value = item.wrappedValue
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("\(value.index + 1)")
          .font(.system(size: 11, weight: .bold, design: .rounded))
          .monospacedDigit()
          .frame(width: 20, height: 20)
          .background(Color.primary.opacity(0.08), in: Circle())

        Text(value.title)
          .font(.system(size: 12, weight: .medium))
          .lineLimit(1)
          .truncationMode(.middle)

        Spacer()

        statusBadge(for: value.status)

        Button {
          viewModel.retry(itemID: value.id)
        } label: {
          Label(isChinese ? "重试" : "Retry", systemImage: "arrow.clockwise")
            .font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(value.status == .running)
      }

      TextEditor(text: item.editableText)
        .font(.system(size: 12.5))
        .frame(minHeight: 72, maxHeight: 160)
        .padding(6)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
        )
    }
    .padding(12)
    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
    )
  }

  @ViewBuilder
  private func statusBadge(for status: BatchOCRPageStatus) -> some View {
    switch status {
    case .pending:
      Text(isChinese ? "等待中" : "Pending")
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
    case .running:
      HStack(spacing: 4) {
        ProgressView().controlSize(.mini)
        Text(isChinese ? "识别中…" : "Reading…")
          .font(.system(size: 10.5))
          .foregroundStyle(.secondary)
      }
    case .succeeded:
      Text(isChinese ? "✓ 已完成" : "✓ Done")
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.green)
    case .failed(let message):
      Text(message)
        .font(.system(size: 10.5))
        .foregroundStyle(.red)
        .lineLimit(1)
    }
  }

  private var footer: some View {
    HStack {
      if viewModel.isRunning {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text(isChinese ? "正在按顺序识别…" : "Recognizing pages…")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
      }
      Spacer()
      Button {
        viewModel.copyAll()
      } label: {
        Label(
          viewModel.didCopyFeedback
            ? (isChinese ? "已复制" : "Copied")
            : (isChinese ? "复制全部文字" : "Copy All Text"),
          systemImage: viewModel.didCopyFeedback ? "checkmark" : "doc.on.doc"
        )
      }
      .buttonStyle(.borderedProminent)
      .disabled(viewModel.combinedText.isEmpty)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }
}

@MainActor
final class BatchOCRWindowController: NSObject, NSWindowDelegate {
  static let shared = BatchOCRWindowController()

  private var window: NSWindow?
  private var viewModel: BatchOCRViewModel?

  override private init() {
    super.init()
  }

  func open(items: [BatchOCRPageItem]) {
    guard !items.isEmpty else { return }
    viewModel?.cancel()
    let vm = BatchOCRViewModel(items: items)
    viewModel = vm

    let win = self.window ?? makeWindow()
    self.window = win
    win.title = AreaSelectionStyleOption.prefersChinese ? "合并识别文字" : "Combined OCR"
    win.contentView = NSHostingView(rootView: BatchOCRWindowView(viewModel: vm))
    win.center()
    NSApp.activate(ignoringOtherApps: true)
    win.makeKeyAndOrderFront(nil)
  }

  private func makeWindow() -> NSWindow {
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    win.isReleasedWhenClosed = false
    win.minSize = NSSize(width: 600, height: 420)
    win.delegate = self
    return win
  }

  func windowWillClose(_ notification: Notification) {
    guard let closing = notification.object as? NSWindow, closing === window else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.window === closing, !closing.isVisible else { return }
      self.viewModel?.cancel()
      self.viewModel = nil
      closing.contentView = nil
      closing.delegate = nil
      self.window = nil
      MemoryPressureCoordinator.shared.reclaimIdleMemory()
    }
  }
}
