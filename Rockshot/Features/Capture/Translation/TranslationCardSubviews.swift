//
//  TranslationCardSubviews.swift
//  Rockshot
//
/**
 * [INPUT]: depends on SwiftUI, TranslationCardModel, TranslationSpeechPlayer, TranslationLanguage, AnnotateAgentCLIDetector, CustomOCRModel, LiquidGlassTokens, and L10n
 * [OUTPUT]: provides TranslationCardTopBar, TranslationLanguagePairBar, TranslationTargetGuidanceView, TranslationEngineResultCard, and TranslationIconPillButton
 * [POS]: reusable Bob-style UI subviews for Features/Capture/Translation; enforces Zero Hover Jitter, custom .tip() tooltips, open-source CJK typography (LXGW WenKai), and spark-free editorial icons
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import SwiftUI

struct TranslationIconPillButton: View {
  let systemName: String
  var activeSystemName: String?
  var isActive: Bool = false
  var size: CGFloat = 26
  var iconSize: CGFloat = 11.5
  let tipText: String
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      ZStack {
        Image(systemName: systemName)
          .opacity(isActive && activeSystemName != nil ? 0 : 1)
        if let activeSystemName {
          Image(systemName: activeSystemName)
            .opacity(isActive ? 1 : 0)
        }
      }
      .font(.system(size: iconSize, weight: .semibold))
      .foregroundStyle(isActive ? Color.accentColor : (isHovered ? LiquidGlassTokens.inkPrimary : LiquidGlassTokens.inkBody))
      .frame(width: size, height: size)
      .background(
        Circle().fill(isActive ? Color.accentColor.opacity(isHovered ? 0.22 : 0.16) : LiquidGlassTokens.veilFill.opacity(isHovered ? 0.11 : 0.045))
      )
      .overlay(
        Circle().strokeBorder(isActive ? Color.accentColor.opacity(0.42) : LiquidGlassTokens.veilFill.opacity(isHovered ? 0.18 : 0.08), lineWidth: 0.5)
      )
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.14), value: isHovered)
    .tip(tipText)
    .accessibilityLabel(tipText)
  }
}

struct TranslationSpeakCapsuleButton: View {
  let title: String
  let isActive: Bool
  let tipText: String
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: isActive ? "speaker.wave.2.fill" : "speaker.wave.2")
          .font(.system(size: 9.5, weight: .semibold))
        Text(title)
          .font(.system(size: 10.5, weight: .medium))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .foregroundStyle(isActive ? Color.accentColor : (isHovered ? LiquidGlassTokens.inkPrimary : LiquidGlassTokens.inkBody))
      .padding(.horizontal, 8)
      .frame(height: 22)
      .background(
        Capsule(style: .continuous).fill(isActive ? Color.accentColor.opacity(isHovered ? 0.22 : 0.16) : LiquidGlassTokens.veilFill.opacity(isHovered ? 0.11 : 0.05))
      )
      .overlay(
        Capsule(style: .continuous).strokeBorder(isActive ? Color.accentColor.opacity(0.42) : LiquidGlassTokens.veilFill.opacity(isHovered ? 0.18 : 0.09), lineWidth: 0.5)
      )
      .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
    .fixedSize(horizontal: true, vertical: false)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.14), value: isHovered)
    .tip(tipText)
    .accessibilityLabel(tipText)
  }
}

struct TranslationCardTopBar: View {
  @ObservedObject var model: TranslationCardModel
  @ObservedObject private var streamSession = TextCaptureContinuousSession.translate
  let onTogglePin: () -> Void
  let onResnip: () -> Void
  var onRefreshLastRegion: (() -> Void)?
  var onNavigateHistory: ((Int) -> Void)?
  var onToggleMergedStream: (() -> Void)?
  var onImageMode: (() -> Void)?
  var showsImagePaneToggle: Bool = false
  var isImagePaneExpanded: Bool = true
  var onToggleImagePane: (() -> Void)?
  let onOpenSettings: () -> Void
  let onClose: () -> Void

  @ObservedObject private var cliDetector = AnnotateAgentCLIDetector.shared

  var body: some View {
    HStack(spacing: 7) {
      TranslationIconPillButton(
        systemName: "pin",
        activeSystemName: "pin.fill",
        isActive: model.isPinned,
        tipText: model.isPinned ? L10n.Translate.unpinWindowTip : L10n.Translate.pinWindowTip,
        action: onTogglePin
      )

      Text(L10n.Translate.bobWindowTitle)
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(LiquidGlassTokens.inkPrimary)
        .lineLimit(1)

      Text(L10n.Translate.pinnedBadge)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(Color.accentColor)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
        .opacity(model.isPinned ? 1 : 0)
        .allowsHitTesting(false)

      Spacer(minLength: 4)
      HStack(spacing: 7) {
        if let onRefreshLastRegion, let onNavigateHistory, let onToggleMergedStream {
          TextCaptureStreamTopBarControls(
            session: streamSession,
            onNavigatePrevious: { onNavigateHistory(-1) },
            onNavigateNext: { onNavigateHistory(1) },
            onToggleMerged: onToggleMergedStream,
            onRefreshLastRegion: onRefreshLastRegion
          )
        }
        if showsImagePaneToggle, let onToggleImagePane {
          TranslationIconPillButton(
            systemName: "sidebar.left",
            isActive: isImagePaneExpanded,
            tipText: isImagePaneExpanded
              ? L10n.Translate.toggleImagePaneHideTip
              : L10n.Translate.toggleImagePaneShowTip,
            action: onToggleImagePane
          )
        } else if model.canSwitchToImageMode, let onImageMode {
          TranslationIconPillButton(systemName: "photo", tipText: L10n.Translate.imageOverlayModeTip, action: onImageMode)
        }
        TranslationIconPillButton(systemName: "viewfinder", tipText: L10n.Translate.resnipTip, action: onResnip)
        servicesMenu
        TranslationIconPillButton(systemName: "gearshape", tipText: L10n.Translate.settingsTip, action: onOpenSettings)
        TranslationIconPillButton(systemName: "xmark", iconSize: 10.5, tipText: L10n.Translate.closeTip, action: onClose)
      }
      .fixedSize(horizontal: true, vertical: false)
      .layoutPriority(1)
    }
    .onAppear {
      if !cliDetector.hasScanned {
        cliDetector.refresh(includeVersions: false)
      }
    }
  }

  private var servicesLabelText: String {
    if model.enabledEngines.count > 1 {
      return L10n.Translate.activeServicesCount(model.enabledEngines.count)
    }
    if let first = model.enabledEngines.first {
      return model.engineShortName(first)
    }
    return model.engineShortName(.freeGoogle)
  }

  private var availableEngineChoices: [TranslationEngineSelection] {
    var items: [TranslationEngineSelection] = [.freeGoogle, .freeBilibili]
    for endpoint in model.availableCustomEndpoints() {
      items.append(.custom(endpoint.id))
    }
    let installedKinds = AnnotateAgentCLIKind.allCases.filter { cliDetector.installed[$0] != nil }
    for kind in installedKinds {
      items.append(.agentCLI(kind))
    }
    if TranslationEngineResolver.systemSupportsAppleTranslation {
      items.append(.builtIn)
    }
    items.append(.followGlobalDefault)
    return items
  }

  private var servicesMenu: some View {
    Menu {
      Section(L10n.Translate.parallelServicesHeader) {
        ForEach(availableEngineChoices, id: \.persistedValue) { engine in
          let isChecked = model.enabledEngines.contains(engine)
          Button {
            model.toggleEngine(engine)
          } label: {
            if isChecked {
              Label(model.engineDisplayName(engine), systemImage: "checkmark")
            } else {
              Text(model.engineDisplayName(engine))
            }
          }
        }
      }

      Divider()

      Menu(L10n.Translate.singleServiceSubmenuTitle) {
        ForEach(availableEngineChoices, id: \.persistedValue) { engine in
          Button {
            model.selectSingleEngine(engine)
          } label: {
            if model.enabledEngines == [engine] {
              Label(model.engineDisplayName(engine), systemImage: "checkmark")
            } else {
              Text(model.engineDisplayName(engine))
            }
          }
        }
      }

      Divider()

      Button(L10n.Translate.manageModelsAndSettings, action: onOpenSettings)
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "globe")
          .font(.system(size: 10.5, weight: .semibold))
        Text(servicesLabelText)
          .font(.system(size: 11, weight: .medium))
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: 112, alignment: .leading)
        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .bold))
      }
      .foregroundStyle(LiquidGlassTokens.inkPrimary)
      .padding(.horizontal, 9)
      .frame(height: 26)
      .liquidGlassControl(
        isActive: model.enabledEngines.count > 1,
        in: Capsule(style: .continuous),
        showsRestingSurface: true,
        activeGlassTint: nil
      )
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .tip(L10n.Translate.servicesMenuTip)
  }
}

struct TranslationLanguagePairBar: View {
  @ObservedObject var model: TranslationCardModel
  let onOpenSettings: () -> Void

  @State private var isSwapHovered = false

  private static let presetPairs: [(primary: String, secondary: String, title: String)] = [
    ("zh-Hans", "en", "简体中文 ⇄ English"),
    ("zh-Hans", "ja", "简体中文 ⇄ 日本語"),
    ("zh-Hans", "ko", "简体中文 ⇄ 한국어"),
  ]

  private var sourceLabel: String {
    if let override = model.sourceOverride {
      return override.displayName
    }
    if let detectedID = model.detectedSourceIdentifier,
       let name = TranslationCardView.languageName(detectedID) {
      return L10n.Translate.autoDetectWithLanguage(name)
    }
    return L10n.Translate.autoDetectSource
  }

  private var targetLabel: String {
    if model.isAutoBidirectionalTarget {
      return L10n.Translate.autoBidirectionalChip(target: model.target.displayName)
    }
    return model.target.displayName
  }

  var body: some View {
    HStack(spacing: 8) {
      sourceMenu

      Button {
        model.swapLanguages()
      } label: {
        Image(systemName: "arrow.left.arrow.right")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(isSwapHovered ? LiquidGlassTokens.inkPrimary : LiquidGlassTokens.inkBody)
          .frame(width: 28, height: 26)
          .background(Capsule(style: .continuous).fill(LiquidGlassTokens.veilFill.opacity(isSwapHovered ? 0.11 : 0.045)))
          .overlay(Capsule(style: .continuous).strokeBorder(LiquidGlassTokens.veilFill.opacity(isSwapHovered ? 0.18 : 0.08), lineWidth: 0.5))
          .contentShape(Capsule(style: .continuous))
      }
      .buttonStyle(.plain)
      .onHover { isSwapHovered = $0 }
      .animation(.easeOut(duration: 0.14), value: isSwapHovered)
      .tip(L10n.Translate.swapLanguagesTip)

      targetMenu
    }
  }

  private var sourceMenu: some View {
    Menu {
      Button {
        model.selectSource(nil)
      } label: {
        if model.sourceOverride == nil {
          Label(L10n.Translate.autoDetectSource, systemImage: "checkmark")
        } else {
          Text(L10n.Translate.autoDetectSource)
        }
      }
      Divider()
      ForEach(TranslationLanguage.all) { language in
        Button {
          model.selectSource(language)
        } label: {
          if model.sourceOverride == language {
            Label(language.displayName, systemImage: "checkmark")
          } else {
            Text(language.displayName)
          }
        }
      }
    } label: {
      languageCapsuleLabel(sourceLabel)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
  }

  private var targetMenu: some View {
    let primary = model.primaryLanguage
    let secondary = model.secondaryLanguage
    let autoTitle = L10n.Translate.autoBidirectionalLabel(
      primary: primary.displayName,
      secondary: secondary.displayName
    )

    return Menu {
      Button {
        model.selectAutoBidirectionalTarget()
      } label: {
        if model.isAutoBidirectionalTarget {
          Label(autoTitle, systemImage: "checkmark")
        } else {
          Text(autoTitle)
        }
      }

      Divider()

      Section(L10n.Translate.sessionTargetSectionTitle) {
        ForEach(TranslationLanguage.all) { language in
          Button {
            model.selectSessionTarget(language)
          } label: {
            if !model.isAutoBidirectionalTarget, model.target == language {
              Label(language.displayName, systemImage: "checkmark")
            } else {
              Text(language.displayName)
            }
          }
        }
      }

      Divider()

      Menu(L10n.Translate.defaultPairSubmenuTitle) {
        ForEach(Self.presetPairs, id: \.title) { pair in
          let isCurrentPair = model.isAutoBidirectionalTarget
            && primary.identifier == pair.primary
            && secondary.identifier == pair.secondary
          Button {
            model.setDefaultLanguagePair(primary: pair.primary, secondary: pair.secondary)
          } label: {
            if isCurrentPair {
              Label(pair.title, systemImage: "checkmark")
            } else {
              Text(verbatim: pair.title)
            }
          }
        }
        Divider()
        Button(L10n.Translate.customizeDefaultPairInSettings, action: onOpenSettings)
      }

      Menu(L10n.Translate.lockGlobalTargetSubmenuTitle) {
        ForEach(TranslationLanguage.all) { language in
          Button {
            model.lockGlobalDefaultTarget(language)
          } label: {
            if model.lockedGlobalTarget == language {
              Label(language.displayName, systemImage: "checkmark")
            } else {
              Text(language.displayName)
            }
          }
        }
      }
    } label: {
      languageCapsuleLabel(targetLabel)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
  }

  private func languageCapsuleLabel(_ title: String) -> some View {
    HStack(spacing: 5) {
      Text(title)
        .font(.system(size: 11.5, weight: .medium))
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 2)
      Image(systemName: "chevron.down")
        .font(.system(size: 8, weight: .semibold))
        .foregroundStyle(LiquidGlassTokens.inkMuted)
    }
    .foregroundStyle(LiquidGlassTokens.inkPrimary)
    .padding(.horizontal, 10)
    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
    .liquidGlassControl(
      isActive: false,
      in: Capsule(style: .continuous),
      showsRestingSurface: true,
      activeGlassTint: nil
    )
  }
}

struct TranslationTargetGuidanceView: View {
  @ObservedObject var model: TranslationCardModel

  private static let cardShape = Radius.rect(Radius.tile)

  var body: some View {
    if model.isAlreadyInTarget {
      sameLanguageGuidanceCard
    } else if model.isAutoBidirectionalTarget && model.didAutoTranslateFromPrimary {
      autoPairHelperStrip
    }
  }

  private var sameLanguageGuidanceCard: some View {
    let primary = model.primaryLanguage
    let secondary = model.secondaryLanguage

    return VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 7) {
        Image(systemName: "globe.asia.australia.fill")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(Color.accentColor)
          .padding(.top, 1)

        VStack(alignment: .leading, spacing: 2) {
          Text(L10n.Translate.alreadyInTargetGuidanceTitle(model.target.displayName))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(LiquidGlassTokens.inkPrimary)
            .fixedSize(horizontal: false, vertical: true)
          Text(L10n.Translate.alreadyInTargetGuidanceHint)
            .font(.system(size: 11))
            .foregroundStyle(LiquidGlassTokens.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      HStack(spacing: 6) {
        ForEach(model.sameLanguageSuggestedTargets) { lang in
          quickPillButton(title: lang.displayName, isProminent: lang == secondary) {
            model.selectSessionTarget(lang)
          }
        }
      }

      Button {
        model.selectAutoBidirectionalTarget()
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "arrow.left.arrow.right")
            .font(.system(size: 9.5, weight: .bold))
          Text(
            L10n.Translate.enableAutoBidirectionalAction(
              primary: primary.displayName,
              secondary: secondary.displayName
            )
          )
          .font(.system(size: 11, weight: .semibold))
          .lineLimit(1)
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.5))
        .contentShape(Capsule(style: .continuous))
      }
      .buttonStyle(.plain)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.cardShape.fill(Color.accentColor.opacity(0.07)))
    .overlay(Self.cardShape.strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.5))
  }

  private var autoPairHelperStrip: some View {
    HStack(spacing: 5) {
      Image(systemName: "arrow.left.arrow.right")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(LiquidGlassTokens.inkMuted)

      Text(L10n.Translate.autoPairTranslatedPrefix(model.target.displayName))
        .font(.system(size: 10.5))
        .foregroundStyle(LiquidGlassTokens.inkMuted)
        .lineLimit(1)

      ForEach(model.quickSwitchTargets) { lang in
        quickPillButton(title: lang.displayName, isProminent: false, compact: true) {
          model.selectSessionTarget(lang)
        }
      }

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 2)
  }

  private func quickPillButton(
    title: String,
    isProminent: Bool,
    compact: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: compact ? 10 : 11, weight: isProminent ? .semibold : .medium))
        .lineLimit(1)
        .foregroundStyle(isProminent ? Color.accentColor : LiquidGlassTokens.inkBody)
        .padding(.horizontal, compact ? 7 : 9)
        .frame(height: compact ? 20 : 23)
        .background(
          Capsule(style: .continuous)
            .fill(isProminent ? Color.accentColor.opacity(0.15) : LiquidGlassTokens.veilFill.opacity(0.06))
        )
        .overlay(
          Capsule(style: .continuous)
            .strokeBorder(isProminent ? Color.accentColor.opacity(0.36) : LiquidGlassTokens.veilFill.opacity(0.12), lineWidth: 0.5)
        )
        .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
  }
}

struct TranslationEngineResultCard: View {
  @ObservedObject var model: TranslationCardModel
  @ObservedObject var speechPlayer: TranslationSpeechPlayer
  let state: TranslationEngineCardState
  let showsHeaderChrome: Bool
  let onOpenSettings: () -> Void

  @State private var copied = false

  private static let wellShape = Radius.rect(Radius.tile)
  private static let cjkFont = Font.custom("LXGWWenKaiLite-Medium", size: 14.5)
  private static let latinFont = Font.system(size: 14)

  private var resultFont: Font {
    if model.target.identifier.hasPrefix("zh") {
      return Self.cjkFont
    }
    if let text = state.translatedText, text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
      return Self.cjkFont
    }
    return Self.latinFont
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if showsHeaderChrome {
        cardHeader
      }

      if !state.isCollapsed {
        cardBody
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .clipShape(Self.wellShape)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.055)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.08), lineWidth: 0.5))
    .overlay {
      if state.phase == .translating && !state.isCollapsed {
        TranslationReadingRim(shape: Self.wellShape)
          .transition(.opacity.animation(.easeOut(duration: 0.2)))
      }
    }
  }

  private var cardHeader: some View {
    let isSpeaking = speechPlayer.speakingID == state.id
    return HStack(spacing: 6) {
      Button {
        model.toggleEngineCollapsed(state.selection)
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(LiquidGlassTokens.inkMuted)
            .rotationEffect(.degrees(state.isCollapsed ? 0 : 90))
          Image(systemName: model.engineIconName(state.selection))
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(LiquidGlassTokens.inkBody)
          Text(model.engineDisplayName(state.selection))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(LiquidGlassTokens.inkPrimary)
            .lineLimit(1)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if state.phase == .translating {
        Text(L10n.Translate.translating)
          .font(.system(size: 10.5))
          .foregroundStyle(LiquidGlassTokens.inkMuted)
          .lineLimit(1)
      }

      Spacer(minLength: 4)

      if let translated = state.translatedText, !translated.isEmpty {
        TranslationSpeakCapsuleButton(
          title: L10n.Translate.speakButtonLabel,
          isActive: isSpeaking,
          tipText: isSpeaking ? L10n.Translate.stopSpeakingTip : L10n.Translate.speakTip
        ) {
          speechPlayer.toggleSpeak(
            id: state.id,
            text: translated,
            languageIdentifier: model.target.identifier
          )
        }

        TranslationIconPillButton(
          systemName: "doc.on.doc",
          activeSystemName: "checkmark",
          isActive: copied,
          size: 22,
          iconSize: 10,
          tipText: L10n.Translate.copyTranslation
        ) {
          TranslationCardPasteboard.copy(translated)
          flashCopied()
        }
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 7)
    .background(LiquidGlassTokens.veilFill.opacity(0.035))
  }

  @ViewBuilder
  private var cardBody: some View {
    switch state.phase {
    case .translating:
      TranslationReadingText(text: model.sourceText, font: resultFont, lineSpacing: 2.5)
        .padding(12)

    case .done(let output):
      ZStack(alignment: .bottomTrailing) {
        TranslationResolvingText(
          text: output.text,
          font: resultFont,
          lineSpacing: 2.5,
          layoutDirection: TranslationCardView.layoutDirection(for: model.target)
        )
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, showsHeaderChrome ? 11 : 32)

        if !showsHeaderChrome, !output.text.isEmpty {
          singleCardQuickActions(text: output.text)
            .padding(.trailing, 8)
            .padding(.bottom, 6)
        }
      }

    case .failed(let failure):
      failureBody(failure)
        .padding(12)

    case .unavailable(let reason):
      unavailableBody(reason)
        .padding(12)
    }
  }

  private func singleCardQuickActions(text: String) -> some View {
    let isSpeaking = speechPlayer.speakingID == state.id
    return HStack(spacing: 5) {
      TranslationSpeakCapsuleButton(
        title: L10n.Translate.speakButtonLabel,
        isActive: isSpeaking,
        tipText: isSpeaking ? L10n.Translate.stopSpeakingTip : L10n.Translate.speakTip
      ) {
        speechPlayer.toggleSpeak(id: state.id, text: text, languageIdentifier: model.target.identifier)
      }

      TranslationIconPillButton(
        systemName: "doc.on.doc",
        activeSystemName: "checkmark",
        isActive: copied,
        size: 22,
        iconSize: 10,
        tipText: L10n.Translate.copyTranslation
      ) {
        TranslationCardPasteboard.copy(text)
        flashCopied()
      }
    }
  }

  private func failureBody(_ failure: TranslationFailure) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 12.5))
          .foregroundStyle(.orange)
        Text(TranslationCardView.message(for: failure))
          .font(.system(size: 12))
          .foregroundStyle(LiquidGlassTokens.inkPrimary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
      }

      HStack(spacing: 8) {
        if state.selection == .builtIn || state.route == .apple {
          Button {
            model.switchAppleToFreeGoogle()
          } label: {
            Label(L10n.Translate.switchToFreeGoogleButton, systemImage: "globe")
              .font(.system(size: 11.5, weight: .medium))
          }
          .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))
        }

        Button(L10n.Translate.retry) {
          model.retryEngine(state.selection)
        }
        .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))

        Spacer(minLength: 0)
      }
    }
  }

  private func unavailableBody(_ reason: TranslationUnavailableReason) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      switch reason {
      case .requiresMacOS15:
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "info.circle.fill")
            .font(.system(size: 12.5))
            .foregroundStyle(Color.accentColor)
          Text(L10n.Translate.requiresMacOS15Title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(LiquidGlassTokens.inkPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      HStack(spacing: 8) {
        Button {
          model.switchAppleToFreeGoogle()
        } label: {
          Label(L10n.Translate.switchToFreeGoogleButton, systemImage: "globe")
            .font(.system(size: 11.5, weight: .medium))
        }
        .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))

        Button(L10n.Translate.openSettings, action: onOpenSettings)
          .buttonStyle(.liquidGlass(emphasis: .secondary, capsule: true))
      }
    }
  }

  private func flashCopied() {
    copied = true
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_300_000_000)
      copied = false
    }
  }
}
