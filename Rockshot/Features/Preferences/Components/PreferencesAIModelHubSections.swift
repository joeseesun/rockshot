//
//  PreferencesAIModelHubSections.swift
//  Rockshot
//
/**
 * [INPUT]: depends on LocalASRModelManager, CloudASRConfigurationStore, CustomOCRModelStore, AnnotateAgentCLIKind, TranslationEngineSelection, TranslationEngineResolver, AgentProviderSelection, and PreferencesKeys
 * [OUTPUT]: provides AIFeatureOverrideRoutingSection, CaptionRecognizerMenuPicker, and AISpeechSettingsPaneView
 * [POS]: SubCast-inspired per-feature AI model overrides and calm 2-card Speech & Captions sub-pane (default recognizer + offline ASR models + collapsed Cloud ASR & alignment options) inside Features/Preferences/Components
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import SwiftUI

struct AIFeatureOverrideRoutingSection: View {
  @AppStorage(PreferencesKeys.annotateAgentProvider)
  private var assistantProvider = AgentProviderSelection.automatic.persistedValue
  @AppStorage(PreferencesKeys.videoEditorCaptionRecognizer)
  private var captionRecognizer = CaptionRecognizerSelection.automatic.persistedValue
  @AppStorage(PreferencesKeys.translateSelectedEngine)
  private var translateEngine = TranslationEngineSelection.freeGoogle.persistedValue
  @AppStorage(PreferencesKeys.ocrSelectedModel)
  private var ocrModel = OCRModelSelection.builtIn.persistedValue

  @ObservedObject private var endpointStore = CustomOCRModelStore.shared
  @ObservedObject private var localASR = LocalASRModelManager.shared
  @ObservedObject private var cloudASR = CloudASRConfigurationStore.shared

  var body: some View {
    PrefSection {
      SettingRow(title: L10n.AnnotateAI.hubTaskAssistantTitle, description: nil) {
        Picker("", selection: $assistantProvider) {
          Text(L10n.AnnotateAI.hubFollowGlobalDefault).tag(AgentProviderSelection.followGlobalDefault.persistedValue)
          Text(L10n.AnnotateAI.automatic).tag(AgentProviderSelection.automatic.persistedValue)
          Text(verbatim: "Apple Intelligence").tag(AgentProviderSelection.appleIntelligence.persistedValue)
          if !endpointStore.models.isEmpty {
            Divider()
            ForEach(endpointStore.models) { model in
              Text(verbatim: model.name).tag(AgentProviderSelection.endpoint(model.id).persistedValue)
            }
          }
          Divider()
          ForEach(AnnotateAgentCLIKind.allCases) { kind in
            Text(verbatim: kind.displayName).tag(AgentProviderSelection.cli(kind).persistedValue)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 230)
      }

      SettingRow(title: L10n.AnnotateAI.hubTaskTranslateTitle, description: nil) {
        Picker("", selection: translateEngineBinding) {
          Text(L10n.AnnotateAI.hubFollowGlobalDefault).tag(TranslationEngineSelection.followGlobalDefault.persistedValue)
          Text(L10n.Translate.settingsOptionFreeGoogleRecommended).tag(TranslationEngineSelection.freeGoogle.persistedValue)
          Text(L10n.Translate.settingsOptionFreeBilibiliZeroKey).tag(TranslationEngineSelection.freeBilibili.persistedValue)
          Text(L10n.Translate.settingsOptionAppleSystem).tag(TranslationEngineSelection.builtIn.persistedValue)
          if !endpointStore.models.isEmpty {
            Divider()
            ForEach(endpointStore.models) { model in
              Text(verbatim: model.name).tag(TranslationEngineSelection.custom(model.id).persistedValue)
            }
          }
          Divider()
          ForEach(AnnotateAgentCLIKind.allCases) { kind in
            Text(verbatim: kind.displayName).tag(TranslationEngineSelection.agentCLI(kind).persistedValue)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 230)
      }

      SettingRow(title: L10n.AnnotateAI.hubTaskOCRTitle, description: nil) {
        Picker("", selection: $ocrModel) {
          Text(L10n.PreferencesCapture.ocrModelBuiltinTitle).tag(OCRModelSelection.builtIn.persistedValue)
          if !endpointStore.models.isEmpty {
            Divider()
            ForEach(endpointStore.models) { model in
              Text(verbatim: model.name).tag(OCRModelSelection.custom(model.id).persistedValue)
            }
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 230)
      }

      SettingRow(title: L10n.AnnotateAI.hubTaskCaptionsTitle, description: nil) {
        CaptionRecognizerMenuPicker(
          selection: $captionRecognizer,
          localModels: localASR.models,
          cloudStore: cloudASR,
          endpoints: endpointStore.models
        )
        .frame(maxWidth: 230)
      }
    } header: {
      Text(L10n.Translate.aiFeatureOverrideCardTitle)
    } footer: {
      AISettingsFooter(text: L10n.AnnotateAI.hubRoutingFooter)
    }
  }

  private var translateEngineBinding: Binding<String> {
    Binding(
      get: { translateEngine },
      set: { newValue in
        translateEngine = newValue
        TranslationEngineResolver().store(TranslationEngineSelection(persistedValue: newValue))
      }
    )
  }
}

struct CaptionRecognizerMenuPicker: View {
  @Binding var selection: String
  let localModels: [LocalASRModelStatus]
  @ObservedObject var cloudStore: CloudASRConfigurationStore
  let endpoints: [CustomOCRModel]

  var body: some View {
    Picker("", selection: $selection) {
      Text(L10n.VideoEditor.captionRecognizerAuto)
        .tag(CaptionRecognizerSelection.automatic.persistedValue)
      Text(verbatim: "Apple Speech (On-Device)")
        .tag(CaptionRecognizerSelection.appleSpeech.persistedValue)

      let speechModels = localModels.filter { $0.engine != .aligner }
      if !speechModels.isEmpty {
        Divider()
        ForEach(speechModels) { item in
          let suffix = item.isInstalled ? "" : " (Download in Settings)"
          Text(verbatim: "\(item.name)\(suffix)")
            .tag(CaptionRecognizerSelection.localModel(item.id).persistedValue)
        }
      }

      Divider()
      ForEach(CloudASRProviderPreset.presets) { preset in
        let ready = cloudStore.isReady(preset)
        let suffix = ready ? "" : " (Needs Key)"
        Text(verbatim: "\(preset.name)\(suffix)")
          .tag(CaptionRecognizerSelection.cloudProvider(preset.id).persistedValue)
      }

      if !endpoints.isEmpty {
        Divider()
        ForEach(endpoints) { endpoint in
          Text(verbatim: endpoint.name)
            .tag(CaptionRecognizerSelection.customEndpoint(endpoint.id).persistedValue)
        }
      }
    }
    .labelsHidden()
    .pickerStyle(.menu)
  }
}

struct AISpeechSettingsPaneView: View {
  @AppStorage(PreferencesKeys.videoEditorCaptionRecognizer)
  private var captionRecognizer = CaptionRecognizerSelection.automatic.persistedValue
  @AppStorage(PreferencesKeys.asrAlignWordsEnabled)
  private var alignWordsEnabled = true
  @AppStorage(PreferencesKeys.asrMirrorFirstEnabled)
  private var mirrorFirstEnabled = true

  @ObservedObject private var localASR = LocalASRModelManager.shared
  @ObservedObject private var cloudASR = CloudASRConfigurationStore.shared
  @ObservedObject private var endpointStore = CustomOCRModelStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      defaultRecognizerCard
      localOfflineModelsCard
      advancedDisclosure
    }
    .task {
      localASR.refreshIfNeeded()
    }
  }

  private var defaultRecognizerCard: some View {
    PrefSection(L10n.Translate.speechDefaultCardTitle) {
      SettingRow(
        title: L10n.Translate.speechDefaultRecognizerTitle,
        description: L10n.Translate.speechDefaultRecognizerSubtitle,
        descriptionStyle: .subtitle
      ) {
        CaptionRecognizerMenuPicker(
          selection: $captionRecognizer,
          localModels: localASR.models,
          cloudStore: cloudASR,
          endpoints: endpointStore.models
        )
        .frame(maxWidth: 240)
      }
    }
  }

  private var localOfflineModelsCard: some View {
    PrefSection {
      ForEach(localASR.models) { model in
        LocalASRModelRow(
          model: model,
          download: localASR.downloads[model.id],
          errorMessage: localASR.errors[model.id],
          isActiveRecognizer: isModelActive(model),
          onSelect: {
            captionRecognizer = CaptionRecognizerSelection.localModel(model.id).persistedValue
          },
          onDownload: { localASR.startDownload(modelID: model.id) },
          onCancel: { localASR.cancelDownload(modelID: model.id) },
          onRemove: { localASR.removeModel(id: model.id) }
        )
      }
    } header: {
      AISettingsSectionHeader(title: L10n.Translate.speechLocalModelsCardTitle) {
        if localASR.isScanning {
          ProgressView().controlSize(.small)
        }
        Button(L10n.Translate.speechRescanButton) {
          localASR.rescan(force: true)
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .disabled(localASR.isScanning)
      }
    } footer: {
      AISettingsFooter(text: L10n.AnnotateAI.hubSpeechFooter)
    }
  }

  private var advancedDisclosure: some View {
    PrefAdvancedDisclosure(title: L10n.Translate.speechAdvancedDisclosureTitle) {
      PrefSection(L10n.Translate.speechCloudCardTitle) {
        ForEach(CloudASRProviderPreset.presets) { preset in
          CloudASRProviderRow(
            preset: preset,
            store: cloudASR,
            isActive: captionRecognizer == CaptionRecognizerSelection.cloudProvider(preset.id).persistedValue,
            onSelect: {
              captionRecognizer = CaptionRecognizerSelection.cloudProvider(preset.id).persistedValue
            }
          )
        }
      }

      PrefSection(L10n.Translate.speechOptionsCardTitle) {
        SettingRow(
          title: L10n.AnnotateAI.hubWordAlignerTitle,
          description: L10n.AnnotateAI.hubWordAlignerDescription
        ) {
          Toggle("", isOn: $alignWordsEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.AnnotateAI.hubMirrorFirstTitle,
          description: L10n.AnnotateAI.hubMirrorFirstDescription
        ) {
          Toggle("", isOn: $mirrorFirstEnabled)
            .labelsHidden()
        }
      }
    }
  }

  private func isModelActive(_ model: LocalASRModelStatus) -> Bool {
    guard model.engine != .aligner else { return false }
    let sel = CaptionRecognizerSelection(persistedValue: captionRecognizer)
    switch sel {
    case .automatic:
      return model.id == "qwen3-asr" && model.isInstalled
    case .localModel(let id):
      return id == model.id
    default:
      return false
    }
  }
}

private struct LocalASRModelRow: View {
  let model: LocalASRModelStatus
  let download: LocalASRDownloadState?
  let errorMessage: String?
  let isActiveRecognizer: Bool
  let onSelect: () -> Void
  let onDownload: () -> Void
  let onCancel: () -> Void
  let onRemove: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 10) {
        Image(systemName: model.engine == .aligner ? "waveform.badge.magnifyingglass" : "waveform")
          .foregroundStyle(model.isInstalled ? Color.accentColor : Color.secondary)
          .frame(width: 20)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: model.name)
              .fontWeight(.medium)
            Text(verbatim: "\(model.sizeMB) MB")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 6)
              .frame(height: 17)
              .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.12)))

            if let source = model.linkedFromApp {
              Text(L10n.AnnotateAI.hubReusedFrom(source))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.green)
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(Capsule(style: .continuous).fill(Color.green.opacity(0.12)))
            }

            if isActiveRecognizer {
              Text(L10n.AnnotateAI.hubActiveBadge)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
            }
          }

          if !model.note.isEmpty {
            Text(verbatim: model.note)
              .font(.caption)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }

          if let errorMessage {
            Text(verbatim: errorMessage)
              .font(.caption)
              .foregroundStyle(.red)
          }
        }

        Spacer(minLength: 8)

        if let download {
          HStack(spacing: 8) {
            ProgressView(value: download.fraction)
              .frame(width: 80)
            Text(verbatim: "\(Int((download.fraction * 100).rounded()))%")
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
            Button(L10n.AnnotateAI.hubCancelButton, action: onCancel)
              .controlSize(.small)
          }
        } else if model.isInstalled {
          HStack(spacing: 6) {
            if model.engine != .aligner && !isActiveRecognizer {
              Button(L10n.AnnotateAI.hubUseForCaptions, action: onSelect)
                .controlSize(.small)
            }
            Button(L10n.AnnotateAI.hubRemoveButton, action: onRemove)
              .controlSize(.small)
          }
        } else {
          Button(L10n.AnnotateAI.hubDownloadButton, action: onDownload)
            .controlSize(.small)
        }
      }
    }
    .padding(.vertical, 2)
  }
}

private struct CloudASRProviderRow: View {
  let preset: CloudASRProviderPreset
  @ObservedObject var store: CloudASRConfigurationStore
  let isActive: Bool
  let onSelect: () -> Void

  @State private var isExpanded = false
  @State private var baseURL = ""
  @State private var selectedModel = ""
  @State private var apiKey = ""
  @State private var isTesting = false
  @State private var testFeedback: (text: String, isError: Bool)?

  var body: some View {
    let config = store.effectiveConfig(for: preset)
    let ready = store.isReady(preset)

    DisclosureGroup(isExpanded: $isExpanded) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Text(verbatim: "Model")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 64, alignment: .leading)
          Picker("", selection: $selectedModel) {
            ForEach(preset.models, id: \.self) { m in
              Text(verbatim: m).tag(m)
            }
            if !selectedModel.isEmpty && !preset.models.contains(selectedModel) {
              Text(verbatim: selectedModel).tag(selectedModel)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          TextField("Model ID", text: $selectedModel)
            .textFieldStyle(.roundedBorder)
        }

        HStack(spacing: 8) {
          Text(verbatim: "Base URL")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 64, alignment: .leading)
          TextField(preset.defaultBaseURL, text: $baseURL)
            .textFieldStyle(.roundedBorder)
        }

        if preset.requiresKey {
          HStack(spacing: 8) {
            Text(verbatim: "API Key")
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(width: 64, alignment: .leading)
            SecureField(L10n.AnnotateAI.hubAPIKeyPlaceholder, text: $apiKey)
              .textFieldStyle(.roundedBorder)
            if let keyURL = preset.apiKeyURL, let url = URL(string: keyURL) {
              Link("Get Key", destination: url)
                .font(.caption)
            }
          }
        }

        HStack(spacing: 8) {
          if let testFeedback {
            Text(verbatim: testFeedback.text)
              .font(.caption)
              .foregroundStyle(testFeedback.isError ? Color.red : Color.green)
          }
          Spacer()
          Button(isTesting ? L10n.AnnotateAI.settingsTesting : L10n.AnnotateAI.settingsTest) {
            saveConfig()
            runTest()
          }
          .controlSize(.small)
          .disabled(isTesting)

          Button(L10n.AnnotateAI.hubSaveKeyButton) {
            saveConfig()
          }
          .controlSize(.small)

          if ready && !isActive {
            Button(L10n.AnnotateAI.hubUseForCaptions, action: onSelect)
              .controlSize(.small)
          }
        }
      }
      .padding(.top, 6)
      .onAppear {
        baseURL = config.baseURL
        selectedModel = config.model
        apiKey = store.readAPIKey(for: preset.id)
      }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: preset.requiresKey ? "cloud" : "server.rack")
          .foregroundStyle(.secondary)
          .frame(width: 20)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(verbatim: preset.name)
              .fontWeight(.medium)
            if isActive {
              Text(L10n.AnnotateAI.hubActiveBadge)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
            }
          }
          Text(verbatim: preset.note)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        AISettingsStatusDot(isOn: ready)
      }
      .contentShape(Rectangle())
      .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() } }
    }
  }

  private func saveConfig() {
    try? store.update(providerID: preset.id, baseURL: baseURL, model: selectedModel, apiKey: apiKey)
  }

  private func runTest() {
    isTesting = true
    testFeedback = nil
    let endpoint = CloudASRResolvedEndpoint(
      preset: preset,
      baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? preset.defaultBaseURL : baseURL,
      model: selectedModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? preset.defaultModel : selectedModel,
      apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    )
    Task {
      do {
        let ms = try await CloudASREngine.testConnection(endpoint: endpoint)
        testFeedback = ("OK · \(ms) ms", false)
      } catch {
        testFeedback = (error.localizedDescription, true)
      }
      isTesting = false
    }
  }
}
