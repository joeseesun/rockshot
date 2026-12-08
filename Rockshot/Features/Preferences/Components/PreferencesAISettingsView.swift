//
//  PreferencesAISettingsView.swift
//  Rockshot
//
/**
 * [INPUT]: depends on AppKit, SwiftUI, PreferencesKeys, PreferencesNavigationState, CustomOCRModelStore, AnnotateAgentCLIDetector, AIProviderPresetCatalog, AILiveLocalDiscoveryBanner, TranslateSettingsContentView, AIFeatureOverrideRoutingSection, AISpeechSettingsPaneView, AISettingsCLIRow, AIProviderPresetSheet, and PreferencesCustomOCRModelSheet
 * [OUTPUT]: provides AISettingsPane, AISettingsView, AISettingsStatusDot, AISettingsSectionHeader, and AISettingsFooter
 * [POS]: unified 3-tab segmented Settings › AI & Translate view (`截图翻译` · `AI 模型` · `语音字幕`) inside Features/Preferences/Components; applies progressive disclosure and surfaces live local server auto-discovery pills
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import SwiftUI

nonisolated enum AISettingsPane: String, CaseIterable, Hashable, Identifiable {
  case translate
  case models
  case speech

  var id: String { rawValue }

  var title: String {
    switch self {
    case .translate: L10n.Translate.aiPaneTranslateTitle
    case .models: L10n.Translate.aiPaneModelsTitle
    case .speech: L10n.Translate.aiPaneSpeechTitle
    }
  }

  static func pane(for request: PreferencesRevealRequest?) -> AISettingsPane? {
    guard let request, request.tab.section == .ai else { return nil }
    if let rawPane = request.pane, let explicit = AISettingsPane(rawValue: rawPane) {
      return explicit
    }
    if request.tab == .translate {
      return .translate
    }
    return nil
  }
}

struct AISettingsView: View {
  @AppStorage(PreferencesKeys.aiSelectedPane)
  private var selectedPane: AISettingsPane = .translate
  @AppStorage(PreferencesKeys.aiGlobalDefaultProvider)
  private var globalProvider = AgentProviderSelection.automatic.persistedValue
  @AppStorage(PreferencesKeys.annotateAgentSendImage)
  private var sendImage = true
  @AppStorage(PreferencesKeys.annotateAgentCLITimeout)
  private var cliTimeout = AnnotateAgentAISettings.defaultCLITimeout
  @AppStorage(PreferencesKeys.videoEditorAILayout)
  private var videoEditorLayout = VideoEditorAILayout.defaultValue

  @ObservedObject private var endpointStore = CustomOCRModelStore.shared
  @ObservedObject private var detector = AnnotateAgentCLIDetector.shared
  @State private var appleStatus: AnnotateAgentAppleIntelligence.Status = .modelNotReady
  @State private var consentCount = 0
  @State private var presetSheetRequest: AIProviderPresetSheetRequest?
  @State private var editingEndpoint: CustomOCRModel?
  @State private var localServerStatuses: [String: LocalServerProbeStatus] = [:]
  @State private var preferredLocalPresetID = "ollama"

  var body: some View {
    PrefForm {
      Picker("", selection: $selectedPane) {
        ForEach(AISettingsPane.allCases) { pane in
          Text(pane.title).tag(pane)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .fixedSize()

      switch selectedPane {
      case .translate:
        TranslateSettingsContentView()
      case .models:
        modelsPaneContent
      case .speech:
        AISpeechSettingsPaneView()
      }
    }
    .sheet(item: $presetSheetRequest) { request in
      AIProviderPresetSheet(initialPresetID: request.initialPresetID)
    }
    .sheet(item: $editingEndpoint) { model in
      PreferencesCustomOCRModelSheet(store: endpointStore, editing: model) {
        editingEndpoint = nil
      }
    }
    .onAppear {
      applyRevealRequest(PreferencesNavigationState.shared.revealRequest)
    }
    .onReceive(PreferencesNavigationState.shared.$revealRequest) { request in
      applyRevealRequest(request)
    }
    .task {
      appleStatus = AnnotateAgentAppleIntelligence.status
      consentCount = AnnotateAgentAISettings.consentedProviderCount()
      detector.refresh(includeVersions: true)
      let localStatuses = await AIProviderPresetCatalog.probeLocalServers()
      localServerStatuses = localStatuses
      if let live = AIProviderPresetCatalog.preferredLiveLocalPreset(in: localStatuses) {
        preferredLocalPresetID = live.preset.id
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      appleStatus = AnnotateAgentAppleIntelligence.status
    }
  }

  private func applyRevealRequest(_ request: PreferencesRevealRequest?) {
    if let targetPane = AISettingsPane.pane(for: request) {
      selectedPane = targetPane
    }
  }

  @ViewBuilder
  private var modelsPaneContent: some View {
    VStack(alignment: .leading, spacing: 20) {
      defaultModelSection
      endpointSection
      modelsAdvancedDisclosure
    }
  }

  private var defaultModelSection: some View {
    PrefSection(L10n.Translate.aiDefaultModelCardTitle) {
      SettingRow(
        title: L10n.Translate.aiDefaultModelRowTitle,
        description: L10n.Translate.aiDefaultModelRowSubtitle,
        descriptionStyle: .subtitle
      ) {
        Picker("", selection: globalProviderBinding) {
          Text(L10n.Translate.aiOptionAutomaticRecommended)
            .tag(AgentProviderSelection.automatic.persistedValue)
          Text(L10n.Translate.aiOptionAppleIntelligenceLocal)
            .tag(AgentProviderSelection.appleIntelligence.persistedValue)
          if !endpointStore.models.isEmpty {
            Divider()
            ForEach(endpointStore.models) { model in
              Text(verbatim: model.name)
                .tag(AgentProviderSelection.endpoint(model.id).persistedValue)
            }
          }
          if !visibleDefaultCLIs.isEmpty {
            Divider()
            ForEach(visibleDefaultCLIs) { kind in
              Text(verbatim: kind.displayName)
                .tag(AgentProviderSelection.cli(kind).persistedValue)
            }
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 230)
      }
    }
  }

  private var visibleDefaultCLIs: [AnnotateAgentCLIKind] {
    let current = AgentProviderSelection(persistedValue: globalProvider)
    return AnnotateAgentCLIKind.allCases.filter { kind in
      detector.installed[kind] != nil || current == .cli(kind)
    }
  }

  private var globalProviderBinding: Binding<String> {
    Binding(
      get: {
        let selection = AgentProviderSelection(persistedValue: globalProvider)
        if case .endpoint(let id) = selection, endpointStore.model(for: id) == nil {
          return AgentProviderSelection.automatic.persistedValue
        }
        if selection == .followGlobalDefault {
          return AgentProviderSelection.automatic.persistedValue
        }
        return selection.persistedValue
      },
      set: { globalProvider = $0 }
    )
  }

  private var unconfiguredLiveLocalServers: [(preset: AIProviderPreset, status: LocalServerProbeStatus)] {
    AIProviderPresetCatalog.unconfiguredLiveLocalPresets(
      in: localServerStatuses,
      existingModels: endpointStore.models
    )
  }

  private var endpointSection: some View {
    PrefSection {
      if !unconfiguredLiveLocalServers.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(unconfiguredLiveLocalServers, id: \.preset.id) { entry in
            AILiveLocalDiscoveryBanner(
              preset: entry.preset,
              status: entry.status
            ) {
              presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: entry.preset.id)
            }
          }
        }
      }

      if endpointStore.models.isEmpty {
        emptyEndpointsCardContent
      } else {
        ForEach(endpointStore.models) { model in
          AISettingsEndpointRow(
            model: model,
            isDefault: globalProviderBinding.wrappedValue == AgentProviderSelection.endpoint(model.id).persistedValue,
            onEdit: { editingEndpoint = model },
            onDelete: { endpointStore.remove(id: model.id) }
          )
        }
      }
    } header: {
      AISettingsSectionHeader(title: L10n.Translate.aiModelServicesCardTitle) {
        Button(L10n.Translate.aiAddProviderButton) {
          presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: nil)
        }
        .buttonStyle(.borderless)
        .font(.caption.weight(.medium))
      }
    } footer: {
      if !endpointStore.models.isEmpty {
        AISettingsFooter(text: L10n.AnnotateAI.settingsEndpointsFooter)
      }
    }
  }

  private var emptyEndpointsCardContent: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(L10n.Translate.aiEmptyServicesTitle)
          .font(.system(size: 13, weight: .semibold))
        Text(L10n.Translate.aiEmptyServicesSubtitle)
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(spacing: 8) {
        AISettingsQuickAddCapsule(title: L10n.Translate.aiQuickAddDeepSeek) {
          presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: "deepseek")
        }
        AISettingsQuickAddCapsule(title: L10n.Translate.aiQuickAddTokenDance) {
          presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: "tokendance")
        }
        AISettingsQuickAddCapsule(title: L10n.Translate.aiQuickAddSiliconFlow) {
          presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: "siliconflow")
        }
        AISettingsQuickAddCapsule(title: L10n.Translate.aiQuickAddLocal) {
          presetSheetRequest = AIProviderPresetSheetRequest(initialPresetID: preferredLocalPresetID)
        }
      }
    }
    .padding(.vertical, 6)
  }

  private var modelsAdvancedDisclosure: some View {
    PrefAdvancedDisclosure(title: L10n.Translate.aiAdvancedDisclosureTitle) {
      AIFeatureOverrideRoutingSection()
      appleAndEditorSection
      cliSection
      privacySection
    }
  }

  private var appleAndEditorSection: some View {
    PrefSection(L10n.Translate.aiAppleAndEditorCardTitle) {
      SettingRow(
        title: L10n.AnnotateAI.settingsAppleStatusTitle,
        description: appleStatusText,
        descriptionStyle: .subtitle
      ) {
        HStack(spacing: 8) {
          AISettingsStatusDot(isOn: appleStatus == .available)
          if appleStatus == .notEnabled || appleStatus == .modelNotReady {
            Button(L10n.AnnotateAI.settingsOpenSystemSettings) {
              AnnotateAgentAppleIntelligence.openSystemSettings()
            }
            .controlSize(.small)
          }
        }
      }

      SettingRow(
        title: L10n.VideoEditorAI.layoutTitle,
        description: L10n.VideoEditorAI.layoutDescription
      ) {
        Picker("", selection: $videoEditorLayout) {
          ForEach(VideoEditorAILayout.allCases) { layout in
            Text(layout.title).tag(layout)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
      }
    }
  }

  private var appleStatusText: String {
    switch appleStatus {
    case .available: L10n.AnnotateAI.settingsAppleAvailable
    case .unsupportedOS: L10n.AnnotateAI.settingsAppleUnsupportedOS
    case .deviceNotEligible: L10n.AnnotateAI.settingsAppleNotEligible
    case .notEnabled: L10n.AnnotateAI.settingsAppleNotEnabled
    case .modelNotReady: L10n.AnnotateAI.settingsAppleNotReady
    }
  }

  private var cliSection: some View {
    PrefSection {
      ForEach(AnnotateAgentCLIKind.allCases) { kind in
        AISettingsCLIRow(
          kind: kind,
          path: detector.installed[kind],
          version: detector.versions[kind],
          hasScanned: detector.hasScanned,
          onChange: { detector.refresh(force: true, includeVersions: true) }
        )
      }

      Label {
        Text(L10n.AnnotateAI.settingsCLIWarning)
          .font(.callout)
          .foregroundColor(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "exclamationmark.shield")
          .foregroundColor(.secondary)
      }
    } header: {
      AISettingsSectionHeader(title: L10n.Translate.aiDeveloperCLICardTitle) {
        if detector.isScanning {
          ProgressView().controlSize(.small)
        }
        Button(L10n.AnnotateAI.settingsRefresh) {
          detector.refresh(force: true, includeVersions: true, reloadShellPath: true)
          for kind in AnnotateAgentCLIKind.allCases {
            AnnotateAgentCLIModelCatalogStore.shared.refresh(kind, executable: detector.installed[kind], force: true)
          }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .disabled(detector.isScanning)
      }
    } footer: {
      AISettingsFooter(text: L10n.AnnotateAI.settingsCLIFooter)
    }
  }

  private var privacySection: some View {
    PrefSection(L10n.AnnotateAI.settingsPrivacySection) {
      SettingRow(
        title: L10n.AnnotateAI.settingsSendImageTitle,
        description: L10n.AnnotateAI.settingsSendImageDescription
      ) {
        Toggle("", isOn: $sendImage)
          .labelsHidden()
      }

      SettingRow(
        title: L10n.AnnotateAI.settingsTimeoutTitle,
        description: L10n.AnnotateAI.settingsTimeoutDescription
      ) {
        Picker("", selection: timeoutBinding) {
          ForEach(timeoutChoices, id: \.self) { seconds in
            Text(Self.durationText(seconds)).tag(seconds)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
      }

      SettingRow(
        title: L10n.AnnotateAI.settingsConsentTitle,
        description: L10n.AnnotateAI.settingsConsentDescription
      ) {
        HStack(spacing: 10) {
          Text(L10n.AnnotateAI.settingsConsentCount("\(consentCount)"))
            .font(.callout)
            .foregroundColor(.secondary)
          Button(L10n.AnnotateAI.settingsConsentReset) {
            AnnotateAgentAISettings.resetConsents()
            consentCount = AnnotateAgentAISettings.consentedProviderCount()
          }
          .controlSize(.small)
          .disabled(consentCount == 0)
        }
      }
    }
  }

  private var timeoutChoices: [TimeInterval] {
    let current = AnnotateAgentAISettings.cliTimeout()
    return (AnnotateAgentAISettings.cliTimeoutChoices + [current]).reduce(into: []) {
      if !$0.contains($1) { $0.append($1) }
    }.sorted()
  }

  private var timeoutBinding: Binding<TimeInterval> {
    Binding(
      get: { cliTimeout > 0 ? cliTimeout : AnnotateAgentAISettings.defaultCLITimeout },
      set: { cliTimeout = $0 }
    )
  }

  static func durationText(_ seconds: TimeInterval) -> String {
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = seconds >= 60 && seconds.truncatingRemainder(dividingBy: 60) == 0 ? [.minute] : [.minute, .second]
    formatter.unitsStyle = .short
    return formatter.string(from: seconds) ?? "\(Int(seconds))s"
  }
}

private struct AISettingsQuickAddCapsule: View {
  let title: String
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(verbatim: title)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
          Capsule(style: .continuous)
            .fill(Color.primary.opacity(isHovered ? 0.10 : 0.055))
        )
        .overlay(
          Capsule(style: .continuous)
            .strokeBorder(Color.primary.opacity(isHovered ? 0.18 : 0.10), lineWidth: 1)
        )
        .contentShape(Capsule(style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}

private struct AISettingsEndpointRow: View {
  let model: CustomOCRModel
  let isDefault: Bool
  let onEdit: () -> Void
  let onDelete: () -> Void

  @State private var capabilities: AgentEndpointCapabilities
  @State private var isTesting = false
  @State private var errorMessage: String?

  init(
    model: CustomOCRModel,
    isDefault: Bool,
    onEdit: @escaping () -> Void,
    onDelete: @escaping () -> Void
  ) {
    self.model = model
    self.isDefault = isDefault
    self.onEdit = onEdit
    self.onDelete = onDelete
    _capabilities = State(initialValue: AgentEndpointCapabilityStore(defaults: .standard).capabilities(for: model))
  }

  private var isHealthyOrReady: Bool {
    guard errorMessage == nil else { return false }
    if model.hasAPIKey { return true }
    let lower = model.baseURL.lowercased()
    if lower.contains("127.0.0.1") || lower.contains("localhost") || lower.contains("bilibili.com") {
      return true
    }
    return capabilities.supportsTools != nil || capabilities.supportsVision != nil
  }

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Image(systemName: "server.rack")
        .foregroundColor(.secondary)
        .frame(width: 20)

      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: model.name)
            .fontWeight(.medium)
          if isDefault {
            Text(L10n.Translate.aiEndpointDefaultBadge)
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(Color.accentColor)
              .padding(.horizontal, 6)
              .frame(height: 16)
              .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
          }
          if capabilities.supportsTools == true {
            AISettingsVerifiedBadge(title: L10n.AnnotateAI.settingsCapabilityTools)
          }
          if capabilities.supportsVision == true {
            AISettingsVerifiedBadge(title: L10n.AnnotateAI.settingsCapabilityVision)
          }
        }
        Text(verbatim: model.modelIdentifier)
          .font(.caption)
          .foregroundColor(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
        if let errorMessage {
          Text(errorMessage)
            .font(.caption)
            .foregroundColor(.red)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      Spacer(minLength: 8)

      AISettingsStatusDot(isOn: isHealthyOrReady)

      Button(isTesting ? L10n.AnnotateAI.settingsTesting : L10n.AnnotateAI.settingsTest) {
        test()
      }
      .controlSize(.small)
      .disabled(isTesting)

      Button(L10n.Translate.aiEndpointEditButton, action: onEdit)
        .controlSize(.small)

      Button(L10n.Translate.aiEndpointDeleteButton, role: .destructive, action: onDelete)
        .controlSize(.small)
    }
    .tip(model.baseURL)
    .onChange(of: model) { updated in
      capabilities = AgentEndpointCapabilityStore(defaults: .standard).capabilities(for: updated)
      errorMessage = nil
    }
    .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
      let stored = AgentEndpointCapabilityStore(defaults: .standard).capabilities(for: model)
      if stored != capabilities { capabilities = stored }
    }
  }

  private func test() {
    isTesting = true
    errorMessage = nil
    Task {
      switch await AnnotateAgentEndpointProbe.run(model) {
      case .finished(let result):
        capabilities = result
      case .failed(let message):
        errorMessage = message
      }
      isTesting = false
    }
  }
}

private struct AISettingsVerifiedBadge: View {
  let title: String

  var body: some View {
    HStack(spacing: 3) {
      Image(systemName: "checkmark")
        .font(.system(size: 8.5, weight: .bold))
      Text(title)
        .font(.system(size: 10, weight: .medium))
    }
    .foregroundColor(.green)
    .padding(.horizontal, 6)
    .frame(height: 16)
    .background(Capsule(style: .continuous).fill(Color.green.opacity(0.12)))
  }
}

struct AISettingsStatusDot: View {
  let isOn: Bool

  var body: some View {
    Circle()
      .fill(isOn ? Color.green : Color.secondary.opacity(0.45))
      .frame(width: 8, height: 8)
      .accessibilityHidden(true)
  }
}

struct AISettingsSectionHeader<Accessory: View>: View {
  let title: String
  @ViewBuilder let accessory: () -> Accessory

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      Text(title)
      Spacer()
      accessory()
    }
  }
}

struct AISettingsFooter: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.caption)
      .foregroundColor(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}
