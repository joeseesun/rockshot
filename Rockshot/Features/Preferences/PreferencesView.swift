//
//  PreferencesView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 PreferencesNavigationState（分区、折叠、跳转）；依赖各 *SettingsView 作为设置块内容
 * [OUTPUT]: 对外提供 PreferencesView
 * [POS]: 设置窗口的根视图。左栏选分区，右侧复用同一个 ScrollView 竖排该分区的设置块（切页不重建滚动器）：
 *        首块常开，其余块折叠成一行（图标、标题、一句话），展开后才渲染内容；AI 与翻译分区在 AISettingsView 顶部用原生分段器整合子页。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

struct PreferencesView: View {
  @ObservedObject private var themeManager = ThemeManager.shared
  @ObservedObject private var navigationState = PreferencesNavigationState.shared

  var body: some View {
    HStack(spacing: 0) {
      PreferencesSidebarView(navigationState: navigationState)
        .background(.regularMaterial)

      Divider()

      PreferencesDetailPane(navigationState: navigationState)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .ignoresSafeArea(.container, edges: .top)
    .preferredColorScheme(themeManager.systemAppearance)
  }
}

private struct PreferencesDetailPane: View {
  @ObservedObject var navigationState: PreferencesNavigationState

  private static let contentMaxWidth: CGFloat = 720
  private static let topAnchorID = "preferences.scrollTop"

  var body: some View {
    let section = navigationState.selectedSection
    let visibleTabs: [PreferencesTab] = section == .ai ? [.ai] : section.tabs
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Color.clear
            .frame(height: 0)
            .id(Self.topAnchorID)

          if section != .about {
            Text(section.title)
              .font(.system(size: 22, weight: .bold))
              .padding(.bottom, 2)
          }

          ForEach(visibleTabs) { tab in
            block(tab)
              .id(tab.anchor)
          }
        }
        .frame(maxWidth: Self.contentMaxWidth, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .center)
      }
      .environment(\.preferencesHighlightedSetting, navigationState.highlightedSetting)
      .onChange(of: section) { _ in
        if navigationState.revealRequest == nil {
          proxy.scrollTo(Self.topAnchorID, anchor: .top)
        }
      }
      .onChange(of: navigationState.revealRequest) { request in
        perform(request, with: proxy)
      }
      .onAppear { perform(navigationState.revealRequest, with: proxy) }
    }
  }

  private func perform(_ request: PreferencesRevealRequest?, with proxy: ScrollViewProxy) {
    guard let request else { return }
    let targetID: String
    if let setting = request.setting {
      targetID = setting
    } else if request.tab.section == .ai {
      targetID = Self.topAnchorID
    } else {
      targetID = request.tab.anchor
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
      withAnimation(.easeOut(duration: 0.2)) {
        proxy.scrollTo(targetID, anchor: request.setting == nil ? .top : .center)
      }
      navigationState.didReveal(request)
    }
  }

  @ViewBuilder
  private func block(_ tab: PreferencesTab) -> some View {
    if tab.isPrimary {
      blockContent(tab)
    } else {
      PreferencesFoldBlock(
        tab: tab,
        isExpanded: navigationState.isExpanded(tab),
        onToggle: { navigationState.toggle(tab) }
      ) {
        blockContent(tab)
      }
    }
  }

  @ViewBuilder
  private func blockContent(_ tab: PreferencesTab) -> some View {
    switch tab {
    case .general: GeneralSettingsView()
    case .menuBar: MenuBarSettingsView()
    case .capture: CaptureSettingsView()
    case .annotate: AnnotateSettingsView()
    case .ai: AISettingsView()
    case .translate: TranslateSettingsView()
    case .quickAccess: QuickAccessSettingsView()
    case .history: HistorySettingsView()
    case .clipboard: ClipboardSettingsView()
    case .dropShelf: DropShelfSettingsView()
    case .shortcuts: ShortcutsSettingsView()
    case .automations: AutomationsSettingsView()
    case .permissions: PermissionsSettingsView()
    case .commandLine: CommandLineSettingsView()
    case .cloud: CloudSettingsView()
    case .advanced: AdvancedSettingsView()
    case .about: AboutSettingsView()
    }
  }
}

private struct PreferencesFoldBlock<Content: View>: View {
  let tab: PreferencesTab
  let isExpanded: Bool
  let onToggle: () -> Void
  @ViewBuilder let content: () -> Content

  @State private var isHovering = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Button(action: onToggle) {
        HStack(spacing: 12) {
          Image(systemName: tab.symbol)
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .frame(width: 22)
          VStack(alignment: .leading, spacing: 2) {
            Text(tab.title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(Color.primary)
            if !tab.summary.isEmpty {
              Text(tab.summary)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
          Radius.rect(Radius.controlM)
            .fill(Color.primary.opacity(isHovering ? 0.06 : 0.035))
        )
        .overlay(Radius.rect(Radius.controlM).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
        .contentShape(Radius.rect(Radius.controlM))
      }
      .buttonStyle(.plain)
      .onHover { isHovering = $0 }
      .accessibilityAddTraits(.isButton)
      .accessibilityValue(isExpanded ? L10n.PreferencesShell.expanded : L10n.PreferencesShell.collapsed)

      if isExpanded {
        content()
          .padding(.leading, 4)
      }
    }
  }
}
