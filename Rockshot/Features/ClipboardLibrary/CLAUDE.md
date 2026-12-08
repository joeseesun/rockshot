# ClipboardLibrary/（界面层）
> L2 | 父级: /CLAUDE.md

剪贴板面板：全局快捷键 ⌘⇧V 唤出的非激活浮动面板。
面板不抢焦点，前台应用保持前台，回车即可粘贴回原位置。
界面只依赖 Services/ClipboardLibrary 与 HistoryWindowController，不直接读写数据库。

成员清单
ClipboardPanelController.swift: 单例与 ClipboardPanel(NSPanel, borderless, nonactivating)；窗口层级设为 .popUpMenu - 2（置顶 -1），高于 AnnotateWindow（.floating + 1）、钉图窗（.floating + 2）及 .statusBar 浮窗，唤出时发出 clipboardPanelWillShow 让选区行内标注退让，同时低于右键菜单（.popUpMenu）；由单窗口级 ClipPanelTrackingContainerView + sendEvent 驱动 ClipPanelPointerTracker（滚轮冻结悬停、隐藏清空悬停）；外部拖拽期间 beginExternalDrag / endExternalDrag 将面板淡出至透明穿透而不销毁拖拽源视图，拖完按置顶态自动收起或恢复；默认 880×600、最小 600×400；拖边缩放、拖顶栏/底部状态栏/侧栏与空状态空白移动后记住窗口（clipboardLibrary.panelFrame）；唤出时重置为“全部”、清空筛选与多选并触发 enforceRetentionDays 与 reconcileDeletedFiles 清理过期及磁盘已删条目；失去 key 时先检查 isVisible 与 !isExternalDragActive，防止隐藏或拖出途中误关；全局快捷键支持 Maccy 式按住/连按/方向键循环选中（仅在修饰键仍按住时激活，杜绝快按残留态）、松开修饰键复制并关闭；拦截 ⌘Q / ⌘W 关闭面板（不退出驻留应用）、⌘, 直达设置、⌘E 打开标注器、⌘R 在访达中显示；中文输入法组字态（hasMarkedText）放行全部按键；非多选态有搜索词时首次 ⌘A 先全选搜索词；⌘⇧S 加入粘贴栈、⌘⇧E 放入中转架、⌘⇧L 连续收集、⌘⇧C AI 优化图、⌘⇧M Markdown
ClipboardPanelViewModel.swift: 合并 Clip 与截图（含收藏态，并过滤已删与磁盘失效条目）为按天分组的 feed，并监听 includeCaptures 偏好变更；提供 reconcileDeletedFiles() 在面板打开时后台扫描磁盘、仅真发现缺失才回主线程删除已不存在的截图与本地文件剪贴（正常唤出零磁盘 I/O）；数据变化时为每条预建索引与 ClipDisplayMeta（displayMetaByID、shortcutIndices、O(1) 焦点表 flatIndexByID）；持有单窗口级 pointerTracker、零闭包抖动共享动作汇点 actionSink 及仅键盘触发的 scrollRequests；分类、标签、来源、搜索四路筛选；焦点移动（上下键按 gridColumns 跳行，⇧ 扩选，stepFocusLinear 供快捷键循环）；多选模式（isSelectionMode、toggleSelection 复选框直点单选不带入旧焦点、⌘ 切换、⇧ 连选、⌘A 全选）；收藏同时支持 Clip 与截图；openInEditor 支持截图、任意复制图片（物化进 AnnotateManager）及任意复制视频文件（直进 VideoEditorManager）；持有可注入 fileRevealer 供访达定位单测；删除一条直接删、多条经 pendingDeletion 确认；灯箱在当前结果的图片间切换；筛选改走 ClipSmartQuery
ClipboardPanelViewModel+DragAndReveal.swift: 原生文件拖出、放入中转架与访达显示扩展（resolvableFileURLs / dragItems / dragPayload / addToDropShelf / canRevealInFinder / reveal / revealFileURLs），支持多文件剪贴全量保序解析、多选合并保序拖出、任意图片/视频/文件/纯文本一键寄存至右侧临时中转架（保持面板打开便于连续收集）、纯位图物化后在访达中显示，以及未置顶时先关面板再唤起访达
ClipPanelPointerTracker.swift: 单窗口级指针悬停、焦点/侧栏悬停信号隔离、稀疏锚点列表几何插值、滚轮抑制与列表交互协调器（ClipPanelPointerTracker、ClipPanelFocusState、ClipSidebarHoverState、Equatable 全表唯一拖拽/点击/右键菜单及 CALayer 列表焦点框交互层 ClipFeedInteractionOverlayView）；resolveScrollViewIfNeeded 优先按覆盖层中心点精确匹配左侧主列表 NSScrollView（兼容分栏预览双滚动区）；用单例 hoveredID + 稀疏锚点精确插值与直驱 NSScrollView 焦点滚动替代数千个逐行 NSView/NSTrackingArea 与 ScrollViewReader
ClipboardPanelView.swift: 双层材质对比度架构（顶栏 54pt 与左侧栏 188pt 保持通透毛玻璃，右侧主内容井叠高可读对比底衬并以 0.5pt 细线分隔）；光学分组顶栏（搜索框限宽 420 + 来源菜单 + 柔性拖动区 + 4 枚状态开关组 + 网格/列表与列表分栏预览开关组 + 同轨 30×28 齿轮菜单）；列表/网格的卡片间隙与四周留白兼作窗口拖动区；列表模式 ≥ 520pt 内容宽时自动展开右侧 276pt Raycast 式实时分栏预览（ClipInspectorPaneContainerView），窄窗自动收起；右侧井底部常驻 28pt 状态与自适应快捷键栏（左侧总项数/保留期不订阅 focusState，右侧 ClipDockedShortcutHintsView 独立订阅 focusState），多选与快捷键循环时叠放底部浮层
ClipInspectorPaneView.swift: 列表模式右侧 Raycast 式实时分栏预览（ClipInspectorPaneContainerView 独立订阅 focusState，方向键切焦点左侧列表与侧栏 0 重算）；内部 0 个 NSTrackingArea、禁用 .textSelection(.enabled)，同步帧由 ClipDisplayMeta 0ms 直出文本/大色卡与一键多格式色值复制/内存缩略图/多文件清单/来源规格元数据表与底部粘贴·复制·中转架·访达快捷栏；高清图解码与灵动意图分析延迟 45ms 并在连按方向键时自动取消
ClipboardPanelChromeViews.swift: 从 ClipboardPanelView.swift 拆出的面板外壳与辅助控件（Equatable 固定高度零抖动置顶日期头 ClipSectionHeader、Equatable 隔离顶栏菜单 ClipPanelSourceMenuView / 同轨 30×28 表面 ClipPanelGearMenuView、单追踪区顶栏工具按钮 ClipToolbarIconButton / ClipLayoutSegmentButton、标签过滤胶囊 ClipFilterChip、Equatable 隔离侧栏 ClipPanelSidebarContainerView / ClipPanelSidebarView 与零追踪区且未选中零计数自动隐退的侧栏分类行 ClipSidebarRowButton、快捷键循环胶囊 ClipHotkeyCyclingBar、自定义确认弹窗 ClipConfirmDialog、顶栏/底栏/侧栏空白共用拖动区 ClipboardPanelDragArea）
ClipboardPanelResizeHandles.swift: 无边框窗口的缩放抓手与单窗口级鼠标追踪容器层（ClipPanelTrackingContainerView）。四边 8pt、四角 24pt 的近透明抓手（alpha 0 会点穿，右下角画常驻可见手柄），自算新尺寸、钉住对边，松手写回记住的窗口
ClipboardPanelGeometry.swift: 纯几何规则：默认/最小尺寸、唤出位置（恢复或夹到屏内）、卡片最小宽 210 切列，1–6 列
ClipCardView.swift: Equatable 网格卡片（中性实底、描边 hover 反馈、6pt 同心圆角缩略图 ClipImageThumbnail 与全宽 64pt 大色块双行色卡 ClipContentPreview）；未悬停卡片零隐藏按钮子树与零 NSTrackingArea，悬停时按需叠放复选框与一键放入中转架/复制/收藏/删除按钮，excludedInteractiveRects 精确避让，100% 零悬停抖动
ClipCardAccessoriesView.swift: 从 ClipCardView.swift 拆出的共享视觉徽章与微交互零件（ClipKindBadge、ClipTagChips、ClipAppIcon、ClipSecretWarningBadge、ClipSelectionCheckbox、ClipShortcutHint、ClipReuseCountBadge、ClipCopiedBadge、ClipPressStyle、ClipHoverButton）
ClipVisualStyle.swift: 从 ClipCardView.swift 拆出的视觉规则与缩略图缓存（ClipVisualStyle 预格式化钟点与零 ICU 锁相对时间、ClipThumbnailCache 纯内存读取 cachedThumbnail/cachedBackdrop、后台 20px 底图 CGContext 降采样、App 图标负缓存与 16pt 菜单图标缓存，监听 captureHistoryFileDidChange 自动失效）
ClipRowView.swift: Equatable 剪贴板列表行视图（固定高度 36pt/44pt）、零 NSView 行几何汇报器 ClipCellGeometryTracker 与全表共享动作汇点（ClipItemActionSink / ClipCardActions / ClipCellActionTarget）；常规行采用单叶子节点 Canvas 直绘且仅稀疏锚点行汇报几何（零子视图布局、零每行 NSView/NSTrackingArea），由 ClipPanelPointerTracker 与 ClipFeedInteractionOverlayView 统一驱动悬停、CALayer 焦点框、拖拽与按需右键菜单，悬停时按需叠放行首多选框与右侧放入中转架/复制/收藏/删除按钮，支持空白/换行占位提示与高危凭证角标
ClipPreviewView.swift: 空格与点击播放按钮打开的大预览（元数据展示来源/时间/尺寸/去重累计次数，支持录屏与任意复制视频文件的自动内联 AVPlayer 播放及上下键切视频、底栏一键在访达中显示与在编辑器中打开、多文件列表逐条访达定位与单文件原生拖出、文本、颜色值、识别文字）与标签编辑器
ClipLightboxView.swift: 图片灯箱，盖住整个面板。空格或卡片右下角放大按钮打开；← → 在当前结果的图片间切换；双击或按钮在适合窗口与实际大小（按屏幕缩放折算）间切换；原图在后台线程解码，先显示缩略图

ClipboardPanelViewModel+PasteStack.swift: 粘贴栈与 AI 复制动作扩展；addToPasteStack 按从旧到新入栈，toggleLiveCollect 切换连续收集，copyAIOptimizedImage 异步缩放，copyMarkdown 导出 Markdown
ClipboardPanelViewModel+CaptureGuard.swift: 准入守卫交互扩展；来源应用就地拉黑与仅屏蔽图片、30 分钟定时暂停、忽略下一次复制与仅清理外部图片
ClipItemContextMenu.swift: 从 ClipboardPanelView.swift 拆出的右键菜单（含按需构建的 AppKit NSMenu 工厂 makeMenu(for:viewModel:)，消除每行常驻 SwiftUI contextMenu 宿主开销）；任意文本/代码/富文本与图片/截图均提供一键「翻译」（唤起 Bob 式悬浮翻译窗），图片/截图提供「复制为 AI 优化图 (≤1568px)」，非纯文本提供「复制为 Markdown」，所有可物化图片/截图/视频/本地文件统一按 canRevealInFinder 提供「在访达中显示」，外部剪贴提供来源应用收录规则子菜单，支持批量「加入粘贴栈」与「放入中转架」
ClipSmartTokenBar.swift: 搜索框下方的斜杠令牌补全胶囊条；独立 Button 架构，点击补全令牌并回到搜索框
ClipboardStackStrings.swift: L10n.ClipboardLibrary 的粘贴栈、AI 复制与智能搜索占位文案扩展（对应 ClipboardLibrary.xcstrings）
ClipboardCaptureGuardStrings.swift: L10n.ClipboardLibrary 的收录模式、保留时长四档与提示、去重累计次数、类型体积门槛、应用图片过滤、定时暂停、清理图片、放入中转架与分栏预览文案扩展（计算属性支持实时切语言）
PasteQueuePanelController.swift: 粘贴栈 HUD 窗口层（borderless + nonactivating NSPanel，.popUpMenu - 3），鼠标所在屏底部居中并记住位置；activate() 订阅 PasteQueueManager 活跃态自动显隐
PasteQueuePillView.swift: 粘贴栈浮动 Liquid Glass 胶囊；显示下一项缩略图/图标、[n/N] 进度、顺序/逆序切换、粘贴下一项（无权限回退复制下一项）/跳过/清空/连续收集/关闭
ClipboardPanelFeedIndex.swift: 剪贴与截图混合流的 O(1) 增量索引、预计算渲染元数据 ClipDisplayMeta（含 sRGB 色值与 rgb 副标题直转）、分组模型 ClipDaySection / ClipFacet 与文件存在性短期缓存（ClipFeedIndexCache），避免单条微改或滚动触发全表 ICU 变音折叠、DateFormatter 锁、正则扫描与磁盘 stat
ClipboardPanelViewModel+SmartActions.swift: 灵动动作与高惊喜组件扩展（即敲即算结果条、OCR 命中透视徽章、净链/脱敏/JSON/即时 OCR 提字、全色域一键复制工作台、多选送入 Bento 拼图对比、长图切片与常驻底栏 ≤5 项自适应快捷键提示，含 ⌘⇧E 中转架与 ⌘R 访达）

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
