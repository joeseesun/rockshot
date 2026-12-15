# Features/Preferences/
> L2 | 父级: /CLAUDE.md

设置窗口。结构照 Subcast：左栏 7 个分区，右侧一页竖排该分区的设置块。
每个分区的首块常开，其余块折叠成一行，展开后才渲染内容。

## 为什么这样设计

旧版用 NavigationSplitView + Form(.grouped) + 16 个页 + 搜索索引 + 动画预览，切页和滚动都卡。
- Form 在 macOS 上由 NSTableView 承载，行多就卡。现在用 PrefForm / PrefSection 画卡片（纯 VStack）。
- 动画预览（截图、标注、菜单栏、钉图缩放）会常驻渲染，已删除。
- 搜索与 16 页合并成 7 个分区；不常用的块折叠，默认不渲染。
- 窗口没有工具栏。块内的总开关和操作按钮放在块顶的第一张卡片里。

## 导航

PreferencesTab 是 16 个设置块，外部模块只用它跳转：
`PreferencesWindowController.shared.show(tab:pane:)`、`PreferencesNavigationState.shared.reveal(tab:pane:setting:)`。
PreferencesSection 是侧栏分区，由 `tabs` 决定包含哪些块。调整分区只改 `PreferencesSection.tabs`。

| 分区 | 块（首块常开） |
|---|---|
| 通用 | general, permissions, menuBar |
| 截图与录屏 | capture, quickAccess, annotate |
| 剪贴板 | clipboard, history |
| 中转架 | dropShelf |
| 快捷键 | shortcuts |
| AI 与翻译 | ai, translate |
| 高级 | advanced, cloud, automations, commandLine |
| 关于 | about |

## 成员清单

PreferencesView.swift: 根视图 + PreferencesDetailPane（复用 ScrollView，切页不重建滚动容器）；宽窗/全屏下内容列（720pt）居中展示；按 revealRequest 滚动到块或 SettingRow；含 PreferencesFoldBlock 折叠行。
PreferencesWindowController.swift: 窗口唯一入口，管理激活策略；使用 .fullScreenPrimary 与 frameAutosaveName 支持自由缩放、全屏与尺寸记忆；NSHostingView.sizingOptions = [] 消除缩放卡顿；关窗即拆 SwiftUI 层级。
PreferencesManager.swift / PreferencesProviding.swift: 偏好读写服务，与界面无关。
Models/PreferencesNavigationState.swift: PreferencesSection、PreferencesTab、PreferencesRevealRequest、导航状态（分区、展开集合、跳转、行闪烁）。
Models/PreferencesSearchCatalog.swift: 全局设置检索目录，覆盖全部 8 个分区、折叠块与核心设置行（支持中英文多词检索并直连 reveal 跳转）。
Models/PreferencesUpdateStatus.swift: 在线更新状态源。UpdaterManager 委托回调写入；侧栏小点与关于页读取。
Models/PreferencesKeys.swift: 全部 UserDefaults 键及 AreaSelectionStyleOption（instant 默认松手即拍 / floating 悬浮工具条）。
Models/AboutContributor.swift / CloudShareLinkStyle.swift / CloudUploadFloatingPosition.swift / PreferencesOCRModelListViewModel.swift: 各块的数据模型。
Components/PreferencesForm.swift: PrefForm、PrefSection（构造器与 SwiftUI Section 对应）、小号 switch 样式。新设置页一律用它，禁止 Form(.grouped)。
Components/PreferencesAnnotateSettingsView.swift: 标注页。工具分组含「记住上次使用的工具」（默认关闭）、「默认标注工具」（默认选择模式）、「开窗默认展开左侧美化栏」（默认关闭）、「工具栏工具」（打开 AnnotateToolbarCustomizeSheet）、「截图并标注工具栏」位置（annotate.inlineToolbarSide：above / below，放不下时换侧）与「截图并标注复制后退出」（annotate.closeAfterInlineCopy，默认开启）。
Components/PreferencesSettingRow.swift: SettingRow（标题、ⓘ 提示、右侧控件；跳转锚点 = 标题）。
Components/PreferencesSidebarView.swift: 左栏，顶部全局搜索框（⌘F 聚焦、Esc 清空）+ 8 个分区单色图标与文字，↑↓ 切换，「关于」有更新小点。
Components/PreferencesDropShelfSettingsView.swift: 独立「中转架」设置页，集中管理晃两下/按空格/菜单栏 Dropzone/右缘磁吸/拖起自动弹出、自动收边与默认锁定开关。
Components/PreferencesAppIconPickerSection.swift: 通用页「应用图标」卡片网格（4 款新图标 + 隐藏怀旧像素 R 彩蛋）、三阶实时解锁进度面板、菜单栏图标联动开关与战绩卡入口。
Components/AppIconStatsCardSheet.swift: 1200×630 个人战绩海报预览、复制图片/保存 PNG/分享到 X/复制安利文案弹窗，完成分享动作后立即解锁「工程蓝图」图标。
Components/PreferencesAboutSettingsView.swift: 关于页：版本与在线更新、动态应用图标（连点 8 次触发「经典像素 R」彩蛋）、更新选项、公众号与赞赏二维码（Assets: AboutWechatQR、AboutRewardQR）、链接、隐私说明。
Components/PreferencesIconTile.swift: 深色图标块与配色，供快捷键、云上传、自动化卡片标题使用。
Components/PreferencesPageHero.swift: PreferencesExpandableCardHeader（快捷键块的可展开卡片标题）。
Components/Preferences*SettingsView.swift: 各设置块内容，每个文件一个块（其中 PreferencesPermissionsSettingsView 与引导页共用 RockshotPermissionCenter，分核心必需与智能增强两组并实时轮询开关状态；PreferencesCaptureSettingsView 录屏分栏含智能自动缩放与后台自动字幕开关）。
Components/PreferencesAISettingsView.swift / PreferencesAIAgentCLIRow.swift: AI 与翻译分区的三栏分段主视图（截图翻译 · AI 模型 · 语音字幕）、SubCast 风格极简默认模型/服务商卡片及高级渐进式披露（含终端 Agent CLI 展开配置行）。
Components/PreferencesAIModelHubSections.swift: 按功能分别指定模型（高级路由矩阵）与语音字幕子页（默认字幕识别、本机离线语音模型及折叠云端语音识别接口）。
Components/PreferencesAIProviderPresetSheet.swift: 渐进式服务商与本机模型预设弹窗（在线本机服务置顶并自动选中、账号登录分组、浏览器一键授权、搜索过滤、单下拉框模型选择、高级接口地址折叠与一键跨翻译/AI 标注启用），供 AI 模型与截图翻译共用。
Components/PreferencesAIOAuthControls.swift: 浏览器 OAuth 共享控件。AIProviderOAuthController 持有进行中的授权并负责取消释放端口；账号登录卡、中转平台授权按钮与本机在线发现横幅供预设弹窗、自定义接口弹窗与 AI 模型页共用。
Components/PreferencesTranslateSettingsView.swift / PreferencesTranslateAgentCLIDetailCard.swift: 截图翻译子页（内嵌可直录快捷键、同行互译语言对、单行翻译服务选择、高级折叠多服务对比/目标语言策略/Agent CLI 试译），支持深链跳转 Shortcuts 块并自动展开对应折叠卡片。
Components/PreferencesClipboardAppFilterSection.swift: 剪贴板设置块的来源应用黑白名单与「仅跳过图片应用」（含本机已装大图应用一键胶囊）组件。
Components/其余文件: 各块的子组件与弹窗（快速访问预览卡、云凭据导入导出、自定义 OCR 模型、上传器编辑等）。
Components/CustomUploader/: 自定义 HTTP 上传器的列表与编辑弹窗。

## 规则

- 新设置项：放进对应块的 PrefSection，用 SettingRow。需要被外部跳转定位时，标题即锚点。
- 弹窗（sheet）里可以继续用 SwiftUI Form；内嵌在页面里的内容一律用 PrefForm / PrefSection。
- Picker / Menu 里的 Section 是菜单分组，保持 SwiftUI Section。
- 文案放 Shared/Localization/L10n+PreferencesShell.swift，键前缀 preferences-general.shell.，翻译写入 Settings.xcstrings。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
