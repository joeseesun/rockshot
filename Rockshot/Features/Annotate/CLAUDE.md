# Annotate/
> L2 | 父级: /CLAUDE.md

标注编辑器。AnnotateState 是唯一状态源，画布预览与导出都读它的 AnnotateRenderSnapshot。
完整功能说明见 docs/ANNOTATE.md。本文件只列背景与画布效果子系统，这是 Rockshot 自有设计。

背景与画布效果（预览与导出共用同一个渲染器，所见即所得）
Models/AnnotateBackdrop.swift: BackdropSpec 数据模型（线性/径向/圆锥底色 + 丝绸流体层 + 径向光斑 + 矢量纹理 + 暗角 + 颗粒），25 个预设分 4 个家族；aurora、pastel 用 silk() 生成
Models/AnnotateBackdropStudioModels.swift: 美化引擎 2.0 配方模型：CustomBackdropRecipe（自定义多色标丝绸/线性/径向/圆锥渐变 + 随机种子）、BackdropPatternSpec（8 套 0 体积矢量纹理）、BackdropLightingStyle（5 套 Shots.so 风格自然光影叠层）、WallpaperAdjustments（连续模糊/压暗/铺满适应平铺）
Models/AnnotateBackgroundStyle.swift: BackgroundStyle（含 `.customGradient` 与 `.pattern`）、GradientPreset、CanvasFrameStyle（none / hairline / glass / macosLight / macosDark / arcMinimal）、AspectRatioOption（含 `1.91:1` OG 与 `2.35:1` 公众号头图及社媒用途短提示）；旧预设原始值仍可解码
Models/L10n+SuperAnnotate.swift: Annotate 增强能力专属本地化入口（焦点卡片、骨架屏脱敏、聊天头像昵称打码、马赛克更多样式、原位改字、窗口顶栏边框）
Services/AnnotateBackdropRenderer.swift: 唯一的 CoreGraphics 背景渲染器，提供 48 MB 预览缓存与 24 MB 1024px 平滑层缓存（均随内存压力清理），支持线性/径向/圆锥渐变与矢量纹理，并将不透明截图内区 4 条矩形边带按设备整数像素对齐以消除 1px 半透明缝。绘制顺序：底色 → 流体层 → 光斑 → 矢量纹理 → 暗角 → 颗粒
Services/AnnotatePatternRenderer.swift: 8 套程序化矢量影棚纹理渲染器（点阵/工程方格/斜线/交叉网/同心波纹/地形等高线/出版纸纹/长虹玻璃），零位图体积且 4K 无损
Services/AnnotateLightingOverlayRenderer.swift: 5 套程序化自然光影叠层渲染器（窗光/树影/百叶窗/柔光束/棱镜光），CoreImage 柔化与按宽高比分桶 LRU 缓存，预览与导出共用
Services/AnnotateBackdropFlowField.swift: 丝绸流体色场。64 项预计算梯度向量表 + 二次域扭曲噪声 + 褶皱 + 柔光 + O(1) 滑动窗口三遍模糊，大画布/导出 192px、小色块按目标尺寸降采样，按宽高比与边长缓存
Services/AnnotateBackdropPalette.swift: 「自动」配色。以截图最鲜明色相为锚取和谐辅色，输出丝绸流体规格；亮图配深色背景，暗图配浅色背景
Services/AnnotateContentBalancer.swift: 自动平衡与 Inset 排版。输出 `hasSolidEdges` 与 `innerCornerRadius(...)`：纯色四边无缝扩边（内圆角 0）；非纯色四边开 Inset 时内层截图做同心圆角裁剪，避免区域截图露窗口黑角
Services/AnnotateCanvasFrameRenderer.swift: 细线 / 玻璃边框及 macOS 浅色、macOS 深色、Arc 极简窗口顶栏（红黄绿灯 + 可编辑标题/URL 胶囊），预览与导出共用同一套 CoreGraphics 绘制与裁剪路径
Services/AnnotateBeautifyStyle.swift: 「美化」样式唯一来源。记住最近用过的背景（含纯色与补边独立颜色记忆 annotate.lastSolidColor.v1 / annotate.lastInsetColor.v1，不回退纯白底）及当时截图尺寸，按新尺寸缩放边距与圆角；编辑器首次背景、快捷访问「美化」、「最近使用的背景」与 AnnotateState+BackdropMemory 共用
AnnotateState+BackdropMemory.swift: 拖动边距/补边滑杆或切换纯色/补边颜色时的背景唤醒与持久记忆扩展，未配置过样式时回退默认渐变而非白底
InlineAreaSelectionResizeOverlay.swift: 选区框四角（24×24pt 优先命中）、整条四边（14pt 热区）与空框平移的 AppKit NSTrackingArea 悬停指针映射层（macOS 15+ 原生 frameResize 对角/横竖双向光标 + 自定义兜底）与实时拖放手势
InlineAreaAnnotateSession.swift / InlineAreaAnnotateSession+Handoffs.swift: 截图选区会话编排（含状态发布合并、非交集屏幕裁剪门控与原始底图零重复叠层判定）及向「同区录视频 / 录 GIF」与「桌面美化编辑器（展开背景侧栏）」跨能力接力
InlineAreaAnnotateWindow.swift / Components/InlineAreaUnifiedFloatingBar.swift: QQ/PixPin 风格选区单行统一悬浮胶囊控制条（默认下沿，集成标注、录屏、长截图、OCR、翻译、贴图、美化入口与复制/完成）、属性条、AI 停靠区与避让碰撞几何；全屏冻结底图由 AppKit 原生 CALayer 承载并复用 45s 暖面板池（随 Space/屏幕变更/内存压力淘汰），绕开 SwiftUI `_SwiftUIProxyImage` 主线程同步 CPU 色域转换
Models/AnnotateOuterCorner.swift: 外框圆角公式与 CG 裁切。nil 为自动：截图圆角 + 边距 × 0.5，上限 80。导出器与画布预览共用
Components/AnnotateBackdropView.swift: SwiftUI 背景视图与侧栏色块（导出路径默认 `.synchronous`，交互画布 `.asynchronous(priority: .userInitiated)`，侧栏色块 `.asynchronous(priority: .background)`，缓存命中 0ms 直出、未命中先出代表色渐变占位不阻塞开窗）
Components/AnnotateBackdropStudioPopovers.swift: 渐进式披露精调浮层集合（自定义渐变/丝绸工坊、纹理调色疏密、壁纸模糊压暗填充、补边颜色选择器）与枚举显示名
Components/AnnotateSidebarView.swift: 侧栏外壳。风格 / 调整两页、顶部平铺样式条（原图 / 最近 / 已保存预设 / 新增 + 右侧行内书签提示）、Mockup 与拼接区块
Components/AnnotateSidebarView+Background.swift: 背景面板。来源分段（渐变 / 纹理 / 壁纸 / 纯色）只显示一个网格，壁纸支持当前桌面一键同步、托管拷贝多选上传、拖拽导入与剪贴板粘贴；进阶项（外框圆角、边框与窗口标题、自然光影、环境色阴影、底部署名、对齐、社媒比例）统一收进「更多选项」保持默认版面克制
Components/ArrowInspectorIcons.swift: 箭头检查器自定义矢量图标（直/左弯/右弯/90°折线/多段折线、本体经典/渐宽、自动对比描边开关、起终点指向）与端点选择浮层
Services/AnnotateArrowRouting.swift: 纯几何 90° 肘形折线（elbow）路由、多顶点圆角路径构造与 Shift 45°/90° 角度吸附（nonisolated）
Services/EmbeddedImageCropMath.swift: 嵌入式贴图非破坏单图局部裁剪归一化坐标计算与边缘锚定辅助（nonisolated）
Components/AnnotateCanvasView.swift: 画布视图。工作台采用中性浅灰/深灰底色，原图无背景模式下叠加仅预览可见的 1px 描边与纸张轻投影（不参与导出）；backdropLayer 在 drawingGroup 外统一外框圆角裁切以消除灰边；内层截图圆角与阴影按视口 fitScale 等比缩放以保持同心圆；AnnotateCanvasViewportLayout 为浮动检查器所在侧预留安全间距，显隐不跳动
Models/AnnotateAnnotationToolType.swift: primaryTools 是常用工具全集，advancedTools（贴纸、测量、放大镜、水印）默认在「更多」菜单，用户可钉上工具栏
Components/AnnotateBottomBarView.swift: 底栏。「标注 / 3D / 预览」切换默认隐藏（annotate.showsModeSwitcher）
Components/AnnotateAIDockView.swift: AI 圆钮。默认隐藏（annotate.showsAIDock）；运行中的翻译或 AI 任务照常显示状态

浮动检查器（渐进式呈现）
AnnotateMainView.swift: 根布局。工具栏 → 画布 → 底栏；检查器（AnnotateInspectorPlacement）支持顶/底停靠，不占布局，显隐时截图不跳动。AnnotateInspectorMotion 收口位置与动效
AnnotateState+Inspector.swift: 浮动检查器与选区即时标注栏的共享属性清单（AnnotateQuickPropertyKind 穷举枚举防双端漏控件）与显隐唯一判断；选择工具空选时隐藏
Components/AnnotateQuickPropertiesBar.swift: 检查器内容与玻璃胶囊外观（含尾部顶/底切换钮、窄窗下紧凑横向滚动兜底不裁切控件、聚光灯暗度全画布同步与单步撤销合并、4 款主力马赛克直出无溢出菜单、自动打码精简为「一键隐私脱敏（含人名/网址/人脸/人物轮廓下拉）」+「一键聊天头像昵称打码」与箭头路径/样式/描边紧凑控件）。ViewThatFits 按宽度降级：常规 → 紧凑 → 去提示 → 横向滚动。文字不提供「文本样式」切换：选了背景色即自动切为标签样式（精简标注栏同样处理）
Components/BlurStyleGlyphView.swift: 10 款马赛克与脱敏样式的 14×14pt 光学矢量图标（像素格、高斯雾化、骨架条、实心遮挡、撕边胶带、日式斜纹和纸、蜂窝、晶格、点彩、半调网点）、聊天双气泡隐私图标及 BlurOverflowMenuButton 溢出菜单按钮
AnnotateState.isCanvasPointerActive: 画布按下期间为 true，检查器淡出让位；由 AnnotateCanvasDrawingView 的 mouseDown / mouseUp 维护
Components/AnnotateCanvasDrawingView.swift: 画布绘制与点击命中。除序号（.counter）保持空白处连续点选落号外，其余绘制工具（含贴纸）在已有选中项时点空白画布或外围背景区均取消选中；绘图工具在画布外工作台起笔时，自动扩画布开启则实时扩展画布（轻点不扩），关闭则支持拖拽跨边吸附到画布边缘；文本支持左右边调换行宽度、上下边调显式最小高度（居中排版、压近自然高清回 nil）与四角等比缩放，经 Services/AnnotateTextResizeHitTest.swift 在本地未旋转坐标系命中防吞边；序号大小与马赛克强度与线条粗细隔离且选中调整立即持久化为默认；多段折线箭头支持逐点单击落点、Shift 角度吸附与双击/回车落定；双击贴图进入 8 手柄非破坏局部裁剪模式
Services/AnnotateTextResizeHitTest.swift: 文本框四边与四角热区优先级判定（outward=6、inward=clamp(min(w,h)/4,2,4)、单行窄框禁用上下边防吞左右边，返回对应旋转感知双向光标类型）
Services/AnnotateWheelController.swift / AnnotateState+WheelAdjust.swift / Components/AnnotateWheelHudView.swift: 标注画布鼠标滚轮/触控板调参路由器、450ms 合并撤销事务与 0.8s 紧凑胶囊 HUD（主滚轮调线宽/实心圆角/模糊强度/聚光灯暗度/序号/字号/放大倍率/贴纸缩放/水印透明度；Option/Shift 或横向滚轮调矩形与聚光灯圆角、放大镜线宽或旋转角度；⌘+滚轮缩放画布、放大后空白触控板优先平移）
Models/AnnotateStamp.swift / Components/AnnotateStampPicker.swift: 贴纸库包含 12 枚中文常用/标注徽章（zh-*，思源黑体排版）与方向/指引路标贴纸（arrow-up/down/left/right、no-entry、flag-start）；中文界面优先展示中文贴纸分组
Managers/AnnotateWindow.swift: Esc 阶梯。先取消选中，再关窗
Managers/AnnotateWindowController.swift: 默认按 annotate.showsSidebarOnOpen（默认开启，展开左侧美化边框栏）并以 preferredWindowSize(for:visibleScreenSize:showsSidebar:) 按图幅自适应开窗（支持 revealBackdropStudio() 展开侧栏）；AnnotateSaveClosePolicy 在磁盘文件已与画布一致且无修改时让完成/⌘S 零重渲染直接关窗、复制并关闭直接复用原文件不覆写磁盘

精简工具栏（14 个图标）
Components/AnnotateToolbarView.swift: 顶栏。左：裁剪 / 背景 / 图像菜单；中：选择 + 用户钉住的槽位 + 更多；右：撤销重做与完成。宽度不够时槽位从末尾折进「更多」；「更多」末项与工具栏右键打开自定义面板。拼图模式固定用 combineItems
Models/AnnotateToolbarLayout.swift: 可定制布局模型。AnnotateToolbarCollapsibleItem 带稳定 ID（family.shape、tool.stamp）；AnnotateToolbarLayout 只存 pinned，overflow 由全集推导；未知与重复 ID 丢弃，空布局回到默认。存于 annotate.toolbar.pinnedSlots.v1，config.toml 为 annotate.toolbar_pinned_slots
Components/AnnotateToolbarCustomizeSheet.swift: 自定义面板。拖动排序 + 勾选是否上栏，直接写 @AppStorage，打开的工具栏实时跟随；「恢复默认」删除键。隐藏的工具保留单键快捷键。选择、整图操作、撤销重做、动作按钮不可定制
Models/InlineAnnotateToolbarLayout.swift: 截图并标注（InlineAreaAnnotate）横条独立布局模型。选择工具固定首位，仅存 pinned 绘制工具，默认将 4 个低频工具（贴纸/测量/放大镜/水印）收进「更多」；存于 annotate.inlineToolbarLayout.v1，config.toml 为 annotate.inline_toolbar_pinned_tools
Components/InlineAnnotateToolbarCustomizeSheet.swift: 截图并标注工具栏的偏好设置自定义面板（拖动排序 + 勾选 + 恢复默认）；InlineAreaAnnotateWindow 内的「更多」浮层亦提供就地自定义编辑器
Models/AnnotateToolFamily.swift: 工具家族（形状、线条、文字、马赛克、聚光灯、计数、画笔）。马赛克与聚光灯各自独立占位；马赛克使用像素默认样式并跨会话记忆 blurType（annotate.lastBlurType）
Components/AnnotateToolFamilyButton.swift: 家族槽位。单击用该变体；已选中时再点弹出变体菜单；右下小三角提示有变体。AnnotateToolbarHelp 统一工具提示与菜单项（带单键快捷键）
Components/AnnotateImageTransformMenu.swift: 「图像」菜单。添加图片、剪切、旋转翻转、原位改字（⇧⌘E）、一键骨架屏脱敏、一键打码聊天头像与昵称、移除背景；画布右键菜单共用动作

像素手术、焦点放大卡片与隐私脱敏（预览与导出共用同一 CoreGraphics 管线）
Models/AnnotateMagnifierGeometry.swift + Services/AnnotateMagnifierRenderer.swift + Services/AnnotateCalloutCardRenderer.swift: 放大镜支持圆形/圆角与 Apple/Linear 风格圆角焦点放大卡片（calloutCard，1.8×–2.5× 缩放、同心圆角、柔和双层海拔阴影、0.5pt 高光边框、卡片外画布压暗）
Services/AnnotateRedactionStyleRenderer.swift: 磨砂骨架屏胶囊条（skeleton，仅采样外围背景色相与亮度、不可逆销毁底层像素、绘制 UI 骨架屏胶囊条）与不可逆实心胶囊遮挡（secureRedact）
Services/AnnotateSensitiveDataDetector.swift + Services/AnnotateSensitiveRedactionService.swift + Models/AnnotateRedactionPolicy.swift: 本机敏感信息检测（sk-/ghp_/AKIA/Bearer/JWT 密钥、大陆 11 位与国际手机号、Luhn 银行卡、18 位身份证号/SSN、邮箱、URL/IPv4、基于 NLTagger 的通用中英文人名与自定义敏感词），支持设置页默认规则清单与标注栏就地临时覆盖、分类命中报数与单步撤销
Services/AnnotateChatRedactionService.swift + Services/AnnotateChatAvatarDetector.swift + AnnotateState+ChatRedaction.swift: 微信/飞书/IM 聊天隐私一键脱敏。融合人脸检测与左右边距高对比度头像色块检测（真人、动物、二次元、几何 Logo 头像全覆盖）及锚定头像顶部的发送者昵称与群标题识别，严格排除居中时间戳与气泡正文；头像套用 .gaussian，昵称套用 .skeleton/.pixelated，单步撤销
Services/AnnotateInPlaceTextService.swift + Services/AnnotateLocalFontIndex.swift + Services/AnnotateVisualFontMatcher.swift + Services/AnnotateTypographyAnalyzer.swift + AnnotateState+InPlaceText.swift: 原位改字（Edit Image Text）。局部 Vision OCR → 四边 Coons/调和边缘插值合成无缝净版补丁（.embeddedImage）+ 两阶段粗到精本机全量光学字体字重识别（AnnotateLocalFontIndex 枚举全量 CoreText 本机/用户已装字体并监听 kCTFontManagerRegisteredFontsChangedNotification 热重载，过滤符号/Emoji/盲文/STSongti；第一阶段按 >=75% 字形覆盖率 + 描述符特征 + 解析包围盒宽高比选出 Top 28 本机决选池，第二阶段执行极性对齐 CoreText 模板渲染与 Accelerate SIMD「以字比字」匹配），100% 无损且单步撤销

文字字体与缩放（预览、提交、导出、会话恢复走同一数据）
Models/AnnotateTextFont.swift: 文字字体目录与 resolveFont(named:size:) 任意 PostScript 字体解析。系统字体 + 6 款内置 OFL 字体（霞鹜文楷、思源黑体、思源宋体、得意黑、Caveat、JetBrains Mono），严禁 STSongti-SC。fontName 存 PostScript 名；字体只注册到本进程
默认字体与字号: 文字工具默认思源黑体（AnnotateState.defaultTextFontName）；旧版持久化的「系统」只迁移一次。滑杆改选中文字或拖角缩放后，字号都记为下次默认
提交与选中: 正在编辑文字时点画布其他地方，只提交不新建，提交后选中这段文字（commitTextEditing(selectsCommittedText:)）
选区外观: 单选文字时框内浅蓝底色 = 拖动区；方形角标 = 缩放（斜向箭头光标）；蓝色圆钮带旋转箭头 = 旋转。尺寸见 AnnotateSelectionChromeMetrics
Rockshot/Resources/Fonts/: 字体文件与 FONT-LICENSES.txt。同步文件夹把它们平铺进 bundle，注册时两种路径都找
Components/AnnotateTextFontMenu.swift: 字体菜单唯一实现，编辑器浮动检查器与选区内标注属性条共用。非预设本机特定字重置顶勾选展示 + 系统 + 内置 +「更多字体」子菜单（本机字体族，取常规字重，监听字体变更通知自动刷新）。按钮用当前字体显示本地化族名/可读名；有选中改选中，无选中改文字工具默认值
AnnotationItem.applyingTextScale: 文字拖角缩放的纯函数。字号 × 宽度比例，受 AnnotateTextLayout 8–144pt 限制；框按新字号重排，换行不变；锚定对角；气泡尾巴同比缩放；有旋转时补偿位移
AnnotateCanvasDrawingView: 文字拖角强制等比。手势中只改本地副本，首帧记撤销点，松手调 AnnotateState.scaleTextAnnotation 提交一次
AnnotateState.updateAnnotationBounds 仍只改框不改字号。翻译块与旧测试依赖这个语义

AnnotateState.swift: applyDefaultBackdropIfNeeded 在首次打开背景时套用美化样式；用户改背景后 0.4 秒写入 AnnotateBeautifyStyle

数据流
AnnotateState.appliedCanvasRect = 平衡框 ∪ 标注 → 自动扩展 → 裁剪。像素分析结果单独缓存，拖滑杆只重算布局。
AnnotateExporter.renderCanvasEffects 先按外框圆角裁切画布，再依次画背景、边缘色填充、阴影、截图、边框。JPEG 编码时圆角外铺白。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
