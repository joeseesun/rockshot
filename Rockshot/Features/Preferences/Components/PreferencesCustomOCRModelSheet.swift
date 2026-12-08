//
//  PreferencesCustomOCRModelSheet.swift
//  Rockshot
//
/**
 * [INPUT]: depends on SwiftUI, CustomOCRModelStore, CustomOCRModel, EndpointProtocolKind, AIProviderPresetCatalog, AIProviderOAuthFlow, AIProviderOAuthService, AIProviderOAuthController, AIOAuthAccountSignInCard, AIOAuthRelayAuthorizeButton, RemoteOCRProvider, OCRKeychainStore, and L10n
 * [OUTPUT]: provides PreferencesCustomOCRModelSheet (add/edit sheet for custom OpenAI-compatible, OpenAI Responses OAuth, & Anthropic Messages endpoints with 1-click SubCast/Capwise preset fill, browser OAuth sign-in, and live model discovery)
 * [POS]: endpoint configuration modal inside Features/Preferences/Components; shared by Capture › OCR, Settings › AI Models, and Settings › Translate
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import SwiftUI

struct PreferencesCustomOCRModelSheet: View {
  let store: CustomOCRModelStore
  let editing: CustomOCRModel?
  let onDismiss: () -> Void

  @StateObject private var oauthController = AIProviderOAuthController()
  @State private var name: String
  @State private var protocolKind: EndpointProtocolKind
  @State private var baseURL: String
  @State private var modelIdentifier: String
  @State private var apiKey = ""
  @State private var storedExistingKey: String?
  @State private var explicitOAuthFlow: AIProviderOAuthFlow?
  @State private var prompt: String
  @State private var recommendedModels: [String] = []
  @State private var fetchedModels: [String] = []
  @State private var isFetchingModels = false
  @State private var isTesting = false
  @State private var testSucceeded: Bool?
  @State private var testMessage: String?
  @State private var saveError: String?

  init(store: CustomOCRModelStore, editing: CustomOCRModel?, onDismiss: @escaping () -> Void) {
    self.store = store
    self.editing = editing
    self.onDismiss = onDismiss
    _name = State(initialValue: editing?.name ?? "")
    _protocolKind = State(initialValue: editing?.effectiveProtocolKind ?? .openAICompatible)
    _baseURL = State(initialValue: editing?.baseURL ?? "")
    _modelIdentifier = State(initialValue: editing?.modelIdentifier ?? "")
    _prompt = State(initialValue: editing?.prompt ?? "")
  }

  var body: some View {
    VStack(spacing: 16) {
      VStack(spacing: 6) {
        Image(systemName: "server.rack")
          .font(.system(size: 26))
          .foregroundColor(.accentColor)
        Text(editing == nil
          ? L10n.PreferencesCapture.ocrModelSheetAddTitle
          : L10n.PreferencesCapture.ocrModelSheetEditTitle)
          .font(.headline)
        Text(L10n.PreferencesCapture.ocrModelSheetDescription)
          .font(.system(size: 12))
          .foregroundColor(.secondary)
          .multilineTextAlignment(.center)
      }

      presetQuickFillMenu

      VStack(alignment: .leading, spacing: 11) {
        HStack(spacing: 10) {
          field(L10n.PreferencesCapture.ocrModelSheetName) {
            TextField("", text: $name)
          }

          field(L10n.Translate.presetFieldProtocol) {
            Picker("", selection: $protocolKind) {
              Text(L10n.Translate.presetProtocolOpenAI).tag(EndpointProtocolKind.openAICompatible)
              Text(L10n.Translate.presetProtocolAnthropic).tag(EndpointProtocolKind.anthropicMessages)
            }
            .labelsHidden()
            .pickerStyle(.menu)
          }
          .frame(width: 190)
        }

        field(L10n.PreferencesCapture.ocrModelSheetBaseURL) {
          TextField("", text: $baseURL, prompt: Text(verbatim: "https://api.example.com/v1"))
        }

        field(L10n.PreferencesCapture.ocrModelSheetModelIdentifier) {
          HStack(spacing: 6) {
            TextField("", text: $modelIdentifier, prompt: Text(verbatim: "gpt-4.1-mini"))

            if !availableModelChoices.isEmpty {
              Menu {
                ForEach(availableModelChoices, id: \.self) { item in
                  Button(item) { modelIdentifier = item }
                }
              } label: {
                Image(systemName: "chevron.up.chevron.down")
                  .font(.system(size: 10, weight: .semibold))
              }
              .fixedSize()
            }

            Button(isFetchingModels ? "…" : L10n.AnnotateAI.hubFetchModelsButton) {
              fetchModels()
            }
            .controlSize(.small)
            .disabled(isFetchingModels || !Self.isValidBaseURL(baseURL))
          }
        }

        if let flow = resolvedOAuthFlow, flow.isAccountSignIn {
          field(L10n.Translate.oauthFieldAccountLabel) {
            AIOAuthAccountSignInCard(
              storedKey: effectiveCredentialKey,
              controller: oauthController,
              onTriggerSignIn: { startBrowserOAuth(flow) }
            )
          }
        } else {
          field(L10n.PreferencesCapture.ocrModelSheetAPIKey) {
            HStack(spacing: 8) {
              SecureField("", text: $apiKey)
              if let flow = resolvedOAuthFlow {
                AIOAuthRelayAuthorizeButton(
                  controller: oauthController,
                  onTriggerAuthorize: { startBrowserOAuth(flow) }
                )
              }
            }
            if editing?.hasAPIKey == true {
              Text(L10n.PreferencesCapture.ocrModelSheetAPIKeyKeepHint)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
          }
        }

        field(L10n.PreferencesCapture.ocrModelSheetPrompt) {
          HStack(spacing: 6) {
            Button(L10n.string("ocr.prompt-preset.latex", defaultValue: "LaTeX Formula", comment: "Preset prompt pill for extracting LaTeX math formulas")) {
              prompt = "Extract all mathematical formulas and equations from the image as clean LaTeX. Output only raw LaTeX (use $$...$$ for display math and $...$ for inline math) with no extra explanation."
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button(L10n.string("ocr.prompt-preset.markdown-table", defaultValue: "Markdown Table", comment: "Preset prompt pill for extracting complex tables as Markdown")) {
              prompt = "Extract the table in the image as a clean GitHub Flavored Markdown table, preserving headers, alignment, and merged cell text. Output only the Markdown table."
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
          }
          TextEditor(text: $prompt)
            .font(.system(size: 12))
            .frame(height: 54)
            .overlay(
              Radius.controlRect(forHeight: 54)
                .stroke(Color(NSColor.separatorColor), lineWidth: 1)
            )
        }

        if let testMessage {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: testSucceeded == true ? "checkmark.circle.fill" : "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundColor(testSucceeded == true ? .green : .red)
            Text(testMessage)
              .font(.system(size: 11))
              .foregroundColor(testSucceeded == true ? .green : .red)
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        if let saveError {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundColor(.red)
            Text(saveError)
              .font(.system(size: 11))
              .foregroundColor(.red)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }

      HStack(spacing: 12) {
        Button(action: testConnection) {
          if isTesting {
            ProgressView()
              .controlSize(.small)
          } else {
            Text(L10n.PreferencesCapture.ocrModelTestConnection)
          }
        }
        .disabled(!isInputValid || isTesting)

        Spacer()

        Button(L10n.Common.cancel) {
          oauthController.cancel()
          onDismiss()
        }
        .keyboardShortcut(.escape, modifiers: [])

        Button(L10n.Common.save) {
          oauthController.cancel()
          save()
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: [])
        .disabled(!isInputValid)
      }
    }
    .padding(22)
    .frame(width: 460)
    .onAppear {
      if storedExistingKey == nil, let editing {
        storedExistingKey = OCRKeychainStore().readKey(for: editing.id)
      }
    }
    .onDisappear {
      oauthController.cancel()
    }
  }

  private var presetQuickFillMenu: some View {
    Menu {
      ForEach(AIProviderPresetGroup.sidebarOrder) { group in
        Section(group.localizedTitle) {
          ForEach(AIProviderPresetCatalog.presets.filter { $0.group == group }) { preset in
            Button(preset.name) {
              applyPreset(preset)
            }
          }
        }
      }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "cpu")
          .font(.system(size: 11, weight: .semibold))
        Text(L10n.Translate.presetQuickFillMenuTitle)
          .font(.system(size: 12, weight: .medium))
        Spacer()
      }
      .frame(maxWidth: .infinity)
    }
    .controlSize(.small)
  }

  private var availableModelChoices: [String] {
    var seen = Set<String>()
    return (fetchedModels + recommendedModels).filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  private var effectiveCredentialKey: String? {
    let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    return typed.isEmpty ? storedExistingKey : typed
  }

  private var resolvedOAuthFlow: AIProviderOAuthFlow? {
    if let explicitOAuthFlow {
      return explicitOAuthFlow
    }
    return AIProviderOAuthFlow.inferred(
      fromBaseURL: baseURL,
      name: name,
      apiKey: effectiveCredentialKey
    )
  }

  private func applyPreset(_ preset: AIProviderPreset) {
    oauthController.cancel()
    explicitOAuthFlow = preset.oauthFlow
    if preset.oauthFlow?.isAccountSignIn == true,
       AIProviderOAuthService.decodeCredentials(effectiveCredentialKey) == nil {
      apiKey = ""
    }
    name = preset.name
    baseURL = preset.baseURL
    protocolKind = preset.protocolKind
    recommendedModels = preset.recommendedModels
    if !preset.defaultModel.isEmpty {
      modelIdentifier = preset.defaultModel
    }
    fetchedModels = []
    testSucceeded = nil
    testMessage = nil
    if preset.group == .local {
      fetchModels()
    }
  }

  private func startBrowserOAuth(_ flow: AIProviderOAuthFlow) {
    testSucceeded = nil
    testMessage = nil
    oauthController.authorize(
      flow: flow,
      onSignedIn: { acquiredKey in
        apiKey = acquiredKey
        testSucceeded = true
        if let creds = AIProviderOAuthService.decodeCredentials(acquiredKey) {
          testMessage = L10n.Translate.oauthAccountSignedInSuccess(creds.displayLabel)
        } else {
          testMessage = L10n.Translate.oauthKeyAcquiredSuccess
        }
        fetchModels()
      },
      onError: { errorText in
        testSucceeded = false
        testMessage = errorText
      }
    )
  }

  private func fetchModels() {
    guard Self.isValidBaseURL(baseURL), !isFetchingModels else { return }
    isFetchingModels = true
    testSucceeded = nil
    testMessage = nil
    let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let storedKey = editing.flatMap { OCRKeychainStore().readKey(for: $0.id) }
    let resolvedKey = typedKey.isEmpty ? storedKey : typedKey
    let url = baseURL
    let proto = protocolKind

    Task {
      do {
        let list = try await AIProviderPresetCatalog.discoverModels(
          baseURL: url,
          apiKey: resolvedKey,
          protocolKind: proto
        )
        fetchedModels = list
        if let first = list.first,
           modelIdentifier.isEmpty || modelIdentifier == "local-model" || modelIdentifier == "default" {
          modelIdentifier = first
        }
        testSucceeded = true
        testMessage = L10n.Translate.presetLoadedModelsCount(list.count)
      } catch {
        testSucceeded = false
        testMessage = error.localizedDescription
      }
      isFetchingModels = false
    }
  }

  private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(label)
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(.secondary)
      content()
        .textFieldStyle(.roundedBorder)
    }
  }

  private var isInputValid: Bool {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          Self.isValidBaseURL(baseURL) else {
      return false
    }
    if let flow = resolvedOAuthFlow, flow.isAccountSignIn {
      return AIProviderOAuthService.decodeCredentials(effectiveCredentialKey) != nil
    }
    return true
  }

  static func isValidBaseURL(_ string: String) -> Bool {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          url.host != nil
    else { return false }
    return true
  }

  private var draftModel: CustomOCRModel {
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    return CustomOCRModel(
      id: editing?.id ?? UUID(),
      name: name.trimmingCharacters(in: .whitespacesAndNewlines),
      baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
      modelIdentifier: modelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines),
      prompt: trimmedPrompt.isEmpty ? nil : trimmedPrompt,
      protocolKind: protocolKind == .openAICompatible ? nil : protocolKind,
      hasAPIKey: editing?.hasAPIKey ?? false,
      createdAt: editing?.createdAt ?? Date()
    )
  }

  private func testConnection() {
    guard isInputValid, !isTesting else { return }
    isTesting = true
    testSucceeded = nil
    testMessage = nil

    let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    let storedKey = editing.flatMap { OCRKeychainStore().readKey(for: $0.id) }
    let resolvedKey = typedKey.isEmpty ? storedKey : typedKey
    let keychain = EphemeralOCRKeychainStore(key: resolvedKey)
    let model = draftModel
    let isAccountOAuth = resolvedOAuthFlow?.isAccountSignIn == true
      || AIProviderOAuthService.isEncodedCredentials(resolvedKey)

    Task {
      if isAccountOAuth {
        // Codex / ChatGPT 账号登录端点同时用于翻译、AI 助手与 OCR；
        // 使用轻量纯文本探针（与预设弹窗一致）避免纯文本模型或空白 OCR 探针图产生误报。
        let started = CFAbsoluteTimeGetCurrent()
        do {
          let client = OpenAICompatibleChatClient(model: model, keychainStore: keychain, timeout: 30)
          _ = try await client.complete(messages: [
            ChatCompletionMessage(role: "system", text: "You are a helpful assistant."),
            ChatCompletionMessage(role: "user", text: "Reply with OK"),
          ])
          let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - started) * 1000))
          isTesting = false
          testSucceeded = true
          testMessage = L10n.PreferencesCapture.ocrModelTestSuccessLatency(elapsedMs)
        } catch {
          isTesting = false
          testSucceeded = false
          testMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        return
      }

      let provider = RemoteOCRProvider(model: model, keychainStore: keychain)
      let result = await provider.testConnection()
      isTesting = false
      switch result {
      case .success(let latency):
        testSucceeded = true
        testMessage = L10n.PreferencesCapture.ocrModelTestSuccessLatency(Int(latency * 1000))
      case .failure(let error):
        testSucceeded = false
        testMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      }
    }
  }

  private func save() {
    guard isInputValid else { return }
    saveError = nil
    let model = draftModel
    let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

    var didAdd = false
    do {
      if editing == nil {
        store.add(model)
        didAdd = true
      } else {
        store.update(model)
      }
      if !typedKey.isEmpty {
        try store.setAPIKey(typedKey, for: model.id)
      }
      onDismiss()
    } catch {
      if didAdd {
        store.remove(id: model.id)
      }
      saveError = error.localizedDescription
    }
  }
}

private struct EphemeralOCRKeychainStore: OCRKeychainStoring {
  let key: String?

  func readKey(for modelID: UUID) -> String? { key }
  func saveKey(_ key: String, for modelID: UUID) throws {}
  func deleteKey(for modelID: UUID) {}
}

#Preview {
  PreferencesCustomOCRModelSheet(store: .shared, editing: nil) {}
}
