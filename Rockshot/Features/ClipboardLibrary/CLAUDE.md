# ClipboardLibrary/（界面层）
> L2 | 父级: /CLAUDE.md

剪贴板面板：全局快捷键 ⌘⇧V 唤出的非激活浮动面板。
面板不抢焦点，前台应用保持前台，回车即可粘贴回原位置。
界面只依赖 Services/ClipboardLibrary 与 HistoryWindowController，不直接读写数据库。

成员清单
ClipboardPanelController.swift: 单例与 ClipboardPanel(NSPanel, borderless, nonactivating)；窗口层级设为 .popUpMenu - 2（置顶 -1），高于 AnnotateWindow（.floating + 1）、钉图窗（.floating + 2）及 .statusBar 浮窗，唤出时发出 clipboardPanelWillShow 让选区行内标注退让，同时低于右键菜单（.popUpMenu）；外部拖拽期间 beginExternalDrag / endExternalDrag 将面板淡出至透明穿透而不销毁拖拽源视图，拖完按置顶态自动收起或恢复；默认 880×600、最小 600×400；拖边缩放、拖顶栏移动后记住窗口（clipboardLibrary.panelFrame）；唤出时重置为“全部”、清空筛选与多选并触发 enforceRetentionDays 与 reconcileDeletedFiles 清理过期及磁盘已删条目；失去 key 时先检查 isVisible 与 !isExternalDragActive，防止隐藏或拖出途中误关；全局快捷键支持 Maccy 式按住/连按/方向键循环选中（仅在修饰键仍按住时激活，杜绝快按残留态）、松开修饰键复制并关闭；拦截 ⌘Q / ⌘W 关闭面板（不退出驻留应用）、⌘, 直达设置、⌘E 打开标注器、⌘R 在访达中显示；中文输入法组字态（hasMarkedText）放行全部按键；非多选态有搜索词时首次 ⌘A 先全选搜索词；⌘⇧S 加入粘贴栈、⌘⇧E 放入中转架、⌘⇧L 连续收集、⌘⇧C AI 优化图、⌘⇧M Markdown
ClipboardPanelViewModel.swift: 合并 Clip 与截图（含收藏态，并过滤已删与磁盘失效条目）为按天分组的 feed，并监听 includeCaptures 偏好变更；提供 reconcileDeletedFiles() 在面板打开时同步删除已不存在的截图与本地文件剪贴；数据变化时为每条建索引（分类集合 + 折叠全文 + 来源键）；分类、标签、来源、搜索四路筛选；焦点移动（上下键按 gridColumns 跳行，⇧ 扩选，stepFocusLinear 供快捷键循环）；多选模式（isSelectionMode、toggleSelection 复选框直点单选不带入旧焦点、⌘ 切换、⇧ 连选、⌘A 全选）；收藏同时支持 Clip 与截图；openInEditor 支持截图、任意复制图片（物化进 AnnotateManager）及任意复制视频文件（直进 VideoEditorManager）；持有可注入 fileRevealer 供访达定位单测；删除一条直接删、多条经 pendingDeletion 确认；灯箱在当前结果的图片间切换；筛选改走 ClipSmartQuery
ClipboardPanelViewModel+DragAndReveal.swift: 原生文件拖出、放入中转架与访达显示扩展（resolvableFileURLs / dragItems / dragPayload / addToDropShelf / canRevealInFinder / reveal / revealFileURLs），支持多文件剪贴全量保序解析、多选合并保序拖出、任意图片/视频/文件/纯文本一键寄存至右侧临时中转架、纯位图物化后在访达中显示，以及未置顶时先关面板再唤起访达
ClipboardPanelView.swift: 顶栏 = 搜索框（含智能令牌提示）+ 来源 App 菜单 + 多选开关 + 连续收集开关 + 组合式网格/列表切换与工具按钮 + 齿轮菜单（收录模式与 1 天/1 周/1 个月/无限保留时长切换）；搜索框下方按需显示 ClipSmartTokenBar，空白处是 ClipboardPanelDragArea 拖动区；侧栏分组：资料库 / 内容 / 媒体 / 文件 / 标签；按天分组网格/列表、多选操作栏（含加入粘贴栈、放入中转架、拼图对比、单图智能切图）与预览/灯箱/标签编辑/确认弹窗浮层
ClipboardPanelChromeViews.swift: 从 ClipboardPanelView.swift 拆出的面板外壳与辅助控件（固定高度零抖动置顶日期头 ClipSectionHeader、顶栏工具按钮 ClipToolbarIconButton / ClipLayoutSegmentButton、标签过滤胶囊 ClipFilterChip、侧栏分类行 ClipSidebarRowButton、快捷键循环胶囊 ClipHotkeyCyclingBar、自定义确认弹窗 ClipConfirmDialog、顶栏拖动区 ClipboardPanelDragArea）
ClipboardPanelResizeHandles.swift: 无边框窗口的缩放层。四边 6pt、四角 16pt 的近透明抓手（alpha 0 会点穿），自算新尺寸、钉住对边，松手写回记住的窗口
ClipboardPanelGeometry.swift: 纯几何规则：默认/最小尺寸、唤出位置（恢复或夹到屏内）、卡片最小宽 210 切列，1–6 列
ClipCardView.swift: 网格卡片、ClipCardActions、ClipSelectionCheckbox（可点击多选框）、ClipHoverButton（支持悬停高亮色）、ClipPressStyle（按压态）、⌘1…⌘9 键帽（ClipShortcutHint）、去重累计次数微徽章（ClipReuseCountBadge）、就地复制反馈（ClipCopiedBadge）、标签胶囊、来源应用图标；采用 Shared/Components/NativeFileDragSourceView 原生 AppKit NSDraggingSource 拖出并以 excludedInteractiveRects 精确避让复选框与悬停动作按钮。严守零悬停抖动原则
ClipVisualStyle.swift: 从 ClipCardView.swift 拆出的视觉规则与缩略图缓存（ClipVisualStyle、ClipThumbnailCache，监听 captureHistoryFileDidChange 自动失效；未缓存的截图/视频/GIF 走后台 HistoryThumbnailGenerator 或 AVAssetImageGenerator 异步抽帧并缓存视频时长与分辨率，零主线程 5K 解码；图片剪贴缺缩略图时后台调 ClipPayloadStore.ensureThumbnail 补一次）
ClipRowView.swift: 剪贴板列表行视图（从 ClipCardView.swift 拆出），同样覆盖 NativeFileDragSourceView 并排除左右按钮热区，支持图片与复制视频缩略图、去重累计次数微徽章、行首多选框与右侧悬停复制/收藏/删除按钮
ClipPreviewView.swift: 空格与点击播放按钮打开的大预览（元数据展示来源/时间/尺寸/去重累计次数，支持录屏与任意复制视频文件的自动内联 AVPlayer 播放及上下键切视频、底栏一键在访达中显示与在编辑器中打开、多文件列表逐条访达定位与单文件原生拖出、文本、颜色值、识别文字）与标签编辑器
ClipLightboxView.swift: 图片灯箱，盖住整个面板。空格或卡片右下角放大按钮打开；← → 在当前结果的图片间切换；双击或按钮在适合窗口与实际大小（按屏幕缩放折算）间切换；原图在后台线程解码，先显示缩略图

ClipboardPanelViewModel+PasteStack.swift: 粘贴栈与 AI 复制动作扩展；addToPasteStack 按从旧到新入栈，toggleLiveCollect 切换连续收集，copyAIOptimizedImage 异步缩放，copyMarkdown 导出 Markdown
ClipboardPanelViewModel+CaptureGuard.swift: 准入守卫交互扩展；来源应用就地拉黑与仅屏蔽图片、30 分钟定时暂停、忽略下一次复制与仅清理外部图片
ClipItemContextMenu.swift: 从 ClipboardPanelView.swift 拆出的右键菜单；任意文本/代码/富文本与图片/截图均提供一键「翻译」（唤起 Bob 式悬浮翻译窗），图片/截图提供「复制为 AI 优化图 (≤1568px)」，非纯文本提供「复制为 Markdown」，所有可物化图片/截图/视频/本地文件统一按 canRevealInFinder 提供「在访达中显示」，外部剪贴提供来源应用收录规则子菜单，支持批量「加入粘贴栈」与「放入中转架」
ClipSmartTokenBar.swift: 搜索框下方的斜杠令牌补全胶囊条；独立 Button 架构，点击补全令牌并回到搜索框
ClipboardStackStrings.swift: L10n.ClipboardLibrary 的粘贴栈、AI 复制与智能搜索占位文案扩展（对应 ClipboardLibrary.xcstrings）
ClipboardCaptureGuardStrings.swift: L10n.ClipboardLibrary 的收录模式、保留时长四档与提示、去重累计次数、类型体积门槛、应用图片过滤、定时暂停、清理图片与放入中转架文案扩展（计算属性支持实时切语言）
PasteQueuePanelController.swift: 粘贴栈 HUD 窗口层（borderless + nonactivating NSPanel，.popUpMenu - 3），鼠标所在屏底部居中并记住位置；activate() 订阅 PasteQueueManager 活跃态自动显隐
PasteQueuePillView.swift: 粘贴栈浮动 Liquid Glass 胶囊；显示下一项缩略图/图标、[n/N] 进度、顺序/逆序切换、粘贴下一项（无权限回退复制下一项）/跳过/清空/连续收集/关闭
ClipboardPanelFeedIndex.swift: 剪贴与截图混合流的 O(1) 增量索引与文件存在性短期缓存（ClipFeedIndexCache），避免单条微改触发全表 ICU 变音折叠与磁盘 stat
ClipboardPanelViewModel+SmartActions.swift: 灵动动作与高惊喜组件扩展（即敲即算结果条、OCR 命中透视徽章、净链/脱敏/JSON/即时 OCR 提字、全色域一键复制工作台、多选送入 Bento 拼图对比、长图切片与自适应快捷键 HUD）

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
