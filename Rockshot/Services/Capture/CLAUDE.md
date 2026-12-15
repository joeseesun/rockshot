# Services/Capture/
> L2 | 父级: /CLAUDE.md

截图与录屏的无界面服务层。区域选择叠加层、像素抓取、录屏会话与截后动作都在这里。
界面编排在 Features/Capture/CaptureViewModel.swift；它调用本目录，本目录不反向依赖它。

<pixels>
截图像素只有两条来源:
1. Core Graphics 快速路径: WindowListDisplaySnapshot。松手快照、冻结快照与全屏快照都走它，约 5-20ms，不出录屏指示灯。
2. ScreenCaptureKit 路径: ScreenCaptureManager 的 SCScreenshotManager / SCStream。显示光标、排除桌面图标或小组件时只能走它。
叠加层排除: 叠加层、HUD、录屏工具条登记在 CaptureChromeWindowRegistry，两条路径都按窗口 ID 排除。sharingType 保持 .readOnly，好让第三方录屏看得见它们。
光标排除: SCK 路径设 showsCursor = false。CG 路径不合成 cursor 层级及以上的窗口（软件光标就是这种窗口）。
松手时序: CaptureViewModel 先同步抓快照，再撤叠加层。快照不等叠加层下屏，所以叠加层不进图全靠按 ID 排除。
</pixels>

## 成员清单

### 区域选择叠加层
AreaSelectionWindow.swift: 区域选择 NSPanel 池（defer: true 延迟分配显存，先 orderFrontRegardless 再延迟预建 WindowSelectionQueryService，选区结束闲置 45 秒触发 trimIdleWindowPool 并调用 malloc_zone_pressure_relief 归还空闲页）与 AreaSelectionController。每块屏一个窗口，画暗层、选框、尺寸标签与光标；支持 A/未拖拽前 Space 切换窗口模式、F 键切换冻结/实时、C 复制色值即退、X 切换色值格式、⌘T/T 一键钉桌面；松手调用 completion
AreaSelectionBackdrop.swift: 叠加层背景快照（含零拷贝 IOSurface 显存句柄）与选择结果的值类型（AreaSelectionResult、FrozenDisplaySnapshot 等）
CaptureModeControlPill.swift: 截屏底部居中模式切换胶囊（区域 / 窗口 A / 已冻结 F），由 AreaSelectionOverlayView 统一路由 Frozen 与 Live-Passthrough 的悬停与点击事件，拖拽时自动隐身
AreaSelectionMagnifier.swift: 选区放大镜 CALayer 树，默认开启放大镜，支持像素网格、X 键切换 RGB/HEX、C 键复制色值
AreaSelectionMoveLogic.swift: 空格移动选区的锚点与位移纯逻辑
AreaSelectionPresentationLogic.swift: 池化窗口的上屏状态纯判定，供看门狗使用
AreaSelectionRenderGate.swift: 判定一次指针事件是否需要重绘手动选区
BackdropTransitionEffect.swift: 背景快照更新时的可拆卸交叉淡入
CoordinateBubbleStyle.swift: 坐标气泡的统一字体与配色
MagnifierSizeOption.swift: 放大镜尺寸偏好的取值
CaptureEventTapController.swift: 实时截图穿透模式的全局 CGEventTap，吞掉鼠标事件并转给叠加层
LivePassthroughInputLogic.swift: 穿透输入路径的纯决策逻辑
BackgroundCursorControl.swift: 让后台不激活的进程也能改系统光标
CaptureChromeWindowRegistry.swift: 叠加层窗口登记表，按角色给出截图要排除的窗口 ID
CaptureOverlayShortcutSettings.swift: 截图与录屏应用模式共用的快捷键持久化
CaptureShortcutTips.swift: 截屏与选区标注左下角 1–2 条上下文快捷键轻提示（会话轮换、拖拽/绘制自动隐身、偏好开关与 Liquid Glass 胶囊）

### 像素抓取
WindowListDisplaySnapshot.swift: Core Graphics 快速截屏。优先按目标区域在屏窗口列表合成（约 15–20ms），去掉登记的叠加层与 cursor 层级窗口；窗口列表为空或合成失败时回退 CGDisplayCreateImage
ScreenCaptureManager.swift: 截图总管。SCK 截区域、窗口、全屏，CG 快速路径封装，保存与颜色空间提升
BackdropIOSurfaceBuilder.swift: 零拷贝显存底图构造器，后台并行将截屏 CGImage 封装为带 kIOSurfaceColorSpace 的 32BGRA IOSurface 供 CALayer 直接 GPU 合成
FrozenAreaCaptureSession.swift: 冻结快照（含 IOSurface 显存底图）的持有与裁剪（单屏 cropImage、跨屏 cropCompositeImage），松手快照也复用它
SingleFrameStreamCaptureSession.swift: macOS 13 单帧 SCStream 兜底
ShareableContentQuery.swift: SCShareableContent 查询与预取
WindowSelectionQueryService.swift: 应用截图与自动吸附模式的窗口候选排序与窗口快照；支持同步即时 WindowServer 快照（首帧即吸附，按 PID/屏幕去重缓存）、复用已有冻结屏快照抓取菜单栏浮窗及 SCK 失败自动降级
WindowCaptureResolution.swift: 独立窗口截图的缩放与输出尺寸纯规则
WindowCaptureSelectionPolicy.swift: 应用截图候选与图像路径的分类纯规则
WindowShadowPreference.swift: 窗口截图是否带阴影的偏好解析
ActiveWindowResolver.swift: 一键截当前窗口时解析前台窗口
AXElementInspector.swift: SmartElement 查询用的 AX 过滤与坐标翻转
AXElementSnapshot.swift: AX 元素快照值类型与可替换协议
SmartElementQueryService.swift: 在专用串行队列解析光标下的 AX 元素并用 generation 令牌过滤过期结果，发布其矩形

### 截后处理
PostCaptureActionHandler.swift: 按偏好执行截后动作（复制、Quick Access、标注、钉图）；视频与 Studio 产物支持 forceOpenEditor 与 RecordingCoordinator 接力开视频编辑器
PostCaptureRouting.swift: 决定截后动作由全局偏好、直接钉到桌面（pinToScreen）还是自动化运行接管
ScreenshotPresetAutoApplier.swift: 给新截图套用标注画布预设
ScreenshotLastAreaStore.swift: 记住上次区域，用于一键重截
CaptureOriginStore.swift: 截图文件到屏幕原区域的短期映射
CaptureInMemoryImageStore.swift: 截后有界内存直传缓存（最多 4 项 / 30s TTL / 内存压力即清），连接 ScreenCaptureManager、ScreenshotPresetAutoApplier、ClipboardHelper 与 AnnotateWindowController，消除新鲜截图的多余读盘与 PNG 重复解码
CaptureOutputNaming.swift: 截图与录屏的文件名生成
TempCaptureManager.swift: 不自动保存时的临时文件目录与清理

### 录屏
ScreenRecordingManager.swift: SCStream 录屏会话、音频与编码
RecordingAudioLevelMeter.swift: 录前试音电平
RecordingCursorAppearanceTracker.swift: Studio 录制时记录光标图像与点击
RecordingCursorCapture.swift: Studio 录制的光标数据
RecordingDisplaySelectionLogic.swift: 录屏叠加层整屏选择的纯逻辑
RecordingMetadata.swift: 录屏的编辑器元数据
RecordingMetadataCleanupScheduler.swift: 定期清理孤儿录屏元数据
RecordingMouseTracker.swift: 录屏时轮询鼠标位置
RecordingStudioCameraLayer.swift: Studio 摄像头侧轨的画布图层
RecordingStudioFlattenExporter.swift: Studio 录制的拍平重渲染
RecordingStudioFlattenJob.swift: 单条 Studio 录制的拍平任务
RecordingStudioSources.swift: Studio 录制的元数据 v6 与侧轨种类
KeystrokeMonitorService.swift: 录屏按键显示的全局键盘监听
MouseClickHighlightService.swift: 录屏点击高亮的全局鼠标监听

### 子目录
ColorPicker/: 屏幕取色器（叠加层、放大镜、实时 SCK 采样、X 切换 RGB/HEX、C 快速复制即退、点击/回车打开多格式结果窗）
HeadlessCapture/: 无界面截图与录屏（CLI、自动化调用），目标解析与后处理
InstantReplay/: 全版本 macOS 13+ 内存环形 GOP 回溯录制（ScreenCaptureKit + VideoToolbox H.264、密码管理器/锁屏隐私熔断、电池暂停、无重编码瞬时 MP4 导出）
ScreenRuler/: 屏幕标尺叠加层与渲染
ScrollingCapture/: 滚动截图（自动滚动、帧拼接匹配、HUD 与预览）
SmartElement/: 光标下 UI 元素的智能识别

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
