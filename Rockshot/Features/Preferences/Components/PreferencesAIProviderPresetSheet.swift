//
//  PreferencesAIProviderPresetSheet.swift
//  Rockshot
//
/**
 * [INPUT]: depends on SwiftUI, AIProviderPresetCatalog, AIProviderOAuthFlow, AIProviderOAuthService, AIProviderOAuthController, AIOAuthAccountSignInCard, AIOAuthRelayAuthorizeButton, CustomOCRModelStore, CustomOCRModel, EndpointProtocolKind, OpenAICompatibleChatClient, OCRKeychainStoring, and L10n
 * [OUTPUT]: provides AIProviderPresetSheetRequest and AIProviderPresetSheet (progressive-disclosure provider onboarding modal with live-first Popular presets, auto-selection of live local servers, 1-click browser OAuth/PKCE sign-in, single model picker, and collapsed advanced URL/protocol fields)
 * [POS]: shared provider onboarding sheet inside Features/Preferences/Components; presented from both Settings › AI Models and Settings › Snip Translate
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import SwiftUI

struct AIProviderPresetSheetRequest: Identifiable, Equatable {
  let id = UUID()
  let initialPresetID: String?
}

struct AIProviderPresetSheet: View {
  let initialPresetID: String?
  let onEndpointAdded: ((CustomOCRModel, Bool) -> Void)?

  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var endpointStore = CustomOCRModelStore.shared
  @StateObject private var oauthController = AIProviderOAuthController()

  @State private var searchQuery: String = ""
  @State private var selectedPreset: AIProviderPreset
  @State private var displayName: String
  @State private var protocolKind: EndpointProtocolKind
  @State private var baseURL: String
  @State private var modelID: String
  @State private var apiKey: String = ""
  @State private var fetchedModels: [String] = []
  @State private var localServerStatuses: [String: LocalServerProbeStatus] = [:]
  @State private var isManualModelInput: Bool
  @State private var hasUserEditedDraft = false
  @State private var showAdvancedFields = false
  @State private var setAsDefaultModel = true
  @State private var isFetchingModels = false
  @State private var isTestingConnection = false
  @State private var statusMessage: String?
  @State private var statusIsError = false

  private static let manualModelTag = "__manual_model_input__"

  init(
    initialPresetID: String? = nil,
    onEndpointAdded: ((CustomOCRModel, Bool) -> Void)? = nil
  ) {
    self.initialPresetID = initialPresetID
    self.onEndpointAdded = onEndpointAdded
    let initial = AIProviderPresetCatalog.preset(id: initialPresetID)
      ?? AIProviderPresetCatalog.popularPresets().first
      ?? AIProviderPresetCatalog.presets[0]
    _selectedPreset = State(initialValue: initial)
    _displayName = State(initialValue: initial.name)
    _protocolKind = State(initialValue: initial.protocolKind)
    _baseURL = State(initialValue: initial.baseURL)
    _modelID = State(initialValue: initial.defaultModel)
    _isManualModelInput = State(initialValue: initial.recommendedModels.isEmpty)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 8) {
        Image(systemName: "cpu")
          .foregroundStyle(Color.accentColor)
        Text(L10n.AnnotateAI.hubPresetsButton)
          .font(.headline)
        Spacer()
      }

      HStack(alignment: .top, spacing: 16) {
        sidebarColumn
        detailColumn
      }
    }
    .padding(18)
    .frame(width: 690, height: 470)
    .task {
      let statuses = await AIProviderPresetCatalog.probeLocalServers()
      localServerStatuses = statuses
      if initialPresetID == nil,
         !hasUserEditedDraft,
         !oauthController.isAuthorizing,
         let live = AIProviderPresetCatalog.preferredLiveLocalPreset(in: statuses) {
        selectPreset(live.preset, isUserInitiated: false)
        return
      }
      if selectedPreset.group == .local,
         let probe = statuses[selectedPreset.id],
         probe.isRunning,
         !probe.models.isEmpty {
        fetchedModels = probe.models
        isManualModelInput = false
        if modelID.isEmpty || modelID == "local-model" || modelID == "default" {
          modelID = probe.models[0]
        }
      }
    }
    .onDisappear {
      oauthController.cancel()
    }
  }

  private var sidebarColumn: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
        TextField(L10n.Translate.presetSearchPlaceholder, text: $searchQuery)
          .textFieldStyle(.plain)
          .font(.system(size: 12))
        if !searchQuery.isEmpty {
          Button {
            searchQuery = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 11))
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))

      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let popular = AIProviderPresetCatalog.popularPresets(localStatuses: localServerStatuses)
            if !popular.isEmpty {
              sidebarGroupHeader(L10n.Translate.presetPopularSectionTitle)
              ForEach(popular) { preset in
                presetSidebarRow(preset)
                  .id("popular.\(preset.id)")
              }
            }
          }

          ForEach(AIProviderPresetGroup.sidebarOrder) { group in
            let items = filteredPresets(in: group)
            if !items.isEmpty {
              sidebarGroupHeader(group.localizedTitle)
              ForEach(items) { preset in
                presetSidebarRow(preset)
                  .id("group.\(preset.id)")
              }
            }
          }
        }
        .padding(4)
      }
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
    }
    .frame(width: 236)
  }

  private func sidebarGroupHeader(_ title: String) -> some View {
    Text(verbatim: title)
      .font(.system(size: 10.5, weight: .semibold))
      .foregroundStyle(.secondary)
      .padding(.top, 4)
      .padding(.horizontal, 4)
  }

  private func presetSidebarRow(_ preset: AIProviderPreset) -> some View {
    let isSelected = selectedPreset.id == preset.id
    let probe = localServerStatuses[preset.id]
    let isLiveLocal = preset.group == .local && probe?.isRunning == true

    return Button {
      selectPreset(preset, isUserInitiated: true)
    } label: {
      HStack(spacing: 6) {
        if preset.group == .local {
          Circle()
            .fill(isLiveLocal ? Color.green : Color.secondary.opacity(0.32))
            .frame(width: 7, height: 7)
        }
        Text(verbatim: preset.name)
          .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
          .lineLimit(1)
        Spacer(minLength: 4)
        if isLiveLocal {
          Text(verbatim: L10n.Translate.presetLocalRunningBadge(probe?.modelCount ?? 0))
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.green)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(Capsule(style: .continuous).fill(Color.green.opacity(0.14)))
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var detailColumn: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(verbatim: selectedPreset.note)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      if selectedPreset.group == .custom {
        endpointIdentityFields
      }

      apiKeyOrZeroConfigRow
      modelSelectionRow

      if selectedPreset.group != .custom {
        advancedEndpointDisclosure
      }

      if let statusMessage {
        HStack(alignment: .top, spacing: 6) {
          Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(statusIsError ? Color.red : Color.green)
          Text(verbatim: statusMessage)
            .font(.caption)
            .foregroundStyle(statusIsError ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      Spacer(minLength: 4)

      footerBar
    }
  }

  @ViewBuilder
  private var apiKeyOrZeroConfigRow: some View {
    if let flow = selectedPreset.oauthFlow, flow.isAccountSignIn {
      LabeledContent(L10n.Translate.oauthFieldAccountLabel) {
        AIOAuthAccountSignInCard(
          storedKey: apiKey,
          controller: oauthController,
          onTriggerSignIn: { startBrowserOAuth(flow) }
        )
      }
    } else if selectedPreset.requiresKey {
      LabeledContent(L10n.Translate.presetFieldAPIKey) {
        HStack(spacing: 8) {
          SecureField(L10n.AnnotateAI.hubAPIKeyPlaceholder, text: userEditedBinding($apiKey))
            .textFieldStyle(.roundedBorder)
          if let flow = selectedPreset.oauthFlow {
            AIOAuthRelayAuthorizeButton(
              controller: oauthController,
              onTriggerAuthorize: { startBrowserOAuth(flow) }
            )
          }
          if let urlStr = selectedPreset.apiKeyURL, let url = URL(string: urlStr) {
            Link(L10n.Translate.presetGetKeyLink, destination: url)
              .font(.caption)
          }
        }
      }
    } else {
      let probe = localServerStatuses[selectedPreset.id]
      let isLiveLocal = selectedPreset.group == .local && probe?.isRunning == true
      let loadedCount = max(fetchedModels.count, probe?.modelCount ?? 0)
      HStack(spacing: 8) {
        if isLiveLocal {
          Circle()
            .fill(Color.green)
            .frame(width: 8, height: 8)
          Text(verbatim: L10n.Translate.presetLocalLiveReadyBanner(loadedCount))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
        } else {
          Image(systemName: "checkmark.shield.fill")
            .font(.system(size: 12.5))
            .foregroundStyle(.green)
          Text(L10n.Translate.presetZeroKeyBadge)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Color.green.opacity(0.10))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .strokeBorder(Color.green.opacity(0.22), lineWidth: 1)
      )
    }
  }

  private var modelSelectionRow: some View {
    LabeledContent(L10n.Translate.presetSelectModelLabel) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          if !catalogModelChoices.isEmpty {
            Picker("", selection: modelPickerBinding) {
              ForEach(catalogModelChoices, id: \.self) { choice in
                Text(verbatim: choice).tag(choice)
              }
              Divider()
              Text(L10n.Translate.presetManualModelOption)
                .tag(Self.manualModelTag)
            }
            .labelsHidden()
            .pickerStyle(.menu)
          }

          Button(isFetchingModels ? "…" : L10n.Translate.presetFetchModelsButton) {
            fetchRemoteModels()
          }
          .controlSize(.small)
          .disabled(isFetchingModels || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        if isManualModelInput || catalogModelChoices.isEmpty {
          TextField(L10n.Translate.presetModelIDPlaceholder, text: userEditedBinding($modelID))
            .textFieldStyle(.roundedBorder)
        }
      }
    }
  }

  private var advancedEndpointDisclosure: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        withAnimation(.easeInOut(duration: 0.16)) {
          showAdvancedFields.toggle()
        }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(showAdvancedFields ? 90 : 0))
          Text(L10n.Translate.presetAdvancedEndpointDisclosure)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if showAdvancedFields {
        VStack(alignment: .leading, spacing: 8) {
          endpointIdentityFields
          if !selectedPreset.requiresKey {
            LabeledContent(L10n.Translate.presetFieldAPIKey) {
              SecureField(L10n.Translate.presetNoKeyRequiredHint, text: userEditedBinding($apiKey))
                .textFieldStyle(.roundedBorder)
            }
          }
        }
        .padding(10)
        .background(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.035))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
      }
    }
  }

  @ViewBuilder
  private var endpointIdentityFields: some View {
    LabeledContent(L10n.Translate.presetFieldName) {
      TextField("", text: userEditedBinding($displayName))
        .textFieldStyle(.roundedBorder)
    }

    LabeledContent(L10n.Translate.presetFieldProtocol) {
      Picker("", selection: userEditedBinding($protocolKind)) {
        Text(L10n.Translate.presetProtocolOpenAI).tag(EndpointProtocolKind.openAICompatible)
        Text(L10n.Translate.presetProtocolAnthropic).tag(EndpointProtocolKind.anthropicMessages)
      }
      .labelsHidden()
      .pickerStyle(.menu)
    }

    LabeledContent(L10n.Translate.presetFieldBaseURL) {
      TextField("", text: userEditedBinding($baseURL))
        .textFieldStyle(.roundedBorder)
    }
  }

  private var footerBar: some View {
    HStack(spacing: 10) {
      Button(L10n.Common.cancel) {
        oauthController.cancel()
        dismiss()
      }
        .keyboardShortcut(.escape, modifiers: [])

      Button(isTestingConnection ? L10n.Translate.presetTestingConnection : L10n.Translate.presetTestConnectionButton) {
        testConnection()
      }
      .disabled(!canSubmit || isTestingConnection)

      Spacer()

      Toggle(L10n.Translate.presetSetAsDefaultCheckbox, isOn: $setAsDefaultModel)
        .toggleStyle(.checkbox)
        .controlSize(.small)

      Button(L10n.Translate.presetSaveAndEnableButton) {
        oauthController.cancel()
        let added = saveEndpoint(applyEverywhere: setAsDefaultModel)
        onEndpointAdded?(added, setAsDefaultModel)
        dismiss()
      }
      .buttonStyle(.borderedProminent)
      .keyboardShortcut(.return, modifiers: [])
      .disabled(!canSubmit)
    }
  }

  private var canSubmit: Bool {
    guard !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return false
    }
    if let flow = selectedPreset.oauthFlow, flow.isAccountSignIn {
      guard let creds = AIProviderOAuthService.decodeCredentials(apiKey) else { return false }
      return (flow == .codexAccount && creds.kind == .codex)
        || (flow == .chatGPTAccount && creds.kind == .chatgpt)
    }
    return true
  }

  private var catalogModelChoices: [String] {
    var seen = Set<String>()
    var merged = fetchedModels + selectedPreset.recommendedModels
    if !isManualModelInput, !modelID.isEmpty {
      merged.append(modelID)
    }
    return merged.filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  private var modelPickerBinding: Binding<String> {
    Binding(
      get: {
        if isManualModelInput { return Self.manualModelTag }
        if catalogModelChoices.contains(modelID) { return modelID }
        return catalogModelChoices.first ?? Self.manualModelTag
      },
      set: { newValue in
        hasUserEditedDraft = true
        if newValue == Self.manualModelTag {
          isManualModelInput = true
        } else {
          isManualModelInput = false
          modelID = newValue
        }
      }
    )
  }

  private func filteredPresets(in group: AIProviderPresetGroup) -> [AIProviderPreset] {
    let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let groupPresets = AIProviderPresetCatalog.presets.filter { $0.group == group }
    guard !query.isEmpty else { return groupPresets }
    return groupPresets.filter { preset in
      preset.nameZh.lowercased().contains(query)
        || preset.nameEn.lowercased().contains(query)
        || preset.id.lowercased().contains(query)
        || preset.baseURL.lowercased().contains(query)
        || preset.recommendedModels.contains { $0.lowercased().contains(query) }
    }
  }

  private func userEditedBinding<T>(_ binding: Binding<T>) -> Binding<T> {
    Binding(
      get: { binding.wrappedValue },
      set: { newValue in
        hasUserEditedDraft = true
        binding.wrappedValue = newValue
      }
    )
  }

  private func selectPreset(_ preset: AIProviderPreset, isUserInitiated: Bool) {
    if isUserInitiated {
      hasUserEditedDraft = true
    }
    oauthController.cancel()
    if let existingCreds = AIProviderOAuthService.decodeCredentials(apiKey) {
      let matchesTargetAccount = (preset.oauthFlow == .codexAccount && existingCreds.kind == .codex)
        || (preset.oauthFlow == .chatGPTAccount && existingCreds.kind == .chatgpt)
      if !matchesTargetAccount {
        apiKey = ""
      }
    } else if preset.oauthFlow?.isAccountSignIn == true {
      apiKey = ""
    }
    selectedPreset = preset
    displayName = preset.name
    protocolKind = preset.protocolKind
    baseURL = preset.baseURL
    modelID = preset.defaultModel
    fetchedModels = []
    isManualModelInput = preset.recommendedModels.isEmpty
    statusMessage = nil
    statusIsError = false

    if preset.group == .local,
       let probe = localServerStatuses[preset.id],
       probe.isRunning {
      if !probe.models.isEmpty {
        fetchedModels = probe.models
        modelID = probe.models[0]
        isManualModelInput = false
      } else {
        fetchRemoteModels()
      }
    }
  }

  private func startBrowserOAuth(_ flow: AIProviderOAuthFlow) {
    hasUserEditedDraft = true
    statusMessage = nil
    statusIsError = false
    oauthController.authorize(
      flow: flow,
      onSignedIn: { acquiredKey in
        apiKey = acquiredKey
        statusIsError = false
        if let creds = AIProviderOAuthService.decodeCredentials(acquiredKey) {
          statusMessage = L10n.Translate.oauthAccountSignedInSuccess(creds.displayLabel)
        } else {
          statusMessage = L10n.Translate.oauthKeyAcquiredSuccess
        }
        fetchRemoteModels()
      },
      onError: { errorText in
        statusIsError = true
        statusMessage = errorText
      }
    )
  }

  private func fetchRemoteModels() {
    isFetchingModels = true
    statusMessage = nil
    statusIsError = false
    let url = baseURL
    let key = apiKey
    let proto = protocolKind
    Task {
      do {
        let list = try await AIProviderPresetCatalog.discoverModels(
          baseURL: url,
          apiKey: key,
          protocolKind: proto
        )
        fetchedModels = list
        if let first = list.first {
          if isManualModelInput && !modelID.isEmpty && list.contains(modelID) {
            isManualModelInput = false
          } else if modelID.isEmpty || modelID == "local-model" || modelID == "default" || !isManualModelInput {
            modelID = first
            isManualModelInput = false
          }
        }
        statusIsError = false
        statusMessage = L10n.Translate.presetLoadedModelsCount(list.count)
      } catch {
        statusIsError = true
        statusMessage = error.localizedDescription
      }
      isFetchingModels = false
    }
  }

  private func testConnection() {
    guard canSubmit, !isTestingConnection else { return }
    isTestingConnection = true
    statusMessage = nil
    statusIsError = false

    let draft = CustomOCRModel(
      name: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? selectedPreset.name : displayName,
      baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
      modelIdentifier: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
      protocolKind: protocolKind
    )
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let keychain = PresetProbeKeychainStore(key: trimmedKey.isEmpty ? nil : trimmedKey)
    let client = OpenAICompatibleChatClient(model: draft, keychainStore: keychain, timeout: 20)

    Task {
      let started = CFAbsoluteTimeGetCurrent()
      do {
        let reply = try await client.complete(messages: [
          ChatCompletionMessage(role: "user", text: "Reply with OK"),
        ])
        let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - started) * 1000))
        statusIsError = false
        statusMessage = L10n.Translate.presetTestSucceeded(ms: elapsedMs, preview: reply)
      } catch {
        statusIsError = true
        statusMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      }
      isTestingConnection = false
    }
  }

  private func saveEndpoint(applyEverywhere: Bool) -> CustomOCRModel {
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    let model = CustomOCRModel(
      name: trimmedName.isEmpty ? selectedPreset.name : trimmedName,
      baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
      modelIdentifier: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
      protocolKind: protocolKind == .openAICompatible ? nil : protocolKind,
      hasAPIKey: !trimmedKey.isEmpty
    )
    endpointStore.add(model)
    if !trimmedKey.isEmpty {
      try? endpointStore.setAPIKey(trimmedKey, for: model.id)
    }
    let stored = endpointStore.model(for: model.id) ?? model
    if applyEverywhere {
      AIProviderPresetCatalog.applyModelAcrossTasks(
        model: stored,
        preset: selectedPreset,
        rawAPIKey: trimmedKey
      )
    }
    return stored
  }
}

private struct PresetProbeKeychainStore: OCRKeychainStoring {
  let key: String?

  func readKey(for modelID: UUID) -> String? { key }
  func saveKey(_ key: String, for modelID: UUID) throws {}
  func deleteKey(for modelID: UUID) {}
}
