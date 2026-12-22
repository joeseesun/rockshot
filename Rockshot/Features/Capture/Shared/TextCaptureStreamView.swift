//
//  TextCaptureStreamView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、TextCaptureContinuousSession、LiquidGlassTokens、TranslationIconPillButton 与 ClipboardHelper
 * [OUTPUT]: 提供 TextCaptureStreamL10n、TextCaptureStreamTopBarControls、TextCaptureStreamListView 与 TextCaptureStreamFooterActions
 * [POS]: Features/Capture/Shared 的连续 OCR / 翻译共享视图组件，遵循零悬停抖动、无左竖线、无 ✨ 图标及自定义 .tip() 规范
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

enum TextCaptureStreamL10n {
  static var refreshLastRegionTip: String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "原区免暗屏刷新 (⇧⌘R)",
      zhHant: "原區免暗螢幕重新整理 (⇧⌘R)",
      en: "Refresh last region in place (⇧⌘R)"
    )
  }

  static var previousEntryTip: String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "上一条 (⌘[)",
      zhHant: "上一條 (⌘[)",
      en: "Previous snippet (⌘[)"
    )
  }

  static var nextEntryTip: String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "下一条 (⌘])",
      zhHant: "下一條 (⌘])",
      en: "Next snippet (⌘])"
    )
  }

  static var mergeStreamLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "合并", zhHant: "合併", en: "Merge")
  }

  static var mergeStreamTip: String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "展开为连续列表，便于一次复制全部",
      zhHant: "展開為連續清單，便於一次複製全部",
      en: "Expand into a continuous stream to copy all"
    )
  }

  static var collapseStreamLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "单条", zhHant: "單條", en: "Single")
  }

  static var collapseStreamTip: String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "回到单条视图",
      zhHant: "回到單條檢視",
      en: "Return to single-snippet view"
    )
  }

  static func copyAllLabel(count: Int) -> String {
    CaptureShortcutTipsL10n.localized(
      zhHans: "复制全部 (\(count))",
      zhHant: "複製全部 (\(count))",
      en: "Copy All (\(count))"
    )
  }

  static var clearAllLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "清空", zhHant: "清空", en: "Clear")
  }

  static var copyItemTip: String {
    CaptureShortcutTipsL10n.localized(zhHans: "复制此条", zhHant: "複製此條", en: "Copy snippet")
  }

  static var removeItemTip: String {
    CaptureShortcutTipsL10n.localized(zhHans: "移除此条", zhHant: "移除此條", en: "Remove snippet")
  }

  static var copiedLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "已复制", zhHant: "已複製", en: "Copied")
  }

  static var translatingLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "翻译中…", zhHant: "翻譯中…", en: "Translating…")
  }

  static var newBadgeLabel: String {
    CaptureShortcutTipsL10n.localized(zhHans: "新", zhHant: "新", en: "New")
  }

  static var expandItemTip: String {
    CaptureShortcutTipsL10n.localized(zhHans: "展开查看全文", zhHant: "展開檢視全文", en: "Expand full text")
  }

  static var collapseItemTip: String {
    CaptureShortcutTipsL10n.localized(zhHans: "收起为摘要", zhHant: "收合為摘要", en: "Collapse summary")
  }
}

struct TextCaptureStreamTopBarControls: View {
  @ObservedObject var session: TextCaptureContinuousSession
  let onNavigatePrevious: () -> Void
  let onNavigateNext: () -> Void
  let onToggleMerged: () -> Void
  let onRefreshLastRegion: () -> Void

  var body: some View {
    HStack(spacing: 5) {
      if session.entries.count >= 2 {
        if !session.isStreamExpanded {
          pagerControl
          compactCapsuleButton(
            title: TextCaptureStreamL10n.mergeStreamLabel,
            tip: TextCaptureStreamL10n.mergeStreamTip,
            isActive: false,
            action: onToggleMerged
          )
        } else {
          compactCapsuleButton(
            title: TextCaptureStreamL10n.collapseStreamLabel,
            tip: TextCaptureStreamL10n.collapseStreamTip,
            isActive: true,
            action: onToggleMerged
          )
        }
      }

      if session.lastCaptureRect != nil {
        TranslationIconPillButton(
          systemName: "arrow.clockwise",
          tipText: TextCaptureStreamL10n.refreshLastRegionTip,
          action: onRefreshLastRegion
        )
      }
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  private var pagerControl: some View {
    HStack(spacing: 2) {
      Button(action: onNavigatePrevious) {
        Image(systemName: "chevron.left")
          .font(.system(size: 9.5, weight: .semibold))
          .frame(width: 18, height: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!session.state.canNavigatePrevious)
      .opacity(session.state.canNavigatePrevious ? 0.92 : 0.35)
      .tip(TextCaptureStreamL10n.previousEntryTip)

      Text(verbatim: "\(session.activeIndex + 1)/\(session.entries.count)")
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(LiquidGlassTokens.inkBody)
        .padding(.horizontal, 2)

      Button(action: onNavigateNext) {
        Image(systemName: "chevron.right")
          .font(.system(size: 9.5, weight: .semibold))
          .frame(width: 18, height: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!session.state.canNavigateNext)
      .opacity(session.state.canNavigateNext ? 0.92 : 0.35)
      .tip(TextCaptureStreamL10n.nextEntryTip)
    }
    .foregroundStyle(LiquidGlassTokens.inkPrimary)
    .padding(.horizontal, 3)
    .frame(height: 24)
    .background(Capsule(style: .continuous).fill(LiquidGlassTokens.veilFill.opacity(0.06)))
    .overlay(Capsule(style: .continuous).strokeBorder(LiquidGlassTokens.veilFill.opacity(0.10), lineWidth: 0.5))
  }

  private func compactCapsuleButton(
    title: String,
    tip: String,
    isActive: Bool,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(isActive ? Color.accentColor : LiquidGlassTokens.inkBody)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(
          Capsule(style: .continuous)
            .fill(isActive ? Color.accentColor.opacity(0.16) : LiquidGlassTokens.veilFill.opacity(0.06))
        )
        .overlay(
          Capsule(style: .continuous)
            .strokeBorder(
              isActive ? Color.accentColor.opacity(0.38) : LiquidGlassTokens.veilFill.opacity(0.10),
              lineWidth: 0.5
            )
        )
        .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
    .tip(tip)
  }
}

struct TextCaptureStreamListView: View {
  @ObservedObject var session: TextCaptureContinuousSession
  let showsTranslation: Bool
  let onCopyEntry: (TextCaptureStreamEntry) -> Void
  let onRemoveEntry: (UUID) -> Void

  @State private var copiedID: UUID?
  @State private var copyResetTask: Task<Void, Never>?
  @State private var manuallyExpandedIDs: Set<UUID> = []
  @State private var latestArrivalID: UUID?
  @State private var arrivalResetTask: Task<Void, Never>?
  @State private var hoveredID: UUID?

  private static let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

  var body: some View {
    let latestID = session.entries.last?.id

    ScrollViewReader { proxy in
      ScrollView(.vertical, showsIndicators: true) {
        LazyVStack(alignment: .leading, spacing: 6) {
          ForEach(Array(session.entries.enumerated()), id: \.element.id) { index, entry in
            let isLatest = entry.id == latestID
            let isExpanded = isLatest || manuallyExpandedIDs.contains(entry.id)
            if isExpanded {
              expandedStreamCard(index: index, entry: entry, isLatest: isLatest)
                .id(entry.id)
            } else {
              collapsedStreamRow(index: index, entry: entry)
                .id(entry.id)
            }
          }
        }
        .padding(.vertical, 6)
      }
      .onAppear {
        if let latestID {
          proxy.scrollTo(latestID, anchor: .bottom)
        }
      }
      .onChange(of: session.entries.last?.id) { newID in
        guard let newID else { return }
        withAnimation(.easeOut(duration: 0.18)) {
          manuallyExpandedIDs.removeAll()
        }
        withAnimation(.easeOut(duration: 0.22)) {
          proxy.scrollTo(newID, anchor: .bottom)
        }
        flashArrival(for: newID)
      }
    }
    .onDisappear {
      copyResetTask?.cancel()
      arrivalResetTask?.cancel()
    }
  }

  private func collapsedSummaryText(for entry: TextCaptureStreamEntry) -> (text: String, isPending: Bool) {
    let collapse: (String) -> String = { raw in
      raw
        .replacingOccurrences(of: "\r\n", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\t", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if showsTranslation {
      let translated = collapse(entry.translatedText ?? "")
      if !translated.isEmpty {
        return (translated, false)
      }
      return (collapse(entry.sourceText), true)
    }
    return (collapse(entry.sourceText), false)
  }

  private func collapsedStreamRow(index: Int, entry: TextCaptureStreamEntry) -> some View {
    let isHovered = hoveredID == entry.id
    let summary = collapsedSummaryText(for: entry)

    return HStack(spacing: 7) {
      Text(verbatim: "\(index + 1)")
        .font(.system(size: 10, weight: .semibold).monospacedDigit())
        .foregroundStyle(LiquidGlassTokens.inkBody)
        .frame(width: 18, height: 18)
        .background(Circle().fill(LiquidGlassTokens.veilFill.opacity(0.11)))

      if summary.isPending {
        ProgressView()
          .controlSize(.mini)
      }

      Text(summary.text)
        .font(.system(size: 11.5))
        .foregroundStyle(isHovered ? LiquidGlassTokens.inkPrimary : LiquidGlassTokens.inkBody)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)

      itemActionButtons(entry: entry, showCollapse: false)

      Image(systemName: "chevron.down")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(LiquidGlassTokens.inkMuted)
        .frame(width: 14, height: 14)
    }
    .padding(.horizontal, 9)
    .frame(height: 34)
    .background(Self.cardShape.fill(LiquidGlassTokens.veilFill.opacity(isHovered ? 0.08 : 0.035)))
    .overlay(Self.cardShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(isHovered ? 0.14 : 0.07), lineWidth: 0.5))
    .contentShape(Self.cardShape)
    .onHover { hovering in
      if hovering {
        hoveredID = entry.id
      } else if hoveredID == entry.id {
        hoveredID = nil
      }
    }
    .onTapGesture {
      withAnimation(.easeOut(duration: 0.18)) {
        manuallyExpandedIDs.insert(entry.id)
      }
    }
    .tip(TextCaptureStreamL10n.expandItemTip)
  }

  private func expandedStreamCard(index: Int, entry: TextCaptureStreamEntry, isLatest: Bool) -> some View {
    let isArriving = latestArrivalID == entry.id
    let primaryText = showsTranslation
      ? (entry.translatedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
      : entry.sourceText

    let backgroundFill = isArriving
      ? Color.accentColor.opacity(0.08)
      : LiquidGlassTokens.veilFill.opacity(isLatest ? 0.06 : 0.05)
    let strokeColor = isArriving
      ? Color.accentColor.opacity(0.42)
      : (isLatest ? Color.accentColor.opacity(0.22) : LiquidGlassTokens.veilFill.opacity(0.09))
    let strokeWidth: CGFloat = isArriving ? 1.0 : 0.5

    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 7) {
        Text(verbatim: "\(index + 1)")
          .font(.system(size: 10, weight: .bold).monospacedDigit())
          .foregroundStyle(isLatest ? Color.white : LiquidGlassTokens.inkBody)
          .frame(width: 18, height: 18)
          .background(
            Circle().fill(isLatest ? Color.accentColor.opacity(0.92) : LiquidGlassTokens.veilFill.opacity(0.14))
          )

        if let appName = entry.sourceAppName, !appName.isEmpty {
          Text(appName)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(LiquidGlassTokens.inkMuted)
            .lineLimit(1)
        }

        if isArriving {
          Text(TextCaptureStreamL10n.newBadgeLabel)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
            .transition(.opacity)
        }

        Spacer(minLength: 4)

        itemActionButtons(entry: entry, showCollapse: !isLatest)
      }

      if showsTranslation {
        Text(entry.sourceText)
          .font(.system(size: 11.5))
          .foregroundStyle(LiquidGlassTokens.inkMuted)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)

        if primaryText.isEmpty {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.mini)
            Text(TextCaptureStreamL10n.translatingLabel)
              .font(.system(size: 12))
              .foregroundStyle(LiquidGlassTokens.inkMuted)
          }
        } else {
          Text(primaryText)
            .font(.system(size: 13))
            .foregroundStyle(LiquidGlassTokens.inkPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        Text(entry.sourceText)
          .font(.system(size: 12.5))
          .foregroundStyle(LiquidGlassTokens.inkPrimary)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.cardShape.fill(backgroundFill))
    .overlay(Self.cardShape.strokeBorder(strokeColor, lineWidth: strokeWidth))
  }

  private func itemActionButtons(entry: TextCaptureStreamEntry, showCollapse: Bool) -> some View {
    let isCopied = copiedID == entry.id
    return HStack(spacing: 4) {
      Button {
        onCopyEntry(entry)
        copiedID = entry.id
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
          try? await Task.sleep(nanoseconds: 1_200_000_000)
          guard !Task.isCancelled else { return }
          if copiedID == entry.id { copiedID = nil }
        }
      } label: {
        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(isCopied ? Color.green : LiquidGlassTokens.inkMuted)
          .frame(width: 22, height: 22)
          .background(Circle().fill(LiquidGlassTokens.veilFill.opacity(0.06)))
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .tip(TextCaptureStreamL10n.copyItemTip)

      Button {
        manuallyExpandedIDs.remove(entry.id)
        onRemoveEntry(entry.id)
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(LiquidGlassTokens.inkMuted)
          .frame(width: 22, height: 22)
          .background(Circle().fill(LiquidGlassTokens.veilFill.opacity(0.06)))
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .tip(TextCaptureStreamL10n.removeItemTip)

      if showCollapse {
        Button {
          withAnimation(.easeOut(duration: 0.18)) {
            manuallyExpandedIDs.remove(entry.id)
          }
        } label: {
          Image(systemName: "chevron.up")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(LiquidGlassTokens.inkMuted)
            .frame(width: 22, height: 22)
            .background(Circle().fill(LiquidGlassTokens.veilFill.opacity(0.06)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .tip(TextCaptureStreamL10n.collapseItemTip)
      }
    }
  }

  private func flashArrival(for id: UUID) {
    arrivalResetTask?.cancel()
    withAnimation(.easeOut(duration: 0.16)) {
      latestArrivalID = id
    }
    arrivalResetTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_300_000_000)
      guard !Task.isCancelled else { return }
      withAnimation(.easeOut(duration: 0.35)) {
        if latestArrivalID == id {
          latestArrivalID = nil
        }
      }
    }
  }
}

struct TextCaptureStreamFooterActions: View {
  let count: Int
  let onClear: () -> Void
  let onCopyAll: () -> Void

  @State private var didCopyAll = false
  @State private var didIncrement = false
  @State private var resetTask: Task<Void, Never>?
  @State private var pulseTask: Task<Void, Never>?

  var body: some View {
    HStack(spacing: 8) {
      Button(action: onClear) {
        Text(TextCaptureStreamL10n.clearAllLabel)
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(LiquidGlassTokens.inkMuted)
          .padding(.horizontal, 10)
          .frame(height: 28)
          .background(Capsule(style: .continuous).fill(LiquidGlassTokens.veilFill.opacity(0.06)))
          .contentShape(Capsule(style: .continuous))
      }
      .buttonStyle(.plain)

      LiquidGlassActionButton(
        title: didCopyAll
          ? TextCaptureStreamL10n.copiedLabel
          : TextCaptureStreamL10n.copyAllLabel(count: count),
        icon: didCopyAll ? "checkmark" : "doc.on.doc",
        emphasis: .primary
      ) {
        onCopyAll()
        didCopyAll = true
        resetTask?.cancel()
        resetTask = Task { @MainActor in
          try? await Task.sleep(nanoseconds: 1_200_000_000)
          guard !Task.isCancelled else { return }
          didCopyAll = false
        }
      }
      .overlay(
        Capsule(style: .continuous)
          .strokeBorder(Color.white.opacity(didIncrement ? 0.65 : 0.0), lineWidth: 1.5)
          .allowsHitTesting(false)
      )
      .onChange(of: count) { _ in
        pulseTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
          didIncrement = true
        }
        pulseTask = Task { @MainActor in
          try? await Task.sleep(nanoseconds: 520_000_000)
          guard !Task.isCancelled else { return }
          withAnimation(.easeOut(duration: 0.30)) {
            didIncrement = false
          }
        }
      }
    }
    .onDisappear {
      resetTask?.cancel()
      pulseTask?.cancel()
    }
  }
}
