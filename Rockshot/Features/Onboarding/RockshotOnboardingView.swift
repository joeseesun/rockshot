//
//  RockshotOnboardingView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 `RockshotOnboardingState`、`OnboardingLocalizationController`、`KeyboardShortcutManager` 及引导子视图。
 * [OUTPUT]: 对外提供 `RockshotOnboardingView`，渲染引导顶栏、双栏步骤舞台、权限视图、完成页与本地键盘监听。
 * [POS]: `Rockshot/Features/Onboarding` 根视图，协调语言即时刷新、步骤过渡与快捷键演练响应。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct RockshotOnboardingView: View {
  /// Called when onboarding finishes. When `launchIconWindowFrame` is non-nil (user completed via
  /// "Start Using Rockshot"), the window controller performs the celebratory desktop ascent straight
  /// into the live macOS menu bar icon.
  var onDismiss: (_ launchIconWindowFrame: CGRect?) -> Void

  @StateObject private var state: RockshotOnboardingState
  @State private var isShowingCompletion = false
  @State private var isLaunchingFinale = false
  @State private var completionLaunchTrigger = 0
  /// The welcome bloom plays once for fresh starts; resuming a saved step skips straight into it.
  @State private var isShowingWelcome: Bool
  /// Mounted as soon as the user initiates entry from Welcome so the Liquid Glass workspace
  /// rises synchronously behind the parting aurora aperture.
  @State private var isFlowMounted: Bool
  @State private var isFlowSettled: Bool
  /// Stays `false` while the Welcome screen is flying into the top-left app icon, then flips to
  /// `true` on the exact landing frame so the real brand icon locks in seamlessly with zero jump.
  @State private var isBrandIconDocked: Bool
  @State private var brandIconFrame: CGRect = CGRect(
    x: RockshotOnboardingMetrics.gutter,
    y: (RockshotOnboardingMetrics.gutter - 10) + (RockshotOnboardingMetrics.headerHeight - 26) * 0.5,
    width: 26,
    height: 26
  )
  @State private var welcomeStartTrigger = 0
  @State private var keyMonitor: Any?
  @Environment(\.accessibilityReduceMotion) private var envReduceMotion
  @EnvironmentObject private var onboardingLocalization: OnboardingLocalizationController

  init(
    state: RockshotOnboardingState? = nil,
    onDismiss: @escaping (_ launchIconWindowFrame: CGRect?) -> Void
  ) {
    self.onDismiss = onDismiss
    let resolvedState = state ?? RockshotOnboardingState()
    _state = StateObject(wrappedValue: resolvedState)
    let freshStart = UserDefaults.standard.string(forKey: PreferencesKeys.onboardingActiveStep) == nil
    _isShowingWelcome = State(initialValue: freshStart)
    _isFlowMounted = State(initialValue: !freshStart)
    _isFlowSettled = State(initialValue: !freshStart)
    _isBrandIconDocked = State(initialValue: !freshStart)
  }

  private var reduceMotion: Bool {
    RockshotMotionPreferences.shared.reduceMotion || envReduceMotion
  }

  var body: some View {
    ZStack {
      RockshotGlassWindowBackdrop()

      if isFlowMounted {
        VStack(spacing: 0) {
          header
            .padding(.horizontal, RockshotOnboardingMetrics.gutter)
            .padding(.top, RockshotOnboardingMetrics.gutter - 10)
            .opacity(isLaunchingFinale ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isLaunchingFinale)

          content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(RockshotMotionPreferences.shared.spec(.morph).animation, value: state.currentStep)
            .animation(RockshotMotionPreferences.shared.spec(.settle).animation, value: isShowingCompletion)
        }
      }

      if isShowingWelcome {
        RockshotOnboardingWelcome(
          externalStartTrigger: welcomeStartTrigger,
          targetLogoFrame: brandIconFrame,
          onReadyForPrewarm: prewarmFlow,
          onBeginTransition: beginFlowReveal,
          onDockLogo: dockBrandLogo,
          onCompleteTransition: completeFlowReveal,
          onClose: { finish(launchIconWindowFrame: nil) }
        )
      }
    }
    .coordinateSpace(name: OnboardingRootCoordinateSpace.name)
    .onPreferenceChange(OnboardingBrandIconFrameKey.self) { frame in
      if frame.width > 0 && frame.height > 0 {
        brandIconFrame = frame
      }
    }
    .frame(
      minWidth: RockshotOnboardingMetrics.minSize.width,
      maxWidth: RockshotOnboardingMetrics.maxSize.width,
      minHeight: RockshotOnboardingMetrics.minSize.height,
      maxHeight: RockshotOnboardingMetrics.maxSize.height
    )
    .environment(\.colorScheme, .dark)
    .environment(\.locale, Locale(identifier: onboardingLocalization.effectiveLanguageIdentifier))
    .background(keyboardShortcuts)
    .onAppear {
      RockshotOnboardingWelcomeAudio.shared.prewarmInteractionEffects()
      installKeyMonitorIfNeeded()
      #if DEBUG
      RockshotOnboardingPerfHarness.startIfRequested(state: state)
      #endif
    }
    .onDisappear {
      removeKeyMonitor()
    }
  }

  // MARK: - Content

  private var content: some View {
    ZStack(alignment: .top) {
      if isShowingCompletion {
        RockshotOnboardingCompletionCard(
          externalLaunchTrigger: completionLaunchTrigger,
          onBeginLaunch: { isLaunchingFinale = true },
          onFinish: { iconFrame in
            finish(launchIconWindowFrame: iconFrame)
          },
          onBack: retreat
        )
        .id(onboardingLocalization.effectiveLanguageIdentifier)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.horizontal, RockshotOnboardingMetrics.gutter)
        .padding(.bottom, RockshotOnboardingMetrics.gutter)
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
        .zIndex(2)
      } else if state.currentStep.usesWideLayout {
        VStack(spacing: 0) {
          RockshotOnboardingPermissionsView(state: state)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Text-heavy and pure SwiftUI: one GPU layer instead of per-frame CPU text
            // rasterization while the page slides in or out. Must stay free of AppKit-backed
            // views, Liquid Glass and blend modes; the glass footer stays outside.
            .drawingGroup()
            .id(onboardingLocalization.effectiveLanguageIdentifier)
            .padding(.top, 16)

          footer
            .offset(y: reduceMotion ? 0 : (isFlowSettled ? 0 : 64))
            .animation(
              reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.84).delay(0.10),
              value: isFlowSettled
            )
        }
        .padding(.horizontal, RockshotOnboardingMetrics.gutter)
        .padding(.bottom, RockshotOnboardingMetrics.gutter - 12)
        .transition(stepTransition)
        .zIndex(1)
      } else {
        stepColumns
          .transition(stepTransition)
          .zIndex(0)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  /// Steps tell which way they moved: the new page arrives from the side the target step lives
  /// on, and a longer jump travels further. An opacity-only fade under Reduce Motion keeps the
  /// meaning without the travel.
  private var stepTransition: AnyTransition {
    if RockshotMotionPreferences.shared.reduceMotion {
      return .opacity
    }
    let travel = min(18 + CGFloat(state.navigationDistance) * 14, 58)
    let arrival: CGFloat = state.navigationDirection == .forward ? travel : -travel
    return .asymmetric(
      insertion: .opacity.combined(with: .offset(x: arrival)).combined(with: .scale(scale: 0.985)),
      removal: .opacity.combined(with: .offset(x: -arrival))
    )
  }

  private var stepColumns: some View {
    HStack(alignment: .top, spacing: 0) {
      // Left Column: instruction rail + bottom-left escape hint
      VStack(alignment: .leading, spacing: 0) {
        RockshotOnboardingInstructionPanel(state: state, isRevealed: isFlowSettled)
          // Text-heavy and pure SwiftUI, so each page renders as its own GPU layer and the page
          // transition below moves and fades that layer instead of re-rasterizing every text
          // block on the CPU per frame. Must stay free of AppKit-backed views and Liquid Glass.
          .drawingGroup()
          .padding(.top, 10)
          // Re-identified per step and language so each step's entrance and language change redraw cleanly.
          .id("\(state.currentStep.rawValue)-\(onboardingLocalization.effectiveLanguageIdentifier)")
          .transition(stepTransition)

        Spacer(minLength: 16)

        RockshotOnboardingEscapeHint(text: escapeHintText)
          .frame(height: RockshotOnboardingMetrics.footerHeight, alignment: .leading)
          .padding(.bottom, RockshotOnboardingMetrics.gutter - 12)
      }
      .frame(width: RockshotOnboardingMetrics.railWidth, alignment: .topLeading)
      .padding(.leading, RockshotOnboardingMetrics.gutter)
      .padding(.trailing, RockshotOnboardingMetrics.columnGap)
      .offset(x: reduceMotion ? 0 : (isFlowSettled ? 0 : -22))
      .animation(
        reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.78),
        value: isFlowSettled
      )

      // Right Column: full-bleed cropped macOS screen stage with floating Liquid Glass Action Bar
      ZStack(alignment: .bottomTrailing) {
        RockshotOnboardingMockHost(state: state)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.top, 6)
          .opacity(isFlowSettled ? 1 : 0)
          .scaleEffect(reduceMotion ? 1.0 : (isFlowSettled ? 1.0 : 0.965))
          .offset(y: reduceMotion ? 0 : (isFlowSettled ? 0 : 14))
          .animation(
            reduceMotion ? .easeOut(duration: 0.20) : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.86).delay(0.06),
            value: isFlowSettled
          )

        // Liquid Glass Golden Rule: never animate `.opacity` on a view containing `.glassEffect`.
        actionBar
          .padding(.trailing, RockshotOnboardingMetrics.gutter)
          .padding(.bottom, RockshotOnboardingMetrics.gutter - 12)
          .offset(y: reduceMotion ? 0 : (isFlowSettled ? 0 : 64))
          .animation(
            reduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.84).delay(0.10),
            value: isFlowSettled
          )
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  // MARK: - Header

  private var header: some View {
    ZStack {
      HStack {
        brand
        Spacer(minLength: 0)
        HStack(spacing: RockshotSpace.md) {
          RockshotOnboardingLanguagePicker()
          RockshotOnboardingCloseButton(action: { finish(launchIconWindowFrame: nil) })
        }
        .opacity(isFlowSettled ? 1 : 0)
        .offset(y: reduceMotion ? 0 : (isFlowSettled ? 0 : -8))
        .animation(
          reduceMotion ? .easeOut(duration: 0.20) : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.76).delay(0.08),
          value: isFlowSettled
        )
      }

      if !isShowingCompletion {
        RockshotOnboardingStepRail(state: state)
          .frame(maxWidth: 460)
          .opacity(isFlowSettled ? 1 : 0)
          .offset(y: reduceMotion ? 0 : (isFlowSettled ? 0 : -8))
          .animation(
            reduceMotion ? .easeOut(duration: 0.20) : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.78).delay(0.06),
            value: isFlowSettled
          )
          .transition(.opacity)
      }
    }
    .frame(height: RockshotOnboardingMetrics.headerHeight)
    .padding(.bottom, RockshotSpace.lg)
  }

  private var brand: some View {
    HStack(spacing: RockshotSpace.lg) {
      Image(nsImage: RockshotOnboardingIconCache.appIcon)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(width: 26, height: 26)
        // radius-lint:allow — clips the app icon bitmap; matches the icon's own corner
        .clipShape(Radius.rect(Radius.controlS))
        // Stays fixed at exact resting coordinates (zero offset) so the Welcome morph lands on it
        // pixel-for-pixel, then reveals synchronously on dock.
        .opacity(isBrandIconDocked ? 1 : 0)
        .background(
          GeometryReader { geo in
            Color.clear.preference(
              key: OnboardingBrandIconFrameKey.self,
              value: geo.frame(in: .named(OnboardingRootCoordinateSpace.name))
            )
          }
        )

      Text("Rockshot")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(RockshotGlassInk.primary)
        .opacity(isFlowSettled ? 1 : 0)
        .offset(x: reduceMotion ? 0 : (isFlowSettled ? 0 : -10))
        .animation(
          reduceMotion ? .easeOut(duration: 0.20) : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.56).delay(0.56),
          value: isFlowSettled
        )
    }
    .fixedSize()
  }

  // MARK: - Footer

  private var escapeHintText: String {
    state.canGoBack ? L10n.Onboarding.goBackHint : L10n.Onboarding.closeHint
  }

  private var footer: some View {
    HStack(spacing: RockshotSpace.xxl) {
      if isShowingCompletion {
        Spacer()
      } else {
        RockshotOnboardingEscapeHint(text: escapeHintText)
        Spacer()
        actionBar
      }
    }
    .frame(height: RockshotOnboardingMetrics.footerHeight)
    .padding(.top, RockshotSpace.lg)
  }

  private var actionBar: some View {
    let isLastStep = !state.canGoForward
    let skipTitle: String? = isLastStep ? nil : L10n.Onboarding.actionSkip
    let skipAction: (() -> Void)? = isLastStep ? nil : { skip() }
    let canAdvance = state.isCurrentStepComplete || isLastStep

    return RockshotOnboardingActionBar(
      skipTitle: skipTitle,
      continueTitle: isLastStep ? L10n.Onboarding.actionFinish : L10n.Onboarding.actionContinue,
      continueKey: "\u{21A9}",
      isContinueEnabled: canAdvance,
      isHinted: state.isCurrentStepComplete || isLastStep,
      onSkip: skipAction,
      onContinue: advance
    )
  }

  // MARK: - Keyboard Shortcuts

  private var keyboardShortcuts: some View {
    ZStack {
      Button("", action: advance)
        .keyboardShortcut(.defaultAction)

      Button("", action: retreat)
        .keyboardShortcut(.cancelAction)
    }
    .opacity(0)
    .frame(width: 0, height: 0)
    .accessibilityHidden(true)
  }

  private func installKeyMonitorIfNeeded() {
    guard keyMonitor == nil else { return }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard !isShowingWelcome,
            !isShowingCompletion,
            !KeyboardShortcutManager.shared.isTemporarilySuspended,
            event.window?.isKeyWindow == true,
            !(event.window?.firstResponder is NSText) else {
        return event
      }

      if state.handleInteractiveKeyCode(event.keyCode, modifiers: event.modifierFlags) {
        return nil
      }
      return event
    }
  }

  private func removeKeyMonitor() {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }
  }

  // MARK: - Navigation

  /// The welcome sheet owns the first beat: both navigation keys trigger the same liquid aperture
  /// transition as clicking the arrow pill so keyboard & pointer starts feel identical.
  private func startFlow() {
    welcomeStartTrigger += 1
  }

  /// Silently mounts Step 1 behind the opaque Welcome aurora once the CTA is ready so layout,
  /// Liquid Glass sampling, and Metal pipelines are warm before the user clicks — zero click stall.
  private func prewarmFlow() {
    guard !isFlowMounted else { return }
    isFlowMounted = true
  }

  private func beginFlowReveal() {
    if !isFlowMounted {
      isFlowMounted = true
    }
    isFlowSettled = true
  }

  private func dockBrandLogo() {
    isBrandIconDocked = true
  }

  private func completeFlowReveal() {
    isBrandIconDocked = true
    isShowingWelcome = false
  }

  private func advance() {
    if isShowingWelcome {
      startFlow()
      return
    }
    if isShowingCompletion {
      completionLaunchTrigger += 1
      return
    }
    guard state.canGoForward else {
      RockshotOnboardingWelcomeAudio.shared.playStepComplete()
      withAnimation(RockshotMotionPreferences.shared.spec(.settle).animation) {
        isShowingCompletion = true
      }
      return
    }
    state.markCurrentStepVisited()
    state.nextStep()
  }

  private func skip() {
    guard state.canGoForward else {
      RockshotOnboardingWelcomeAudio.shared.playStepComplete()
      withAnimation(RockshotMotionPreferences.shared.spec(.settle).animation) {
        isShowingCompletion = true
      }
      return
    }
    state.nextStep()
  }

  private func retreat() {
    if isShowingWelcome {
      startFlow()
      return
    }
    if isShowingCompletion {
      guard !isLaunchingFinale else { return }
      RockshotOnboardingWelcomeAudio.shared.playStepBackward()
      withAnimation(RockshotMotionPreferences.shared.spec(.settle).animation) {
        isShowingCompletion = false
      }
    } else if state.canGoBack {
      state.previousStep()
    } else {
      RockshotOnboardingWelcomeAudio.shared.playButtonTap()
      finish(launchIconWindowFrame: nil)
    }
  }

  private func finish(launchIconWindowFrame: CGRect?) {
    UserDefaults.standard.set(true, forKey: PreferencesKeys.onboardingCompleted)
    UserDefaults.standard.set(true, forKey: PreferencesKeys.splashSkipped)
    UserDefaults.standard.set(true, forKey: PreferencesKeys.sponsorPromptSeen)
    UserDefaults.standard.removeObject(forKey: PreferencesKeys.onboardingActiveStep)

    let isUnderXCTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    if !isUnderXCTest, UserDefaults.standard.object(forKey: PreferencesKeys.shortcutsEnabled) == nil {
      KeyboardShortcutManager.shared.enable()
    }
    let requiresRelaunch = !isUnderXCTest && ScreenCaptureManager.shared.requiresRelaunchToActivate
    onboardingLocalization.commitLanguageSelection()

    if requiresRelaunch {
      UserDefaults.standard.set(true, forKey: PreferencesKeys.splashSkipOnceAfterOnboardingRelaunch)
      Task {
        try? await Task.sleep(for: .milliseconds(150))
        try? await onboardingLocalization.relaunchApplication()
      }
    }

    let finaleFrame = (isUnderXCTest || requiresRelaunch) ? nil : launchIconWindowFrame
    onDismiss(finaleFrame)
  }
}

private enum OnboardingRootCoordinateSpace {
  static let name = "RockshotOnboardingRootSpace"
}

private struct OnboardingBrandIconFrameKey: PreferenceKey {
  static var defaultValue: CGRect = .zero

  static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
    let candidate = nextValue()
    if candidate.width > 0 && candidate.height > 0 {
      value = candidate
    }
  }
}
