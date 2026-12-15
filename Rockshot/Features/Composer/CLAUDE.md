# Composer/
> L2 | 父级: /CLAUDE.md

智能语义长图切片（Smart Long-Image Slicer）与 Bento 拼图 / 前后对比工作室（Bento & Before/After Studio）。
ComposerState 是唯一状态源，重计算与位图合成全部在后台 Task.detached 完成，主线程只接收成品 CGImage。
完整算法与版式细节见 docs/COMPOSER.md。

入口与窗口生命周期
ComposerWindowController.swift: 单例窗口控制器（ComposerWindowController.shared），提供 openSlicer(imageURL:)、openBento(imageURLs:)、show(mode:)；由状态栏菜单（sliceLongImage / composeBento）、URL Scheme（rockshot://open/slicer 与 rockshot://open/bento）、QuickAccess 截图卡片右键菜单及 CombineImagesCoordinator 调用
ComposerState.swift: 工作室唯一 ObservableObject 状态源，持有模式切换、切片配置与结果页、12 版式与 12 图拼图状态、单卡精修参数（slotAdjustments）与结果及防抖后台重算任务
ComposerState+Export.swift: 导出与剪贴板动作（单页复制、全部页复制、按 01.png… 批量导出文件夹、Bento PNG 保存、复制与「去标注」转入 Annotate）
L10n+Composer.swift: L10n.Composer 本地化入口，字符串存于 Resources/Localization/Features/Combine.xcstrings（键名前缀 combine.composer.）

长图切片子系统（Slicer/）
Slicer/SmartSliceModels.swift: SliceAspect（3:4 小红书、4:5、1:1、16:9）、SliceFraming、SliceConfiguration 与 SlicePlan 数据契约（nonisolated）
Slicer/SmartImageSlicerService.swift: 零断行语义切线引擎（nonisolated）。计算逐行水平边缘均值 + 亮度标准差能量，在理想切线 ±18% 搜索带内定位段落/卡片间安静空白谷并裁剪分页
Slicer/SlicePageRenderer.swift: 分页画框渲染器（nonisolated）。只读复用 AnnotateBackdropRenderer 绘制丝绸/渐变底图、同心圆角阴影卡片与 1 / N 磨砂页码角标

Bento 拼图与前后对比子系统（Bento/）
Bento/BentoModels.swift: BentoLayoutKind（12 种版式分 3 组：长图步骤、网格 Bento、前后对比）、BentoLayoutGroup、BentoCanvasAspect、BentoLabels、BentoStyle、BentoSlotAdjustment 与 BentoDividerHandle（nonisolated）
Bento/CollageSaliencyAnalyzer.swift: Vision 显著性离主线程视觉焦点提取（VNGenerateAttentionBasedSaliencyImageRequest），供 Fill 智能构图自动锚定主体
Bento/BentoComposerEngine.swift: 纯几何布局计算 layout(...)（含 Flickr 瀑布流、长图竖拼、纵向步骤流与可变 BSP 分割线）与 CoreGraphics 位图合成 render(...)（含单卡裁剪、Fit/Fill、缩放平移与底部说明）
Shared/ComposerDrawing.swift: 共用 CoreGraphics 卡片圆角阴影、智能焦点 aspectFillRect、磨砂胶囊、底部说明文字与内置思源黑体（NotoSansSC-Bold）徽标绘制（nonisolated）
Shared/ComposerImageIO.swift: CGImage 解码、像素尺寸探测、PNG 编码与零填充序号批量写盘（nonisolated）
UI/ComposerMainView.swift: 工作室根布局（浅/深色自适应原生顶栏含「去标注」、微点阵画布舞台、右侧 304pt 分组检查器、全窗口全格式图片拖入与剪贴板选图弹窗）与空状态组件
UI/ComposerClipboardPicker.swift: 剪贴板与截图历史图片数据源（ComposerClipboardImageSource）、空状态内联快选胶片条（ComposerClipboardFilmstrip）与全功能画廊多选弹层（ComposerClipboardPickerSheet）
UI/ComposerSlicerView.swift: 长图切片舞台（可点击跳转的切线导航图、分页画廊横排与单页悬停快拷）与右侧检查器（带比例示意卡的页面比例、切线搜索带、背景画框）
UI/ComposerBentoView.swift: 超级拼图 2.0 舞台（点击选中卡片拖拽取景 + 可拖拽分割线句柄 + 尺寸胶囊）与右侧分组版式检查器、12 卡槽排序与角标配置
UI/ComposerBentoSlotInspector.swift: 选中拼图卡槽的 Fill/Fit、智能焦点、缩放、交互式单图局部裁剪弹窗（BentoSlotCropPopover）与底部说明检查器
UI/ComposerControls.swift: 原生自适应工作室检查器卡片、零悬停抖动选项芯片与胶囊按钮、微点阵舞台背景与全格式拖放加载器（fileURL + 内存图像数据）

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
