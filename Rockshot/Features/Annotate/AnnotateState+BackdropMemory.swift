//
//  AnnotateState+BackdropMemory.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AnnotateState、AnnotateBeautifyStyle 与 BackgroundStyle
 * [OUTPUT]: 提供 activateBackdropFromPaddingSlider(_:)、activateBackdropFromInsetSliderIfNeeded(_:) 与上次纯色/补边记忆接入
 * [POS]: 标注画布边距与补边滑杆自动激活背景时的记忆恢复逻辑，消除硬编码白底回退
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation
import SwiftUI

extension AnnotateState {
  /// 拉动边距滑杆从 `.none` 首次激活背景时，恢复用户上次使用的背景（无记录时走 `.gradient(.auto)`），不硬编码纯白。
  func activateBackdropFromPaddingSlider(_ newPadding: CGFloat) {
    padding = newPadding
    guard newPadding > 0, backgroundStyle == .none else { return }
    restoreRememberedBackdropPreserving(padding: newPadding)
  }

  /// 拉动 Inset 滑杆从 `.none` 首次激活背景时，恢复用户上次使用的背景与建议边距，不硬编码纯白。
  func activateBackdropFromInsetSliderIfNeeded(_ newInset: CGFloat) {
    inset = newInset
    guard newInset > 0, backgroundStyle == .none else { return }
    let targetPadding = padding > 0
      ? padding
      : AnnotateBeautifyStyle.suggestedPadding(for: CGSize(width: imageWidth, height: imageHeight))
    restoreRememberedBackdropPreserving(padding: targetPadding)
  }

  private func restoreRememberedBackdropPreserving(padding targetPadding: CGFloat) {
    let payload = AnnotateBeautifyStyle.payload(
      for: CGSize(width: imageWidth, height: imageHeight),
      defaults: backdropMemoryDefaults
    )
    let decodedStyle = payload.backgroundStyle.toBackgroundStyle()
    let resolvedStyle = decodedStyle == .none ? .gradient(.auto) : decodedStyle

    backgroundStyle = resolvedStyle
    isBlurredBackgroundEnabled = payload.isBlurredBackgroundEnabled && resolvedStyle.supportsBlurredBackgroundEffect
    blurredBackgroundEffect = payload.blurredBackgroundEffect
    if shadowIntensity <= 0 {
      shadowIntensity = payload.shadowIntensity > 0 ? payload.shadowIntensity : Self.defaultBackdropShadow
    }
    if cornerRadius <= 0 {
      cornerRadius = payload.cornerRadius > 0 ? payload.cornerRadius : suggestedBackdropCornerRadius
    }
    if outerCornerRadius == nil {
      outerCornerRadius = payload.outerCornerRadius
    }
    autoBalance = payload.autoBalance
    if insetColor == nil {
      insetColor = payload.insetColor
    }
    padding = targetPadding
  }
}
