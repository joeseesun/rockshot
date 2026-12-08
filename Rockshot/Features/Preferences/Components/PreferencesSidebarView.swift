//
//  PreferencesSidebarView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 PreferencesNavigationState 的 selectedSection 与 reveal；依赖 PreferencesSearchCatalog；依赖 PreferencesUpdateStatus 的 hasUpdate
 * [OUTPUT]: 对外提供 PreferencesSidebarView
 * [POS]: 设置窗口左栏。顶部内置全局搜索框（⌘F 聚焦、Esc 清空），无搜索词时列全部分区，输入关键词时实时列出匹配设置项并一键跳转高亮。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

struct PreferencesSidebarView: View {
  @ObservedObject var navigationState: PreferencesNavigationState
  @ObservedObject private var updateStatus = PreferencesUpdateStatus.shared

  @State private var searchText = ""
  @FocusState private var isSearchFocused: Bool

  static let width: CGFloat = 196

  private var trimmedQuery: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var searchResults: [PreferencesSearchItem] {
    PreferencesSearchCatalog.search(trimmedQuery)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      searchField

      if trimmedQuery.isEmpty {
        sectionList
      } else {
        searchResultList
      }
    }
    .padding(.horizontal, 10)
    // 红绿灯下方留出标题栏高度。
    .padding(.top, 42)
    .padding(.bottom, 12)
    .frame(width: Self.width)
    .frame(maxHeight: .infinity, alignment: .top)
    .background {
      Button("") { isSearchFocused = true }
        .keyboardShortcut("f", modifiers: .command)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
  }

  private var searchField: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
      TextField(L10n.ClipboardLibrary.searchPlaceholder, text: $searchText)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .focused($isSearchFocused)
        .onSubmit {
          if let first = searchResults.first {
            openSearchResult(first)
          }
        }
        .onExitCommand {
          if !searchText.isEmpty {
            searchText = ""
          } else {
            isSearchFocused = false
          }
        }
      if !searchText.isEmpty {
        Button {
          searchText = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 27)
    .background(
      Radius.rect(Radius.controlS)
        .fill(Color.primary.opacity(0.06))
    )
    .overlay(
      Radius.rect(Radius.controlS)
        .strokeBorder(isSearchFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
    )
  }

  private var sectionList: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(PreferencesSection.allCases) { section in
        if section.startsGroup {
          Spacer().frame(height: 12)
        }
        PreferencesSidebarRow(
          section: section,
          isSelected: navigationState.selectedSection == section,
          showsDot: section == .about && updateStatus.hasUpdate
        ) {
          navigationState.select(section: section)
        }
      }
      Spacer(minLength: 0)
    }
    .focusable()
    .modifier(SidebarFocusEffectDisabledModifier())
    .onMoveCommand(perform: move)
  }

  private var searchResultList: some View {
    let results = searchResults
    return Group {
      if results.isEmpty {
        VStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 18, weight: .light))
            .foregroundStyle(.tertiary)
          Text(L10n.ClipboardLibrary.noMatches)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 24)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 3) {
            ForEach(results) { item in
              PreferencesSearchResultRow(item: item) {
                openSearchResult(item)
              }
            }
          }
          .padding(.vertical, 2)
        }
      }
    }
  }

  private func openSearchResult(_ item: PreferencesSearchItem) {
    navigationState.reveal(tab: item.tab, pane: item.pane, setting: item.settingTitle)
  }

  private func move(_ direction: MoveCommandDirection) {
    let order = PreferencesSection.allCases
    guard let index = order.firstIndex(of: navigationState.selectedSection) else { return }
    switch direction {
    case .up: navigationState.select(section: order[max(index - 1, 0)])
    case .down: navigationState.select(section: order[min(index + 1, order.count - 1)])
    default: break
    }
  }
}

// ============================================================
// MARK: - 行
// ============================================================

private struct PreferencesSidebarRow: View {
  let section: PreferencesSection
  let isSelected: Bool
  let showsDot: Bool
  let action: () -> Void

  @State private var isHovering = false

  private static let height: CGFloat = 30

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        Image(systemName: section.symbol)
          .font(.system(size: 13, weight: .regular))
          .frame(width: 18)
          .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        Text(section.title)
          .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.8))
          .lineLimit(1)
        if showsDot {
          Circle()
            .fill(Color.accentColor)
            .frame(width: 6, height: 6)
            .accessibilityLabel(L10n.PreferencesShell.updateAvailable)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10)
      .frame(height: Self.height)
      .background {
        Radius.controlRect(forHeight: Self.height)
          .fill(Color.primary.opacity(isSelected ? 0.07 : (isHovering ? 0.04 : 0)))
      }
      .contentShape(Radius.controlRect(forHeight: Self.height))
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

private struct PreferencesSearchResultRow: View {
  let item: PreferencesSearchItem
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(alignment: .center, spacing: 8) {
        Image(systemName: item.symbol)
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .frame(width: 16)
        VStack(alignment: .leading, spacing: 1) {
          Text(item.title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
          Text(item.sectionTitle)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(
        Radius.rect(Radius.controlS)
          .fill(Color.primary.opacity(isHovering ? 0.07 : 0))
      )
      .contentShape(Radius.rect(Radius.controlS))
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
  }
}

// ============================================================
// MARK: - macOS 13 兼容
// ============================================================

private struct SidebarFocusEffectDisabledModifier: ViewModifier {
  func body(content: Content) -> some View {
    if #available(macOS 14.0, *) {
      content.focusEffectDisabled()
    } else {
      content
    }
  }
}
