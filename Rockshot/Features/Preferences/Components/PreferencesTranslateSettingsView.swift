//
//  PreferencesTranslateSettingsView.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Combine, SwiftUI, PreferencesKeys, TranslationEngineResolver, TranslationLanguage, KeyboardShortcutManager, CustomOCRModelStore, AnnotateAgentCLIDetector, PreferencesNavigationState, AIProviderPresetSheet, PreferencesCustomOCRModelSheet, and TranslateAgentCLIDetailCard
 * [OUTPUT]: provides TranslateSettingsContentView and TranslateSettingsView (calm 2-card Snip Translate first screen with inline language pair & single-row service picker, plus PrefAdvancedDisclosure for multi-service parallel comparison, target language policy, and developer Agent CLIs)
 * [POS]: Snip Translate sub-pane embedded inside AISettingsView in Features/Preferences/Components; adheres to PrefForm/PrefSection performance rules and Zero Hover Jitter
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Combine
import SwiftUI

struct TranslateSettingsView: View {
  var body: some View {
    PrefForm {
      TranslateSettingsContentView()
    }
  }
}

struct TranslateSettingsContentView: View {
  @AppStorage(PreferencesKeys.translatePrimaryLanguage)
  private var primaryLanguage = TranslationLanguage.defaultPrimaryIdentifier
  @AppStorage(PreferencesKeys.translateSecondaryLanguage)
  private var secondaryLanguage = TranslationLanguage.defaultSecondaryIdentifier
  @AppStorage(PreferencesKeys.translateTargetLanguage)
  private var targetLanguage = ""
  @AppStorage(PreferencesKeys.translateCapturePresentation)
  private var capturePresentationRaw = TranslateCapturePresentation.defaultValue.rawValue

  @ObservedObject private var store = CustomOCRModelStore.shared
  @ObservedObject private var detector = AnnotateAgentCLIDetector.shared

  @State private var translateShortcut: ShortcutConfig? = KeyboardShortcutManager.shared.shortcut(for: .translate)
  @State private var translateSelectionShortcut: ShortcutConfig? = KeyboardShortcutManager.shared.shortcut(for: .translateSelection)
  @State private var translateShortcutEnabled: Bool = KeyboardShortcutManager.shared.isShortcutEnabled(for: .translate)
  @State private var translateSelectionShortcutEnabled: Bool = KeyboardShortcutManager.shared.isShortcutEnabled(for: .translateSelection)
  @State private var translateValidationIssue: ShortcutValidationIssue?
  @State private var translateSelectionValidationIssue: ShortcutValidationIssue?
  @State private var enabledSelections: [TranslationEngineSelection] = [.freeGoogle]
  @State private var isParallelModeEnabled = false
  @State private var configuringCLI: AnnotateAgentCLIKind?
  @State private var presetSheetRequest: AIProviderPresetSheetRequest?
  @State private var editingEndpoint: CustomOCRModel?

  private var resolvedPrimary: TranslationLanguage {
    TranslationLanguage.resolvedPrimary()
  }

  private var resolvedSecondary: TranslationLanguage {
    TranslationLanguage.resolvedSecondary(primary: resolvedPrimary)
  }

  private var fixedTargetLanguage: TranslationLanguage? {
    TranslationLanguage.language(for: targetLanguage.isEmpty ? nil : targetLanguage)
  }

  private var systemResolvedLanguageName: String {
    let sysLang = TranslationLanguage.matchAppLanguage(AppLanguageManager.shared.activeEffectiveLanguageIdentifier)
      ?? TranslationLanguage(identifier: "en")
    return sysLang.displayName
  }

  private var primarySelection: TranslationEngineSelection {
    enabledSelections.first ?? .freeGoogle
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      shortcutAndPairCard
      serviceCard
      advancedDisclosure
    }
    .sheet(item: $presetSheetRequest) { request in
      AIProviderPresetSheet(initialPresetID: request.initialPresetID) { addedModel, appliedAsDefault in
        let resolver = TranslationEngineResolver()
        if isParallelModeEnabled {
          let selection = TranslationEngineSelection.custom(addedModel.id)
          let current = resolver.enabledSelections()
          enabledSelections = current.contains(selection) ? current : resolver.toggleEngine(selection)
        } else if appliedAsDefault {
          enabledSelections = resolver.enabledSelections()
        } else {
          resolver.selectSingleEngine(.custom(addedModel.id))
          enabledSelections = resolver.enabledSelections()
        }
      }
    }
    .sheet(item: $editingEndpoint) { model in
      PreferencesCustomOCRModelSheet(store: store, editing: model) {
        editingEndpoint = nil
      }
    }
    .onAppear {
      syncEnabledSelectionsFromResolver()
      refreshShortcutDisplay()
      detector.refresh(includeVersions: true)
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)
    ) { _ in
      refreshShortcutDisplay()
      let latest = TranslationEngineResolver().enabledSelections()
      if latest != enabledSelections {
        enabledSelections = latest
        if latest.count > 1 {
          isParallelModeEnabled = true
        }
      }
    }
  }

  private var shortcutAndPairCard: some View {
    PrefSection(L10n.Translate.settingsQuickAndPairCardTitle) {
      SettingRow(
        title: L10n.Translate.settingsCompactShortcutTitle,
        description: L10n.Translate.settingsShortcutRowDescription
      ) {
        HStack(spacing: 8) {
          ShortcutRecorderView(
            label: L10n.Translate.actionTitle,
            shortcut: $translateShortcut,
            defaultShortcut: .defaultTranslate,
            isEnabled: Binding(
              get: { translateShortcutEnabled },
              set: {
                translateShortcutEnabled = $0
                KeyboardShortcutManager.shared.setShortcutEnabled($0, for: .translate)
              }
            ),
            validationIssue: translateValidationIssue,
            showsLabel: false
          ) { newConfig in
            switch ShortcutValidationService.shared.validateGlobalShortcut(newConfig, for: .translate) {
            case .accept(let issue):
              translateValidationIssue = issue
              translateShortcut = newConfig
              KeyboardShortcutManager.shared.setTranslateShortcut(newConfig)
              return true
            case .reject(let issue):
              translateValidationIssue = issue
              return false
            }
          }

          Button(L10n.Preferences.shortcutsTab) {
            PreferencesNavigationState.shared.reveal(
              tab: .shortcuts,
              setting: L10n.Translate.actionTitle
            )
          }
          .controlSize(.small)
        }
      }

      SettingRow(
        title: L10n.Translate.selectionTranslateTitle,
        description: L10n.Translate.selectionTranslateShortcutSubtitle,
        descriptionStyle: .subtitle
      ) {
        HStack(spacing: 8) {
          ShortcutRecorderView(
            label: L10n.Translate.selectionTranslateTitle,
            shortcut: $translateSelectionShortcut,
            defaultShortcut: .defaultTranslateSelection,
            isEnabled: Binding(
              get: { translateSelectionShortcutEnabled },
              set: {
                translateSelectionShortcutEnabled = $0
                KeyboardShortcutManager.shared.setShortcutEnabled($0, for: .translateSelection)
              }
            ),
            validationIssue: translateSelectionValidationIssue,
            showsLabel: false
          ) { newConfig in
            switch ShortcutValidationService.shared.validateGlobalShortcut(newConfig, for: .translateSelection) {
            case .accept(let issue):
              translateSelectionValidationIssue = issue
              translateSelectionShortcut = newConfig
              KeyboardShortcutManager.shared.setTranslateSelectionShortcut(newConfig)
              return true
            case .reject(let issue):
              translateSelectionValidationIssue = issue
              return false
            }
          }

          Button(L10n.Preferences.shortcutsTab) {
            PreferencesNavigationState.shared.reveal(
              tab: .shortcuts,
              setting: L10n.Translate.selectionTranslateTitle
            )
          }
          .controlSize(.small)
        }
      }

      SettingRow(
        title: L10n.Translate.settingsPresentationTitle,
        description: L10n.Translate.settingsPresentationSubtitle,
        descriptionStyle: .subtitle
      ) {
        Picker("", selection: $capturePresentationRaw) {
          Text(L10n.Translate.settingsPresentationTextCard)
            .tag(TranslateCapturePresentation.textCard.rawValue)
          Text(L10n.Translate.settingsPresentationInPlaceImage)
            .tag(TranslateCapturePresentation.inPlaceImage.rawValue)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
      }

      SettingRow(
        title: L10n.Translate.settingsLanguagePairRowTitle,
        description: L10n.Translate.settingsLanguagePairRowSubtitle(
          primary: resolvedPrimary,
          secondary: resolvedSecondary,
          fixedTarget: fixedTargetLanguage
        ),
        descriptionStyle: .subtitle
      ) {
        HStack(spacing: 6) {
          Picker("", selection: $primaryLanguage) {
            Text(L10n.Translate.settingsFollowSystemLanguage(systemResolvedLanguageName))
              .tag(TranslationLanguage.systemPrimaryToken)
            Divider()
            ForEach(TranslationLanguage.all) { language in
              Text(language.displayName).tag(language.identifier)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()

          Text(verbatim: "⇄")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)

          Picker("", selection: $secondaryLanguage) {
            ForEach(TranslationLanguage.all) { language in
              Text(language.displayName).tag(language.identifier)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
        }
      }
    }
  }

  private var serviceCard: some View {
    PrefSection(L10n.Translate.settingsServiceCardTitle) {
      SettingRow(
        title: L10n.Translate.settingsCurrentServiceRowTitle,
        description: currentServiceSubtitle,
        descriptionStyle: .subtitle
      ) {
        HStack(spacing: 8) {
          if enabledSelections.count > 1 {
            Text(L10n.Translate.settingsParallelActiveLabel(enabledSelections.count))
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(Color.accentColor)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.13)))

            Button(L10n.Translate.settingsRestoreSingleServiceButton) {
              restoreSingleService()
            }
            .controlSize(.small)
          } else {
            Picker("", selection: singleEngineBinding) {
              Text(L10n.Translate.settingsOptionFreeGoogleRecommended)
                .tag(TranslationEngineSelection.freeGoogle.persistedValue)
              Text(L10n.Translate.settingsOptionFreeBilibiliZeroKey)
                .tag(TranslationEngineSelection.freeBilibili.persistedValue)
              if !store.models.isEmpty {
                Divider()
                ForEach(store.models) { model in
                  Text(verbatim: model.name)
                    .tag(TranslationEngineSelection.custom(model.id).persistedValue)
                }
              }
              Divider()
              Text(L10n.Translate.settingsOptionAppleSystem)
                .tag(TranslationEngineSelection.builtIn.persistedValue)
              Text(L10n.Translate.settingsOptionFollowDefaultAI)
                .tag(TranslationEngineSelection.followGlobalDefault.persistedValue)
              if case .agentCLI(let kind) = primarySelection {
                Divider()
                Text(verbatim: kind.displayName)
                  .tag(TranslationEngineSelection.agentCLI(kind).persistedValue)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 230)
          }

          Button(L10n.Translate.settingsAddLLMButton) {
            presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: nil)
          }
          .controlSize(.small)
        }
      }
    }
  }

  private var advancedDisclosure: some View {
    PrefAdvancedDisclosure(title: L10n.Translate.settingsAdvancedDisclosureTitle) {
      parallelComparisonSection
      targetStrategySection
      developerCLISection
    }
  }

  private var parallelComparisonSection: some View {
    PrefSection(L10n.Translate.settingsParallelModeToggle) {
      SettingRow(
        title: L10n.Translate.settingsParallelModeToggle,
        description: L10n.Translate.settingsParallelModeHint,
        descriptionStyle: .subtitle
      ) {
        Toggle("", isOn: Binding(
          get: { isParallelModeEnabled },
          set: { enabled in
            isParallelModeEnabled = enabled
            if !enabled, enabledSelections.count > 1 {
              restoreSingleService()
            }
          }
        ))
        .labelsHidden()
      }

      TranslateServiceChecklistRow(
        symbol: "globe",
        title: L10n.Translate.settingsOptionFreeGoogleRecommended,
        subtitle: L10n.Translate.settingsFreeGoogleSubtitle,
        isSelected: enabledSelections.contains(.freeGoogle),
        onToggle: { handleServiceTap(.freeGoogle) }
      )

      TranslateServiceChecklistRow(
        symbol: "captions.bubble",
        title: L10n.Translate.settingsOptionFreeBilibiliZeroKey,
        subtitle: L10n.Translate.settingsFreeBilibiliSubtitle,
        isSelected: enabledSelections.contains(.freeBilibili),
        onToggle: { handleServiceTap(.freeBilibili) }
      )

      TranslateServiceChecklistRow(
        symbol: "apple.logo",
        title: L10n.Translate.settingsOptionAppleSystem,
        subtitle: TranslationEngineResolver.systemSupportsAppleTranslation
          ? L10n.Translate.settingsAppleTileSubtitle
          : L10n.Translate.settingsAppleTileUnavailable,
        isSelected: enabledSelections.contains(.builtIn),
        onToggle: { handleServiceTap(.builtIn) }
      )

      TranslateServiceChecklistRow(
        symbol: "cpu",
        title: L10n.Translate.settingsOptionFollowDefaultAI,
        subtitle: L10n.Translate.settingsFollowGlobalSubtitle,
        isSelected: enabledSelections.contains(.followGlobalDefault),
        onToggle: { handleServiceTap(.followGlobalDefault) }
      )

      ForEach(store.models) { endpoint in
        TranslateServiceChecklistRow(
          symbol: "server.rack",
          title: endpoint.name,
          subtitle: endpoint.modelIdentifier,
          isSelected: enabledSelections.contains(.custom(endpoint.id)),
          onToggle: { handleServiceTap(.custom(endpoint.id)) },
          onEdit: { editingEndpoint = endpoint },
          onDelete: {
            store.remove(id: endpoint.id)
            syncEnabledSelectionsFromResolver()
          }
        )
      }
    }
  }

  private var targetStrategySection: some View {
    PrefSection {
      SettingRow(
        title: L10n.Translate.settingsTargetStrategySectionTitle,
        description: L10n.Translate.settingsDefaultTargetModeDescription,
        descriptionStyle: .subtitle
      ) {
        Picker("", selection: $targetLanguage) {
          Text(L10n.Translate.settingsAutoBidirectionalRecommended)
            .tag("")
          Divider()
          ForEach(TranslationLanguage.all) { language in
            Text(L10n.Translate.settingsFixedTargetOption(language.displayName))
              .tag(language.identifier)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 230)
      }
    } header: {
      Text(L10n.Translate.settingsTargetStrategySectionTitle)
    } footer: {
      Text(L10n.AnnotateTranslate.layoutNote)
    }
  }

  private var developerCLISection: some View {
    PrefSection(L10n.Translate.settingsDeveloperCLISectionTitle) {
      ForEach(AnnotateAgentCLIKind.allCases) { kind in
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 10) {
            AnnotateAgentProviderIcon(symbolName: "terminal", logoImageName: kind.logoImageName, size: 16)
              .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: kind.displayName)
                .font(.system(size: 12.5, weight: .medium))
              Text(verbatim: cliSubtitle(kind))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button {
              handleServiceTap(.agentCLI(kind))
            } label: {
              Image(systemName: enabledSelections.contains(.agentCLI(kind)) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 14))
                .foregroundStyle(
                  enabledSelections.contains(.agentCLI(kind)) ? Color.accentColor : Color.secondary.opacity(0.6)
                )
            }
            .buttonStyle(.plain)

            Button(
              configuringCLI == kind
                ? L10n.Translate.settingsCollapseCLIButton
                : L10n.Translate.settingsConfigureCLIButton
            ) {
              withAnimation(.easeInOut(duration: 0.18)) {
                configuringCLI = configuringCLI == kind ? nil : kind
              }
            }
            .controlSize(.small)
          }

          if configuringCLI == kind {
            TranslateAgentCLIDetailCard(
              kind: kind,
              executable: detector.installed[kind],
              version: detector.versions[kind],
              hasScanned: detector.hasScanned,
              targetLanguage: targetLanguage
            )
          }
        }
      }
    }
  }

  private var singleEngineBinding: Binding<String> {
    Binding(
      get: { primarySelection.persistedValue },
      set: { rawValue in
        let choice = TranslationEngineSelection(persistedValue: rawValue)
        let resolver = TranslationEngineResolver()
        resolver.selectSingleEngine(choice)
        enabledSelections = resolver.enabledSelections()
        isParallelModeEnabled = false
      }
    )
  }

  private var currentServiceSubtitle: String {
    if enabledSelections.count > 1 {
      let resolver = TranslationEngineResolver()
      return enabledSelections.map { resolver.displayName(for: $0) }.joined(separator: " + ")
    }
    switch primarySelection {
    case .freeGoogle, .freeBilibili:
      return L10n.Translate.settingsFreeServiceReadySubtitle
    case .builtIn:
      if TranslationEngineResolver.systemSupportsAppleTranslation {
        return L10n.Translate.settingsAppleDetail
      }
      return store.models.isEmpty
        ? L10n.Translate.requiresMacOS15MessageNoEndpoint
        : L10n.Translate.requiresMacOS15MessageWithEndpoint
    case .followGlobalDefault:
      return L10n.Translate.settingsFollowDefaultAISubtitle
    case .custom(let id):
      if let endpoint = store.model(for: id) {
        return endpoint.modelIdentifier
      }
      return L10n.Translate.useEndpointCaption
    case .agentCLI(let kind):
      return L10n.Translate.settingsCLIPrivacy(kind.displayName)
    }
  }

  private func restoreSingleService() {
    let resolver = TranslationEngineResolver()
    resolver.selectSingleEngine(primarySelection)
    enabledSelections = resolver.enabledSelections()
    isParallelModeEnabled = false
  }

  private func handleServiceTap(_ choice: TranslationEngineSelection) {
    let resolver = TranslationEngineResolver()
    if isParallelModeEnabled {
      enabledSelections = resolver.toggleEngine(choice)
    } else {
      resolver.selectSingleEngine(choice)
      enabledSelections = resolver.enabledSelections()
    }
  }

  private func syncEnabledSelectionsFromResolver() {
    let current = TranslationEngineResolver().enabledSelections()
    enabledSelections = current
    if current.count > 1 {
      isParallelModeEnabled = true
    }
  }

  private func refreshShortcutDisplay() {
    translateShortcut = KeyboardShortcutManager.shared.shortcut(for: .translate)
    translateShortcutEnabled = KeyboardShortcutManager.shared.isShortcutEnabled(for: .translate)
    translateSelectionShortcut = KeyboardShortcutManager.shared.shortcut(for: .translateSelection)
    translateSelectionShortcutEnabled = KeyboardShortcutManager.shared.isShortcutEnabled(for: .translateSelection)
  }

  private func cliSubtitle(_ kind: AnnotateAgentCLIKind) -> String {
    guard detector.hasScanned else { return "…" }
    guard detector.installed[kind] != nil else { return L10n.Translate.settingsCLINotInstalled }
    let model = TranslationAgentCLISettings.model(kind).map { TranslateModelName.display($0, kind: kind) }
    let parts = [detector.versions[kind], model].compactMap { $0 }
    return parts.isEmpty ? kind.displayName : parts.joined(separator: " · ")
  }
}

private struct TranslateServiceChecklistRow: View {
  let symbol: String
  let title: String
  let subtitle: String
  let isSelected: Bool
  let onToggle: () -> Void
  var onEdit: (() -> Void)? = nil
  var onDelete: (() -> Void)? = nil

  @State private var isHovered = false

  var body: some View {
    HStack(spacing: 10) {
      Button(action: onToggle) {
        HStack(spacing: 10) {
          Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 14))
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.6))
            .frame(width: 18)

          Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 18)

          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title)
              .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
              .foregroundStyle(.primary)
              .lineLimit(1)
            Text(verbatim: subtitle)
              .font(.system(size: 11))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }

          Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if let onEdit {
        Button(L10n.Translate.aiEndpointEditButton, action: onEdit)
          .controlSize(.small)
      }

      if let onDelete {
        Button(L10n.Translate.aiEndpointDeleteButton, role: .destructive, action: onDelete)
          .controlSize(.small)
      }
    }
    .padding(.vertical, 2)
    .padding(.horizontal, 4)
    .background(
      Radius.rect(Radius.tile)
        .fill(Color.primary.opacity(isHovered ? 0.04 : 0))
    )
    .onHover { isHovered = $0 }
  }
}
