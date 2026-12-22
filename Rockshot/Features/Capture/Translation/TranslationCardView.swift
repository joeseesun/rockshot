//
//  TranslationCardView.swift
//  Rockshot
//
/**
 * [INPUT]: depends on SwiftUI, Translation, TranslationCardModel, TranslationCardSubviews, TranslationCardMotion, PreferencesKeys, LiquidGlassTokens, and L10n
 * [OUTPUT]: provides TranslationCardView (Bob-style floating translation UI: top utility bar, collapsible/editable Original Text with PDF line-break merger & drawer-only original TTS, bidirectional language pair bar, same-language / auto-pair guidance banner, and parallel multi-service cards)
 * [POS]: root SwiftUI view inside TranslationCardWindow in Features/Capture/Translation; reports dynamic height changes back to TranslationCardManager and hosts Apple Translation's .translationTask
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import SwiftUI
import Translation

struct TranslationCardView: View {
  @ObservedObject var model: TranslationCardModel
  @ObservedObject private var streamSession = TextCaptureContinuousSession.translate
  var showsTopBar: Bool = true
  var embedsInSplitPane: Bool = false
  let onClose: () -> Void
  let onTogglePin: () -> Void
  let onResnip: () -> Void
  var onRefreshLastRegion: (() -> Void)?
  var onNavigateHistory: ((Int) -> Void)?
  var onToggleMergedStream: (() -> Void)?
  var onCopyAllStream: (() -> Void)?
  var onClearStream: (() -> Void)?
  var onRemoveStreamEntry: ((UUID) -> Void)?
  var onImageMode: (() -> Void)?
  let onCopyAndClose: () -> Void
  let onOpenSettings: () -> Void
  let onHeightChange: (CGFloat) -> Void

  @AppStorage(PreferencesKeys.translateCardShowsOriginal) private var showsOriginal = false
  @State private var draftSourceText: String = ""
  @State private var copiedOriginal = false
  @State private var embeddedTopChromeHeight: CGFloat = 0
  @State private var embeddedResultsHeight: CGFloat = 0

  private static let margin: CGFloat = 14
  private static let maxResultsScrollHeight: CGFloat = 400
  private static let wellShape = Radius.rect(Radius.tile)

  var body: some View {
    let content = VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        if showsTopBar {
          TranslationCardTopBar(
            model: model,
            onTogglePin: onTogglePin,
            onResnip: onResnip,
            onRefreshLastRegion: onRefreshLastRegion,
            onNavigateHistory: onNavigateHistory,
            onToggleMergedStream: onToggleMergedStream,
            onImageMode: onImageMode,
            onOpenSettings: onOpenSettings,
            onClose: onClose
          )
        }

        if streamSession.isStreamExpanded && streamSession.entries.count >= 2 {
          let listView = TextCaptureStreamListView(
            session: streamSession,
            showsTranslation: true,
            onCopyEntry: { entry in
              let text = entry.translatedText?.trimmingCharacters(in: .whitespacesAndNewlines)
              ClipboardHelper.copyText((text?.isEmpty == false) ? text! : entry.sourceText)
              QuickAccessSound.complete.play()
            },
            onRemoveEntry: { id in onRemoveStreamEntry?(id) }
          )
          if embedsInSplitPane {
            listView
              .frame(maxHeight: .infinity)
          } else {
            listView
              .frame(height: min(Self.maxResultsScrollHeight, max(230, CGFloat(max(0, streamSession.entries.count - 1)) * 42 + 170)))
          }
        } else if model.isRecognizingSource {
          recognizingSkeletonSection
        } else if let failureMessage = model.sourceRecognitionFailureMessage {
          recognitionFailureSection(message: failureMessage)
        } else {
          VStack(alignment: .leading, spacing: 10) {
            if !model.sourceText.isEmpty {
              originalSection
              TranslationLanguagePairBar(model: model, onOpenSettings: onOpenSettings)
              TranslationTargetGuidanceView(model: model)
            }
          }
          .background(
            GeometryReader { proxy in
              Color.clear
                .onAppear { updateEmbeddedTopChromeHeight(proxy.size.height) }
                .onChange(of: proxy.size.height) { updateEmbeddedTopChromeHeight($0) }
            }
          )

          resultsSection
        }
      }
      .padding(.horizontal, Self.margin)
      .padding(.top, 12)
      .padding(.bottom, embedsInSplitPane ? 10 : 10)
      .frame(maxWidth: .infinity, maxHeight: embedsInSplitPane ? .infinity : nil, alignment: .topLeading)

      if embedsInSplitPane {
        Divider()
        footerBar
          .padding(.horizontal, Self.margin)
          .frame(height: 52)
          .layoutPriority(1)
      } else {
        footerBar
          .padding(.horizontal, Self.margin)
          .padding(.bottom, Self.margin)
      }
    }

    Group {
      if embedsInSplitPane {
        content
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .clipped()
      } else {
        content
          .frame(width: TranslationCardManager.cardWidth, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
          .background(
            GeometryReader { proxy in
              Color.clear
                .onAppear { onHeightChange(proxy.size.height) }
                .onChange(of: proxy.size.height) { onHeightChange($0) }
            }
          )
          .frame(maxHeight: .infinity, alignment: .top)
          .ignoresSafeArea()
      }
    }
    .onAppear {
      draftSourceText = model.sourceText
      reportEmbeddedDesiredHeightIfNeeded()
    }
    .onChange(of: model.isRecognizingSource) { _ in
      reportEmbeddedDesiredHeightIfNeeded()
    }
    .onChange(of: model.sourceRecognitionFailureMessage) { _ in
      reportEmbeddedDesiredHeightIfNeeded()
    }
    .onChange(of: streamSession.isStreamExpanded) { _ in
      reportEmbeddedDesiredHeightIfNeeded()
    }
    .onChange(of: streamSession.entries.count) { _ in
      reportEmbeddedDesiredHeightIfNeeded()
    }
    .onChange(of: model.sourceText) { updated in
      if draftSourceText != updated {
        draftSourceText = updated
      }
    }
    .modifier(AppleTranslationHostModifier(model: model))
  }

  private var recognizingSkeletonSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ProgressView()
          .controlSize(.small)
        Text(L10n.OCR.extractingContent)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(LiquidGlassTokens.inkBody)
      }

      VStack(alignment: .leading, spacing: 7) {
        skeletonBar(widthRatio: 0.92)
        skeletonBar(widthRatio: 0.76)
        skeletonBar(widthRatio: 0.54)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.05)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
  }

  private func skeletonBar(widthRatio: CGFloat) -> some View {
    let available = TranslationCardManager.cardWidth - Self.margin * 2 - 24
    return RoundedRectangle(cornerRadius: 4, style: .continuous)
      .fill(LiquidGlassTokens.veilFill.opacity(0.11))
      .frame(width: max(48, available * widthRatio), height: 10)
  }

  private func recognitionFailureSection(message: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "exclamationmark.circle")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Color.orange)
      Text(message)
        .font(.system(size: 12))
        .foregroundStyle(LiquidGlassTokens.inkBody)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      Button(action: onResnip) {
        Label(L10n.Translate.resnipTip, systemImage: "crop")
          .font(.system(size: 11, weight: .semibold))
          .labelStyle(.iconOnly)
          .frame(width: 26, height: 26)
          .background(Circle().fill(LiquidGlassTokens.veilFill.opacity(0.08)))
      }
      .buttonStyle(.plain)
      .tip(L10n.Translate.resnipTip)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.05)))
    .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))
  }

  private var originalSection: some View {
    let isSpeakingSource = model.speechPlayer.speakingID == "source"
    let hasPendingEdits = draftSourceText.trimmingCharacters(in: .whitespacesAndNewlines) !=
      model.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
      && !draftSourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

    return VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 6) {
        Button {
          withAnimation(LiquidGlassTokens.settleSpring) {
            showsOriginal.toggle()
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "chevron.right")
              .font(.system(size: 8.5, weight: .bold))
              .rotationEffect(.degrees(showsOriginal ? 90 : 0))
            Text(L10n.Translate.originalText)
              .font(.system(size: 11.5, weight: .semibold))
              .lineLimit(1)
            Text(L10n.Translate.characterCountBadge(model.sourceText.count))
              .font(.system(size: 10, weight: .medium).monospacedDigit())
              .foregroundStyle(LiquidGlassTokens.inkMuted)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
              .padding(.horizontal, 6)
              .frame(height: 17)
              .background(Capsule(style: .continuous).fill(LiquidGlassTokens.veilFill.opacity(0.06)))
          }
          .foregroundStyle(LiquidGlassTokens.inkBody)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Spacer(minLength: 4)

        capsuleMiniButton(
          title: L10n.Translate.mergeLineBreaks,
          systemImage: "arrow.turn.up.left",
          isActive: false,
          tipText: L10n.Translate.mergeLineBreaksTip
        ) {
          let merged = model.mergeLineBreaksAndRetranslate()
          draftSourceText = merged
        }

        TranslationIconPillButton(
          systemName: "doc.on.doc",
          activeSystemName: "checkmark",
          isActive: copiedOriginal,
          size: 22,
          iconSize: 10,
          tipText: L10n.Translate.copyOriginal
        ) {
          TranslationCardPasteboard.copy(showsOriginal ? draftSourceText : model.sourceText)
          flashCopiedOriginal()
        }
      }

      if showsOriginal {
        VStack(alignment: .leading, spacing: 6) {
          TextEditor(text: $draftSourceText)
            .font(.system(size: 12.5))
            .scrollContentBackground(.hidden)
            .foregroundStyle(LiquidGlassTokens.inkPrimary)
            .padding(6)
            .frame(minHeight: 54, maxHeight: 120)
            .background(Self.wellShape.fill(LiquidGlassTokens.veilFill.opacity(0.045)))
            .overlay(Self.wellShape.strokeBorder(LiquidGlassTokens.veilFill.opacity(0.09), lineWidth: 0.5))

          HStack(spacing: 8) {
            capsuleMiniButton(
              title: L10n.Translate.speakOriginalButtonLabel,
              systemImage: isSpeakingSource ? "speaker.wave.2.fill" : "speaker.wave.2",
              isActive: isSpeakingSource,
              tipText: isSpeakingSource ? L10n.Translate.stopSpeakingTip : L10n.Translate.speakOriginalButtonLabel
            ) {
              model.speechPlayer.toggleSpeak(
                id: "source",
                text: draftSourceText,
                languageIdentifier: model.effectiveSourceLanguageIdentifier
              )
            }

            Spacer(minLength: 4)

            if hasPendingEdits {
              Button {
                model.updateSourceText(draftSourceText)
              } label: {
                Label(L10n.Translate.retranslateEditedSource, systemImage: "arrow.clockwise")
                  .font(.system(size: 11, weight: .semibold))
              }
              .buttonStyle(.liquidGlass(emphasis: .primary, capsule: true))
            }
          }
        }
      }
    }
  }

  private func capsuleMiniButton(
    title: String,
    systemImage: String,
    isActive: Bool,
    tipText: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: systemImage)
          .font(.system(size: 9.5, weight: .semibold))
        Text(title)
          .font(.system(size: 10.5, weight: .medium))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .foregroundStyle(isActive ? Color.accentColor : LiquidGlassTokens.inkBody)
      .padding(.horizontal, 8)
      .frame(height: 22)
      .background(
        Capsule(style: .continuous)
          .fill(isActive ? Color.accentColor.opacity(0.16) : LiquidGlassTokens.veilFill.opacity(0.06))
      )
      .overlay(
        Capsule(style: .continuous)
          .strokeBorder(isActive ? Color.accentColor.opacity(0.4) : LiquidGlassTokens.veilFill.opacity(0.1), lineWidth: 0.5)
      )
      .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
    .fixedSize(horizontal: true, vertical: false)
    .tip(tipText)
  }

  @ViewBuilder
  private var resultsSection: some View {
    let showsHeaders = model.engineStates.count > 1
    let scroll = ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(model.engineStates) { state in
          TranslationEngineResultCard(
            model: model,
            speechPlayer: model.speechPlayer,
            state: state,
            showsHeaderChrome: showsHeaders,
            onOpenSettings: onOpenSettings
          )
        }
      }
      .background(
        GeometryReader { proxy in
          Color.clear
            .onAppear { updateEmbeddedResultsHeight(proxy.size.height) }
            .onChange(of: proxy.size.height) { updateEmbeddedResultsHeight($0) }
        }
      )
    }
    if embedsInSplitPane {
      scroll
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    } else {
      scroll
        .frame(maxHeight: Self.maxResultsScrollHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func updateEmbeddedTopChromeHeight(_ height: CGFloat) {
    guard embedsInSplitPane, abs(embeddedTopChromeHeight - height) > 0.5 else { return }
    embeddedTopChromeHeight = height
    reportEmbeddedDesiredHeightIfNeeded()
  }

  private func updateEmbeddedResultsHeight(_ height: CGFloat) {
    guard embedsInSplitPane, abs(embeddedResultsHeight - height) > 0.5 else { return }
    embeddedResultsHeight = height
    reportEmbeddedDesiredHeightIfNeeded()
  }

  private func reportEmbeddedDesiredHeightIfNeeded() {
    guard embedsInSplitPane else { return }
    let desiredHeight: CGFloat
    if streamSession.isStreamExpanded && streamSession.entries.count >= 2 {
      desiredHeight = min(560, max(320, CGFloat(max(0, streamSession.entries.count - 1)) * 42 + 250))
    } else if model.isRecognizingSource {
      desiredHeight = 190
    } else if model.sourceRecognitionFailureMessage != nil {
      desiredHeight = 175
    } else {
      let topSpacing: CGFloat = embeddedTopChromeHeight > 0 ? 10 : 0
      let bodyHeight = embeddedTopChromeHeight + topSpacing + max(72, embeddedResultsHeight)
      desiredHeight = 22 + bodyHeight + 53
    }
    onHeightChange(ceil(desiredHeight))
  }

  private var footerBar: some View {
    HStack(spacing: 8) {
      Label {
        Text(model.isPinned ? L10n.Translate.footerPinnedHint : L10n.Translate.footerEphemeralHint)
          .lineLimit(1)
          .truncationMode(.tail)
      } icon: {
        Image(systemName: model.isPinned ? "pin.fill" : "hand.tap")
          .font(.system(size: 9.5, weight: .semibold))
      }
      .font(.system(size: 10.5))
      .foregroundStyle(LiquidGlassTokens.inkMuted)
      .frame(minWidth: 0, alignment: .leading)

      Spacer(minLength: 4)

      if streamSession.isStreamExpanded && streamSession.entries.count >= 2,
         let onClearStream, let onCopyAllStream {
        TextCaptureStreamFooterActions(
          count: streamSession.entries.count,
          onClear: onClearStream,
          onCopyAll: onCopyAllStream
        )
        .layoutPriority(1)
      } else if let primaryText = model.translatedText, !primaryText.isEmpty {
        LiquidGlassActionButton(
          title: L10n.Translate.copyTranslation,
          trailingKey: "⌘↩",
          emphasis: .primary,
          action: onCopyAndClose
        )
        .layoutPriority(1)
        .tip(L10n.Translate.copyTranslation + " (⌘↩)")
      }
    }
  }

  private func flashCopiedOriginal() {
    copiedOriginal = true
    Task { @MainActor in
      try? await Task.sleep(nanoseconds: 1_300_000_000)
      copiedOriginal = false
    }
  }

  static func message(for failure: TranslationFailure) -> String {
    switch failure {
    case .unsupportedLanguagePair:
      return L10n.Translate.errorUnsupportedPair
    case .unableToIdentifyLanguage:
      return L10n.Translate.errorUnidentifiedLanguage
    case .cancelled:
      return L10n.Translate.errorCancelled
    case .other(let description):
      return L10n.Translate.errorGeneric(description)
    }
  }

  static func estimatedLineCount(_ text: String) -> Int {
    let charactersPerLine = 50
    return text.split(separator: "\n", omittingEmptySubsequences: false)
      .reduce(0) { $0 + max(1, Int((Double($1.count) / Double(charactersPerLine)).rounded(.up))) }
  }

  static func languageName(_ identifier: String) -> String? {
    let displayLocale = Locale(identifier: AppLanguageManager.shared.activeEffectiveLanguageIdentifier)
    return displayLocale.localizedString(forIdentifier: identifier)
  }

  static func layoutDirection(for language: TranslationLanguage) -> LayoutDirection {
    Locale.Language(identifier: language.identifier).characterDirection == .rightToLeft
      ? .rightToLeft
      : .leftToRight
  }
}

private struct AppleTranslationHostModifier: ViewModifier {
  @ObservedObject var model: TranslationCardModel

  func body(content: Content) -> some View {
    if #available(macOS 15.0, *) {
      content.modifier(AppleTranslationTaskModifier(model: model))
    } else {
      content
    }
  }
}

@available(macOS 15.0, *)
private struct AppleTranslationTaskModifier: ViewModifier {
  @ObservedObject var model: TranslationCardModel
  @State private var configuration: TranslationSession.Configuration?

  func body(content: Content) -> some View {
    content
      .translationTask(configuration) { @MainActor session in
        await model.runApple(session: session)
      }
      .onAppear(perform: sync)
      .onChange(of: model.appleRequestToken) { _ in sync() }
  }

  private func sync() {
    guard model.hasActiveAppleRoute else { return }
    let next = TranslationSession.Configuration(
      source: model.appleSourceLanguage,
      target: model.target.localeLanguage
    )
    if configuration?.source == next.source, configuration?.target == next.target {
      configuration?.invalidate()
    } else {
      configuration = next
    }
  }
}
