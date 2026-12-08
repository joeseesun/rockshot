//
//  PreferencesAIAgentCLIRow.swift
//  Rockshot
//
/**
 * [INPUT]: depends on AppKit, SwiftUI, AnnotateAgentCLIKind, AnnotateAgentCLIModelCatalogStore, AnnotateAgentCLIEffort, AnnotateAgentProviderIcon, AISettingsStatusDot, and L10n
 * [OUTPUT]: provides AISettingsCLIRow (expandable terminal Agent CLI row with model catalog, reasoning effort, and executable path override)
 * [POS]: modular Agent CLI configuration row extracted from PreferencesAISettingsView in Features/Preferences/Components to keep settings files under 800 lines
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import SwiftUI

struct AISettingsCLIRow: View {
  let kind: AnnotateAgentCLIKind
  let path: String?
  let version: String?
  let hasScanned: Bool
  let onChange: () -> Void

  @ObservedObject private var catalog = AnnotateAgentCLIModelCatalogStore.shared
  @State private var isExpanded = false
  @State private var model: String
  @State private var effort: String
  @State private var customPath: String
  @State private var isCustomModel = false

  init(kind: AnnotateAgentCLIKind, path: String?, version: String?, hasScanned: Bool, onChange: @escaping () -> Void) {
    self.kind = kind
    self.path = path
    self.version = version
    self.hasScanned = hasScanned
    self.onChange = onChange
    _model = State(initialValue: UserDefaults.standard.string(forKey: kind.modelDefaultsKey) ?? "")
    _effort = State(initialValue: UserDefaults.standard.string(forKey: kind.effortDefaultsKey) ?? "")
    _customPath = State(initialValue: UserDefaults.standard.string(forKey: kind.pathDefaultsKey) ?? "")
  }

  private static let customTag = "\u{0}custom"

  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      Picker(selection: modelSelection) {
        Text(L10n.AnnotateAI.settingsCLIModelDefault).tag("")
        if let current = unlistedModel {
          Text(verbatim: current).tag(current)
        }
        if catalog.loading.contains(kind) && options.isEmpty {
          Divider()
          Text(L10n.AnnotateAI.settingsCLIModelLoading).tag("\u{0}loading").disabled(true)
        } else if !options.isEmpty {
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
      } label: {
        AISettingsCLIRowLabel(
          title: L10n.AnnotateAI.settingsCLIModelTitle,
          description: L10n.AnnotateAI.settingsCLIModelPickerDescription,
          isLoading: catalog.loading.contains(kind)
        )
      }
      .pickerStyle(.menu)
      .padding(.top, 8)

      if showsCustomField {
        TextField(text: $model, prompt: Text(L10n.AnnotateAI.settingsCLIModelCustomPlaceholder)) {
          Text(L10n.AnnotateAI.settingsCLIModelCustom)
        }
        .onSubmit(saveModel)
        .onChange(of: model) { _ in saveModel() }
      }

      Picker(selection: effortBinding) {
        Text(L10n.AnnotateAI.settingsCLIModelDefault).tag("")
        Divider()
        ForEach(effortChoices, id: \.self) { level in
          Text(L10n.AnnotateAI.settingsCLIEffortLevel(level)).tag(level)
        }
      } label: {
        AISettingsCLIRowLabel(
          title: L10n.AnnotateAI.settingsCLIEffortTitle,
          description: effortAvailable ? L10n.AnnotateAI.settingsCLIEffortDescription : L10n.AnnotateAI.settingsCLIEffortNeedsModel
        )
      }
      .pickerStyle(.menu)
      .disabled(!effortAvailable)
      .padding(.vertical, 6)

      LabeledContent {
        HStack(spacing: 6) {
          Text(verbatim: locationText)
            .foregroundStyle(isCustomPathInvalid ? Color.red : Color.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .tip(customPath.isEmpty ? (path ?? "") : customPath)
          if !customPath.isEmpty {
            Button {
              customPath = ""
              savePath()
            } label: {
              Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .tip(L10n.AnnotateAI.settingsCLIPathPlaceholder)
          }
          Button(L10n.AnnotateAI.settingsChoose, action: choosePath)
        }
      } label: {
        AISettingsCLIRowLabel(
          title: L10n.AnnotateAI.settingsCLIPathTitle,
          description: isCustomPathInvalid ? L10n.AnnotateAI.settingsCLIPathInvalid : L10n.AnnotateAI.settingsCLILocationDescription
        )
      }
    } label: {
      HStack(spacing: 10) {
        AnnotateAgentProviderIcon(symbolName: "terminal", logoImageName: kind.logoImageName, size: 16)
          .foregroundColor(.primary)
          .frame(width: 20)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: kind.displayName)
            .fontWeight(.medium)
          Text(verbatim: subtitle)
            .font(.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer(minLength: 8)
        if !isExpanded, let summary = selectionSummary {
          Text(verbatim: summary)
            .font(.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.12)))
        }
        if hasScanned {
          AISettingsStatusDot(isOn: path != nil)
        }
      }
      .tip(path ?? "")
      .contentShape(Rectangle())
      .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() } }
    }
    .onChange(of: isExpanded) { expanded in
      if expanded { catalog.refresh(kind, executable: path) }
    }
    .onChange(of: path) { newPath in
      catalog.refresh(kind, executable: newPath, force: true)
    }
    .onDisappear(perform: savePath)
    .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
      let storedModel = UserDefaults.standard.string(forKey: kind.modelDefaultsKey) ?? ""
      if storedModel != model.trimmingCharacters(in: .whitespacesAndNewlines) { model = storedModel }
      let storedEffort = UserDefaults.standard.string(forKey: kind.effortDefaultsKey) ?? ""
      if storedEffort != effort { effort = storedEffort }
      let storedPath = UserDefaults.standard.string(forKey: kind.pathDefaultsKey) ?? ""
      if storedPath != customPath, !isEditingPath { customPath = storedPath }
    }
  }

  private var options: [AnnotateAgentCLIModelOption] { catalog.models[kind] ?? [] }
  private var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var selectedOption: AnnotateAgentCLIModelOption? {
    let base = trimmedModel.split(separator: "#", maxSplits: 1).first.map(String.init) ?? trimmedModel
    return options.first { $0.id == trimmedModel || $0.id == base }
  }

  private var showsCustomField: Bool {
    if isCustomModel { return true }
    guard !trimmedModel.isEmpty, catalog.models[kind] != nil else { return false }
    return selectedOption == nil
  }

  private var unlistedModel: String? {
    guard !trimmedModel.isEmpty, !showsCustomField, selectedOption == nil else { return nil }
    return trimmedModel
  }

  private var modelSelection: Binding<String> {
    Binding(
      get: {
        if showsCustomField { return Self.customTag }
        if trimmedModel.isEmpty { return "" }
        return selectedOption?.id ?? trimmedModel
      },
      set: { tag in
        if tag == Self.customTag {
          isCustomModel = true
        } else if tag != trimmedModel {
          selectModel(tag)
        }
      }
    )
  }

  private var locationText: String {
    let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty { return (trimmed as NSString).abbreviatingWithTildeInPath }
    return L10n.AnnotateAI.settingsCLIPathPlaceholder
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

  private func selectModel(_ id: String) {
    isCustomModel = false
    model = id
    saveModel()
    if !effort.isEmpty, !effortChoices.contains(effort) { effortBinding.wrappedValue = "" }
  }

  private var selectionSummary: String? {
    var parts: [String] = []
    if !trimmedModel.isEmpty { parts.append(selectedOption?.name ?? trimmedModel) }
    if !effort.isEmpty, effortAvailable { parts.append(L10n.AnnotateAI.settingsCLIEffortLevel(effort)) }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private var effortChoices: [String] {
    let levels = selectedOption?.efforts ?? AnnotateAgentCLIEffort.levels(for: kind)
    return AnnotateAgentCLIEffort.sorted(effort.isEmpty ? levels : levels + [effort])
  }

  private var effortAvailable: Bool {
    kind != .openCode || (!trimmedModel.isEmpty && !trimmedModel.contains("#"))
  }

  private var effortBinding: Binding<String> {
    Binding(
      get: { effort },
      set: { value in
        effort = value
        if value.isEmpty {
          UserDefaults.standard.removeObject(forKey: kind.effortDefaultsKey)
        } else {
          UserDefaults.standard.set(value, forKey: kind.effortDefaultsKey)
        }
      }
    )
  }

  private var subtitle: String {
    guard hasScanned else { return "…" }
    guard let path else { return L10n.AnnotateAI.settingsCLINotFound }
    let shortPath = (path as NSString).abbreviatingWithTildeInPath
    return [version, shortPath].compactMap { $0 }.joined(separator: " · ")
  }

  private var isEditingPath: Bool {
    customPath.trimmingCharacters(in: .whitespacesAndNewlines)
      != (UserDefaults.standard.string(forKey: kind.pathDefaultsKey) ?? "")
  }

  private var isCustomPathInvalid: Bool {
    let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    return !FileManager.default.isExecutableFile(atPath: (trimmed as NSString).expandingTildeInPath)
  }

  private func saveModel() {
    let trimmed = trimmedModel
    if trimmed.isEmpty {
      UserDefaults.standard.removeObject(forKey: kind.modelDefaultsKey)
    } else {
      UserDefaults.standard.set(trimmed, forKey: kind.modelDefaultsKey)
    }
  }

  private func savePath() {
    let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let stored = UserDefaults.standard.string(forKey: kind.pathDefaultsKey) ?? ""
    guard trimmed != stored else { return }
    if trimmed.isEmpty {
      UserDefaults.standard.removeObject(forKey: kind.pathDefaultsKey)
    } else {
      UserDefaults.standard.set(trimmed, forKey: kind.pathDefaultsKey)
    }
    onChange()
  }

  private func choosePath() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.treatsFilePackagesAsDirectories = true
    panel.showsHiddenFiles = true
    if let path {
      panel.directoryURL = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent)
    }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    customPath = url.path
    savePath()
  }
}

private struct AISettingsCLIRowLabel: View {
  let title: String
  let description: String
  var isLoading = false

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Text(title)
        if isLoading {
          ProgressView().controlSize(.mini)
        }
      }
      Text(description)
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
