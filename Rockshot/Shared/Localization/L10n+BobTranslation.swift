//
//  L10n+BobTranslation.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation and L10n.overrideLocaleIdentifier
 * [OUTPUT]: provides localized copy under L10n.Translate for in-place image and text-card translation, same-language target guidance, natural TTS actions, and SubCast/Capwise AI provider preset sheets
 * [POS]: localization extension in Shared/Localization for screenshot translation and AI preset sheets without inflating L10n.swift
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

nonisolated extension L10n.Translate {
  private static var prefersChinese: Bool {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    return raw.hasPrefix("zh")
  }

  private static var prefersTraditionalChinese: Bool {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    return raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") || raw.hasPrefix("zh-mo")
  }

  private static func localized(zhHans: String, zhHant: String? = nil, en: String) -> String {
    if prefersTraditionalChinese { return zhHant ?? zhHans }
    if prefersChinese { return zhHans }
    return en
  }

  static var bobWindowTitle: String {
    localized(zhHans: "截图翻译", zhHant: "截圖翻譯", en: "Snip Translate")
  }

  static var imageCopy: String {
    localized(zhHans: "复制译图", zhHant: "複製譯圖", en: "Copy Image")
  }

  static var imageShowResult: String {
    localized(zhHans: "查看译图", zhHant: "查看譯圖", en: "Show Translation")
  }

  static var imageTextMode: String {
    localized(zhHans: "用文字翻译窗口打开…", zhHant: "用文字翻譯視窗打開…", en: "Open in Text Translator…")
  }

  static var imageOverlayModeTip: String {
    localized(zhHans: "切换为原图覆盖翻译", zhHant: "切換為原圖覆蓋翻譯", en: "Switch to In-Place Image Translation")
  }

  static var imagePaneOriginalSegment: String {
    localized(zhHans: "原图", zhHant: "原圖", en: "Original")
  }

  static var imagePaneOverlaySegment: String {
    localized(zhHans: "原图译文", zhHant: "原圖譯文", en: "Translated Image")
  }

  static var toggleImagePaneShowTip: String {
    localized(zhHans: "展开左侧原图对照", zhHant: "展開左側原圖對照", en: "Show Image Comparison Pane")
  }

  static var toggleImagePaneHideTip: String {
    localized(zhHans: "收起左侧原图（精简卡片）", zhHant: "收起左側原圖（精簡卡片）", en: "Hide Image Pane (Compact Card)")
  }

  static var settingsPresentationTitle: String {
    localized(zhHans: "默认展示样式", zhHant: "預設顯示樣式", en: "Default Style")
  }

  static var settingsPresentationSubtitle: String {
    localized(
      zhHans: "截图松手时按住 ⌥ 可单次临时切换另一种样式，窗口内也可随时互切。",
      zhHant: "截圖放開時按住 ⌥ 可單次臨時切換另一種樣式，視窗內也可隨時互切。",
      en: "Hold ⌥ on mouse-up to flip modes once, or switch anytime inside the window."
    )
  }

  static var settingsPresentationTextCard: String {
    localized(zhHans: "文字卡片", zhHant: "文字卡片", en: "Text Card")
  }

  static var settingsPresentationInPlaceImage: String {
    localized(zhHans: "原图覆盖", zhHant: "原圖覆蓋", en: "In-Place Image")
  }

  static var selectionTranslateTitle: String {
    localized(zhHans: "划词翻译", zhHant: "劃詞翻譯", en: "Translate Selection")
  }

  static var selectionTranslateShortcutSubtitle: String {
    localized(
      zhHans: "在任意应用中选中文字后按快捷键，原地弹出翻译卡片且不污染剪贴板。",
      zhHant: "在任意應用中選中文字後按快捷鍵，原地彈出翻譯卡片且不污染剪貼簿。",
      en: "Translate selected text in any app via hotkey without polluting the clipboard."
    )
  }

  static var selectionTranslateNoText: String {
    localized(
      zhHans: "未检测到选中的文字，请先选中文本后再按划词翻译",
      zhHant: "未偵測到選中的文字，請先選中文本後再按劃詞翻譯",
      en: "No selected text found. Highlight text first, then trigger Translate Selection."
    )
  }

  static var promptLeakRetryFailed: String {
    localized(
      zhHans: "自定义接口返回了提示词而非译文，请检查模型名称或尝试切换翻译服务。",
      zhHant: "自訂介面回傳了提示詞而非譯文，請檢查模型名稱或嘗試切換翻譯服務。",
      en: "Custom API echoed the translation instruction instead of translated text. Check the model configuration or switch engines."
    )
  }

  static var imageRetryMissing: String {
    localized(zhHans: "部分区域未翻译，点击重试", zhHant: "部分區域未翻譯，點擊重試", en: "Retry untranslated regions")
  }

  static var quickAccessActionTitle: String {
    localized(zhHans: "翻译", zhHant: "翻譯", en: "Translate")
  }

  static var superPinTranslateHelp: String {
    localized(zhHans: "翻译图中文字 (T)", zhHant: "翻譯圖中文字 (T)", en: "Translate Text (T)")
  }

  static var pinWindowTip: String {
    localized(zhHans: "钉住窗口 (⌘P)", zhHant: "釘住視窗 (⌘P)", en: "Pin Window (⌘P)")
  }

  static var unpinWindowTip: String {
    localized(zhHans: "取消钉住 (⌘P)", zhHant: "取消釘住 (⌘P)", en: "Unpin Window (⌘P)")
  }

  static var pinnedBadge: String {
    localized(zhHans: "已钉住", zhHant: "已釘住", en: "Pinned")
  }

  static var resnipTip: String {
    localized(zhHans: "重新截图翻译 (⌘R)", zhHant: "重新截圖翻譯 (⌘R)", en: "Re-snip & Translate (⌘R)")
  }

  static var closeTip: String {
    localized(zhHans: "关闭 (Esc)", zhHant: "關閉 (Esc)", en: "Close (Esc)")
  }

  static var settingsTip: String {
    localized(zhHans: "翻译偏好设置", zhHant: "翻譯偏好設定", en: "Translation Settings")
  }

  static func activeServicesCount(_ count: Int) -> String {
    localized(zhHans: "\(count) 个服务", zhHant: "\(count) 個服務", en: "\(count) Services")
  }

  static var servicesMenuTip: String {
    localized(zhHans: "选择或并列开启多个翻译服务", zhHant: "選擇或並列開啟多個翻譯服務", en: "Toggle parallel translation services")
  }

  static var parallelServicesHeader: String {
    localized(zhHans: "勾选多服务并列对比", zhHant: "勾選多服務並列對比", en: "Parallel Services (Multi-Select)")
  }

  static var singleServiceSubmenuTitle: String {
    localized(zhHans: "仅用单个引擎", zhHant: "僅用單個引擎", en: "Use Single Service Only")
  }

  static var manageModelsAndSettings: String {
    localized(zhHans: "管理大模型与翻译设置…", zhHant: "管理大模型與翻譯設定…", en: "Manage Models & Translation Settings…")
  }

  static var mergeLineBreaks: String {
    localized(zhHans: "合并换行", zhHant: "合併換行", en: "Merge Lines")
  }

  static var mergeLineBreaksTip: String {
    localized(zhHans: "消除 PDF 硬回车断行并重新翻译 (⌘⇧J)", zhHant: "消除 PDF 硬回車斷行並重新翻譯 (⌘⇧J)", en: "Join PDF hard line breaks & re-translate (⌘⇧J)")
  }

  static var retranslateEditedSource: String {
    localized(zhHans: "重新翻译", zhHant: "重新翻譯", en: "Re-translate")
  }

  static var speakTip: String {
    localized(zhHans: "朗读译文", zhHant: "朗讀譯文", en: "Speak Translation")
  }

  static var speakButtonLabel: String {
    localized(zhHans: "朗读", zhHant: "朗讀", en: "Speak")
  }

  static var speakOriginalButtonLabel: String {
    localized(zhHans: "朗读原文", zhHant: "朗讀原文", en: "Speak Original")
  }

  static var stopSpeakingTip: String {
    localized(zhHans: "停止朗读", zhHant: "停止朗讀", en: "Stop Speaking")
  }

  static var autoDetectSource: String {
    localized(zhHans: "自动检测", zhHant: "自動偵測", en: "Auto Detect")
  }

  static func autoDetectWithLanguage(_ name: String) -> String {
    localized(zhHans: "自动 · \(name)", zhHant: "自動 · \(name)", en: "Auto · \(name)")
  }

  static var swapLanguagesTip: String {
    localized(zhHans: "对调源语言与目标语言", zhHant: "對調來源語言與目標語言", en: "Swap Languages")
  }

  static func autoBidirectionalLabel(primary: String, secondary: String) -> String {
    localized(
      zhHans: "自动互译（\(primary) ⇄ \(secondary)）",
      zhHant: "自動互譯（\(primary) ⇄ \(secondary)）",
      en: "Auto Pair (\(primary) ⇄ \(secondary))"
    )
  }

  static func autoBidirectionalChip(target: String) -> String {
    localized(
      zhHans: "自动互译 → \(target)",
      zhHant: "自動互譯 → \(target)",
      en: "Auto → \(target)"
    )
  }

  static var sessionTargetSectionTitle: String {
    localized(zhHans: "本次翻译为（不改默认设置）", zhHant: "本次翻譯為（不改預設設定）", en: "Translate This Card Into")
  }

  static var defaultPairSubmenuTitle: String {
    localized(zhHans: "切换默认互译语言对", zhHant: "切換預設互譯語言對", en: "Switch Default Auto Pair")
  }

  static var lockGlobalTargetSubmenuTitle: String {
    localized(zhHans: "锁定全局固定目标语言", zhHant: "鎖定全域固定目標語言", en: "Lock Global Fixed Target")
  }

  static var customizeDefaultPairInSettings: String {
    localized(zhHans: "去设置自定义默认互译对…", zhHant: "去設定自訂預設互譯對…", en: "Customize Default Pair in Settings…")
  }

  static func alreadyInTargetGuidanceTitle(_ languageName: String) -> String {
    localized(
      zhHans: "识别内容已是\(languageName)，需要翻译成其他语言吗？",
      zhHant: "識別內容已是\(languageName)，需要翻譯成其他語言嗎？",
      en: "Text is already in \(languageName). Translate into another language?"
    )
  }

  static var alreadyInTargetGuidanceHint: String {
    localized(
      zhHans: "可点击上方目标语言下拉框，或直接选择：",
      zhHant: "可點擊上方目標語言下拉框，或直接選擇：",
      en: "Use the target language menu above, or pick one directly:"
    )
  }

  static func enableAutoBidirectionalAction(primary: String, secondary: String) -> String {
    localized(
      zhHans: "开启\(primary) ⇄ \(secondary)自动互译",
      zhHant: "開啟\(primary) ⇄ \(secondary)自動互譯",
      en: "Enable \(primary) ⇄ \(secondary) Auto Pair"
    )
  }

  static func autoPairTranslatedPrefix(_ targetName: String) -> String {
    localized(
      zhHans: "已按互译对译为 \(targetName) · 改译：",
      zhHant: "已按互譯對譯為 \(targetName) · 改譯：",
      en: "Auto-paired → \(targetName) · Switch:"
    )
  }

  static var switchToFreeGoogleButton: String {
    localized(zhHans: "改用 Google 免费翻译", zhHant: "改用 Google 免費翻譯", en: "Switch to Google Free Translate")
  }

  static var footerEphemeralHint: String {
    localized(zhHans: "点外部自动关闭 · ⌘P 钉住", zhHant: "點外部自動關閉 · ⌘P 釘住", en: "Click outside to close · ⌘P to pin")
  }

  static var footerPinnedHint: String {
    localized(zhHans: "已钉住置顶 · ⌘R 重新截图", zhHant: "已釘住置頂 · ⌘R 重新截圖", en: "Pinned on top · ⌘R to re-snip")
  }

  static func characterCountBadge(_ count: Int) -> String {
    localized(zhHans: "\(count) 字", zhHant: "\(count) 字", en: "\(count) chars")
  }

  static var settingsLanguagePairSection: String {
    localized(zhHans: "默认语言对与互译规则", zhHant: "預設語言對與互譯規則", en: "Default Language Pair & Auto Rules")
  }

  static var settingsPrimaryLanguageTitle: String {
    localized(zhHans: "第一语言（母语）", zhHant: "第一語言（母語）", en: "Primary Language (Native)")
  }

  static var settingsPrimaryLanguageDescription: String {
    localized(
      zhHans: "识别到外语内容时，默认译入第一语言。",
      zhHant: "識別到外語內容時，預設譯入第一語言。",
      en: "Foreign-language text translates into your primary language."
    )
  }

  static func settingsFollowSystemLanguage(_ resolvedName: String) -> String {
    localized(
      zhHans: "跟随系统（\(resolvedName)）",
      zhHant: "跟隨系統（\(resolvedName)）",
      en: "Follow System (\(resolvedName))"
    )
  }

  static var settingsSecondaryLanguageTitle: String {
    localized(zhHans: "第二语言（常用外语）", zhHant: "第二語言（常用外語）", en: "Secondary Language")
  }

  static var settingsSecondaryLanguageDescription: String {
    localized(
      zhHans: "当识别文本主体已是第一语言（含夹杂 AI、API 等英文词的中文句子）时，自动反向译为第二语言。",
      zhHant: "當識別文字主體已是第一語言（含夾雜 AI、API 等英文詞的中文句子）時，自動反向譯為第二語言。",
      en: "Text predominantly in your primary language (including Chinese mixed with English tech terms) translates into this language."
    )
  }

  static var settingsDefaultTargetModeTitle: String {
    localized(zhHans: "默认目标语言", zhHant: "預設目標語言", en: "Default Target Mode")
  }

  static var settingsDefaultTargetModeDescription: String {
    localized(
      zhHans: "推荐使用「自动互译」，无需手动切语种即可双向查读；也可锁定单一固定目标语言。",
      zhHant: "推薦使用「自動互譯」，無需手動切語種即可雙向查讀；也可鎖定單一固定目標語言。",
      en: "Auto Bidirectional switches between your primary and secondary language automatically, or lock a fixed target."
    )
  }

  static var settingsShortcutSectionTitle: String {
    localized(zhHans: "快捷触发", zhHant: "快捷觸發", en: "Shortcut & Entry Points")
  }

  static var settingsShortcutRowTitle: String {
    localized(zhHans: "截图翻译快捷键", zhHant: "截圖翻譯快捷鍵", en: "Snip to Translate Shortcut")
  }

  static var settingsShortcutRowDescription: String {
    localized(
      zhHans: "默认按 ⇧⌘1 框选，译文直接显示在原图上。如需文字翻译窗口，松开鼠标时按住 ⌥。",
      zhHant: "預設按 ⇧⌘1 框選，譯文直接顯示在原圖上。如需文字翻譯視窗，放開滑鼠時按住 ⌥。",
      en: "Press ⇧⌘1 and select an area to translate in place. Hold ⌥ as you release the mouse to open the text translator."
    )
  }

  static var settingsCustomizeShortcutButton: String {
    localized(zhHans: "修改快捷键…", zhHant: "修改快捷鍵…", en: "Customize Shortcut…")
  }

  static var settingsParallelModeToggle: String {
    localized(zhHans: "多服务并列对比", zhHant: "多服務並列對比", en: "Multi-Service Parallel Comparison")
  }

  static var settingsParallelModeHint: String {
    localized(
      zhHans: "文字翻译窗口会并列显示多个引擎的结果。图片翻译默认只使用首个引擎，可在图上方切换。",
      zhHant: "文字翻譯視窗會並列顯示多個引擎的結果。圖片翻譯預設只使用首個引擎，可在圖片上方切換。",
      en: "Compare multiple engines in the text translator. Image translation uses the first engine by default. Switch engines above the image."
    )
  }

  static var addProviderOrLocalModelButton: String {
    localized(zhHans: "+ 添加服务商 / 本机模型…", zhHant: "+ 新增服務商 / 本機模型…", en: "+ Add Provider / Local Model…")
  }

  static var addProviderTileTitle: String {
    localized(zhHans: "添加服务商 / 本机模型…", zhHant: "新增服務商 / 本機模型…", en: "Add Provider / Local Model…")
  }

  static var presetQuickFillMenuTitle: String {
    localized(zhHans: "快速填入常用服务商 / 本机模型", zhHant: "快速填入常用服務商 / 本機模型", en: "Quick Fill Provider / Local Preset")
  }

  static var presetSearchPlaceholder: String {
    localized(zhHans: "搜索服务商、模型或端口…", zhHant: "搜尋服務商、模型或連接埠…", en: "Search providers, models, or ports…")
  }

  static var presetFieldName: String {
    localized(zhHans: "显示名称", zhHant: "顯示名稱", en: "Name")
  }

  static var presetFieldProtocol: String {
    localized(zhHans: "接口协议", zhHant: "接口協議", en: "Protocol")
  }

  static var presetProtocolOpenAI: String {
    localized(zhHans: "OpenAI 兼容 (/chat/completions)", zhHant: "OpenAI 兼容 (/chat/completions)", en: "OpenAI-Compatible (/chat/completions)")
  }

  static var presetProtocolAnthropic: String {
    localized(zhHans: "Anthropic 原生 (/v1/messages)", zhHant: "Anthropic 原生 (/v1/messages)", en: "Anthropic Messages (/v1/messages)")
  }

  static var presetFieldBaseURL: String {
    localized(zhHans: "接口地址", zhHant: "接口位址", en: "Base URL")
  }

  static var presetFieldModel: String {
    localized(zhHans: "模型标识", zhHant: "模型標識", en: "Model")
  }

  static var presetModelIDPlaceholder: String {
    localized(zhHans: "输入或拉取模型 ID", zhHant: "輸入或拉取模型 ID", en: "Enter or fetch model ID")
  }

  static var presetFieldAPIKey: String {
    localized(zhHans: "API 密钥", zhHant: "API 金鑰", en: "API Key")
  }

  static var presetGetKeyLink: String {
    localized(zhHans: "获取 Key ↗", zhHant: "獲取 Key ↗", en: "Get Key ↗")
  }

  static var presetNoKeyRequiredHint: String {
    localized(zhHans: "免 API Key，开箱直连（如需自定义鉴权令牌也可填写）", zhHant: "免 API Key，開箱直連（如需自訂權杖亦可填寫）", en: "No API key required (optional token supported)")
  }

  static var presetTestConnectionButton: String {
    localized(zhHans: "测试连接", zhHant: "測試連線", en: "Test Connection")
  }

  static var presetTestingConnection: String {
    localized(zhHans: "测试中…", zhHant: "測試中…", en: "Testing…")
  }

  static func presetTestSucceeded(ms: Int, preview: String) -> String {
    let trimmed = preview.trimmingCharacters(in: .whitespacesAndNewlines)
    let snippet = trimmed.isEmpty ? "OK" : String(trimmed.prefix(32))
    return localized(
      zhHans: "连接成功（\(ms) ms）· \(snippet)",
      zhHant: "連線成功（\(ms) ms）· \(snippet)",
      en: "Connected (\(ms) ms) · \(snippet)"
    )
  }

  static var presetAddEndpointButton: String {
    localized(zhHans: "添加接口", zhHant: "新增接口", en: "Add Endpoint")
  }

  static func presetLoadedModelsCount(_ count: Int) -> String {
    localized(
      zhHans: "已从服务端拉取 \(count) 个可用模型。",
      zhHant: "已從服務端拉取 \(count) 個可用模型。",
      en: "Loaded \(count) models from server."
    )
  }

  static func presetLocalRunningBadge(_ count: Int) -> String {
    if count > 0 {
      return localized(zhHans: "运行中 · \(count)", zhHant: "運行中 · \(count)", en: "Live · \(count)")
    }
    return localized(zhHans: "运行中", zhHant: "運行中", en: "Live")
  }

  static var editEndpointMenuAction: String {
    localized(zhHans: "编辑此接口…", zhHant: "編輯此接口…", en: "Edit Endpoint…")
  }

  static var removeEndpointMenuAction: String {
    localized(zhHans: "删除此接口", zhHant: "刪除此接口", en: "Remove Endpoint")
  }

  static var aiPaneTranslateTitle: String {
    localized(zhHans: "截图翻译", zhHant: "截圖翻譯", en: "Snip Translate")
  }

  static var aiPaneModelsTitle: String {
    localized(zhHans: "AI 模型", zhHant: "AI 模型", en: "AI Models")
  }

  static var aiPaneSpeechTitle: String {
    localized(zhHans: "语音字幕", zhHant: "語音字幕", en: "Speech & Captions")
  }

  static var settingsQuickAndPairCardTitle: String {
    localized(zhHans: "快捷与互译语言", zhHant: "快捷與互譯語言", en: "Shortcut & Language Pair")
  }

  static var settingsCompactShortcutTitle: String {
    localized(zhHans: "快捷键", zhHant: "快捷鍵", en: "Shortcut")
  }

  static var settingsCompactModifyButton: String {
    localized(zhHans: "修改", zhHant: "修改", en: "Modify")
  }

  static var settingsShortcutDisabledBadge: String {
    localized(zhHans: "未设置", zhHant: "未設定", en: "Not Set")
  }

  static var settingsLanguagePairRowTitle: String {
    localized(zhHans: "默认互译语言", zhHant: "預設互譯語言", en: "Default Language Pair")
  }

  @MainActor
  static func settingsLanguagePairRowSubtitle(
    primary: TranslationLanguage,
    secondary: TranslationLanguage,
    fixedTarget: TranslationLanguage?
  ) -> String {
    if let fixedTarget {
      return localized(
        zhHans: "当前已在高级设置锁定固定译为\(fixedTarget.displayName)。",
        zhHant: "目前已在進階設定鎖定固定譯為\(fixedTarget.displayName)。",
        en: "Currently locked to always translate into \(fixedTarget.displayName)."
      )
    }
    if primary.identifier.hasPrefix("zh") && secondary.identifier.hasPrefix("en") {
      return localized(
        zhHans: "识别到中文自动译为英语，识别到外语自动译为中文。",
        zhHant: "識別到中文自動譯為英語，識別到外語自動譯為中文。",
        en: "Automatically translates Chinese into English, and foreign text into Chinese."
      )
    }
    return localized(
      zhHans: "识别到\(primary.displayName)自动译为\(secondary.displayName)，识别到外语自动译为\(primary.displayName)。",
      zhHant: "識別到\(primary.displayName)自動譯為\(secondary.displayName)，識別到外語自動譯為\(primary.displayName)。",
      en: "Automatically translates \(primary.displayName) into \(secondary.displayName), and other languages into \(primary.displayName)."
    )
  }

  static var settingsServiceCardTitle: String {
    localized(zhHans: "翻译服务", zhHant: "翻譯服務", en: "Translation Service")
  }

  static var settingsCurrentServiceRowTitle: String {
    localized(zhHans: "当前翻译服务", zhHant: "目前翻譯服務", en: "Current Service")
  }

  static var settingsOptionFreeGoogleRecommended: String {
    localized(
      zhHans: "Google 免费翻译（免配置，推荐）",
      zhHant: "Google 免費翻譯（免設定，推薦）",
      en: "Google Free Translate (Zero Setup, Recommended)"
    )
  }

  static var settingsOptionFreeBilibiliZeroKey: String {
    localized(
      zhHans: "B 站翻译模型（免费免 Key）",
      zhHant: "B 站翻譯模型（免費免 Key）",
      en: "Bilibili Index-Translate (Free, No Key)"
    )
  }

  static var settingsOptionAppleSystem: String {
    localized(zhHans: "Apple 系统翻译", zhHant: "Apple 系統翻譯", en: "Apple System Translation")
  }

  static var settingsOptionFollowDefaultAI: String {
    localized(zhHans: "跟随默认 AI 模型", zhHant: "跟隨預設 AI 模型", en: "Follow Default AI Model")
  }

  static var settingsAddLLMButton: String {
    localized(zhHans: "+ 添加大模型…", zhHant: "+ 新增大模型…", en: "+ Add Model…")
  }

  static func settingsParallelActiveLabel(_ count: Int) -> String {
    localized(
      zhHans: "已开启 \(count) 个服务并列对比",
      zhHant: "已開啟 \(count) 個服務並列對比",
      en: "\(count) services active in parallel"
    )
  }

  static var settingsRestoreSingleServiceButton: String {
    localized(zhHans: "恢复单服务", zhHant: "恢復單服務", en: "Single Service")
  }

  static var settingsFreeServiceReadySubtitle: String {
    localized(
      zhHans: "免配置开箱即用，无需填写 API Key。",
      zhHant: "免設定開箱即用，無需填寫 API Key。",
      en: "Works out of the box with no API key required."
    )
  }

  static var settingsFollowDefaultAISubtitle: String {
    localized(
      zhHans: "自动共用「AI 模型」分栏中设置的默认模型。",
      zhHant: "自動共用「AI 模型」分欄中設定的預設模型。",
      en: "Shares the default model configured in the AI Models tab."
    )
  }

  static var settingsAdvancedDisclosureTitle: String {
    localized(
      zhHans: "高级翻译选项（多服务同时对比、目标语言策略、终端智能体）",
      zhHant: "進階翻譯選項（多服務同時對比、目標語言策略、終端智能體）",
      en: "Advanced Translation (Multi-Service Comparison, Target Policy, Agent CLIs)"
    )
  }

  static var settingsTargetStrategySectionTitle: String {
    localized(zhHans: "目标语言策略", zhHant: "目標語言策略", en: "Target Language Policy")
  }

  static var settingsAutoBidirectionalRecommended: String {
    localized(zhHans: "自动双向互译（推荐）", zhHant: "自動雙向互譯（推薦）", en: "Auto Bidirectional (Recommended)")
  }

  static func settingsFixedTargetOption(_ languageName: String) -> String {
    localized(
      zhHans: "固定译为 \(languageName)",
      zhHant: "固定譯為 \(languageName)",
      en: "Always Translate to \(languageName)"
    )
  }

  static var settingsDeveloperCLISectionTitle: String {
    localized(
      zhHans: "本机终端智能体翻译（开发者）",
      zhHant: "本機終端智能體翻譯（開發者）",
      en: "Local Terminal Agent Translation (Developer)"
    )
  }

  static var settingsConfigureCLIButton: String {
    localized(zhHans: "配置", zhHant: "設定", en: "Configure")
  }

  static var settingsCollapseCLIButton: String {
    localized(zhHans: "收起", zhHant: "收起", en: "Done")
  }

  static var aiDefaultModelCardTitle: String {
    localized(zhHans: "默认模型", zhHant: "預設模型", en: "Default Model")
  }

  static var aiDefaultModelRowTitle: String {
    localized(zhHans: "默认 AI 模型", zhHant: "預設 AI 模型", en: "Default AI Model")
  }

  static var aiDefaultModelRowSubtitle: String {
    localized(
      zhHans: "标注问答、图片理解和翻译可共用这里的默认模型；不配置也能直接使用免费翻译与系统文字识别。",
      zhHant: "標註問答、圖片理解和翻譯可共用這裡的預設模型；不設定也能直接使用免費翻譯與系統文字識別。",
      en: "Shared by Annotate Q&A, image understanding, and translation. Free translation and built-in OCR work without configuring a model."
    )
  }

  static var aiOptionAutomaticRecommended: String {
    localized(zhHans: "自动（推荐）", zhHant: "自動（推薦）", en: "Automatic (Recommended)")
  }

  static var aiOptionAppleIntelligenceLocal: String {
    localized(
      zhHans: "Apple Intelligence（本机）",
      zhHant: "Apple Intelligence（本機）",
      en: "Apple Intelligence (On-Device)"
    )
  }

  static var aiModelServicesCardTitle: String {
    localized(zhHans: "模型服务", zhHant: "模型服務", en: "Model Services")
  }

  static var aiAddProviderButton: String {
    localized(zhHans: "+ 添加服务商…", zhHant: "+ 新增服務商…", en: "+ Add Provider…")
  }

  static var aiEmptyServicesTitle: String {
    localized(
      zhHans: "暂未添加大模型服务",
      zhHant: "暫未新增大模型服務",
      en: "No Model Services Added Yet"
    )
  }

  static var aiEmptyServicesSubtitle: String {
    localized(
      zhHans: "日常免费翻译与系统文字识别无需配置；如需接入 DeepSeek、Claude、GPT 或本机模型，可一键选择预设：",
      zhHant: "日常免費翻譯與系統文字識別無需設定；如需接入 DeepSeek、Claude、GPT 或本機模型，可一鍵選擇預設：",
      en: "Free translation and built-in OCR require zero setup. Pick a popular preset below to connect an LLM or local server:"
    )
  }

  static var aiQuickAddDeepSeek: String {
    "+ DeepSeek"
  }

  static var aiQuickAddTokenDance: String {
    localized(zhHans: "+ 词元跳动", zhHant: "+ 詞元跳動", en: "+ TokenDance")
  }

  static var aiQuickAddSiliconFlow: String {
    localized(zhHans: "+ 硅基流动", zhHant: "+ 硅基流動", en: "+ SiliconFlow")
  }

  static var aiQuickAddLocal: String {
    localized(zhHans: "+ Ollama / Magpie 本机", zhHant: "+ Ollama / Magpie 本機", en: "+ Ollama / Magpie Local")
  }

  static var aiEndpointEditButton: String {
    localized(zhHans: "编辑", zhHant: "編輯", en: "Edit")
  }

  static var aiEndpointDeleteButton: String {
    localized(zhHans: "删除", zhHant: "刪除", en: "Delete")
  }

  static var aiEndpointDefaultBadge: String {
    localized(zhHans: "默认", zhHant: "預設", en: "Default")
  }

  static var aiAdvancedDisclosureTitle: String {
    localized(
      zhHans: "高级设置（按功能指定模型、终端智能体 CLI、隐私与超时）",
      zhHant: "進階設定（按功能指定模型、終端智能體 CLI、隱私與逾時）",
      en: "Advanced AI Settings (Per-Feature Routing, Agent CLIs, Privacy & Timeout)"
    )
  }

  static var aiFeatureOverrideCardTitle: String {
    localized(zhHans: "按功能分别指定模型", zhHant: "按功能分別指定模型", en: "Override Model by Feature")
  }

  static var aiAppleAndEditorCardTitle: String {
    localized(zhHans: "本机智能与编辑器面板", zhHant: "本機智能與編輯器面板", en: "On-Device Intelligence & Editor Panel")
  }

  static var aiDeveloperCLICardTitle: String {
    localized(zhHans: "本机终端智能体 CLI（开发者）", zhHant: "本機終端智能體 CLI（開發者）", en: "Local Terminal Agent CLIs (Developer)")
  }

  static var presetPopularSectionTitle: String {
    localized(zhHans: "常用推荐", zhHant: "常用推薦", en: "Popular & Recommended")
  }

  static var presetAdvancedEndpointDisclosure: String {
    localized(
      zhHans: "修改名称与接口地址（高级）",
      zhHant: "修改名稱與接口位址（進階）",
      en: "Customize Name & Base URL (Advanced)"
    )
  }

  static var presetZeroKeyBadge: String {
    localized(
      zhHans: "本机直连 / 免配置服务，无需填写 API Key",
      zhHant: "本機直連 / 免設定服務，無需填寫 API Key",
      en: "Direct local or free service — no API key required"
    )
  }

  static var presetSelectModelLabel: String {
    localized(zhHans: "选择模型", zhHant: "選擇模型", en: "Select Model")
  }

  static var presetManualModelOption: String {
    localized(zhHans: "手动输入模型名…", zhHant: "手動輸入模型名…", en: "Enter Model Name Manually…")
  }

  static var presetFetchModelsButton: String {
    localized(zhHans: "获取模型列表", zhHant: "獲取模型列表", en: "Fetch Models")
  }

  static var presetSetAsDefaultCheckbox: String {
    localized(zhHans: "同时设为默认模型", zhHant: "同時設為預設模型", en: "Also set as default AI model")
  }

  static var presetSaveAndEnableButton: String {
    localized(zhHans: "保存并启用", zhHant: "儲存並啟用", en: "Save & Enable")
  }

  static var speechDefaultCardTitle: String {
    localized(zhHans: "默认字幕识别", zhHant: "預設字幕識別", en: "Default Caption Recognition")
  }

  static var speechDefaultRecognizerTitle: String {
    localized(zhHans: "视频字幕识别方式", zhHant: "影片字幕識別方式", en: "Video Caption Recognizer")
  }

  static var speechDefaultRecognizerSubtitle: String {
    localized(
      zhHans: "录屏剪辑自动生成字幕时使用的识别引擎；推荐本机离线模型，免 Key 且音频不出本机。",
      zhHant: "錄屏剪輯自動生成字幕時使用的識別引擎；推薦本機離線模型，免 Key 且音訊不出本機。",
      en: "Default speech recognizer for Video Editor captions. Local offline models need no API key and keep audio on your Mac."
    )
  }

  static var speechLocalModelsCardTitle: String {
    localized(zhHans: "本机离线语音模型", zhHant: "本機離線語音模型", en: "Local Offline Speech Models")
  }

  static var speechRescanButton: String {
    localized(zhHans: "重新扫描", zhHant: "重新掃描", en: "Rescan")
  }

  static var speechAdvancedDisclosureTitle: String {
    localized(
      zhHans: "高级语音识别（云端语音接口、逐词时间轴对齐、国内镜像加速）",
      zhHant: "進階語音識別（雲端語音接口、逐詞時間軸對齊、鏡像加速）",
      en: "Advanced Speech Options (Cloud ASR APIs, Word Alignment & Mirror Download)"
    )
  }

  static var speechCloudCardTitle: String {
    localized(zhHans: "云端语音识别接口", zhHant: "雲端語音識別接口", en: "Cloud Speech Recognition APIs")
  }

  static var speechOptionsCardTitle: String {
    localized(zhHans: "对齐与下载设置", zhHant: "對齊與下載設定", en: "Alignment & Download Options")
  }
}
