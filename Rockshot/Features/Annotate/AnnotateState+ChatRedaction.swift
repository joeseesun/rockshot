//
//  AnnotateState+ChatRedaction.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AnnotateState、Services/AnnotateChatRedactionService.swift、AppToastManager 与 SwiftUI。
 * [OUTPUT]: 为 AnnotateState 提供一键聊天隐私打码动作（autoRedactChat、applyChatRedactionResult、cancelChatRedactionScan）
 *           及 AnnotateChatRedactionRuntime。
 * [POS]: 连接聊天头像/昵称检测服务与 Annotate 标注与撤销栈。头像套用柔和 .gaussian 模糊，
 *        昵称与群标题套用 .skeleton（当前马赛克为 .pixelated 时套用 .pixelated），全部合并为单步 ⌘Z 可撤销批次。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

@MainActor
final class AnnotateChatRedactionRuntime {
  var operationID: UUID?
  var task: Task<Void, Never>?
  var toast: AppToastHandle?
}

extension AnnotateState {
  var isAnyAutoRedactionScanning: Bool {
    isSensitiveRedactionScanning || isChatRedactionScanning
  }

  var canAutoRedactChat: Bool {
    hasImage
      && editorMode == .annotate
      && !isCropInteractionActive
      && !isAnyAutoRedactionScanning
  }

  /// Applies detected chat avatar and nickname/title redactions in ONE single undoable batch:
  /// - Avatars receive soft `.gaussian` blur
  /// - Nicknames & group titles receive `.skeleton` (or `.pixelated` when user's `blurType == .pixelated`)
  @discardableResult
  func applyChatRedactionResult(_ result: AnnotateChatRedactionResult) -> Int {
    let clampedRegions = result.regions
      .map { region in
        AnnotateChatRedactionRegion(
          kind: region.kind,
          bounds: region.bounds.standardized.intersection(sourceImageBounds).standardized,
          confidence: region.confidence
        )
      }
      .filter { !$0.bounds.isEmpty && $0.bounds.width >= 2 && $0.bounds.height >= 2 }

    guard !clampedRegions.isEmpty else { return 0 }

    if editingTextAnnotationId != nil {
      commitTextEditing()
    }

    saveState()
    let blurProperties = annotationCreationProperties(for: .blur)
    let nameBlurType: BlurType = (blurType == .pixelated) ? .pixelated : .skeleton

    let newAnnotations = clampedRegions.map { region -> AnnotationItem in
      let resolvedStyle: BlurType = (region.kind == .avatar) ? .gaussian : nameBlurType
      return AnnotationItem(
        type: .blur(resolvedStyle),
        bounds: region.bounds,
        properties: blurProperties
      )
    }

    annotations.append(contentsOf: newAnnotations)
    // Leave items unselected so clicking any single redaction block selects only that block
    // for one-key Delete/Backspace removal (e.g. uncovering your own avatar/nickname), while
    // ⌘Z still reverts the whole batch in a single step.
    setSelectedAnnotationIds([])
    selectedTool = .selection
    hasUnsavedChanges = true
    finishTextEditing()
    return newAnnotations.count
  }

  func cancelChatRedactionScan() {
    chatRedactionRuntime.operationID = nil
    chatRedactionRuntime.task?.cancel()
    chatRedactionRuntime.task = nil
    isChatRedactionScanning = false
    if let toast = chatRedactionRuntime.toast {
      AppToastManager.shared.dismiss(toast)
      chatRedactionRuntime.toast = nil
    }
  }

  /// Runs Vision + Chat Gutter Tile detection on `effectiveSourceImage` and applies avatar + nickname redactions.
  func autoRedactChat() {
    guard canAutoRedactChat else { return }
    guard let image = effectiveSourceImage else {
      _ = AppToastManager.shared.show(
        message: L10n.AnnotateUI.autoRedactionImageUnavailable,
        style: .warning,
        variant: .compact
      )
      return
    }

    if editingTextAnnotationId != nil {
      commitTextEditing()
    }

    let operationID = UUID()
    chatRedactionRuntime.operationID = operationID
    isChatRedactionScanning = true
    chatRedactionRuntime.toast = AppToastManager.shared.show(
      message: L10n.SuperAnnotate.chatRedactScanning,
      style: .info,
      duration: nil,
      variant: .compact,
      iconMode: .spinner
    )

    let preferredLanguage = AppLanguageManager.shared.activeOCRLanguageIdentifier
    chatRedactionRuntime.task = Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await AnnotateChatRedactionService.detectChatElements(
          in: image,
          preferredLanguageIdentifier: preferredLanguage
        )
        guard self.chatRedactionRuntime.operationID == operationID, !Task.isCancelled else { return }

        self.isChatRedactionScanning = false
        self.chatRedactionRuntime.operationID = nil
        self.chatRedactionRuntime.task = nil

        let inserted = self.applyChatRedactionResult(result)
        if inserted == 0 {
          self.finishChatRedactionToast(
            message: L10n.SuperAnnotate.chatRedactNoMatches,
            style: .warning
          )
        } else {
          self.finishChatRedactionToast(
            message: L10n.AnnotateUI.autoRedactionComplete(inserted),
            style: .success
          )
        }

        DiagnosticLogger.shared.log(.info, .annotate, "Chat avatar/nickname redaction completed", context: [
          "regions": "\(inserted)",
          "avatars": "\(result.avatarRegions.count)",
          "names": "\(result.nameRegions.count)"
        ])
      } catch {
        guard self.chatRedactionRuntime.operationID == operationID, !Task.isCancelled else { return }
        self.isChatRedactionScanning = false
        self.chatRedactionRuntime.operationID = nil
        self.chatRedactionRuntime.task = nil
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        self.finishChatRedactionToast(message: message, style: .error)
      }
    }
  }

  private func finishChatRedactionToast(message: String, style: AppToastStyle) {
    if let toast = chatRedactionRuntime.toast {
      AppToastManager.shared.update(
        toast,
        message: message,
        style: style,
        duration: 2.2,
        variant: .compact
      )
      chatRedactionRuntime.toast = nil
    } else {
      _ = AppToastManager.shared.show(
        message: message,
        style: style,
        duration: 2.2,
        variant: .compact
      )
    }
  }
}
