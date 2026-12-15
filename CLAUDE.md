# Rockshot - 截图管理与剪贴板管理合一的 macOS 工具

Swift 6 + SwiftUI + AppKit + ScreenCaptureKit + Vision + GRDB(SQLite) + Sparkle 2。
Rockshot 基于开源项目 Snapzy（BSD-3）开发。代码中已无上游名字；LICENSE 保留原版权行。

<identity>
Bundle ID: ai.qiaomu.rockshot。只有这一个 app；开发与测试都用它，从不启动 "Rockshot Debug.app"。
Team: BRCU3DPFH4。Swift 模块名 Rockshot，测试 target RockshotTests。
数据目录: ~/Library/Application Support/Rockshot，日志 ~/Library/Logs/Rockshot。
配置文件: ~/.config/rockshot/config.toml。
URL scheme: rockshot://。
Sparkle feed: github.com/joeseesun/rockshot releases 的 appcast.xml，EdDSA 公钥在 Info.plist。
</identity>

<directory>
Rockshot/App/ - 启动、AppCoordinator、菜单栏（含切片与拼图直达入口）、deep link 路由（含 rockshot://open/slicer 与 open/bento）
Rockshot/Features/ - 界面模块（Annotate, Capture, ClipboardLibrary, Composer, History, Onboarding, Preferences, QuickAccess, Recording, Updates, VideoEditor 等）
Rockshot/Services/ - 无界面服务（Capture/ScrollingCapture, Media/OCR, ClipboardLibrary, CommandLine, Diagnostics/MemoryPressureCoordinator, History, Shortcuts, Configuration, Migration, Updates 等）；截图像素来源与光标排除见 Services/Capture/CLAUDE.md，CLI 与默认开启项见 Services/CommandLine/CLAUDE.md 与 Services/Configuration/CLAUDE.md
Rockshot/Shared/ - 共享组件与 L10n 字符串入口
Rockshot/Resources/ - Info.plist、Localization/*.xcstrings 与 manifest.json
RockshotTests/ - XCTest，目录镜像 Rockshot/
RockshotCLI/ + Packages/RockshotCLIKit/ - 命令行工具 rockshot（内嵌于 Contents/Helpers/rockshot，首次启动免密软链至 ~/.local/bin/rockshot；同时承载 --internal-vision-ocr-daemon 短生命周期 Vision OCR 隔离工作进程，带 15s IPC 超时兜底与 25s 空闲自动退出归还约 135MB Espresso 权重内存）
scripts/ - 构建、运行、发布脚本
docs/ - 设计与研究文档；docs/spec/ 是与 Windows 版（joeseesun/rockshot-windows）共用的跨平台约定与功能对照表
</directory>

<config>
Rockshot.xcodeproj - 文件系统同步组，新文件自动入项目；*.md 须加入 membershipExceptions，否则会被拷进 app
Rockshot/Resources/Localization/manifest.json - xcstrings 分片清单，新增分片必须登记
scripts/build_and_run.sh - 已停用，转调 install_local.sh；不再启动 Debug 版
scripts/install_local.sh - 构建签名版，替换 /Applications/Rockshot.app 并重启，旧版备份到 .build/app-backups/。只编本机架构，不得用于发版
scripts/release-local.sh - 本机发版唯一入口：universal（arm64 + x86_64）归档、由内向外 Developer ID 签名、DMG、Sparkle BinaryDelta (.delta) 差分包生成、公证装订；产物在 .build/release-local/。CI 无签名密钥
scripts/import-lucide-glyphs.py - 界面图标唯一导入入口，生成 Assets.xcassets/Glyphs/lucide.*；代码经 Shared/Styles/Glyph.swift 解析。Lucide 许可见 THIRD_PARTY_NOTICES.md
scripts/dmg/render-background.swift - DMG 窗口背景唯一来源（中英文拖拽提示 + 三步安装路径），产出 assets/dmg-background{,@2x}.png 与发布用 .tiff；画布与 create-dmg 的窗口 660×440、图标 (180,150)/(480,150) 绑定，五处调用点（含 release-local.sh）须同步
assets/brand/rockshot-icon-1024.png - 品牌主图标源（黑底白色摇滚手势，由 assets/brand/icons/Rockshot.icon 经 ictool 生成）；AppIcon.appiconset 与 AppIcons/*.imageset 同步维护 5 套图标
Rockshot/Resources/Sounds/ - 截图快门音效 shutter-*.wav，由 Shared/Services/ScreenshotSound.swift 读取。文件须先处理成单声道 48 kHz、开头无静音、峰值 -6 dBFS；来源与许可见 THIRD_PARTY_NOTICES.md
Rockshot/Resources/Fonts/ - 标注文字工具的 6 款内置 OFL 字体，由 Features/Annotate/Models/AnnotateTextFont.swift 注册到本进程。许可见 FONT-LICENSES.txt 与 THIRD_PARTY_NOTICES.md
Rockshot/Resources/Assets.xcassets/MenubarIcon* - 5 套配套菜单栏模板图（默认摇滚手势 + 极简取景/工程蓝图/冰蓝贴纸/经典像素 R），MenuBarIconRenderer 统一按 89% alpha 边界归一化绘制
</config>

<install>
小白安装三道关，全部一键：
1. DMG：背景画拖拽箭头与三步路径。
2. 首次启动：不在「应用程序」里时 AppInstallLocationService 一键移入并重开（Services/AppIdentity）。
3. 引导第 3 步：与 macOS 截图快捷键撞键时一键接管，偏好设置可还原（Services/Shortcuts）。第 4 步权限走 RockshotPermissionCenter + 拖拽授权浮窗。
4. 默认开启（RockshotDefaultOnFeatures）：新装移入「应用程序」后自动开启开机启动（不动老用户与已有 config.toml）；rockshot 命令免管理员密码链到 ~/.local/bin（尊重 cliEnabled=false 与卸载记录）。
</install>

<fusion>
剪贴板历史与截图历史融合为同一个 feed：截图是一种 Clip。
支持全量/轻量（仅文本与本机截图）/按需收集三档收录模式、内容类型与体积/像素门槛、总磁盘配额自动淘汰、富文本伴生位图剥离、应用级仅屏蔽图片与就地右键规则（ClipboardCapturePolicy）。
支持连续粘贴栈 / 实时收集篮（PasteQueueManager + 浮动 Liquid Glass 胶囊，FIFO/LIFO）、斜杠智能令牌搜索（/shot /img /code /link /color /fav /today app: >1000 wide tall）与 AI 优化图（≤1568px）/ Markdown 复制。
macOS 15.4+ 读剪贴板需「始终允许」。ClipboardMonitor 只在已始终允许时读内容，否则只轮询 changeCount，不弹询问。
授权入口：引导第 4 步、剪贴板面板横幅、偏好设置 ▸ 剪贴板，均走 ClipboardAccess。
详见 Rockshot/Services/ClipboardLibrary/CLAUDE.md 与 Rockshot/Features/ClipboardLibrary/CLAUDE.md。
</fusion>

<annotate>
截图背景（丝绸流体渐变、自动配色、自动平衡、补边、边框与 macOS/Arc 窗口顶栏）由同一个 CoreGraphics 渲染器画出。画布预览、导出、Composer、Mockup 与视频共用它。
内建圆角焦点放大卡片（calloutCard）、渐进式打码样式（4 常用 + ⋯ 更多，含磨砂骨架屏 skeleton / secureRedact）、一键聊天头像与昵称打码（人脸 + 侧栏非人脸头像块 + 昵称锚定，避开时间戳与正文）及无损原位改字（Vision OCR + 边缘插值净版补丁 + 以字比字光学字体/字重匹配）。
详见 Rockshot/Features/Annotate/CLAUDE.md 与 docs/ANNOTATE.md。
</annotate>

<composer>
长图切片与 Bento / 前后对比工作室（ComposerWindowController.shared）：零断行语义切线（3:4 小红书、4:5、1:1、16:9）与 6 种对比/Bento/步骤流版式。
支持菜单栏、QuickAccess 卡片右键菜单、Combine 分流菜单及 rockshot://open/slicer、rockshot://open/bento 调用。
详见 Rockshot/Features/Composer/CLAUDE.md 与 docs/COMPOSER.md。
</composer>

<capabilities>
结构化 OCR 与 Bob 式截图翻译（Services/Media/OCR + Services/Media/Translation + Features/Capture/OCR + Features/Capture/Translation）：自动识别二维表格（输出 Excel/飞书 HTML+TSV、Markdown、CSV）与代码/终端块（去行号栏、恢复缩进、自动补回 Vision 吞掉的孤立 `}` 并支持辅助功能原文直读），识别链接/二维码/邮箱/电话时弹出统一快捷操作条，普通正文保持零打扰直拷；OCR 结果窗与截图翻译统一复用可折叠双栏对照壳体（OCR 默认以 440pt 紧凑卡片呈现、按文本行数自适应高度并记住单/双栏手调尺寸，右上角一键展开原图对照并持久化偏好；OCR 左栏支持截图划词选字、翻译左栏支持原图/原图译文切换与复制译图，OCR 点 `⌘T` 原地无跳动切换至翻译）；截图翻译默认激活 ⇧⌘1（同时支持快访浮卡「翻译」、超级钉图 T 键、截图并标注右侧「翻译」、剪贴板右键「翻译」），默认使用免配置 Google 免费翻译 + 第一/第二语言自动双向互译，提供即用即走失焦自动关闭、⌘P 钉住常驻、⌘R 连续重截、原文编辑与 PDF 合并换行、TTS 朗读及多引擎并列对比 + 内存 LRU 缓存。
超级钉图、统一临时中转架与滚动截图（Features/QuickAccess + Services/Capture/ScrollingCapture）：钉图默认图窗 GPU 等比缩放并支持四边四角手调大小、边框美化开关与共享样式预设（默认关并记住上次选择，自动剥离默认预设边框）、Live Text 划词取字（L 切换 / 按住 ⌘ 拖选）、就地快速标注（A）、25%–400% 滚轮缩放与 ≥300% 像素网格、即时 OCR；统一临时中转架（QuickAccessPinShelfController + DropShelfIngestor + DropShelfEdgeWakeMonitor + DropShelfFloatingIslandController + DropShelfMenuBarDropzoneController）合一承载收纳桌面钉图与全格式文件/文件夹寄存，采用抗 CoreDrag 吞事件的 40Hz 拖拽嗅探，支持 Dropover 式拖动晃两下或按 Space 原地弹出浮岛（可原地续拖、拖出或一键收边归位右缘）、Dropzone 式菜单栏下拉投放面板（主寄存槽 + 打包 ZIP / 进标注 / 拼图切图 / 发给 AI / 云分享五格快捷动作）、Yoink 式右缘拖拽磁吸唤醒、剪贴板面板一键放入（⌘⇧E）、锁定复用 vs 拖出销毁、多文件 Stack 合并/拆分与 WebP/HEIC 转 PNG；滚动截图框选即开拍（无多余开始阶段），配备高对比度暗色磨砂胶囊 HUD（实时高度、醒目蓝/橙一键自动滚动与自动吸附光标并激活目标窗口、620ms 惯性尾帧跟踪与闪烁光标兜底）、毛玻璃吸顶栏结构边缘检测与右下悬浮按钮剔除。
零翻车专业录屏与回溯录制（Features/Recording + Services/Capture/InstantReplay）：默认开启麦克风与 Studio 录制（支持录完进编辑器或自动运镜直出）、录前实时试音电平、5 秒静音防翻车提醒、可跳过 3·2·1 倒计时、⌘⇧R 一键重录、零闪烁壁纸遮罩隐藏桌面图标，以及全版本 macOS 13+ 内存环形 GOP 回溯录制（含密码管理器/锁屏隐私熔断与电池暂停）。
大片级录屏剪辑与字幕（Features/VideoEditor + Services/Media/ASR & Translation）：解析二阶弹簧运镜、丝滑光标轨迹、平移+缩放动态模糊、边缘采样内补边（inset）与同款背景美化面板、SubCast 四套视觉预设/开源中文字体/主副双语层级/预览拖拽定位，以及本地 Qwen3-ASR 与非阻塞双语翻译（Apple Translation 已装直连，未装自动无缝切 FreeWebTranslator）；云分享支持 S3 / R2 / WebDAV / Google Drive / Imgbb / Custom HTTP，并兼容 CleanShot X URL Scheme 迁移命令。
AI 服务商接入（Features/Agent/AIProviderPresetCatalog + Services/Networking）：本机 Magpie / Ollama / LM Studio / MLX / vLLM 在线即绿点置顶并自动选中加载模型，一键保存同时生效于截图翻译与 AI 标注；TokenDance / OpenRouter 浏览器 PKCE 授权换 Key，Codex / ChatGPT 账号登录存 `oauth:<base64>` 并走 Responses SSE（AIProviderOAuthService、OAuthLoopbackServer、OpenAIResponsesOAuthAdapter），协议见 docs/spec/CROSS_PLATFORM.md。
</capabilities>

<perf>
响应速度四条硬规则（2026-12-05 实测得出）:
1. 双击手势不得挂在按钮的祖先上。onTapGesture(count: 2) 会让子按钮单击先等完双击间隔（约 0.5 秒）。改挂在按钮的兄弟层，或按 clickCount 区分。
2. 参与签名或比较的序列化必须稳定。JSON 一律 .sortedKeys（SimpleTOMLWriter.json）。否则配置同步每 1.4 秒自触发一次。
3. 窗口上屏后的检查要留合成宽限期。orderFront 后下一拍 CGWindowList 必报不在屏，选区看门狗首检延后 250ms。
4. 设置页不用 Form(.grouped)、NavigationSplitView 与常驻动画预览，用 PrefForm / PrefSection 画卡片，不常用的块折叠后才渲染。详见 Rockshot/Features/Preferences/CLAUDE.md。
测量: 诊断日志自带 duration_ms；松手到出现预览的耗时从日志 "Area selection completed" 算到 "Quick access screenshot added"。
</perf>

<build>
构建与验证: scripts/install_local.sh（Release + Developer ID 签名，替换 /Applications/Rockshot.app 并重启）。这是唯一的运行入口。
测试: 用独立缓存目录 -derivedDataPath ~/Library/Caches/rockshot-test-derived-data -parallel-testing-enabled NO 再改 test，追加 CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=""（勿放 ~/Documents 下，否则未公证测试宿主会被 macOS TCC 阻塞 dyld）
注意: 测试产物是 ad-hoc 签名，只放 .build/test-derived-data。
日常使用: 测试与日常同一个 app，即 /Applications/Rockshot.app（ai.qiaomu.rockshot）。验证改动用 scripts/install_local.sh，不启动 Debug 版。
禁止: 构建后启动 Debug 产物，或用 build_and_run.sh、Xcode Run、open 打开 "Rockshot Debug.app"。Debug 与正式版同时运行会抢全局快捷键。
测试宿主: xcodebuild test 仍会生成 Debug 宿主，但 XCTest 下 RockshotApp 不建界面、不注册快捷键；跑完删掉 .build/test-derived-data 里的 "Rockshot Debug.app"。
注意: 默认 actor 隔离是 MainActor，纯函数工具标 nonisolated。
注意: 少数上游测试断言英文字符串，中文系统下会失败。
</build>
