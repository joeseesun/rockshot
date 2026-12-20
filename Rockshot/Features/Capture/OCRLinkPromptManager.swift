//
//  OCRLinkPromptManager.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、SwiftUI、OCRLinkDetector（OCRActionableEntity）、ClipboardHelper 与 AppToastManager。
 * [OUTPUT]: 提供 OCRLinkPromptManager（在 OCR 后以 Liquid Glass 浮条呈现链接、邮箱、电话与二维码的一键操作）。
 * [POS]: Features/Capture 的 OCR 实体快捷动作层，兼容历史 show(links:) 入口并扩展多实体类型与超过 3 项折叠。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

@MainActor
final class OCRLinkPromptManager {
  static let shared = OCRLinkPromptManager()

  private static let autoDismissDelay: TimeInterval = 10
  fileprivate static let panelWidth: CGFloat = 396
  /// Sits above the bottom-center toast slot so a "Copied to Clipboard"
  /// success toast and this prompt never overlap.
  private static let bottomMargin: CGFloat = 100

  private var panel: NSPanel?
  private var dismissTask: Task<Void, Never>?
  private var activePresentationID = UUID()

  private init() {}

  func show(links: [URL]) {
    let entities = links.map {
      OCRActionableEntity(
        kind: .link,
        rawValue: $0.absoluteString,
        displayValue: OCRLinkDetector.displayString(for: $0),
        actionURL: $0
      )
    }
    show(entities: entities)
  }

  func show(entities: [OCRActionableEntity]) {
    guard !entities.isEmpty, let screen = targetScreen() else { return }

    dismissTask?.cancel()
    dismissTask = nil
    panel?.orderOut(nil)
    panel = nil

    let presentationID = UUID()
    activePresentationID = presentationID

    let content = OCREntityPromptView(
      entities: entities,
      onOpenURL: { [weak self] url, kind in
        NSWorkspace.shared.open(url)
        DiagnosticLogger.shared.log(
          .info,
          .ocr,
          "OCR entity prompt triggered action",
          context: ["kind": kind.rawValue, "scheme": url.scheme ?? ""]
        )
        self?.dismiss(presentationID: presentationID)
      },
      onOpenAllLinks: { [weak self] urls in
        for url in urls {
          NSWorkspace.shared.open(url)
        }
        DiagnosticLogger.shared.log(.info, .ocr, "OCR entity prompt opened all links", context: ["count": "\(urls.count)"])
        self?.dismiss(presentationID: presentationID)
      },
      onClose: { [weak self] in
        self?.dismiss(presentationID: presentationID)
      },
      onHoverChange: { [weak self] hovering in
        self?.setHoverPaused(hovering, presentationID: presentationID)
      },
      onLayoutHeightChanged: { [weak self] in
        self?.resizePanelToFit(presentationID: presentationID)
      }
    )

    let hostingView = NSHostingView(rootView: content)
    let fittingSize = hostingView.fittingSize
    let size = CGSize(width: Self.panelWidth, height: max(56, fittingSize.height))

    let visibleFrame = screen.visibleFrame
    let frame = CGRect(
      x: visibleFrame.midX - size.width / 2,
      y: visibleFrame.minY + Self.bottomMargin,
      width: size.width,
      height: size.height
    )

    let newPanel = NSPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    newPanel.level = .statusBar
    newPanel.isOpaque = false
    newPanel.backgroundColor = .clear
    newPanel.hasShadow = true
    newPanel.isMovable = true
    newPanel.isMovableByWindowBackground = true
    newPanel.becomesKeyOnlyIfNeeded = true
    newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    newPanel.contentView = hostingView
    newPanel.alphaValue = 0
    newPanel.orderFrontRegardless()
    panel = newPanel

    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.16
      newPanel.animator().alphaValue = 1
    }

    scheduleAutoDismiss(presentationID: presentationID)
    DiagnosticLogger.shared.log(
      .info,
      .ocr,
      "OCR entity prompt shown",
      context: ["entityCount": "\(entities.count)"]
    )
  }

  private func resizePanelToFit(presentationID: UUID) {
    guard presentationID == activePresentationID, let panel, let contentView = panel.contentView else { return }
    let fitting = contentView.fittingSize
    let newHeight = max(56, fitting.height)
    let frame = CGRect(
      x: panel.frame.origin.x,
      y: panel.frame.origin.y,
      width: Self.panelWidth,
      height: newHeight
    )
    panel.setFrame(frame, display: true, animate: true)
  }

  private func scheduleAutoDismiss(presentationID: UUID) {
    dismissTask?.cancel()
    dismissTask = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: UInt64(Self.autoDismissDelay * 1_000_000_000))
        self?.dismiss(presentationID: presentationID)
      } catch {
        // Cancelled — a newer presentation or hover pause took over.
      }
    }
  }

  private func setHoverPaused(_ paused: Bool, presentationID: UUID) {
    guard presentationID == activePresentationID else { return }
    if paused {
      dismissTask?.cancel()
      dismissTask = nil
    } else {
      scheduleAutoDismiss(presentationID: presentationID)
    }
  }

  private func dismiss(presentationID: UUID) {
    guard presentationID == activePresentationID else { return }
    dismissTask?.cancel()
    dismissTask = nil

    guard let panel else { return }
    self.panel = nil
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = 0.16
      panel.animator().alphaValue = 0
    }, completionHandler: {
      panel.orderOut(nil)
    })
  }

  private func targetScreen() -> NSScreen? {
    let mouseLocation = NSEvent.mouseLocation
    if let hovered = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
      return hovered
    }
    return NSScreen.main ?? NSScreen.screens.first
  }
}

// MARK: - View

private struct OCREntityPromptView: View {
  let entities: [OCRActionableEntity]
  let onOpenURL: (URL, OCREntityKind) -> Void
  let onOpenAllLinks: ([URL]) -> Void
  let onClose: () -> Void
  let onHoverChange: (Bool) -> Void
  let onLayoutHeightChanged: () -> Void

  private static let collapsedLimit = 3

  @State private var appeared = false
  @State private var isExpanded = false
  @State private var isHoveringClose = false

  private var visibleEntities: [OCRActionableEntity] {
    if isExpanded || entities.count <= Self.collapsedLimit {
      return entities
    }
    return Array(entities.prefix(Self.collapsedLimit))
  }

  private var hiddenCount: Int {
    max(0, entities.count - Self.collapsedLimit)
  }

  private var openableWebLinks: [URL] {
    entities.compactMap { entity in
      guard let url = entity.actionURL,
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
      else { return nil }
      return url
    }
  }

  private var isLinksOnly: Bool {
    entities.allSatisfy { $0.kind == .link }
  }

  var body: some View {
    VStack(alignment: .center, spacing: 6) {
      Capsule()
        .fill(Color.primary.opacity(0.18))
        .frame(width: 28, height: 3.5)

      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .center, spacing: 10) {
          ZStack {
            Circle()
              .fill(
                LinearGradient(
                  colors: [Color.blue.opacity(0.2), Color.cyan.opacity(0.15)],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
              )
            Image(systemName: headerSymbol)
              .font(.system(size: 13, weight: .bold))
              .foregroundStyle(
                LinearGradient(
                  colors: [Color.blue, Color.cyan],
                  startPoint: .topLeading,
                  endPoint: .bottomTrailing
                )
              )
          }
          .frame(width: 28, height: 28)

          VStack(alignment: .leading, spacing: 1) {
            Text(title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundColor(.primary)

            Text(subtitle)
              .font(.system(size: 11, weight: .regular))
              .foregroundColor(.secondary)
              .lineLimit(1)
          }

          Spacer(minLength: 6)

          if openableWebLinks.count > 1 {
            Button {
              onOpenAllLinks(openableWebLinks)
            } label: {
              HStack(spacing: 4) {
                Text(L10n.OCR.openAllLinks)
                  .font(.system(size: 11, weight: .medium))
                  .lineLimit(1)
                  .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "arrow.up.right")
                  .font(.system(size: 9, weight: .bold))
              }
              .foregroundStyle(Color.accentColor)
              .padding(.horizontal, 8)
              .padding(.vertical, 4)
              .background(
                Capsule(style: .continuous)
                  .fill(Color.accentColor.opacity(0.12))
              )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
            .tip(L10n.OCR.openAllLinks)
          }

          Button(action: onClose) {
            Image(systemName: "xmark")
              .font(.system(size: 10, weight: .bold))
              .foregroundColor(isHoveringClose ? .primary : .secondary)
              .frame(width: 20, height: 20)
              .background(
                Circle()
                  .fill(isHoveringClose ? Color.primary.opacity(0.1) : Color.clear)
              )
              .contentShape(Circle())
          }
          .buttonStyle(.plain)
          .onHover { isHoveringClose = $0 }
          .accessibilityLabel(L10n.Common.close)
        }

        VStack(spacing: 6) {
          ForEach(visibleEntities) { entity in
            OCREntityRowCard(entity: entity) { url in
              onOpenURL(url, entity.kind)
            }
          }
        }

        if hiddenCount > 0 {
          Button {
            withAnimation(.easeInOut(duration: 0.16)) {
              isExpanded.toggle()
            }
            DispatchQueue.main.async {
              onLayoutHeightChanged()
            }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
              Text(isExpanded ? L10n.SmartOCR.entityCollapse : L10n.SmartOCR.entityShowMore(hiddenCount))
                .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
          }
          .buttonStyle(.plain)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 12)
    .frame(width: OCRLinkPromptManager.panelWidth, alignment: .leading)
    .background(.regularMaterial, in: Radius.rect(Radius.panel))
    .overlay(
      Radius.rect(Radius.panel)
        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
    )
    .scaleEffect(appeared ? 1.0 : 0.96)
    .opacity(appeared ? 1.0 : 0.0)
    .onAppear {
      withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
        appeared = true
      }
    }
    .onHover(perform: onHoverChange)
  }

  private var headerSymbol: String {
    guard entities.count == 1, let only = entities.first else {
      return isLinksOnly ? "link" : "list.bullet.rectangle"
    }
    switch only.kind {
    case .link: return "link"
    case .email: return "envelope"
    case .phone: return "phone"
    case .qrCode: return "qrcode"
    }
  }

  private var title: String {
    if isLinksOnly {
      return entities.count == 1
        ? L10n.OCR.linkDetectedTitle
        : L10n.OCR.linksDetectedTitle(entities.count)
    }
    return entities.count == 1
      ? L10n.SmartOCR.entityPromptTitleSingle
      : L10n.SmartOCR.entityPromptTitleMultiple(entities.count)
  }

  private var subtitle: String {
    if entities.count == 1, let first = entities.first {
      return first.displayValue
    }
    return L10n.PreferencesCapture.ocrLinkDetectionDescription
  }
}

private struct OCREntityRowCard: View {
  let entity: OCRActionableEntity
  let onOpen: (URL) -> Void

  @State private var isHoveringRow = false
  @State private var isHoveringCopy = false
  @State private var isHoveringPrimary = false
  @State private var isCopied = false

  private var iconName: String {
    switch entity.kind {
    case .link: return "globe"
    case .email: return "envelope"
    case .phone: return "phone"
    case .qrCode: return "qrcode"
    }
  }

  private var primaryActionLabel: String {
    switch entity.kind {
    case .link, .qrCode: return L10n.Common.open
    case .email: return L10n.SmartOCR.entityActionEmail
    case .phone: return L10n.SmartOCR.entityActionCall
    }
  }

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: iconName)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isHoveringRow ? Color.accentColor : Color.secondary)
        .frame(width: 14)

      Text(entity.displayValue)
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(.primary)
        .lineLimit(1)
        .truncationMode(.middle)

      Spacer(minLength: 4)

      HStack(spacing: 4) {
        Button {
          copyEntity()
        } label: {
          Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(isCopied ? .green : (isHoveringCopy ? .primary : .secondary))
            .frame(width: 22, height: 22)
            .background(
              Radius.controlRect(forHeight: 22)
                .fill(isHoveringCopy ? Color.primary.opacity(0.1) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHoveringCopy = $0 }
        .tip(L10n.Common.copy)

        if let actionURL = entity.actionURL {
          Button {
            onOpen(actionURL)
          } label: {
            HStack(spacing: 3) {
              Text(primaryActionLabel)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
              Image(systemName: "arrow.up.right")
                .font(.system(size: 9, weight: .bold))
            }
            .foregroundColor(isHoveringPrimary ? .white : Color.primary.opacity(0.85))
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
              Capsule(style: .continuous)
                .fill(isHoveringPrimary ? Color.accentColor : Color.primary.opacity(0.08))
            )
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .fixedSize(horizontal: true, vertical: false)
          .layoutPriority(1)
          .onHover { isHoveringPrimary = $0 }
          .tip(L10n.OCR.openLinkAccessibility(entity.rawValue))
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(
      Radius.rect(Radius.tile)
        .fill(isHoveringRow ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03))
    )
    .overlay(
      Radius.rect(Radius.tile)
        .strokeBorder(isHoveringRow ? Color.accentColor.opacity(0.25) : Color.clear, lineWidth: 0.5)
    )
    .contentShape(Rectangle())
    .onHover { hovering in
      withAnimation(.easeInOut(duration: 0.12)) {
        isHoveringRow = hovering
      }
    }
  }

  private func copyEntity() {
    ClipboardHelper.copyText(entity.rawValue)
    withAnimation(.easeInOut(duration: 0.15)) {
      isCopied = true
    }
    AppToastManager.shared.show(
      message: L10n.SmartOCR.entityCopiedToast,
      style: .success,
      position: .bottomCenter,
      duration: 1.5,
      variant: .compact
    )
    Task {
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      await MainActor.run {
        withAnimation(.easeInOut(duration: 0.15)) {
          isCopied = false
        }
      }
    }
  }
}
