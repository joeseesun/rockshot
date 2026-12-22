# Windows 版功能对照表

> 父级: [docs/spec/CROSS_PLATFORM.md](CROSS_PLATFORM.md)
> Windows 仓库: github.com/joeseesun/rockshot-windows

Windows 版是重写，不共用 Swift 代码。两边只共用 CROSS_PLATFORM.md 里的约定。
本表逐项写明 macOS 功能在 Windows 上的实现、降级方案或不支持的原因。
macOS 新增或改动核心功能时，同步更新本表。

技术栈: .NET 10 + WPF + Win32 互操作。核心逻辑放在跨平台库 `Rockshot.Core`，可在 macOS 上跑单测。

## 阶段

- **v0.1**: 截图与剪贴板合一的完整日常闭环。第一个可安装版本。
- **v0.2**: 结构化识别（表格、代码）、自动打码。
- **v0.3**: 滚动截图、录屏与 GIF、截图翻译、`rockshot://` 与命令行、标注第二批工具（水印、放大镜、印章、测量）、拼图工作室（拼接、前后对比、Bento、长图切片）、Mockup、图片调整。
- **v0.4**: 连续粘贴栈、斜杠智能搜索、复制给 AI 与 Markdown、剪贴板准入守卫与存储瘦身、超级钉图、录屏防翻车护栏、高对比选框。
- **v0.5**: 拼图对比默认快捷键（`Ctrl+Alt+Shift+B`）、拼图/切图与标注界面内置剪贴板图片选择器、钉图边框美化开关（默认关闭记住选择）与图窗比例缩放/八边手调尺寸、钉图移除冗余穿透并改为右侧统一堆叠暂存架（多选批量拖出 + 一键合入拼图/标注）、托盘菜单奥卡姆精简与剪贴板零悬停抖动。
- **v0.6.10**: 同步 `[capture.screenshot].area_selection_style` 与 `[annotate]` 跨端配置键（`last_solid_color`、`last_inset_color`、`show_sidebar_on_open`）、选区/裁剪四角与全长四边 8 向缩放光标、自适应紧凑标注窗与记住非白色纯色背景。
- **以后**: 视频编辑器、AI、云上传、自动化。
- **不做**: 平台没有对应能力，或对 Windows 用户没有意义。

## 截图

| macOS 功能 | 默认快捷键 (mac → win) | Windows 实现 | 阶段 |
| --- | --- | --- | --- |
| 全屏截图（每个显示器一张） | ⇧⌘3 → Ctrl+Shift+3 | GDI BitBlt 虚拟屏，按显示器切图，Per-Monitor DPI v2 | v0.1 |
| 区域截图（冻结画面选区） | ⇧⌘4 → Ctrl+Shift+4 | 先冻结全部显示器，再在置顶无边框窗口上框选；v0.6.5 补齐底部居中磨砂模式胶囊（区域 / 窗口 A / 重冻 F）、`A` 或拖拽前 `Space` 切换区域/窗口模式及 `F` 就地重冻 | v0.1，v0.6.5 模式胶囊与重冻 |
| 选区放大镜、尺寸提示、十字线 | — | 选区覆盖层内绘制；v0.4 起十字线为黑白双层高对比（纯白背景也看得清），放大镜带像素网格与色块；v0.6 补齐 `C` 复制色值、`X` 切换 HEX/RGB、`Space` 拖动移动选区、`T` 直接钉桌面 | v0.1，v0.4 高对比，v0.6 快捷键 |
| 选区吸附窗口（悬停高亮窗口） | — | EnumWindows + DwmGetWindowAttribute(EXTENDED_FRAME_BOUNDS) | v0.1 |
| 重复上次区域 | ⌃⇧⌘4 → Ctrl+Alt+Shift+4 | 记住上次物理像素矩形 | v0.1 |
| 当前窗口 | ⇧⌘9 → Ctrl+Shift+9 | 前台窗口的 DWM 边界，从冻结画面裁切 | v0.1 |
| 截图中包含 Rockshot 自身窗口 | 未绑定 | `[capture.screenshot].include_rockshot` 布尔开关，默认 false（隐藏自有窗/悬浮 UI）；设置页即时切换 | v0.6.9 |
| 延时截图 | 未绑定 | 倒计时浮窗后进入区域截图 | v0.1 |
| 识别文字（OCR → 剪贴板 / 可编辑结果窗） | ⇧⌘2 → Ctrl+Shift+2 | Windows.Media.Ocr（系统自带，离线）；二维码用 ZXing.Net；支持 `[capture.ocr]` 配置直接复制或打开可编辑结果窗（含局部改字、合并断行、结构化/链接胶囊与 `Ctrl+T` 原地接力翻译窗）及 `Alt` 松手单次反转 | v0.1，v0.6 新增结果窗 |
| 结构化识别：表格（TSV + HTML，可复制 Markdown）、代码（去行号、还原缩进） | — | 规则逐条移植 OCRTableExtractor、OCRCodeExtractor、OCRStructuredAnalyzer；用 Windows OCR 的单词框；表格写 CF_HTML | v0.2 |
| 取色器 | 未绑定 | 冻结画面放大镜，点击复制 HEX | v0.1 |
| 选区后直接标注 | ⇧⌘7 | v0.1 用「区域截图 + 自动打开标注」代替 | v0.2 |
| 滚动截图 | ⇧⌘6 → Ctrl+Shift+6 | SendInput 滚轮 + 行签名找位移、原像素复核；吸顶栏与底栏只留一份 | v0.3 |
| 截图翻译 | ⌥⇧2 → Alt+Shift+2 | Bob 式悬浮翻译窗（纯粹文本识别转译，不改图）：默认激活热键、点窗外即用即走与 `Ctrl+P` 钉住常驻、`Ctrl+R` 重新截图、可编辑原文与 PDF 合并换行、「第一语言 ⇄ 第二语言」自动双向互译、默认免费 Google（失败走 `elon.qiaomu.ai` 中转）并支持与 Bilibili Index 35B / 自定义大模型多服务并列对比；快访卡、钉图 `T` 与剪贴板均可直达 | v0.3，v0.6 升级 Bob 式翻译窗 |
| 抠图（去背景） | ⇧⌘1 | Windows 没有系统级前景分割；需要 ONNX 模型 | 以后 |
| 智能元素（AX 元素截图） | ⌥⇧4 | UI Automation ElementFromPoint | 以后 |
| 屏幕标尺 | ⌥⇧M | `rockshot://tools/measure`：截下鼠标所在显示器，直接进入标注编辑器的测量工具 | v0.3 |

## 截图之后

| macOS 功能 | Windows 实现 | 阶段 |
| --- | --- | --- |
| 保存 / 复制 / 快速访问 / 自动打开标注 四项开关 | 同名开关，同样默认值（保存开、快速访问开、复制开、标注关） | v0.1 |
| 命名模板与全部令牌 | 与 macOS 同一套令牌，见 CROSS_PLATFORM.md | v0.1 |
| PNG / JPEG / WebP | WPF 编码器 PNG、JPEG；WebP 用 SkiaSharp | v0.1 |
| HEIC / AVIF | Windows 编码器依赖系统扩展，不保证可用 | 不做 |
| 快速访问卡片（复制、保存、编辑、钉图、删除、关闭、拖出、自动消失） | 屏幕角落的置顶卡片栈 | v0.1 |
| 卡片收到屏幕边缘 | — | 以后 |
| 钉图（置顶浮窗，可缩放、调透明度） | 无边框置顶窗口 | v0.1 |
| 超级钉图：默认开启划词/即时 OCR、边框美化开关、图窗同步缩放与八边手调、≥300% 像素网格、E 或拖到右缘收纳进右侧统一堆叠暂存架（多选批量拖出 + 合入拼图/标注）、**原地标注（`A`）复用主标注引擎与外挂悬浮工具条** | Core `PinRules`（含 `PinAnnotateToolbarLayout`、`PinKey.ToggleAnnotate`）与 `PinShelfLayout` 纯规则覆盖；按 `A` 或点铅笔进入非破坏性原地标注（复用 `AnnotateDocument` + `AnnotateCanvas` + `AnnotateTextStyleBar` + `AnnotateToolOptionsBar`，支持多行中文 IME 文字/选择/形状/箭头/画笔/荧光笔/真实马赛克/聚光灯/序号/撤销重做）；`Ctrl+E` 一键进完整编辑器；美化帧与标注层隔离不互毁 | v0.4，v0.5 升级暂存架与边框美化，v0.6.12 统一原地标注 |
| 云上传 | — | 以后 |

## 标注编辑器

| macOS 功能 | Windows 实现 | 阶段 |
| --- | --- | --- |
| 选择、矩形、实心矩形、椭圆、箭头、直线、画笔、荧光笔、文字、序号、马赛克/模糊、聚光灯、裁剪 | WPF 画布，矢量对象模型，导出时栅格化；支持框类八方向缩放手柄、箭头/直线起终点与曲线弯曲控制点拖拽、序号拖出指针箭头、`Ctrl+D` 复制与方向键像素微调；箭头支持直/左弯/右弯、经典/渐宽与自动反差外描边开关；矩形/椭圆/直线/经典箭头支持实线/虚线/点线；打码支持像素格/高斯模糊/骨架屏/实心遮挡四样式 | v0.1，v0.6 核心交互与样式补齐 |
| 富文字标注：多行 Enter 换行、无重影重复编辑、上下文样式条（字体/字号/粗体/背景胶囊）、四角等比缩放与右边换宽手柄 | Core `TextAnnotationRules` + `ContrastHalo` 驱动；本机若装霞鹜文楷/思源黑/思源宋自动置顶字体列表；`Ctrl+Enter` 提交、`Esc` 取消、选中按 `Enter` 重编 | v0.6 |
| 原位改字（Edit Image Text）：点选/框选截图文字并无损替换、一步撤销 | 本地 Windows OCR + Core `InPlaceTextPatch` Coons 双线性边缘背景补丁合成 + 自动估算原字色/字号/粗细；`PatchAnnotation` 与替换文字单步提交；快捷键 `Ctrl+Shift+E` | v0.6 |
| 图像旋转（90° 左/右）与水平/垂直翻转 | Core `ImageTransformMath` 同步变换底图、裁剪区与全部标注，一步撤销还原 | v0.6 |
| 撤销 / 重做，单字母工具键 | 同一套键位（V R F O A L P H T N B S C） | v0.1 |
| 颜色、线宽、复制、保存、另存为、拖出 | 同 | v0.1 |
| 背景（渐变/影棚纹理/壁纸/纯色、光影遮罩、画布比例、同心 Inset 圆角、窗口顶栏、环境染色投影） | `Rockshot.Core.Annotate.BackdropStudioMath` + WPF `AnnotateRenderer` 四种背景源（渐变、8 套矢量纹理、壁纸 Fill/Fit/Tile+模糊压底、纯色）、5 套程序化光影遮罩、8 种画布比例、同心内圆角、Mac 风格窗口顶栏与环境染色投影；支持自适应紧凑打开与记住非白色纯色（`last_solid_color`）；单测全覆盖 | v0.1，v0.6.9 美化 2.0，v0.6.10 紧凑与色值记忆 |
| 水印（平铺、斜向、右下角）、放大镜（光锥，镜片内马赛克仍是马赛克）、印章（贴纸表与 mac 同色同字）、测量（自动吸附水平竖直） | 键位 M 放大镜、U 测量；印章与水印在工具栏面板 | v0.3 |
| 裁切条带、旋转对象 | — | 以后 |
| 自动打码（敏感信息、人脸，一步撤销） | 规则逐条移植 AnnotateSensitiveDataDetector；人脸用 Windows.Media.FaceAnalysis；人物轮廓与聊天头像、昵称暂不支持 | v0.2 |
| Mockup（八个预设与 mac 同值） | 离屏 Viewport3D 渲染 3D 倾斜卡片，渐变背景 + 投影 | v0.3 |
| 图像调整 | 亮度、对比度、饱和度、色温、暗角与九个滤镜（mac 预设的子集），进撤销栈 | v0.3 |
| 拼图工作室（`⌥⇧B` → `Ctrl+Alt+Shift+B`）：拼接、前后对比、Bento、步骤流程、长图切片 + 剪贴板图片选择器 + 全格式拖放 | 布局与切片算法照抄 CombineImagesLayout、BentoComposerEngine、SmartImageSlicerService；v0.5 新增全局热键、剪贴板历史选图器与剪贴板/标注拼接互导；`rockshot://open/combine|bento|slicer` | v0.3，v0.5 快捷键与剪贴板选图 |
| AI 提示 | — | 以后 |
| AI 服务商浏览器一键授权与本机在线自动点亮 | 照抄 CROSS_PLATFORM.md「SubCast / Capwise 全量 API」：HttpListener 绑 127.0.0.1 回调、PKCE S256、`oauth:<base64>` 凭据与 Responses SSE；本机服务探测置顶并一键跨翻译与 AI 标注保存 | 以后 |

## 剪贴板资料库（核心：截图是一种 Clip）

| macOS 功能 | Windows 实现 | 阶段 |
| --- | --- | --- |
| 剪贴板监听 | AddClipboardFormatListener（事件驱动，不轮询） | v0.1 |
| 七类分类（文本、富文本、链接、代码、颜色、图片、文件） | 同一分类器，规则逐条移植，Core 单测覆盖 | v0.1 |
| 文件细分（视频、音频、PDF、文档、表格、演示、网页、压缩包） | 同一扩展名表 | v0.1 |
| SHA-256 去重并刷新时间 | 同 | v0.1 |
| 截图并入同一条 feed，可收藏 | 同 | v0.1 |
| 面板（Ctrl+Shift+V，不抢焦点，回车粘贴回原窗口） | WS_EX_NOACTIVATE 面板；粘贴 = 写剪贴板 + SendInput Ctrl+V | v0.1 |
| 侧栏分组：资料库 / 内容 / 媒体 / 文件 / 标签 | 同 | v0.1 |
| 搜索语法 `#tag type: from: is:fav` | 同一解析器 | v0.1 |
| 收藏、标签、删除、多选 | 同 | v0.1 |
| ⌘1…⌘9 快速复制 | Ctrl+1…Ctrl+9 | v0.1 |
| 图片 OCR 索引 | Windows.Media.Ocr 后台串行识别 | v0.1 |
| 排除名单（密码管理器） | 进程名单 + 尊重 `ExcludeClipboardContentFromMonitorProcessing` 与 `CanIncludeInClipboardHistory=0` 格式 | v0.1 |
| 准入守卫与存储瘦身（收录模式、内容三开关、体积/像素门槛、总配额、应用级仅屏蔽图片、伴生位图剥离、就地拉黑与清理图片） | 同一规则与 `config.toml` `[clipboard]` 键，Core 单测覆盖 | v0.4 |
| 连续粘贴栈（FIFO / LIFO、连续收集、手按粘贴即消费下一项） | 状态机照抄 PasteQueueManager；低级键盘钩子只认用户手按的 Ctrl+V；屏幕底部胶囊不抢焦点；顺序存 `[clipboard] paste_queue_order` | v0.4 |
| 斜杠智能搜索（/shot /code /today…、app:、>1000、wide/tall）与补全建议 | 照抄 ClipSmartQueryParser，套在原搜索语法外 | v0.4 |
| 复制给 AI（长边 ≤ 1568 px）、复制为 Markdown | 照抄 ClipAIExport；面板右键菜单 | v0.4 |
| 12 种文本变换 | 同一实现 | v0.1 |
| 暂停监听（含 30 分钟定时暂停） / 忽略下一次 | 托盘菜单与面板工具栏 | v0.2 |
| macOS 15.4 剪贴板授权 | Windows 没有这项授权 | 不做 |
| 灯箱、按住修饰键循环选中 | — | 以后 |

## 应用外壳

| macOS 功能 | Windows 实现 | 阶段 |
| --- | --- | --- |
| 菜单栏图标与菜单 | 系统托盘图标与菜单 | v0.1 |
| 全局快捷键（可改） | RegisterHotKey；冲突时设置页提示 | v0.1 |
| 设置窗口 | WPF 卡片式设置页 | v0.1 |
| 开机启动 | HKCU\...\Run | v0.1 |
| config.toml 导入导出 | 同一 schema，路径见 CROSS_PLATFORM.md | v0.1 |
| 截图历史与保留天数 | 并入资料库 feed，保留策略同 macOS | v0.1 |
| 中英双语界面 | .resx，文案取自 xcstrings 的 en 与 zh-Hans | v0.1 |
| Sparkle 自动更新 | Velopack + GitHub Releases | v0.1 |
| 签名与公证 | Authenticode（Azure Trusted Signing）；未签名时 SmartScreen 会拦截 | v0.1 未签名，签名待证书 |
| `rockshot://` URL scheme | HKCU\Software\Classes\rockshot，路由与别名照抄 RockshotDeepLinkHandler；Windows 没有的功能提示不支持；卸载时注销 | v0.3 |
| CLI `rockshot` | `Rockshot.exe capture area`、`open combine --file`、`version` 等动词映射到同一张路由表，经命名管道交给运行中的实例；JSON 输出与 MCP 暂不支持 | v0.3（子集） |
| 新手引导 | 首次启动一页说明快捷键 | v0.1 |
| 录屏 / GIF | Ctrl+Shift+5：GDI 逐帧抓取 + MediaTranscoder 编 H.264/AAC；系统声音 WASAPI loopback 与麦克风混音；GIF 为 Core 流式编码器；`[recording]` 键与 mac 同名 | v0.3 |
| 录屏防翻车：录前麦克风电平、开录 5 秒静音提醒、可关倒数、一键重录与删除（长片段两次确认）、录制时隐藏桌面图标 | 阈值照抄 RecordingMicLevelMath、RecordingMutedMicGuard、RecordingInlineDiscardGuard；桌面图标隐藏 SysListView32；重录暂无快捷键；摄像头叠加、点击与按键高亮未做 | v0.4 |
| 视频编辑器、AI、自动化、云上传 | — | 以后 |
