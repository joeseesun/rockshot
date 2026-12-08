//
//  PreferencesNavigationState.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 L10n.Preferences / L10n.PreferencesShell 的页名
 * [OUTPUT]: 对外提供 PreferencesSection（侧栏 7 个分区）、PreferencesTab（16 个设置块，外部跳转用）、
 *           PreferencesRevealRequest、PreferencesNavigationState
 * [POS]: 设置窗口的唯一导航状态。外部模块只调 select(tab) 或 reveal(tab:pane:setting:)，不关心分区。
 *        PreferencesView 读它渲染，CaptureSettingsView 读 revealRequest.pane 切换分栏。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Combine
import Foundation

// ============================================================
// MARK: - 分区：侧栏上的一项
// ============================================================

/// 侧栏分区。每个分区把若干设置块（PreferencesTab）竖排在一页里。
enum PreferencesSection: String, CaseIterable, Identifiable, Hashable {
  case general
  case capture
  case clipboard
  case dropShelf
  case shortcuts
  case ai
  case advanced
  case about

  var id: String { rawValue }

  static let storageKey = "preferences.lastSelectedSection"

  static var lastSelected: PreferencesSection {
    guard let raw = UserDefaults.standard.string(forKey: storageKey),
          let section = PreferencesSection(rawValue: raw) else {
      return .general
    }
    return section
  }

  var title: String {
    switch self {
    case .general: return L10n.Preferences.generalTab
    case .capture: return L10n.PreferencesShell.captureSection
    case .clipboard: return L10n.ClipboardLibrary.prefsTitle
    case .dropShelf: return L10n.SuperPin.dropShelfTabTitle
    case .shortcuts: return L10n.Preferences.shortcutsTab
    case .ai: return L10n.PreferencesShell.aiSection
    case .advanced: return L10n.Preferences.advancedTab
    case .about: return L10n.Preferences.aboutTab
    }
  }

  var symbol: String {
    switch self {
    case .general: return "gearshape"
    case .capture: return "camera.viewfinder"
    case .clipboard: return "doc.on.clipboard"
    case .dropShelf: return "tray.and.arrow.down"
    case .shortcuts: return "command"
    case .ai: return "cpu"
    case .advanced: return "wrench.and.screwdriver"
    case .about: return "info.circle"
    }
  }

  /// 分区内的设置块，按页面阅读顺序。第一个块常开，其余默认折叠。
  var tabs: [PreferencesTab] {
    switch self {
    case .general: return [.general, .permissions, .menuBar]
    case .capture: return [.capture, .quickAccess, .annotate]
    case .clipboard: return [.clipboard]
    case .dropShelf: return [.dropShelf]
    case .shortcuts: return [.shortcuts]
    case .ai: return [.ai, .translate]
    case .advanced: return [.advanced, .cloud, .automations, .commandLine]
    case .about: return [.about]
    }
  }

  /// 侧栏在此分区上方留一段空隙，把「关于」和「高级」与日常设置分开。
  var startsGroup: Bool {
    self == .advanced || self == .about
  }
}

// ============================================================
// MARK: - 设置块：外部跳转的目标
// ============================================================

/// 一块设置内容。旧的 16 个页名保留为块，外部模块继续用它跳转。
enum PreferencesTab: String, CaseIterable, Identifiable, Hashable {
  case general
  case menuBar
  case capture
  case annotate
  case ai
  case translate
  case quickAccess
  case history
  case clipboard
  case dropShelf
  case shortcuts
  case automations
  case permissions
  case commandLine
  case cloud
  case advanced
  case about

  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: return L10n.Preferences.generalTab
    case .menuBar: return L10n.Preferences.menuBarTab
    case .capture: return L10n.Preferences.captureTab
    case .annotate: return L10n.Preferences.annotateTab
    case .ai: return L10n.Preferences.aiTab
    case .translate: return L10n.Preferences.translateTab
    case .quickAccess: return L10n.Preferences.quickAccessTab
    case .history: return L10n.Preferences.historyTab
    case .clipboard: return L10n.ClipboardLibrary.prefsTitle
    case .dropShelf: return L10n.SuperPin.dropShelfTabTitle
    case .shortcuts: return L10n.Preferences.shortcutsTab
    case .automations: return L10n.Preferences.automationsTab
    case .permissions: return L10n.Preferences.permissionsTab
    case .commandLine: return L10n.Preferences.commandLineTab
    case .cloud: return L10n.Preferences.cloudTab
    case .advanced: return L10n.Preferences.advancedTab
    case .about: return L10n.Preferences.aboutTab
    }
  }

  /// 折叠块标题前的图标；块内图标块（Cloud、Automations）也用它。
  var symbol: String {
    switch self {
    case .general: return "gearshape.fill"
    case .menuBar: return "menubar.dock.rectangle"
    case .capture: return "camera.viewfinder"
    case .annotate: return "pencil.and.scribble"
    case .ai: return "cpu"
    case .translate: return "translate"
    case .quickAccess: return "square.stack.3d.up.fill"
    case .history: return "clock.arrow.circlepath"
    case .clipboard: return "doc.on.clipboard.fill"
    case .dropShelf: return "tray.and.arrow.down.fill"
    case .shortcuts: return "command"
    case .automations: return "bolt.circle.fill"
    case .permissions: return "lock.shield.fill"
    case .commandLine: return "terminal.fill"
    case .cloud: return "icloud.and.arrow.up.fill"
    case .advanced: return "gearshape.2.fill"
    case .about: return "info.circle.fill"
    }
  }

  /// 折叠块标题下的一句话说明。常开块不显示。
  var summary: String {
    switch self {
    case .menuBar: return L10n.PreferencesShell.menuBarSummary
    case .permissions: return L10n.PreferencesShell.permissionsSummary
    case .quickAccess: return L10n.PreferencesShell.quickAccessSummary
    case .annotate: return L10n.PreferencesShell.annotateSummary
    case .history: return L10n.PreferencesShell.historySummary
    case .translate: return L10n.PreferencesShell.translateSummary
    case .cloud: return L10n.PreferencesShell.cloudSummary
    case .automations: return L10n.PreferencesShell.automationsSummary
    case .commandLine: return L10n.PreferencesShell.commandLineSummary
    default: return ""
    }
  }

  var section: PreferencesSection {
    if self == .history { return .clipboard }
    return PreferencesSection.allCases.first { $0.tabs.contains(self) } ?? .general
  }

  /// 分区的第一个块常开，没有折叠标题。
  var isPrimary: Bool {
    section.tabs.first == self
  }

  /// 页面里块的滚动锚点。
  var anchor: String { "preferences.block.\(rawValue)" }
}

// ============================================================
// MARK: - 跳转请求
// ============================================================

/// 一次跳转。每次请求的 id 不同，重复跳同一处也会重新触发。
struct PreferencesRevealRequest: Equatable {
  let id = UUID()
  let tab: PreferencesTab
  /// Capture 块的分栏名（CaptureSettingsPane 的 rawValue）。
  let pane: String?
  /// SettingRow 的标题。给了就滚到该行并闪一下，否则滚到块顶。
  let setting: String?
}

// ============================================================
// MARK: - 导航状态
// ============================================================

@MainActor
final class PreferencesNavigationState: ObservableObject {
  static let shared = PreferencesNavigationState()

  @Published var selectedSection: PreferencesSection {
    didSet {
      UserDefaults.standard.set(selectedSection.rawValue, forKey: PreferencesSection.storageKey)
    }
  }

  /// 已展开的折叠块。关窗后保留，下次打开还在原处。
  @Published private(set) var expandedTabs: Set<PreferencesTab> = []
  /// 待处理的跳转；PreferencesView 滚动完成后清空。
  @Published private(set) var revealRequest: PreferencesRevealRequest?
  /// 正在闪烁的 SettingRow 标题。
  @Published private(set) var highlightedSetting: String?

  init(initialSection: PreferencesSection? = nil) {
    self.selectedSection = initialSection ?? PreferencesSection.lastSelected
  }

  func select(section: PreferencesSection) {
    guard section != selectedSection else { return }
    selectedSection = section
    revealRequest = nil
  }

  /// 打开块所在分区，展开它，并滚到块顶。
  func select(_ tab: PreferencesTab) {
    reveal(tab: tab)
  }

  /// 打开块所在分区，展开它；给了 setting 就滚到该行。
  func reveal(tab: PreferencesTab, pane: String? = nil, setting: String? = nil) {
    selectedSection = tab.section
    if !tab.isPrimary {
      expandedTabs.insert(tab)
    }
    let scrolls = !tab.isPrimary || setting != nil || pane != nil
    revealRequest = scrolls ? PreferencesRevealRequest(tab: tab, pane: pane, setting: setting) : nil
  }

  func isExpanded(_ tab: PreferencesTab) -> Bool {
    tab.isPrimary || expandedTabs.contains(tab)
  }

  func toggle(_ tab: PreferencesTab) {
    guard !tab.isPrimary else { return }
    if expandedTabs.contains(tab) {
      expandedTabs.remove(tab)
    } else {
      expandedTabs.insert(tab)
    }
  }

  /// 页面滚到 request 后调用：清空请求，并让目标行闪一下。
  func didReveal(_ request: PreferencesRevealRequest) {
    guard revealRequest == request else { return }
    revealRequest = nil
    guard let setting = request.setting else { return }
    highlightedSetting = setting
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
      guard self?.highlightedSetting == setting else { return }
      self?.highlightedSetting = nil
    }
  }
}
