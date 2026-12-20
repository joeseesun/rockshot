//
//  QuickAccessCardView.swift
//  Rockshot
//
//  Single quick access card with swipe-to-dismiss and drag-to-external-app
//  Direction-based gesture handling: swipe toward edge = dismiss, drag away = external app
//
/**
 * [INPUT]: 依赖 QuickAccessManager、QuickAccessActionConfigurationStore、ComposerWindowController、TranslationCardManager 与动作按钮组件。
 * [OUTPUT]: 提供 QuickAccessCardView。
 * [POS]: 快捷访问的单张卡片。悬停按钮常驻视图树，只切换透明度与命中，
 *        避免插入视图重建跟踪区域，引发悬停进出循环与闪烁。
 *        双击编辑只挂在缩略图与遮罩上，按钮单击因此按下即触发。
 *        默认右上角是「固定」，左上角是「关闭」（对标 CleanShot X）。已固定的卡片常显图钉。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

/// Displays a single item preview with hover-activated actions and swipe gestures
struct QuickAccessCardView: View {
  let item: QuickAccessItem
  let manager: QuickAccessManager
  var onHover: ((Bool) -> Void)? = nil

  @ObservedObject private var preferencesManager = PreferencesManager.shared
  @ObservedObject private var actionConfiguration = QuickAccessActionConfigurationStore.shared
  @ObservedObject private var actionShortcuts = QuickAccessActionShortcutStore.shared
  @ObservedObject private var trackpadSwipeModeStore = QuickAccessTrackpadSwipeModeStore.shared
  @ObservedObject private var swipeActionStore = QuickAccessSwipeActionStore.shared
  @ObservedObject private var cloudManager = CloudManager.shared
  @State private var isHovering = false
  @State private var isInlineMediaPlaying = true
  @State private var isDragging = false
  @State private var isSwiping = false
  @State private var isDismissing = false
  @State private var isCollapsing = false
  @State private var isThrowingOut = false
  /// 0...1 progress of a live two-finger move down toward the edge (#591).
  @State private var collapseSwipeProgress: CGFloat = 0
  @State private var swipeOffset: CGFloat = 0
  @State private var swipeHapticGate = QuickAccessSwipeHapticGate()
  @State private var isCloudUploading = false
  @State private var cloudUploadProgress: Double = 0
  @State private var cardAnchor = QuickAccessCardAnchor()
  @State private var optimizeButtonAnchor = QuickAccessCardAnchor()
  @Environment(\.accessibilityReduceMotion) var reduceMotion

  private let cornerRadius = Radius.card

  private var scaledWidth: CGFloat { QuickAccessLayout.scaledCardWidth(CGFloat(manager.overlayScale)) }
  private var scaledHeight: CGFloat { QuickAccessLayout.scaledCardHeight(CGFloat(manager.overlayScale)) }

  private var dismissDirection: CGFloat {
    manager.position.isLeftSide ? -1 : 1
  }

  var body: some View {
    cardContent
      .frame(width: scaledWidth, height: scaledHeight)
      .onHover { hovering in
        guard !isThrowingOut else { return }
        // `.animation(_:value: isHovering)` below drives the fade; no withAnimation here.
        isHovering = hovering
        onHover?(hovering)
        manager.setHoveredItem(id: item.id, hovering: hovering)
        if manager.pauseCountdownOnHover {
          hovering ? manager.pauseCountdown(for: item.id) : manager.resumeCountdown(for: item.id)
        }
      }
      .background(
        QuickAccessContextMenuPresenter(
          entries: (isSwiping || isThrowingOut) ? [] : quickAccessContextMenuEntries
        )
        .frame(width: scaledWidth, height: scaledHeight)
      )
      .background(
        QuickAccessCardAnchorView(anchor: cardAnchor)
          .frame(width: scaledWidth, height: scaledHeight)
          .allowsHitTesting(false)
      )
      .overlay(dragInteractionBridge.frame(width: scaledWidth, height: scaledHeight))
      .onDisappear {
        isDragging = false
        isHovering = false
        swipeHapticGate.reset()
        // A card can be pulled out from under the pointer (editor opened, countdown
        // fired) without SwiftUI reporting hover-exit.
        manager.setHoveredItem(id: item.id, hovering: false)
      }
      .onAppear {
        isDismissing = false
        isCollapsing = false
        isThrowingOut = false
        collapseSwipeProgress = 0
        swipeOffset = 0
        swipeHapticGate.reset()
        isSwiping = false
        isDragging = false
        isHovering = false
      }
      .onReceive(manager.$items) { updatedItems in
        guard let currentItem = updatedItems.first(where: { $0.id == item.id }) else { return }
        if !currentItem.isWindowOpen && swipeOffset != 0 && !isSwiping && !isDismissing && !isCollapsing && !isThrowingOut {
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            swipeOffset = 0
          }
        }
      }
      .onReceive(manager.cardShortcutTrigger) { trigger in
        guard trigger.itemID == item.id, canPerformCardActions, !isThrowingOut else { return }
        performAction(trigger.action)
      }
      .animation(QuickAccessAnimations.hoverOverlay, value: isHovering)
  }

  private var cardContent: some View {
    ZStack(alignment: .center) {
      thumbnailLayer
        .onTapGesture(count: 2, perform: handleDoubleClick)

      // 已固定的卡片常显一枚图钉，位置与「固定」角位一致。
      // 悬停时角位按钮接管同一位置，图钉只淡出不移除，避免重建跟踪区域。
      if item.isPinned {
        pinIndicator
          .opacity(isPinActionOnCard && showsActionOverlay ? 0 : 1)
          .allowsHitTesting(!(isPinActionOnCard && showsActionOverlay))
      }

      if !(item.isVideo && item.processingState == .idle), let duration = item.formattedDuration {
        durationBadge(duration)
      }

      if item.processingState != .idle {
        QuickAccessProgressView(state: item.processingState)
          .transition(.opacity)
      }

      if isCloudUploading {
        QuickAccessProgressView(state: .processing(progress: cloudUploadProgress))
          .transition(.opacity)
      }

      // Hover overlay. The buttons stay mounted and only fade. Inserting views
      // under the pointer rebuilds their tracking areas, which makes AppKit send
      // the card a spurious exit/enter pair: the overlay then blinks in a loop.
      if hasVisibleOverlayActions {
        hoverOverlay
          .opacity(showsActionOverlay ? 1 : 0)
          .allowsHitTesting(showsActionOverlay)
      }

      // Corner buttons, same rule.
      if !cornerOverlayActions.isEmpty {
        cornerButtons
          .opacity(showsActionOverlay ? 1 : 0)
          .allowsHitTesting(showsActionOverlay)
      }

      if item.isVideo && item.processingState == .idle {
        playbackBadge
      }
    }
    .frame(width: scaledWidth, height: scaledHeight)
    .quickAccessCardSurface(cornerRadius: cornerRadius)
    .overlay {
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .strokeBorder(Color.accentColor, lineWidth: QuickAccessOverlayStyle.hoverRingWidth)
        .opacity(showsActionOverlay && item.confirmation == nil ? 1 : 0)
        .allowsHitTesting(false)
    }
    .overlay { confirmationOverlay }
    .scaleEffect(
      reduceMotion
        ? 1
        : QuickAccessCollapseSwipePolicy.cardScale(progress: collapseSwipeProgress)
          * (isCollapseMotion ? 1 : QuickAccessSwipeMotion.cardScale(
            offset: swipeOffset,
            cardWidth: scaledWidth,
            isDismissing: isDismissing
          )),
      anchor: collapseSwipeProgress > 0
        ? (manager.position.isLeftSide ? .leading : .trailing)
        : .center
    )
    .opacity(cardOpacity)
    .offset(
      x: reduceMotion ? 0 : swipeOffset + collapseSwipeDrift,
      y: reduceMotion ? 0 : QuickAccessCollapseSwipePolicy.cardDrop(progress: collapseSwipeProgress)
    )
  }

  // MARK: - Computed Properties

  /// Actions show only while hovered and the card is at rest.
  /// 复制成功的确认层：盖住按钮，显示对勾与文字，随后卡片飞走。
  private var confirmationOverlay: some View {
    ZStack {
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(QuickAccessOverlayStyle.scrim)
      VStack(spacing: 6) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 26, weight: .semibold))
          .symbolRenderingMode(.palette)
          .foregroundStyle(.white, Color.green)
        Text(item.confirmation ?? "")
          .font(QuickAccessOverlayStyle.textButtonFont)
          .foregroundColor(.white)
      }
      .scaleEffect(item.confirmation == nil ? 0.8 : 1)
    }
    .opacity(item.confirmation == nil ? 0 : 1)
    .allowsHitTesting(item.confirmation != nil)
  }

  private var showsActionOverlay: Bool {
    isHovering && !isSwiping && !isThrowingOut && collapseSwipeProgress == 0 && canPerformCardActions
  }

  private var cardOpacity: Double {
    QuickAccessSwipeMotion.cardOpacity(
      offset: swipeOffset,
      cardWidth: scaledWidth,
      isDismissing: isDismissing,
      isCollapseMotion: isCollapseMotion,
      isDragging: isDragging,
      reduceMotion: reduceMotion
    )
  }

  /// True while the card is (or is being swiped toward) collapsing into its edge.
  private var isCollapseMotion: Bool {
    if isCollapsing { return true }
    guard swipeOffset != 0 else { return false }
    if manager.swipeTowardEdgeCollapses && swipeOffset * dismissDirection > 0 { return true }
    return swipeActionStore.action(for: swipeOffset > 0 ? .right : .left) == .collapseToEdge
  }

  private var captureType: CaptureType {
    item.isVideo ? .recording : .screenshot
  }

  private var isTempFile: Bool {
    TempCaptureManager.shared.isTempFile(item.url)
  }

  private var saveOrOpenActionTitle: String {
    isTempFile ? L10n.Common.save : L10n.Common.open
  }

  private var editActionTitle: String {
    item.isVideo ? L10n.QuickAccess.editVideo : L10n.AnnotateUI.modeAnnotate
  }

  private var deleteActionTitle: String {
    isTempFile ? L10n.Common.deleteAction : L10n.Common.moveToTrash
  }

  private var alreadyUploadedToCloud: Bool {
    item.cloudURL != nil && !item.isCloudStale
  }

  private var cloudActionTitle: String {
    if alreadyUploadedToCloud {
      return L10n.AnnotateUI.uploadedToCloud
    }
    return item.isCloudStale ? L10n.AnnotateUI.reuploadToCloud : L10n.AnnotateUI.uploadToCloud
  }

  private var cloudActionIcon: String {
    alreadyUploadedToCloud ? "checkmark.icloud" : "icloud.and.arrow.up"
  }

  private var canPerformCardActions: Bool {
    item.processingState == .idle && !isCloudUploading
  }

  private var orderedEnabledActions: [QuickAccessActionKind] {
    actionConfiguration.orderedActions(includeDisabled: false)
  }

  private var primaryOverlayActions: [QuickAccessActionKind] {
    QuickAccessActionSlot.centerSlots.compactMap(overlayAction)
  }

  private var cornerOverlayActions: [QuickAccessActionKind] {
    QuickAccessActionSlot.cornerSlots.compactMap(overlayAction)
  }

  private var hasVisibleOverlayActions: Bool {
    !primaryOverlayActions.isEmpty || !cornerOverlayActions.isEmpty || showsUnassignedTranslateOverlayButton
  }

  private var showsUnassignedTranslateOverlayButton: Bool {
    !item.isVideo
      && actionConfiguration.isEnabled(.translate)
      && actionConfiguration.assignedSlot(for: .translate) == nil
      && scaledHeight >= 96
  }

  private func overlayAction(in slot: QuickAccessActionSlot) -> QuickAccessActionKind? {
    guard let action = actionConfiguration.action(in: slot),
          actionConfiguration.isEnabled(action),
          isActionAvailable(action, on: .overlay) else {
      return nil
    }
    return action
  }

  // MARK: - Gestures

  private var dragInteractionBridge: some View {
    QuickAccessDraggableView(
      fileURL: item.url,
      thumbnail: item.thumbnail,
      dismissDirection: dismissDirection,
      dragDropEnabled: manager.dragDropEnabled,
      twoFingerSwipeToDismissEnabled: manager.twoFingerSwipeToDismissEnabled,
      swipeMode: trackpadSwipeModeStore.mode,
      onDragStarted: {
        isDragging = true
      },
      onDragEnded: { success in
        isDragging = false
        if success {
          // Only remove card from UI — don't delete the file.
          // Temp files stay available for the receiving app.
          manager.dismissCard(id: item.id)
        }
      },
      onSwipeChanged: { translation in
        guard !isThrowingOut, !isDismissing, !isCollapsing else { return }
        let finalTranslation = swipeResolver.liveTranslation(translation)

        var transaction = Transaction()
        transaction.disablesAnimations = true

        guard finalTranslation != 0,
              let action = swipeResolver.previewAction(forTranslation: finalTranslation) else {
          withTransaction(transaction) {
            if swipeOffset != 0 { swipeOffset = 0 }
            if isSwiping { isSwiping = false }
          }
          swipeHapticGate.reset()
          return
        }

        let enabled = isActionEnabled(action)
        let nextOffset = reduceMotion
          ? 0
          : QuickAccessSwipeMotion.visualOffset(
            forLiveTranslation: finalTranslation,
            cardWidth: scaledWidth,
            isActionEnabled: enabled
          )

        withTransaction(transaction) {
          swipeOffset = nextOffset
          if !isSwiping {
            isSwiping = true
          }
        }

        if swipeHapticGate.update(offset: finalTranslation, isActionEnabled: enabled) {
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        }
      },
      onSwipeEnded: { translation, velocity in
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
          isSwiping = false
        }
        handleSwipeEnded(translation: translation, velocity: velocity)
      },
      swipeSensitivity: CGFloat(manager.swipeSensitivity),
      dragOnly: false,
      reservedScrollAxis: nil,
      onVerticalSwipe: collapseSwipeHandler
    )
  }

  private var swipeResolver: QuickAccessSwipeResolver {
    QuickAccessSwipeResolver(
      leftAction: swipeActionStore.action(for: .left),
      rightAction: swipeActionStore.action(for: .right),
      hideCardWhenWindowOpen: manager.hideCardWhenWindowOpen,
      collapsesTowardEdge: manager.swipeTowardEdgeCollapses,
      edgeDirection: dismissDirection
    )
  }

  // MARK: - Two-finger move down to collapse (#591)

  private var collapseSwipeHandler: ((QuickAccessVerticalSwipeTracker.Update) -> Void)? {
    guard actionConfiguration.isEnabled(.collapseToEdge), canPerformCardActions else { return nil }
    return { update in handleCollapseSwipe(update) }
  }

  private var collapseSwipeDrift: CGFloat {
    QuickAccessCollapseSwipePolicy.cardDrift(progress: collapseSwipeProgress, edgeDirection: dismissDirection)
  }

  /// The card follows the fingers down, shrinking toward its edge; releasing
  /// past the threshold (or flicking) tucks it in, otherwise it springs back.
  private func handleCollapseSwipe(_ update: QuickAccessVerticalSwipeTracker.Update) {
    switch update {
    case let .changed(distance):
      guard !reduceMotion else { return }
      // Live tracking: no animation, the card is glued to the fingers.
      collapseSwipeProgress = QuickAccessCollapseSwipePolicy.collapseProgress(distance: distance)
    case let .ended(distance, velocity):
      if QuickAccessCollapseSwipePolicy.shouldCollapse(distance: distance, velocity: velocity) {
        collapseToEdge()
      } else {
        withAnimation(QuickAccessEdgePeekView.motion) {
          collapseSwipeProgress = 0
        }
      }
    case .cancelled:
      withAnimation(QuickAccessEdgePeekView.motion) {
        collapseSwipeProgress = 0
      }
    }
  }

  private func handleSwipeEnded(translation: CGFloat, velocity: CGFloat) {
    defer { swipeHapticGate.reset() }
    guard !isThrowingOut else { return }

    let outcome = swipeResolver.resolveEnd(
      translation: translation,
      velocity: velocity,
      isActionEnabled: isActionEnabled
    )

    if outcome == .collapse {
      collapseToEdge()
      return
    }

    guard case let .perform(configuredAction, willHideCard) = outcome else {
      let spring = QuickAccessSwipeMotion.snapBackSpring(
        releaseVelocity: velocity,
        currentOffset: swipeOffset
      )
      withAnimation(reduceMotion ? QuickAccessAnimations.reducedFade : spring) {
        swipeOffset = 0
      }
      return
    }

    let removesCardFromStack =
      configuredAction == .dismiss
      || configuredAction == .delete
      || configuredAction == .saveOrOpen
      || configuredAction == .copy

    if willHideCard || removesCardFromStack {
      if reduceMotion || !removesCardFromStack {
        if !reduceMotion {
          let directionSign: CGFloat = (swipeOffset != 0 ? swipeOffset : translation) >= 0 ? 1 : -1
          let targetOffset = directionSign * QuickAccessSwipeMotion.throwDistance(cardWidth: scaledWidth)
          let spring = QuickAccessSwipeMotion.throwSpring(
            releaseVelocity: velocity,
            currentOffset: swipeOffset,
            targetOffset: targetOffset
          )
          withAnimation(spring) {
            swipeOffset = targetOffset
          }
        }
        performAction(configuredAction)
        return
      }

      isThrowingOut = true
      manager.pauseCountdown(for: item.id)
      playImmediateSwipeReleaseSound(for: configuredAction)

      let directionSign: CGFloat = (swipeOffset != 0 ? swipeOffset : translation) >= 0 ? 1 : -1
      let targetOffset = directionSign * QuickAccessSwipeMotion.throwDistance(cardWidth: scaledWidth)
      let spring = QuickAccessSwipeMotion.throwSpring(
        releaseVelocity: velocity,
        currentOffset: swipeOffset,
        targetOffset: targetOffset
      )

      withAnimation(spring) {
        swipeOffset = targetOffset
        isDismissing = true
      }

      let delayNanoseconds = UInt64(QuickAccessSwipeMotion.throwCommitDelay * 1_000_000_000)
      Task { @MainActor in
        try? await Task.sleep(nanoseconds: delayNanoseconds)
        performAction(configuredAction, playReleaseSound: false)
      }
    } else {
      let spring = QuickAccessSwipeMotion.snapBackSpring(
        releaseVelocity: velocity,
        currentOffset: swipeOffset
      )
      withAnimation(reduceMotion ? QuickAccessAnimations.reducedFade : spring) {
        swipeOffset = 0
      }
      performAction(configuredAction)
    }
  }

  // MARK: - Actions

  private func actionTitle(for action: QuickAccessActionKind) -> String {
    switch action {
    case .copy:
      return L10n.Common.copy
    case .saveOrOpen:
      return saveOrOpenActionTitle
    case .dismiss:
      return L10n.Common.close
    case .delete:
      return deleteActionTitle
    case .edit:
      return editActionTitle
    case .uploadToCloud:
      return cloudActionTitle
    case .pinToScreen:
      return item.isPinned ? L10n.PreferencesQuickAccess.unpinAction : L10n.PreferencesQuickAccess.pinToScreenAction
    case .optimize:
      return L10n.PreferencesQuickAccess.optimizeAction
    case .collapseToEdge:
      return L10n.QuickAccess.collapseToEdge
    case .beautify:
      return L10n.QuickAccess.beautifyHelp
    case .translate:
      return L10n.Translate.quickAccessActionTitle
    }
  }

  /// Tooltip text with the card action shortcut appended, so the binding is
  /// discoverable without opening Settings.
  private func actionHelpText(for action: QuickAccessActionKind) -> String {
    let title = actionTitle(for: action)
    guard actionShortcuts.isEnabled,
          actionShortcuts.isEnabled(for: action),
          let shortcut = actionShortcuts.shortcut(for: action),
          !QuickAccessActionShortcutStore.containsFunctionModifier(shortcut) else {
      return title
    }
    return "\(title)  \(shortcut.displayString)"
  }

  private func actionIcon(for action: QuickAccessActionKind) -> String {
    switch action {
    case .saveOrOpen:
      return isTempFile ? "square.and.arrow.down" : "folder"
    case .uploadToCloud:
      return cloudActionIcon
    case .pinToScreen:
      return item.isPinned ? "pin.fill" : "pin"
    case .collapseToEdge:
      return manager.position.isLeftSide ? "arrow.left.to.line" : "arrow.right.to.line"
    default:
      return action.systemImage
    }
  }

  private func isActionAvailable(
    _ action: QuickAccessActionKind,
    on _: QuickAccessActionSurface
  ) -> Bool {
    switch action {
    case .copy, .dismiss, .edit:
      return true
    case .pinToScreen:
      return true
    case .saveOrOpen:
      return true
    case .uploadToCloud:
      return shouldShowCloudButton
    case .delete:
      return true
    case .optimize:
      return QuickAccessOptimizeStore.shared.canOptimize(item)
    case .collapseToEdge:
      return true
    case .beautify, .translate:
      return !item.isVideo
    }
  }

  private func isActionEnabled(_ action: QuickAccessActionKind) -> Bool {
    switch action {
    case .pinToScreen:
      return !item.isVideo
    case .uploadToCloud:
      return shouldShowCloudButton && !alreadyUploadedToCloud && !isCloudUploading
    case .optimize:
      // An open editor would write its own pixels back over the optimized file.
      let isEditorOpen = item.isWindowOpen && !item.isPinned
      return QuickAccessOptimizeStore.shared.canOptimize(item) && !isEditorOpen
    case .copy, .saveOrOpen, .dismiss, .delete, .edit, .collapseToEdge:
      return true
    case .beautify, .translate:
      return !item.isVideo
    }
  }

  private func playImmediateSwipeReleaseSound(for action: QuickAccessActionKind) {
    switch action {
    case .dismiss:
      QuickAccessSound.dismiss.play(reduceMotion: reduceMotion)
    case .saveOrOpen:
      QuickAccessSound.save.play(reduceMotion: reduceMotion)
    default:
      break
    }
  }

  private func performAction(_ action: QuickAccessActionKind, playReleaseSound: Bool = true) {
    guard isActionEnabled(action) else { return }

    switch action {
    case .copy:
      copyItem()
    case .saveOrOpen:
      saveOrOpenItem(playSound: playReleaseSound)
    case .dismiss:
      dismissItem(playSound: playReleaseSound)
    case .delete:
      deleteItem()
    case .edit:
      handleDoubleClick()
    case .uploadToCloud:
      uploadToCloud()
    case .pinToScreen:
      guard !item.isVideo else { return }
      manager.togglePin(id: item.id, entranceFrom: cardAnchor.screenFrame)
    case .optimize:
      presentOptimizeMenu()
    case .collapseToEdge:
      collapseToEdge()
    case .beautify:
      manager.beautifyToClipboard(id: item.id)
    case .translate:
      translateItem()
    }
  }

  private func presentOptimizeMenu() {
    QuickAccessOptimizePanelController.shared.present(
      for: item,
      buttonFrame: optimizeButtonAnchor.screenFrame,
      cardFrame: cardAnchor.screenFrame
    )
  }

  private func handleDoubleClick() {
    if item.isVideo {
      openVideoEditor()
    } else {
      openAnnotation()
    }
  }

  private func openAnnotation() {
    Task { @MainActor in
      await Task.yield()
      AnnotateManager.shared.openAnnotation(for: item)
    }
  }

  private func openVideoEditor() {
    Task { @MainActor in
      VideoEditorManager.shared.openEditor(for: item)
    }
  }

  private func copyItem() {
    // 复制成功时 QuickAccessManager 自己出声；这里再响一次会叠成两声。
    manager.copyToClipboard(id: item.id)
  }

  private func saveOrOpenItem(playSound: Bool = true) {
    if playSound {
      QuickAccessSound.save.play(reduceMotion: reduceMotion)
    }
    if isTempFile {
      manager.saveItem(id: item.id)
    } else {
      manager.openInFinder(id: item.id)
    }
  }

  private func dismissItem(playSound: Bool = true) {
    isDismissing = true
    if playSound {
      QuickAccessSound.dismiss.play(reduceMotion: reduceMotion)
    }
    manager.removeScreenshot(id: item.id)
  }

  private func translateItem() {
    guard !item.isVideo else { return }
    let anchor: CGRect
    if let frame = cardAnchor.screenFrame, frame.width > 1 {
      anchor = frame
    } else {
      anchor = CGRect(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y, width: 1, height: 1)
    }
    let image = NSImage(contentsOf: item.url) ?? item.thumbnail
    isDismissing = true
    manager.removeScreenshot(id: item.id)
    TranslationCardManager.shared.presentImage(image, anchorRect: anchor)
  }

  private func deleteItem() {
    isDismissing = true
    manager.deleteItem(id: item.id)
  }

  /// Slide the card into its screen edge, where it continues as a peek strip.
  private func collapseToEdge() {
    isCollapsing = true
    if !reduceMotion {
      // Same spring as the peek, so a swipe flows straight into the edge.
      withAnimation(QuickAccessEdgePeekView.motion) {
        swipeOffset = dismissDirection * QuickAccessSwipeMotion.collapseTargetOffset(cardWidth: scaledWidth)
      }
    }
    manager.collapseItem(id: item.id)
  }

  // MARK: - Subviews

  private var thumbnailLayer: some View {
    // Clipped scaled-to-fill images can still expose their hidden area to hit
    // testing, so the thumbnail stays decorative and the card owns interaction.
    ZStack {
      Image(nsImage: item.thumbnail)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: scaledWidth, height: scaledHeight)
        .clipped()

      if item.isVideo && item.processingState == .idle {
        if item.url.pathExtension.lowercased() == "gif" {
          QuickAccessAnimatedGIFView(url: item.url, isPlaying: isInlineMediaPlaying)
            .frame(width: scaledWidth, height: scaledHeight)
            .clipped()
        } else {
          QuickAccessLoopingVideoView(url: item.url, isPlaying: isInlineMediaPlaying)
            .frame(width: scaledWidth, height: scaledHeight)
            .clipped()
        }
      }
    }
    .frame(width: scaledWidth, height: scaledHeight)
    .clipped()
    .contentShape(Rectangle())
    .allowsHitTesting(false)
  }

  private var playbackBadge: some View {
    let label = item.formattedDuration ?? (item.url.pathExtension.lowercased() == "gif" ? "GIF" : "Video")
    let cornerOccupiedOnHover = overlayAction(in: .bottomTrailing) != nil && showsActionOverlay
    return VStack {
      Spacer()
      HStack {
        Spacer()
        Button {
          isInlineMediaPlaying.toggle()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: isInlineMediaPlaying ? "pause.fill" : "play.fill")
              .font(.system(size: 8.5, weight: .bold))
            Text(label)
              .font(.system(size: 10, weight: .semibold, design: .monospaced))
          }
          .foregroundColor(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 3)
          .background(
            Capsule()
              .fill(Color.black.opacity(0.72))
          )
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(6)
        .opacity(cornerOccupiedOnHover ? 0 : 1)
        .allowsHitTesting(!cornerOccupiedOnHover)
      }
    }
  }

  private func durationBadge(_ duration: String) -> some View {
    VStack {
      Spacer()
      HStack {
        Spacer()
        Text(duration)
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundColor(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            Capsule()
              .fill(Color.black.opacity(0.7))
          )
          .padding(6)
      }
    }
  }

  private var isPinActionOnCard: Bool {
    actionConfiguration.assignedSlot(for: .pinToScreen) != nil
      && actionConfiguration.isEnabled(.pinToScreen)
  }

  /// 图钉跟随「固定」所在角位；未分配角位时放右上角（CleanShot X 的位置）。
  private var pinIndicatorAlignment: Alignment {
    switch actionConfiguration.assignedSlot(for: .pinToScreen) {
    case .topLeading: return .topLeading
    case .bottomLeading: return .bottomLeading
    case .bottomTrailing: return .bottomTrailing
    default: return .topTrailing
    }
  }

  private var pinIndicator: some View {
    Image(systemName: "pin.fill")
      .font(.system(size: 10, weight: .bold))
      .foregroundColor(.white)
      .frame(width: 20, height: 20)
      .background(Circle().fill(Color.black.opacity(0.6)))
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pinIndicatorAlignment)
      .padding(6)
      .contentShape(Circle())
      .onTapGesture {
        manager.togglePin(id: item.id, entranceFrom: cardAnchor.screenFrame)
      }
      .tip(item.isPinned ? L10n.PreferencesQuickAccess.unpinAction : L10n.PreferencesQuickAccess.pinToScreenAction)
  }

  private var hoverOverlay: some View {
    ZStack {
      // Dimming overlay: dark enough that the buttons are the only focus.
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(QuickAccessOverlayStyle.scrim)
        // 双击只挂在缩略图与遮罩上，不挂在按钮的祖先上。
        // 祖先上的双击手势会让按钮单击先等完系统双击间隔（约 0.5 秒）才触发，点「复制」像没反应。
        .onTapGesture(count: 2, perform: handleDoubleClick)

      // Action buttons
      VStack(spacing: QuickAccessOverlayStyle.textButtonSpacing) {
        ForEach(QuickAccessActionSlot.centerSlots, id: \.self) { slot in
          if let action = overlayAction(in: slot) {
            overlayButton(action)
          } else {
            Color.clear.frame(height: QuickAccessOverlayStyle.textButtonHeight)
          }
        }
        if showsUnassignedTranslateOverlayButton {
          overlayButton(.translate)
        }
      }
    }
  }

  @ViewBuilder
  private func overlayButton(_ action: QuickAccessActionKind) -> some View {
    QuickAccessTextButton(label: actionTitle(for: action)) {
      performAction(action)
    }
      .tip(actionHelpText(for: action))
      .background(optimizeAnchor(for: action))
      .disabled(!isActionEnabled(action))
  }

  private var cornerButtons: some View {
    ZStack {
      ForEach(QuickAccessActionSlot.cornerSlots, id: \.self) { slot in
        if let action = overlayAction(in: slot) {
          cornerButton(action)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cornerAlignment(for: slot))
        }
      }
    }
  }

  private func cornerAlignment(for slot: QuickAccessActionSlot) -> Alignment {
    switch slot {
    case .topTrailing: return .topTrailing
    case .topLeading: return .topLeading
    case .bottomLeading: return .bottomLeading
    case .bottomTrailing: return .bottomTrailing
    default: return .topTrailing
    }
  }

  private func cornerButton(_ action: QuickAccessActionKind) -> some View {
    QuickAccessIconButton(
      icon: actionIcon(for: action),
      action: { performAction(action) },
      helpText: actionHelpText(for: action)
    )
    .background(optimizeAnchor(for: action))
    .padding(QuickAccessOverlayStyle.cornerInset)
    .disabled(!isActionEnabled(action))
  }

  /// Lets the Optimize menu open over the button that triggered it.
  @ViewBuilder
  private func optimizeAnchor(for action: QuickAccessActionKind) -> some View {
    if action == .optimize {
      QuickAccessCardAnchorView(anchor: optimizeButtonAnchor)
    }
  }

  private var quickAccessContextMenuEntries: [QuickAccessContextMenuEntry] {
    guard canPerformCardActions else { return [] }
    return QuickAccessContextMenuBuilder.buildEntries(
      for: item,
      manager: manager,
      orderedEnabledActions: orderedEnabledActions,
      isActionAvailable: { isActionAvailable($0, on: .contextMenu) },
      isActionEnabled: isActionEnabled,
      actionTitle: actionTitle,
      actionIcon: actionIcon,
      cardAnchor: cardAnchor,
      performAction: { performAction($0) }
    )
  }

  private var shouldShowCloudButton: Bool {
    cloudManager.isConfigured
  }

  private func uploadToCloud() {
    guard !isCloudUploading, !alreadyUploadedToCloud else { return }
    QuickAccessContextMenuBuilder.runCloudUpload(
      item: item,
      manager: manager,
      reduceMotion: reduceMotion,
      setUploading: { isCloudUploading = $0 },
      setProgress: { cloudUploadProgress = $0 }
    )
  }
}
