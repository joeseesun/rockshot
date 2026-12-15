//
//  PreferencesSearchCatalog.swift
//  Rockshot
//
//  [INPUT]: PreferencesTab、PreferencesSection、L10n（各设置页标题与行标题）
//  [OUTPUT]: PreferencesSearchItem、PreferencesSearchCatalog（覆盖全部分区、折叠块与核心设置项的中英双语检索索引）
//  [POS]: Features/Preferences/Models 的纯检索目录层，供 PreferencesSidebarView 实时过滤并通过 PreferencesNavigationState.reveal 精准跳转。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

struct PreferencesSearchItem: Identifiable, Equatable {
  let id: String
  let title: String
  let subtitle: String
  let tab: PreferencesTab
  let pane: String?
  let settingTitle: String?
  let keywords: [String]

  var sectionTitle: String {
    tab.section.title
  }

  var symbol: String {
    tab.symbol
  }
}

enum PreferencesSearchCatalog {
  static func allItems() -> [PreferencesSearchItem] {
    var items: [PreferencesSearchItem] = []

    // 1. 中转架（Drop Shelf）
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "dropShelf.section",
        title: L10n.SuperPin.dropShelfTabTitle,
        subtitle: L10n.SuperPin.dropShelfSectionTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: nil,
        keywords: ["中转", "中转架", "临时中转架", "浮岛", "drop shelf", "dropshelf", "dropover", "yoink", "暂存"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.autoShowOnDrag",
        title: L10n.SuperPin.dropShelfAutoShowOnDragTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfAutoShowOnDragTitle,
        keywords: ["拖拽", "自动弹出", "中转", "drag", "auto show", "yoink", "关闭拖拽"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.shake",
        title: L10n.SuperPin.dropShelfShakeSettingTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfShakeSettingTitle,
        keywords: ["晃", "晃两下", "左右晃", "摇动", "shake", "dropover", "中转"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.space",
        title: L10n.SuperPin.dropShelfSpaceSettingTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfSpaceSettingTitle,
        keywords: ["空格", "space", "触控板", "中转"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.menubar",
        title: L10n.SuperPin.dropShelfMenuBarDropzoneTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfMenuBarDropzoneTitle,
        keywords: ["菜单栏", "顶部", "dropzone", "拖到图标", "中转"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.edgeWake",
        title: L10n.SuperPin.dropShelfEdgeWakeTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfEdgeWakeTitle,
        keywords: ["右缘", "边缘", "磁吸", "edge", "right", "中转"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.autoDock",
        title: L10n.SuperPin.dropShelfIslandAutoDockTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfIslandAutoDockTitle,
        keywords: ["收边", "自动停靠", "dock", "island", "浮岛", "中转"]
      ),
      PreferencesSearchItem(
        id: "dropShelf.defaultLock",
        title: L10n.SuperPin.dropShelfDefaultLockTitle,
        subtitle: L10n.SuperPin.dropShelfTabTitle,
        tab: .dropShelf,
        pane: nil,
        settingTitle: L10n.SuperPin.dropShelfDefaultLockTitle,
        keywords: ["锁定", "复用", "拖出清空", "lock", "中转"]
      ),
    ])

    // 2. 剪贴板（Clipboard）
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "clipboard.section",
        title: L10n.ClipboardLibrary.prefsTitle,
        subtitle: L10n.ClipboardLibrary.prefsOCR,
        tab: .clipboard,
        pane: nil,
        settingTitle: nil,
        keywords: ["剪贴板", "剪贴历史", "clipboard", "history", "paste", "最近常用", "保留", "天数", "配额", "防膨胀", "排除应用"]
      ),
      PreferencesSearchItem(
        id: "clipboard.ocr",
        title: L10n.ClipboardLibrary.prefsOCR,
        subtitle: L10n.ClipboardLibrary.prefsTitle,
        tab: .clipboard,
        pane: nil,
        settingTitle: L10n.ClipboardLibrary.prefsOCR,
        keywords: ["ocr", "识别文字", "图片搜索", "vision", "索引", "剪贴板"]
      ),
      PreferencesSearchItem(
        id: "clipboard.retention",
        title: L10n.ClipboardLibrary.retentionMenuTitle,
        subtitle: L10n.ClipboardLibrary.prefsTitle,
        tab: .clipboard,
        pane: nil,
        settingTitle: nil,
        keywords: ["保留", "保留时长", "1天", "7天", "30天", "永久", "过期", "retention", "days", "清理", "剪贴板"]
      ),
      PreferencesSearchItem(
        id: "clipboard.guard",
        title: L10n.ClipboardLibrary.guardModeTitle,
        subtitle: L10n.ClipboardLibrary.prefsTitle,
        tab: .clipboard,
        pane: nil,
        settingTitle: nil,
        keywords: ["收录模式", "防膨胀", "排除", "密码管理器", "隐私", "guard", "exclude", "剪贴板"]
      ),
    ])

    // 3. 通用 / 权限 / 菜单栏
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "general.section",
        title: L10n.Preferences.generalTab,
        subtitle: L10n.Preferences.generalTab,
        tab: .general,
        pane: nil,
        settingTitle: nil,
        keywords: ["通用", "开机启动", "登录启动", "主题", "深色", "浅色", "语言", "中文", "英语", "音效", "声音", "general", "theme", "language", "launch", "sound"]
      ),
      PreferencesSearchItem(
        id: "general.saveLocation",
        title: L10n.PreferencesGeneral.saveLocationTitle,
        subtitle: L10n.PreferencesGeneral.storageSection,
        tab: .general,
        pane: nil,
        settingTitle: L10n.PreferencesGeneral.saveLocationTitle,
        keywords: ["保存位置", "保存路径", "保存目录", "自动保存", "自动保存目录", "默认目录", "存储", "导出目录", "文件夹", "桌面", "save location", "save path", "save folder", "auto save", "export directory", "storage", "folder"]
      ),
      PreferencesSearchItem(
        id: "permissions.section",
        title: L10n.Preferences.permissionsTab,
        subtitle: L10n.PreferencesShell.permissionsSummary,
        tab: .permissions,
        pane: nil,
        settingTitle: nil,
        keywords: ["权限", "屏幕录制", "辅助功能", "麦克风", "摄像头", "剪贴板权限", "permissions", "screen recording", "accessibility"]
      ),
      PreferencesSearchItem(
        id: "menuBar.section",
        title: L10n.Preferences.menuBarTab,
        subtitle: L10n.PreferencesShell.menuBarSummary,
        tab: .menuBar,
        pane: nil,
        settingTitle: nil,
        keywords: ["菜单栏", "状态栏", "图标", "menubar", "status bar", "icon"]
      ),
    ])

    // 4. 截图与录屏 / 快速访问 / 标注
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "capture.section",
        title: L10n.PreferencesShell.captureSection,
        subtitle: L10n.Preferences.captureTab,
        tab: .capture,
        pane: nil,
        settingTitle: nil,
        keywords: ["截图", "录屏", "格式", "png", "jpg", "webp", "滚动截图", "桌面图标", "gif", "摄像头", "麦克风", "capture", "screenshot", "recording", "scrolling"]
      ),
      PreferencesSearchItem(
        id: "capture.includeOwnApp.screenshots",
        title: L10n.PreferencesCapture.includeInScreenshotsTitle,
        subtitle: CaptureType.screenshot.displayName,
        tab: .capture,
        pane: "screenshot",
        settingTitle: L10n.PreferencesCapture.includeInScreenshotsTitle,
        keywords: ["rockshot", "自身", "自己", "截自己", "截取自己", "隐藏", "自动隐藏", "截不到", "包含", "应用窗口", "反馈", "include own app", "self", "hide", "own window", "bug report"]
      ),
      PreferencesSearchItem(
        id: "capture.includeOwnApp.recordings",
        title: L10n.PreferencesCapture.includeInRecordingsTitle,
        subtitle: CaptureType.recording.displayName,
        tab: .capture,
        pane: "general",
        settingTitle: L10n.PreferencesCapture.includeInRecordingsTitle,
        keywords: ["rockshot", "录屏", "自身", "自己", "录自己", "隐藏", "自动隐藏", "包含", "应用窗口", "include own app", "recording", "self", "hide"]
      ),
      PreferencesSearchItem(
        id: "capture.ocr.delivery",
        title: L10n.OCRResult.afterActionTitle,
        subtitle: L10n.PreferencesCapture.ocrTab,
        tab: .capture,
        pane: "ocr",
        settingTitle: L10n.OCRResult.afterActionTitle,
        keywords: ["ocr", "文字识别", "识别结果", "结果窗口", "可编辑", "文字窗口", "直接复制", "自动复制", "option", "after action", "text window", "result window"]
      ),
      PreferencesSearchItem(
        id: "quickAccess.section",
        title: L10n.Preferences.quickAccessTab,
        subtitle: L10n.PreferencesShell.quickAccessSummary,
        tab: .quickAccess,
        pane: nil,
        settingTitle: nil,
        keywords: ["快速访问", "悬浮卡片", "钉图", "超级钉图", "划词", "live text", "美化", "缩放", "quick access", "pin", "overlay"]
      ),
      PreferencesSearchItem(
        id: "quickAccess.liveText",
        title: L10n.SuperPin.liveTextSettingTitle,
        subtitle: L10n.Preferences.quickAccessTab,
        tab: .quickAccess,
        pane: nil,
        settingTitle: L10n.SuperPin.liveTextSettingTitle,
        keywords: ["钉图", "划词", "实况文本", "live text", "pin"]
      ),
      PreferencesSearchItem(
        id: "quickAccess.beautify",
        title: L10n.SuperPin.beautifySettingTitle,
        subtitle: L10n.Preferences.quickAccessTab,
        tab: .quickAccess,
        pane: nil,
        settingTitle: L10n.SuperPin.beautifySettingTitle,
        keywords: ["钉图美化", "边框", "背景", "渐变", "beautify", "pin"]
      ),
      PreferencesSearchItem(
        id: "annotate.section",
        title: L10n.Preferences.annotateTab,
        subtitle: L10n.PreferencesShell.annotateSummary,
        tab: .annotate,
        pane: nil,
        settingTitle: nil,
        keywords: ["标注", "工具栏", "自定义工具栏", "工具条位置", "上方", "下方", "字体", "马赛克", "打码", "水印", "annotate", "markup", "toolbar", "watermark"]
      ),
      PreferencesSearchItem(
        id: "annotate.rememberLastTool",
        title: L10n.PreferencesAnnotate.rememberLastToolTitle,
        subtitle: L10n.Preferences.annotateTab,
        tab: .annotate,
        pane: nil,
        settingTitle: L10n.PreferencesAnnotate.rememberLastToolTitle,
        keywords: ["截图并标注", "选择模式", "记住上次工具", "默认工具", "双击复制", "snipaste", "capture markup", "selection mode", "remember last tool", "double click"]
      ),
      PreferencesSearchItem(
        id: "annotate.closeAfterInlineCopy",
        title: L10n.PreferencesAnnotate.closeAfterInlineCopyTitle,
        subtitle: L10n.Preferences.annotateTab,
        tab: .annotate,
        pane: nil,
        settingTitle: L10n.PreferencesAnnotate.closeAfterInlineCopyTitle,
        keywords: ["截图并标注", "复制", "复制后退出", "自动退出", "关闭", "capture markup", "close after copy", "copy", "inline"]
      ),
    ])

    // 5. 快捷键
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "shortcuts.section",
        title: L10n.Preferences.shortcutsTab,
        subtitle: L10n.Preferences.shortcutsTab,
        tab: .shortcuts,
        pane: nil,
        settingTitle: nil,
        keywords: ["快捷键", "热键", "接管", "系统截图", "冲突", "⇧⌘3", "⇧⌘4", "⇧⌘5", "⌘⇧V", "shortcuts", "hotkey", "keybinding"]
      ),
      PreferencesSearchItem(
        id: "shortcuts.translateSelection",
        title: L10n.Translate.selectionTranslateTitle,
        subtitle: L10n.Preferences.shortcutsTab,
        tab: .shortcuts,
        pane: nil,
        settingTitle: L10n.Translate.selectionTranslateTitle,
        keywords: ["划词翻译", "选中翻译", "快捷键", "热键", "⌥⇧D", "selection translate", "translate selection", "hotkey"]
      ),
    ])

    // 6. AI 与翻译
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "ai.translate",
        title: L10n.Preferences.translateTab,
        subtitle: L10n.PreferencesShell.aiSection,
        tab: .ai,
        pane: "translate",
        settingTitle: nil,
        keywords: ["翻译", "截图翻译", "bob", "朗读", "tts", "双语", "translate", "language"]
      ),
      PreferencesSearchItem(
        id: "ai.models",
        title: L10n.Preferences.aiTab,
        subtitle: L10n.PreferencesShell.aiSection,
        tab: .ai,
        pane: "models",
        settingTitle: nil,
        keywords: ["ai", "模型", "api key", "openai", "codex", "chatgpt", "claude", "gemini", "deepseek", "ollama", "magpie", "openrouter", "ocr", "自定义模型", "账号登录", "oauth"]
      ),
      PreferencesSearchItem(
        id: "ai.speech",
        title: "语音与字幕",
        subtitle: L10n.PreferencesShell.aiSection,
        tab: .ai,
        pane: "speech",
        settingTitle: nil,
        keywords: ["语音", "字幕", "whisper", "asr", "转录", "speech", "captions", "subtitle"]
      ),
    ])

    // 7. 高级 / 云存储 / 自动化 / 命令行 / 关于
    items.append(contentsOf: [
      PreferencesSearchItem(
        id: "advanced.section",
        title: L10n.Preferences.advancedTab,
        subtitle: L10n.Preferences.advancedTab,
        tab: .advanced,
        pane: nil,
        settingTitle: nil,
        keywords: ["高级", "配置", "toml", "导出", "导入", "日志", "诊断", "重置", "advanced", "config", "export", "import", "diagnostic"]
      ),
      PreferencesSearchItem(
        id: "cloud.section",
        title: L10n.Preferences.cloudTab,
        subtitle: L10n.PreferencesShell.cloudSummary,
        tab: .cloud,
        pane: nil,
        settingTitle: nil,
        keywords: ["云", "云存储", "上传", "图床", "s3", "r2", "cloudflare", "aws", "google drive", "imgbb", "cloud", "upload"]
      ),
      PreferencesSearchItem(
        id: "automations.section",
        title: L10n.Preferences.automationsTab,
        subtitle: L10n.PreferencesShell.automationsSummary,
        tab: .automations,
        pane: nil,
        settingTitle: nil,
        keywords: ["自动化", "工作流", "流程", "automations", "workflow", "recipe"]
      ),
      PreferencesSearchItem(
        id: "cli.section",
        title: L10n.Preferences.commandLineTab,
        subtitle: L10n.PreferencesShell.commandLineSummary,
        tab: .commandLine,
        pane: nil,
        settingTitle: nil,
        keywords: ["命令行", "终端", "cli", "rockshot", "url scheme", "raycast", "alfred", "agent", "mcp"]
      ),
      PreferencesSearchItem(
        id: "general.appIcon",
        title: "应用图标",
        subtitle: L10n.Preferences.generalTab,
        tab: .general,
        pane: nil,
        settingTitle: "菜单栏图标跟随应用图标",
        keywords: ["图标", "logo", "换图标", "应用图标", "解锁", "皮肤", "暗夜摇滚", "工程蓝图", "冰蓝贴纸", "app icon", "icon"]
      ),
      PreferencesSearchItem(
        id: "general.statsCard",
        title: "个人战绩卡",
        subtitle: L10n.Preferences.generalTab,
        tab: .general,
        pane: nil,
        settingTitle: "个人战绩卡",
        keywords: ["战绩", "战绩卡", "分享", "安利", "推荐", "海报", "stats", "share", "card"]
      ),
      PreferencesSearchItem(
        id: "about.section",
        title: L10n.Preferences.aboutTab,
        subtitle: L10n.Preferences.aboutTab,
        tab: .about,
        pane: nil,
        settingTitle: nil,
        keywords: ["关于", "版本", "更新", "检查更新", "sparkle", "开源", "snapzy", "反馈", "about", "update", "version"]
      ),
    ])

    return items
  }

  /// 多词空白分词匹配，标题命中优先于副标题与关键词。
  static func search(_ rawQuery: String, in items: [PreferencesSearchItem] = allItems()) -> [PreferencesSearchItem] {
    let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let tokens = trimmed
      .lowercased()
      .split(whereSeparator: { $0.isWhitespace })
      .map(String.init)
    guard !tokens.isEmpty else { return [] }

    var scored: [(item: PreferencesSearchItem, score: Int, index: Int)] = []
    for (index, item) in items.enumerated() {
      let titleLower = item.title.lowercased()
      let subtitleLower = item.subtitle.lowercased()
      let sectionLower = item.sectionTitle.lowercased()
      let keywordLowers = item.keywords.map { $0.lowercased() }

      var totalScore = 0
      var matchedAll = true
      for token in tokens {
        if titleLower == token {
          totalScore += 100
        } else if titleLower.hasPrefix(token) {
          totalScore += 70
        } else if titleLower.contains(token) {
          totalScore += 50
        } else if keywordLowers.contains(where: { $0 == token }) {
          totalScore += 40
        } else if keywordLowers.contains(where: { $0.contains(token) }) {
          totalScore += 28
        } else if subtitleLower.contains(token) || sectionLower.contains(token) {
          totalScore += 16
        } else {
          matchedAll = false
          break
        }
      }
      if matchedAll {
        scored.append((item, totalScore, index))
      }
    }

    return scored
      .sorted { lhs, rhs in
        lhs.score != rhs.score ? lhs.score > rhs.score : lhs.index < rhs.index
      }
      .map(\.item)
  }
}
