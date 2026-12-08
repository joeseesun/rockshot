//
//  PreferencesTranslateAgentCLIDetailCard.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Combine, SwiftUI, AnnotateAgentCLIKind, AnnotateAgentCLIModelCatalogStore, TranslationAgentCLISettings, RemoteTranslationProvider, TranslationLanguage, and L10n
 * [OUTPUT]: provides TranslateModelName and TranslateAgentCLIDetailCard (model override picker and sample test runner for Agent CLI translation tiles)
 * [POS]: expandable Agent CLI configuration card extracted from PreferencesTranslateSettingsView in Features/Preferences/Components to keep settings files modular and <800 lines
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Combine
import SwiftUI

enum TranslateModelName {
  /// Catalog name for a model id when the catalog has it ("opus" -> "Opus").
  @MainActor
  static func display(_ id: String, kind: AnnotateAgentCLIKind) -> String {
    let base = id.split(separator: "#", maxSplits: 1).first.map(String.init) ?? id
    let options = AnnotateAgentCLIModelCatalogStore.shared.models[kind] ?? []
    if let option = options.first(where: { $0.id == id || $0.id == base }) { return option.name }
    if kind == .claudeCode, let alias = ["opus": "Opus", "sonnet": "Sonnet", "haiku": "Haiku"][id] { return alias }
    return id
  }
}

struct TranslateAgentCLIDetailCard: View {
  let kind: AnnotateAgentCLIKind
  let executable: String?
  let version: String?
  let hasScanned: Bool
  let targetLanguage: String

  @ObservedObject private var catalog = AnnotateAgentCLIModelCatalogStore.shared
  @State private var override = ""
  @State private var isCustom = false
  @State private var aiModel: String?
  @State private var test: TestState = .idle
  @State private var testTask: Task<Void, Never>?

  private enum TestState: Equatable {
    case idle
    case running
    case done(text: String, seconds: Double)
    case failed(String)
  }

  private static let customTag = "\u{0}custom"
  private static let sample = "Rockshot makes screenshots and recordings feel effortless."
  private var shape: RoundedRectangle { Radius.rect(Radius.card) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      header

      if hasScanned, executable == nil {
        TranslateEngineNote(
          systemImage: "exclamationmark.triangle.fill",
          text: L10n.AnnotateAI.cliNotInstalled(kind.displayName),
          tint: .orange
        )
      }

      Divider().opacity(0.5)

      modelRow

      if showsCustomField {
        TextField(text: $override, prompt: Text(L10n.AnnotateAI.settingsCLIModelCustomPlaceholder)) {
          Text(L10n.AnnotateAI.settingsCLIModelCustom)
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit(save)
        .onChange(of: override) { _ in save() }
      }

      Divider().opacity(0.5)

      testRow
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .liquidGlassChrome(shape: shape, isVisible: true, isActive: false)
    .overlay { shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5) }
    .onAppear(perform: load)
    .onChange(of: executable) { newValue in
      if let newValue { catalog.refresh(kind, executable: newValue, force: true) }
    }
    .onDisappear { testTask?.cancel() }
    .onReceive(
      NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)
    ) { _ in
      aiModel = TranslationAgentCLISettings.aiModel(kind)
      let stored = TranslationAgentCLISettings.modelOverride(kind) ?? ""
      if stored != trimmedOverride { override = stored }
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Image(kind.logoImageName)
        .resizable()
        .interpolation(.high)
        .aspectRatio(contentMode: .fit)
        .frame(width: 18, height: 18)
        .frame(width: 32, height: 32)
        .background(Radius.rect(Radius.tile).fill(Color.primary.opacity(0.07)))

      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: kind.displayName)
            .font(.system(size: 13, weight: .semibold))
          if let version {
            Text(verbatim: version)
              .font(.system(size: 10, weight: .medium).monospacedDigit())
              .foregroundStyle(.secondary)
              .padding(.horizontal, 6)
              .frame(height: 16)
              .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.14)))
          }
          if !trimmedOverride.isEmpty {
            Text(L10n.Translate.settingsCLIModelOverridden)
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(Color.accentColor)
              .padding(.horizontal, 6)
              .frame(height: 16)
              .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
          }
        }
        Text(verbatim: executable.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? (hasScanned ? L10n.Translate.settingsCLINotInstalled : "…"))
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }

      Spacer(minLength: 8)

      Button(L10n.Translate.settingsOpenAISettings) {
        PreferencesNavigationState.shared.reveal(tab: .ai, pane: "models")
      }
      .buttonStyle(.liquidGlass())
      .controlSize(.small)
    }
  }

  private var modelRow: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(L10n.Translate.settingsCLIModelTitle)
          if catalog.loading.contains(kind) {
            ProgressView().controlSize(.mini)
          }
        }
        Text(L10n.Translate.settingsCLIModelDescription)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      Picker("", selection: modelSelection) {
        Text(followAILabel).tag("")
        if let unlisted = unlistedModel {
          Divider()
          Text(verbatim: unlisted).tag(unlisted)
        }
        if !options.isEmpty {
          ForEach(groupedOptions, id: \.0) { group, items in
            if group.isEmpty {
              Divider()
              ForEach(items) { Text(verbatim: $0.name).tag($0.id) }
            } else {
              Section(group) {
                ForEach(items) { Text(verbatim: $0.name).tag($0.id) }
              }
            }
          }
        }
        Divider()
        Text(L10n.AnnotateAI.settingsCLIModelCustom).tag(Self.customTag)
      }
      .labelsHidden()
      .pickerStyle(.menu)
      .frame(maxWidth: 240)
    }
  }

  private var followAILabel: String {
    let name = aiModel.map { TranslateModelName.display($0, kind: kind) } ?? L10n.AnnotateAI.settingsCLIModelDefault
    return L10n.Translate.settingsCLIModelFollowAI(name)
  }

  private var options: [AnnotateAgentCLIModelOption] { catalog.models[kind] ?? [] }
  private var trimmedOverride: String { override.trimmingCharacters(in: .whitespacesAndNewlines) }

  private var selectedOption: AnnotateAgentCLIModelOption? {
    options.first { $0.id == trimmedOverride }
  }

  private var showsCustomField: Bool {
    if isCustom { return true }
    guard !trimmedOverride.isEmpty, catalog.models[kind] != nil, !catalog.loading.contains(kind) else { return false }
    return selectedOption == nil
  }

  private var unlistedModel: String? {
    guard !trimmedOverride.isEmpty, !showsCustomField, selectedOption == nil else { return nil }
    return trimmedOverride
  }

  private var groupedOptions: [(String, [AnnotateAgentCLIModelOption])] {
    var order: [String] = []
    var groups: [String: [AnnotateAgentCLIModelOption]] = [:]
    for option in options {
      let group = option.group ?? ""
      if groups[group] == nil { order.append(group) }
      groups[group, default: []].append(option)
    }
    return order.map { ($0, groups[$0] ?? []) }
  }

  private var modelSelection: Binding<String> {
    Binding(
      get: {
        if showsCustomField { return Self.customTag }
        return trimmedOverride
      },
      set: { tag in
        if tag == Self.customTag {
          isCustom = true
          return
        }
        isCustom = false
        override = tag
        save()
      }
    )
  }

  private func load() {
    override = TranslationAgentCLISettings.modelOverride(kind) ?? ""
    aiModel = TranslationAgentCLISettings.aiModel(kind)
    isCustom = false
    if let executable { catalog.refresh(kind, executable: executable) }
  }

  private func save() {
    TranslationAgentCLISettings.setModelOverride(trimmedOverride, for: kind)
    if case .done = test { test = .idle }
  }

  private var testRow: some View {
    HStack(alignment: .center, spacing: 10) {
      Button {
        runTest()
      } label: {
        Label(L10n.Translate.settingsCLITest, systemImage: "play.fill")
      }
      .buttonStyle(.liquidGlass())
      .controlSize(.small)
      .disabled(test == .running || (hasScanned && executable == nil))

      Group {
        switch test {
        case .idle:
          EmptyView()
        case .running:
          HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(L10n.Translate.settingsCLITesting)
          }
          .foregroundStyle(.secondary)
        case .done(let text, let seconds):
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: text)
              .foregroundStyle(.primary)
              .textSelection(.enabled)
              .lineLimit(3)
            Label(
              L10n.Translate.settingsCLITestDone(String(format: "%.1f", seconds)),
              systemImage: "checkmark.circle.fill"
            )
            .font(.caption)
            .foregroundStyle(.green)
          }
        case .failed(let message):
          Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .lineLimit(3)
        }
      }
      .font(.callout)
      .fixedSize(horizontal: false, vertical: true)
      .transition(.opacity)

      Spacer(minLength: 0)
    }
    .animation(.easeOut(duration: 0.18), value: test)
  }

  private var sampleTarget: TranslationLanguage {
    if let stored = TranslationLanguage.language(for: targetLanguage.isEmpty ? nil : targetLanguage) {
      return stored
    }
    let resolved = TranslationLanguage.resolveEffectiveTarget(for: Self.sample)
    if !resolved.identifier.hasPrefix("en") {
      return resolved
    }
    return TranslationLanguage(identifier: "zh-Hans")
  }

  private func runTest() {
    testTask?.cancel()
    test = .running
    let kind = kind
    let target = sampleTarget
    testTask = Task {
      let start = Date()
      do {
        let text = try await RemoteTranslationProvider(engine: .agentCLI(kind)).translate(Self.sample, to: target)
        guard !Task.isCancelled else { return }
        test = .done(text: text, seconds: Date().timeIntervalSince(start))
      } catch is CancellationError {
        test = .idle
      } catch {
        guard !Task.isCancelled else { return }
        test = .failed(error.localizedDescription)
      }
    }
  }
}

struct TranslateEngineNote: View {
  let systemImage: String
  let text: String
  var tint: Color = .secondary

  var body: some View {
    Label {
      Text(text)
        .font(.callout)
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: systemImage)
        .foregroundStyle(tint)
    }
  }
}
