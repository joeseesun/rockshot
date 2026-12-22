//
//  ReleaseNotesCatalog.swift
//  Rockshot
//
//  [INPUT]: Bundle Info.plist、appcast.xml（本地缓存或远端 SUFeedURL）、UserDefaults（lastSeenAppVersion）
//  [OUTPUT]: ReleaseNoteEntry、ReleaseNoteBadge、ReleaseNotesCatalog（解析 appcast、语义版本排序合并、版本徽章判定、内置日志、升级提示决策、上游与 README 谱系链接）
//  [POS]: Features/Updates 的更新说明数据源，供 ReleaseNotesWindowController、UpdaterManager 与关于页读取
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

nonisolated struct ReleaseNoteEntry: Identifiable, Equatable, Sendable {
  let version: String
  let build: String
  let date: String
  let headline: String
  let highlights: [String]

  var id: String { "\(version)-\(build)" }
}

nonisolated enum ReleaseNoteBadge: Equatable, Sendable {
  case current
  case newerAvailable
}

enum ReleaseNotesCatalog {

  // ============================================================
  // MARK: - 升级提示纯决策（可单测）
  // ============================================================

  /// 返回本次启动应当向用户轻提示「已升级至 vX.Y.Z」的版本号；不该提示时返回 nil。
  /// - 新装用户（引导未完成）：不弹升级提示，由启动流程静默记录当前版本。
  /// - 已完成引导的老用户：只要 `lastSeenVersion != currentVersion`（含从旧版首次升上来），提示一次。
  nonisolated static func upgradeVersionToAnnounce(
    currentVersion: String,
    lastSeenVersion: String?,
    onboardingCompleted: Bool
  ) -> String? {
    let trimmed = currentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, onboardingCompleted else { return nil }
    guard lastSeenVersion != trimmed else { return nil }
    return trimmed
  }

  nonisolated static var currentShortVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.5.0"
  }

  nonisolated static var currentBuildNumber: String {
    Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "255"
  }

  // ============================================================
  // MARK: - 内置版本日志兜底（离线可用，在线时与 appcast.xml 合并）
  // ============================================================

  nonisolated static let bundledEntries: [ReleaseNoteEntry] = [
    ReleaseNoteEntry(
      version: "2.9.18",
      build: "281",
      date: "2026-12-22",
      headline: "统一超级钉图原地标注（三端同步） · 连续 OCR/翻译纸带流 · Wave 1 高频增强",
      highlights: [
        "统一超级钉图原地标注（三端同步）：移除旧版独立小画板，所有钉图按 A 统一复用主标注引擎与外挂悬浮工具条/属性条（支持多行中文 IME 文字、选择、形状、箭头、画笔/荧光笔、真实马赛克、聚光灯、序号、撤销重做、⌘E 无损进完整编辑器），标注非破坏性挂载在干净原图上并与边框美化隔离。Windows v0.6.14 与 Linux v0.6.15 同步上线。",
        "连续 OCR 与翻译体验升级：钉住结果窗后再次识字/翻译自动原地追加为手风琴纸带流，未钉住保留 5 分钟回溯栈（⌘[/⌘] 翻阅），支持 ⇧⌘R 零拖拽原区刷新与 Shift 同屏连选批量。",
        "Wave 1 高频增强：选区 B 键贴合内容边缘、两图找茬对比（Space 零位移瞬切）、多图批量合并 OCR、安全可搜索 PDF 导出（打码区自动剔除文本流）、⌥⇧⌘C 无痕复制、双击修饰键全局快捷键（⌘⌘/⌥⌥/⌃⌃/⇧⇧）及自定义 HTTP 远端删除。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.17",
      build: "280",
      date: "2026-12-20",
      headline: "标注参数完整记忆（三端同步） · Quick Access 顺滑横滑 · 录屏与编辑原子保护",
      highlights: [
        "修复画完矩形等标注自动选中后调整粗细、圆角、线型、颜色不记住默认值的问题，并补齐线型、文字加粗/描边/字体/样式、放大镜、水印与 Standby 预热窗口默认刷新；打码强度与线宽语义隔离。",
        "修复全新安装下改选 SF Pro 后下次打开被旧迁移覆盖回思源黑体的问题；Windows v0.6.13 与 Linux v0.6.14 同步在 config.toml [annotate] 持久化标注默认参数。",
        "合并上游 Snapzy PR #812/#863/#864/#874/#930-#936：Quick Access 横滑防裁切与 120Hz 触控板流畅度优化、滑入即显操作按钮、录屏收尾/混音超时与索引保护、视频/GIF 编辑原子暂存与失败回滚、标注会话与临时截图防误删、云删除目标校验、CLI 并发独占输出与 TOML 边界修复。",
        "打磨 OCR/翻译卡片自适应高度、剪贴板护栏提示、按键监听与选区即时标注缩放体验。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.16",
      build: "279",
      date: "2026-12-15",
      headline: "全面根治卡死 · 录屏可包含 Rockshot 自身 · 截图质量可调 · 更轻的 ⇧⌘7 工具条",
      highlights: [
        "全面根治卡死：按键监听不再拦截系统键盘，遮罩任意时刻 Esc 必退；iPhone 接力剪贴板、离线网络盘、无响应 App 不再让 Rockshot 卡住数秒；剪贴板连续搜索每键约 5ms。Windows v0.6.12 与 Linux v0.6.13 同步修复卡死。",
        "录屏、GIF 与滚动截图可包含 Rockshot 自身界面，⇧⌘7 框选 Rockshot 窗口录制不再穿透；截图压缩质量可调（默认 95%，WebP 100% 无损），外接缩放 4K 屏不再发虚。",
        "⇧⌘7 工具条瘦身：同类工具合并，默认常驻钉图、识别文字、录视频、美化，全部操作可自定义；悬停虚线框与手型、⌘ 拖动任意标注；翻译/OCR 窗自动长高，标注默认展开美化栏，录屏智能缩放默认更舒适且参数自动记住。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.15",
      build: "278",
      date: "2026-12-15",
      headline: "多屏零拷贝显存极速响应 · 小巧自适应 OCR 卡片 · 滚轮直调参数与文本框四边缩放",
      highlights: [
        "多屏 ⇧⌘7 / ⇧⌘4 零拷贝显存提速与暖面板复用（#23）：全屏冻结底图改为后台并行构造 IOSurface + AppKit 原生 CALayer 直出，绕开主线程 CPU 色域转换，配合 45 秒面板暖池与非交集副屏裁剪显著消除多屏唤起与松手卡顿。",
        "小巧自适应 OCR 结果窗（⇧⌘2）：默认以 440pt 紧凑卡片呈现并按文本行数贴合高度，分别记住单栏与双栏手调尺寸，需要对照原图或划词时右上角一键展开。",
        "鼠标滚轮双层调参 & 文本框四边自由调整：直滚调线宽/马赛克/字号/透明度，⌥+滚轮调圆角/角度并附轻 HUD 提示；文本框支持四边拖拽调换行宽与最小高度；Windows v0.6.11 与 Linux v0.6.12 同步上线。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.14",
      build: "277",
      date: "2026-12-15",
      headline: "PixPin/QQ 式悬浮工具条与一键直录视频 GIF · 微信式 8 向选区光标 · 背景色记忆与无损 GIF 点击特效",
      highlights: [
        "一体化悬浮截图录屏条（⇧⌘7）：⇧⌘4 默认还原直接截图，⇧⌘7 在选区下沿展开单行悬浮条，支持一键直录视频 / GIF（按住 ⌥ 点按钮进录前设置）、标注、长截图、OCR、翻译与美化跳转；按下其他快捷键自动退出并无缝切换。",
        "微信式选区四角/全边缩放光标 + 轻量自适应标注窗：选区与录屏框四角与四边实时切换方向缩放指针；标注窗默认收起左栏按图幅紧凑打开，并记住上次非白色纯色/内边背景。",
        "快访/剪贴板原位动态播放 GIF 与视频 + Studio 6 套点击特效 + 无损 GIF 重导出 + Bento 2.0（显著性居中、直角/多段折线箭头、单图非破坏裁剪）。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.13",
      build: "276",
      date: "2026-12-14",
      headline: "极速零延迟截图交互与内存大幅瘦身 · 美化引擎 2.0（纹理/光影/比例/壁纸） · 三端同步更新",
      highlights: [
        "截图响应与内存全面优化：消除冻帧与截后标注切换延迟，截后零落盘内存直传，裁切后瞬时释放整屏底图；阴影与背景缓存限制 48MB 上限；无字画面 <1ms 预筛免唤 OCR，Vision 子进程闲置 10 秒自动归还约 135MB 内存。",
        "截图美化引擎 2.0（Backdrop Studio 2.0）：支持渐变 / 8 套程序化影棚纹理 / 壁纸（填充·适应·平铺+模糊压暗）/ 纯色预设、5 套自然光影叠加、8 种比例画布、边缘感知同心 Inset 与环境染色投影。",
        "支持「在截图中包含 Rockshot 窗口」开关（capture.screenshot.include_rockshot），Windows v0.6.9 与 Linux v0.6.10 同步上线。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.12",
      build: "275",
      date: "2026-12-13",
      headline: "全新品牌图标与 5 套解锁换肤体系 · 官网直连更新源加速与失败引导 · 录屏工具栏与 GIF 提速",
      highlights: [
        "全新品牌主图标与 5 套可解锁图标：主图标焕新为暗夜摇滚，设置页新增「应用图标」解锁体系（暗夜摇滚、极简取景、工程蓝图、冰蓝贴纸与隐藏彩蛋「经典像素 R」），支持程序坞与菜单栏联动换肤与战绩推荐卡分享。",
        "应用内更新源升级至官网直连镜像 https://rockshot.qiaomu.ai/appcast.xml，大幅提升国内网络检查更新稳定性；检查或下载异常时自动提供一键前往官网下载引导。",
        "录屏工具栏改为非抢焦点面板不再抢夺焦点；GIF 导出接入 -O2 二分压缩算法，成片更快更小。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.11",
      build: "274",
      date: "2026-12-13",
      headline: "OCR 与截图翻译统一可折叠双栏对照窗 · 滚动长截图一键自动滚动重构 · 标注快拷/截图标签/划词翻译（三端同步）",
      highlights: [
        "OCR 与截图翻译统一可折叠双栏对照窗：两个入口保持职责独立，顶栏一键展开/收起左侧原图栏（折叠回 440pt 紧凑卡片并持久化偏好）；OCR 左栏支持截图划词选字、⌘T 携图原地切翻译，翻译左栏支持原图/原图译文原位切换与复制译图。",
        "滚动长截图体验重构：框选即开拍无多余开始步骤，全新高对比度暗色胶囊 HUD 分组展示「自动滚动 | 取消 · 完成并标注 · 完成」，点自动滚动自动吸附光标至安全内区并激活目标窗口，620ms 惯性尾帧跟踪与闪烁光标兜底大幅减少缺帧中断。",
        "补齐社区高票需求：标注编辑器未选中对象按 ⌘C 直接拷整图、非编辑态按 Enter/⌘Enter 复制并关闭（#11）；剪贴板截图支持标签编辑与筛选（#18）；新增划词翻译并加固自定义翻译 API 提示词防泄露（#9）。",
        "Windows (v0.6.8) 与 Linux (v0.6.9) 同步发布同款双栏对照窗、标注快捷复制、截图标签与翻译加固。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.10",
      build: "273",
      date: "2026-12-12",
      headline: "OCR 识字与截屏翻译默认冻结屏幕 · 修复应用内检查更新链路并新增发版实测门禁",
      highlights: [
        "OCR 识字与截屏翻译默认冻结屏幕：按下快捷键瞬间 17–25ms 定格视频字幕、悬停菜单与滚动内容，框选时支持按 F 切换冻结/实时，松手直接从冻帧裁图并对齐 Windows / Linux 体验。",
        "冻帧所见即所识：冻结模式下严格识别冻帧像素，避免底层画面切帧或弹窗关闭导致实时无障碍文本错位；OCR/翻译浮窗接入窗口排除登记，连续重截不留残影。",
        "修复应用内 Sparkle 检查更新源并固化发版门禁脚本，确保每次发版 appcast.xml、DMG 与增量包在线 200 可达。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.9",
      build: "272",
      date: "2026-12-11",
      headline: "核心截图与美化链路 4×–100× 性能优化 · 修复窗口美化黑边/双重阴影/白角与 Win/Linux 社区 Bug",
      highlights: [
        "核心性能大幅提速：选区首帧冻结实测提速 4.2×–6×（17–25ms 出框）、4K 丝绸背景与颗粒渲染借助 24 MB 缓存与 4 条外框矩形裁切提速 8.2×（111.6ms → 13.6ms）、边缘分析内存降 600×、标注未改直关零重绘零重复 OCR（~700ms → <2ms）。",
        "彻底修复窗口美化黑框、双重黑影与白角：1/4 降采样阴影改用离屏投射消除四周细黑线；窗口截图命中默认美化预设时自动省略 macOS 原生大黑影；移除 PNG 强制白色 bKGD 块确保圆角四角真透明。",
        "Windows (v0.6.7) 根治录屏停止报错 0x80004005（修复 MediaTranscoder 生命周期、时间戳单调队列、AudioMixer 启动顺序并支持软编自动回退）。",
        "Linux (v0.6.8) 合并社区 PR #4 修复 Wayland/CLI IPC socket 误删，补齐全部 7 页设置中文即时切换并优化托盘图标。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.8",
      build: "271",
      date: "2026-12-11",
      headline: "OCR 可编辑结果窗口与后台可配置模式 · 一键原地接力翻译窗（三端同步）",
      highlights: [
        "偏好设置 → 捕捉 → 文字识别新增「识别结果」模式：支持「直接复制」（默认）与「打开文字窗口」（可选是否同时自动复制，默认关闭不污染剪贴板）；框选 OCR 松手时按住 ⌥ 可单次临时反转模式。",
        "同源轻量可编辑 OCR 悬浮窗：0ms 弹出识别中骨架屏，识别后支持局部改字、选区优先复制/翻译、合并换行（⌘⇧J）、还原原文、未保存编辑点外部防误丢，以及 ⌘P 钉住与 ⌘R 连续重截。",
        "点击「翻译」或按 ⌘T 原地无缝切换为现有 Bob 式翻译卡片（沿用钉住状态与当前修改/选中文本）；表格、代码与链接/二维码操作统一收编在结果窗内展示，不叠弹多余浮卡。",
        "Windows (v0.6.6) 与 Linux (v0.6.7) 同步上线同款 OCR 结果窗与 [capture.ocr] 配置契约。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.7",
      build: "270",
      date: "2026-12-11",
      headline: "默认冻结屏幕实现所见即所截 · 底部模式切换胶囊（A / Space / F）· 截图与标注核心性能内存深度优化",
      highlights: [
        "默认开启「冻结屏幕」所见即所截（新装与存量用户一次性平滑迁移）：按截屏键瞬间定格当前画面，菜单栏日历弹层、通知中心及正在播放的视频帧不再消失或继续播放；实况模式同步修复消失弹层合成兜底。",
        "底部居中新增磨砂模式切换胶囊（区域 / 窗口 A / 已冻结 F），支持点击或按 A、拖拽前按 Space 一键切换区域与窗口吸附（拖拽中按 Space 仍平移选区），按 F 随时在当前截图内切换冻结/实况（Windows v0.6.5 与 Linux v0.6.6 同步支持）。",
        "截图与标注核心链路深度性能与内存优化：引入内存直传消除重复读写盘、阴影与背景渲染 10× 提速并设 48 MB 缓存上限、副屏并行抓取与 GPU 帧缓冲快路径、选区裁切后即刻释放冻结底图、无字截图 <1ms 预筛跳过后台 OCR 唤醒。",
        "「截图并标注（⇧⌘7）」支持独立自定义工具栏顺序与常驻项；滚动长截图 HUD 新增「标注」按钮一键进入编辑；录屏区域引导精简为紧凑单行胶囊。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.6",
      build: "269",
      date: "2026-12-10",
      headline: "截图并标注全工具一致支持双击复制退出 · 快捷键一键清空置空（三端同步）",
      highlights: [
        "截图并标注（⇧⌘7）全工具一致双击确认：无论处于选择模式还是已选中箭头/方框/打码/画笔/序号/文字等任意工具，画布同点双击即可直接完成复制并退出，无需切回选择模式或点击完成按钮。",
        "智能防误触与零残留：双击时自动静默回滚单击落物型工具第 1 下产生的临时元素（如序号/贴纸/空文本框），同时完整保留不同位置快速连点 ①②③ 与双击已有文字框进入编辑的体验。",
        "快捷键设置支持显性一键清空置空：每行快捷键右侧新增固定槽位零抖动 × 清空按钮与齿轮菜单「清空快捷键」项，录制态提示「按键 · ⌫ 清空」，置空后显示「未设置」并彻底解绑全局热键。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.5",
      build: "268",
      date: "2026-12-09",
      headline: "截图并标注竖排栏直达 OCR/翻译与防重叠 · 0ms 翻译卡片 + ⇧⌘1 快捷键 · 自动吸附 5 项根因修复 · 选区快捷键轻提示",
      highlights: [
        "截图并标注（⌘⇧7）右侧竖排操作栏新增「OCR 识别文字」与「截图翻译」按钮，并新增小选区智能避让算法，彻底杜绝横竖两栏重叠遮挡。",
        "截图翻译交互重构与快捷键升级：松手 0ms 即刻以非激活浮窗弹出「正在识别文字…」骨架卡片，修复后台标注窗抢焦点导致翻译卡一闪而过的问题；收纳「提取主体截图」，将默认快捷键 ⇧⌘1 正式让给截图翻译。",
        "截屏框选自动吸附窗口与 UI 元素 5 项根因修复：首帧 <2ms 同步 WindowServer 快照、元素查询串行化防乱序覆写、跨屏与移出自动清残留，吸附全程稳定跟手。",
        "新增选区左下角 1–2 条上下文快捷键轻提示（可在「设置 → 截图」随时关闭），并在「截图后动作」下方补齐悬浮预览卡自动关闭开关与秒数设置直达入口。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.4",
      build: "267",
      date: "2026-12-09",
      headline: "截图并标注默认选择模式+双击复制即退 · 微信打码覆盖对话人名与单块点删 · 启动/截后/内存全面提速",
      highlights: [
        "截图并标注效率闭环：默认进入「选择模式」（偏好设置可一键开启「记住上次使用的工具」）；选择模式下双击截图区域零延迟复制并退出，点击复制/⌘C 默认复制后自动退出（按住 ⌥ 点复制可临时保持打开）并弹出紧凑「已复制到剪贴板」提示。",
        "微信/飞书聊天一键打码补齐对话内人名与昵称：新增子串级精准遮盖 `@昵称`、撤回/拍了拍/邀请入群等系统提示人名、引用回复昵称、发送者昵称正文复现与私聊顶栏名称，同时不误伤正文与时间戳。",
        "聊天与敏感信息打码后支持单块直选删除：点击自己头像或昵称上的遮盖块即可单独选中按 Delete 删除，画布多选后纯单击也自动收窄为单选，⌘Z 仍可单步撤销整批。",
        "冷启动、截后打开标注与长驻内存提速：启动签名校验移至后台线程，默认预设自动应用消除重复读盘与解码并异步写 Sidecar/历史库，全模块图片缓存接入内存压力自动回收，并清理视频导出逐帧日志输出。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.3",
      build: "266",
      date: "2026-12-09",
      headline: "标注图外起笔与清晰画布边界 · 开窗极速提速 · 聚光灯暗度/废纸篓保存/窗口残影全面修复",
      highlights: [
        "标注工作台改用中性灰/深炭灰底色并增加仅预览可见的 1px 画布描边与轻投影；开启自动扩画布时可直接从图片外空白区起笔标注并实时扩画布，关闭时支持跨边拖拽吸附。",
        "丝绸流体背景改用 64 项预计算梯度表 + O(1) 滑动窗口模糊与异步分级渲染，显著加快截图后打开标注编辑窗口的首帧弹出速度。",
        "补齐截图选区即时标注栏缺失的聚光灯「暗度」滑杆，修复主编辑器窄窗裁切及多聚光灯/未选中态拖暗度不生效问题。",
        "修复删除默认文件夹后 macOS Bookmark 追进 iCloud 废纸篓导致截图存入废纸篓的 Bug；修复设置页搜不到保存目录的问题并展示完整保存路径。",
        "修复快捷键截图时把正在渐隐的 Rockshot 窗口截成半透明残影的问题，截图隐藏自家窗口零动画瞬间消失并在截完后无损恢复。",
        "修复设置页「常用全局快捷键」点「重置为默认值」界面不刷新及齿轮菜单「已启用」灰显的问题，整页重置同步恢复剪贴板与截图翻译默认键。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.2",
      build: "265",
      date: "2026-12-08",
      headline: "箭头自动高对比度描边（经典/渐宽全支持）· 根治系统截图撞键导致选区假卡死",
      highlights: [
        "箭头新增独立「描边」一键开关（默认开启）：与「经典细线 / 渐宽实心」完全解耦，根据箭头主色亮度自动配亮白边或深炭黑边，红底红箭、白底白箭都能清晰分离，不再融进背景。",
        "经典细线箭头（含虚线与双向端点）、渐宽箭头、序号指针箭头与钉图快速标注全面统一高清外描边与单层干净外阴影，彻底修复旧版白边发灰与厚度减半问题。",
        "根治系统自带截图快捷键撞键导致的选区假卡死：触发 ⇧⌘3/4/5 时零延迟检测系统截图冲突，撞键时不再与系统截图叠画争抢鼠标，直接提示并支持一键接管；老版本升级或系统更新重置热键后启动即主动提醒接管。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.1",
      build: "264",
      date: "2026-12-08",
      headline: "剪贴板新增「最近常用」与全量交互修复 · 独立「中转架」设置与设置页全局搜索 · 拖起自动弹出中转默认关闭",
      highlights: [
        "剪贴板新增「最近常用」分类：自动收录复用次数 ×2 及以上的高频条目并按使用频次倒序排列；点击「放入中转架」后保持剪贴板打开便于连续收集，搜索为空时直接按 Delete 可删当前焦点项。",
        "全面修复剪贴板悬停与复制/删除 Bug：修复切分类/删条目/缩放后残留坐标导致悬停不出按钮、点删除与点复制失效的问题；修复列表模式悬停按钮遮挡「已复制」反馈、触控板微晃吞点击、右侧检查栏不同步及清理图片确认框偶发锁死悬停。",
        "设置页新增独立「中转架」一级分区与全局搜索（⌘F）：将中转架从「快速访问」折叠块迁出并默认关闭「拖起文件自动弹出」（保留晃两下/按空格/菜单栏/右缘主动唤出）；支持中英文搜设置项并自动展开折叠块滚动高亮定位。",
        "修复更新说明窗口版本排序与「当前版本」徽章错位：按语义版本降序合并并严格按当前运行版本贴标。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.9.0",
      build: "263",
      date: "2026-12-08",
      headline: "统一临时中转浮岛（拖起即出 / 晃两下唤出）· 标注/拼图/翻译/压缩四合一 · 修复 Codex 账号登录与系统热键接管",
      highlights: [
        "统一便携中转浮岛：拖起任意文件、文件夹、图片或文本即在光标右侧 28pt 弹出（左右晃两下或按空格随时召回手边），与顶部菜单栏 Dropzone 统一内置「寄存框 + 标注 / 拼图 / 翻译 / 压缩」4 大核心动作；支持任意拖动位置、Finder 自然排序、首击 × 移出、单条/整组拖出与一键动画收边成右缘最小胶囊。",
        "顶部菜单栏 Dropzone 提前感应：扩展至菜单栏下方 96pt 提前滑出并按指针实时高亮，自然避开 macOS 顶边多桌面手势；右侧停靠架阴影与弹出/收回手感全面精修并严格单窗互斥。",
        "修复 Codex / ChatGPT 账号登录测试报错与钥匙串 -25293：对齐 Codex Responses 协议与合法空 SSE 完成判定，账号登录改用纯文本探针；钥匙串 ACL 冲突自动重建并具备 0600 本地兜底。",
        "修复系统截图快捷键冲突漏检与接管：改为读取 WindowServer 实时状态（CGSIsSymbolicHotKeyEnabled），单次批量接管并在引导完成时自动启用全局快捷键。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.8.0",
      build: "262",
      date: "2026-12-08",
      headline: "统一临时中转架 · 剪贴板双层结构与四档保留 · 滚动截图流畅度升级",
      highlights: [
        "统一右侧临时中转架（Drop Shelf）：与钉图暂存架合一，支持拖文件/图片/文本到菜单栏图标、屏幕右缘拖拽磁吸唤醒与剪贴板 ⌘⇧E 放入，提供锁定复用 vs 拖出即焚、多文件 Stack 合并/拆分与一键打包 ZIP。",
        "剪贴板双层视觉与列表分栏检查器：中性实底卡片与描边悬停反馈、全宽大色块色卡、底栏状态条、列表右侧检查器；支持原生 AppKit 文件拖出（自动物化微信朋友圈兼容 PNG）与 ⌘R 在访达中显示。",
        "1 天 / 7 天 / 30 天 / 永久四档历史保留与性能大提速：实时自动淘汰过期条目并豁免收藏；列表虚拟化 + 单窗口指针追踪 + 后台磁盘扫描 + 跨应用语义纯文本去重。",
        "滚动截图更丝滑：新增预览切片缓存，自动滚动步间停顿由 300ms 降至 50ms，减少 HUD 冗余重绘。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.7.1",
      build: "261",
      date: "2026-12-07",
      headline: "自定义标注工具栏 · ⇧⌘7 工具条位置可选 · 修复双屏文字输入",
      highlights: [
        "自定义标注工具栏：通过「更多」末尾、工具栏右键或 设置 ▸ 标注 ▸ 工具 打开自定义面板，支持勾选或跨分隔线拖拽控制上栏顺序与「更多」收纳，实时生效并同步写入 config.toml，隐藏工具仍保留单键快捷键。",
        "⇧⌘7 截图并标注工具条支持选择「选区上方 / 选区下方」（空间不足自动翻侧），贴合 Snipaste / PixPin 习惯。",
        "修复双屏环境下 ⇧⌘7 添加文字看不见的问题（仅文字所在屏幕挂载输入框），并修复快速连续打字选框滞后换行及导出前未提交编辑中文字。",
        "精简内置更新说明窗口，移除 Snapzy 演进分页，关于页对应链接直接跳转 GitHub README。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.7.0",
      build: "260",
      date: "2026-12-07",
      headline: "Bob 式悬浮截图翻译 · 38 套云端与本机模型 · 浏览器一键授权",
      highlights: [
        "Bob 式截图翻译（⌥⇧2）：框选即弹悬浮译文卡，点窗外自动收起，⌘P 钉住、⌘R 重截、⌘↩ 复制并关闭；快速访问卡片、钉图（T）与剪贴板右键也能直接翻译。",
        "中英自动双向互译：中文译英文、外文译中文；支持 PDF 断行合并（⌘⇧J）、自然人声朗读译文与多服务并排对照。",
        "38 套云端与本机模型：词元跳动、硅基流动、OpenRouter、DeepSeek、OpenAI、Claude、Gemini、Kimi、GLM、通义、豆包，以及 Magpie、Ollama、LM Studio 等本机免 Key 服务。",
        "浏览器一键授权：词元跳动、OpenRouter 一键取回 Key；Codex 与 ChatGPT 账号登录免填 Key；本机 Magpie / Ollama 在线自动亮绿点并带出模型。",
        "「AI 与翻译」拆为截图翻译、AI 模型、语音字幕三栏，首屏只留核心选项；修复截图翻译漏字与长段落截断。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.5.0",
      build: "255",
      date: "2026-12-06",
      headline: "剪贴板防膨胀护栏与灵动意图 · 100× 内存与检索优化 · 录前相机预览 · 截图钉桌面与 Snipaste 取色",
      highlights: [
        "剪贴板防膨胀护栏与灵动意图：新增全量/轻量/按需三档采集模式、磁盘配额上限、自动剥离微信/Office 伴随冗余位图、按应用过滤图片及 30 分钟定时暂停；支持即敲即算、追踪链接净化、API Key 脱敏与全色域工作台。",
        "100× 性能与内存隔离：本机 Vision OCR 升级为短生命周期独立守护进程，空闲 10s 自动归还约 135MB 权重内存；剪贴流升级为 O(1) 增量索引与内存压力自动卸荷。",
        "录前摄像头实时预览与钉图增强：录屏选区阶段即可实时预览并磁吸摆放摄像头画中画，开录零重连无缝衔接；新增 `⇧⌘8` 区域截图直钉桌面、选区内 `⌘T` 钉图、剪贴板图像/色卡/文本贴图与双击关闭。",
        "交互细节打磨：Snipaste 式实时像素取色（按 `X` 秒切 HEX/RGB、按 `C` 复制即退）、`100ms` 暗色毛玻璃快捷键 Tooltip、默认四边等宽截图美化留白、引导页实时语言切换，以及 `145ms` 清脆上扬五度复制确认音。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.4.3",
      build: "254",
      date: "2026-12-06",
      headline: "丝滑无感更新 · 截图一键发 AI · CLI 无头美化与步骤标注",
      highlights: [
        "无感自动更新与更新说明：接入 Sparkle Gentle Reminders 防抢焦点，默认后台预下载并支持 .delta 增量包；升级重启后轻提示查看本次更新内容。",
        "截图一键发送到 AI：快捷访问卡片与剪贴板右键菜单新增「发送到 AI」，自动识别本机已装的 Claude、ChatGPT、Antigravity、Cursor、Cherry Studio 等应用，复制 AI 优化图并唤起粘贴；内置 AI 自动化预设。",
        "CLI 无头画布美化与步骤标注：`rockshot capture` 支持 `--beautify`，新增 `rockshot annotate` 支持丝绸流体背景、macOS 窗口顶栏、OCR 文本定位、`①②③` 步骤徽章、自动吸附高亮框与气泡说明。",
        "开源演进说明：全面焕新仓库主页，清晰致谢上游开源项目 Snapzy（BSD-3-Clause）并完整列出 Rockshot 新增与重写的模块。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.4.2",
      build: "253",
      date: "2026-12-06",
      headline: "修复放大光标十字准星残留 · 微信剪贴板缩略图自愈 · CLI 免密默认就绪",
      highlights: [
        "修复区域截图混入十字准星：开启系统放大鼠标指针等软件光标时，Core Graphics 快速快照自动剔除 cursorWindow 层级窗口。",
        "修复微信等应用复制图片偶发无预览缩略图：按「可读原文件 → 非 TIFF 剪贴板图像 → TIFF 字节」逐级回退，并为历史无图条目后台自动补齐预览图。",
        "CLI 与新装开机自启默认就绪：`rockshot` 免管理员密码自动软链至 `~/.local/bin/rockshot`；全新安装移入「应用程序」后默认开启开机启动。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.4.1",
      build: "252",
      date: "2026-12-06",
      headline: "Apple 芯片 + Intel 双架构通用安装包",
      highlights: [
        "安装包升级为 Universal（arm64 + x86_64 合一），Apple Silicon 与 Intel Mac 共用同一 DMG 与同一条 Sparkle 自动更新通道。"
      ]
    ),
    ReleaseNoteEntry(
      version: "2.4.0",
      build: "251",
      date: "2026-12-06",
      headline: "一键丝滑安装 · 长图切片工作室 · 结构化 OCR · 超越级标注与录屏",
      highlights: [
        "零卡点安装引导：中文拖拽提示 DMG、不在「应用程序」一键移入重开、系统 ⌘⇧3/4/5 快捷键一键接管与可逆还原、拖拽式权限开通。",
        "长图切片与 Bento 拼图工作室：小红书 3:4 / 4:5 等比例零断字语义切线，前后对比与步骤流版式。",
        "剪贴板深度融合：连续粘贴栈、实时收集篮、斜杠智能搜索（/shot /img /code /link /color /fav）、图片灯箱与内联视频播放。",
        "超越级标注与视频剪辑：焦点放大卡片、一键聊天头像昵称打码、无损原位改字（本机字体光学匹配）；录前试音、静音提醒、弹簧运镜与双语字幕。"
      ]
    ),
  ]

  nonisolated static let snapzyRepositoryURL = "https://github.com/duongductrong/Snapzy"
  nonisolated static let snapzyLineageReadmeURL = "https://github.com/joeseesun/rockshot#与开源项目-snapzy-的关系及新增能力"

  // ============================================================
  // MARK: - Appcast XML 解析与在线热同步
  // ============================================================

  /// 解析 Sparkle `appcast.xml` 中的版本说明，按版本号合并内置兜底条目并严格按语义版本降序排列。
  nonisolated static func mergedEntries(
    appcastData: Data?,
    bundled: [ReleaseNoteEntry] = bundledEntries
  ) -> [ReleaseNoteEntry] {
    guard let appcastData, !appcastData.isEmpty else { return sortEntriesDescending(bundled) }
    let parsed = parseAppcastXML(appcastData)
    guard !parsed.isEmpty else { return sortEntriesDescending(bundled) }

    var seenVersions: Set<String> = []
    var result: [ReleaseNoteEntry] = []
    for entry in parsed {
      let key = normalizedVersionKey(entry.version)
      if seenVersions.insert(key).inserted {
        if let matched = bundled.first(where: { normalizedVersionKey($0.version) == key }),
           entry.headline.isEmpty || entry.highlights.isEmpty {
          result.append(ReleaseNoteEntry(
            version: entry.version,
            build: entry.build.isEmpty ? matched.build : entry.build,
            date: entry.date.isEmpty ? matched.date : entry.date,
            headline: entry.headline.isEmpty ? matched.headline : entry.headline,
            highlights: entry.highlights.isEmpty ? matched.highlights : entry.highlights
          ))
        } else {
          result.append(entry)
        }
      }
    }
    for item in bundled where seenVersions.insert(normalizedVersionKey(item.version)).inserted {
      result.append(item)
    }
    return sortEntriesDescending(result)
  }

  /// 按当前运行版本号计算某条更新日志的徽章，避免把非当前版本误标为「当前版本」。
  nonisolated static func badge(
    for entry: ReleaseNoteEntry,
    currentVersion: String = currentShortVersion
  ) -> ReleaseNoteBadge? {
    switch compareVersions(entry.version, currentVersion) {
    case .orderedSame:
      return .current
    case .orderedDescending:
      return .newerAvailable
    case .orderedAscending:
      return nil
    }
  }

  nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
    let leftParts = numericVersionParts(lhs)
    let rightParts = numericVersionParts(rhs)
    let count = max(leftParts.count, rightParts.count)
    for index in 0..<count {
      let left = index < leftParts.count ? leftParts[index] : 0
      let right = index < rightParts.count ? rightParts[index] : 0
      if left != right {
        return left < right ? .orderedAscending : .orderedDescending
      }
    }
    return .orderedSame
  }

  private nonisolated static func sortEntriesDescending(_ entries: [ReleaseNoteEntry]) -> [ReleaseNoteEntry] {
    entries.sorted { lhs, rhs in
      let versionOrder = compareVersions(lhs.version, rhs.version)
      if versionOrder != .orderedSame {
        return versionOrder == .orderedDescending
      }
      let leftBuild = Int(lhs.build.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
      let rightBuild = Int(rhs.build.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
      return leftBuild > rightBuild
    }
  }

  private nonisolated static func numericVersionParts(_ raw: String) -> [Int] {
    let trimmed = raw
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
    let core = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
    let parts = core.split(separator: ".").map { segment -> Int in
      let digits = segment.prefix(while: { $0.isNumber })
      return Int(digits) ?? 0
    }
    return parts.isEmpty ? [0] : parts
  }

  private nonisolated static func normalizedVersionKey(_ raw: String) -> String {
    var parts = numericVersionParts(raw)
    while parts.count > 1 && parts.last == 0 {
      parts.removeLast()
    }
    return parts.map(String.init).joined(separator: ".")
  }

  nonisolated static func parseAppcastXML(_ data: Data) -> [ReleaseNoteEntry] {
    let parser = AppcastReleaseNotesParser(data: data)
    return parser.parse()
  }
}

// ============================================================
// MARK: - 轻量 XML 解析器（提取 item 版本与 <h3>/<li> 摘要）
// ============================================================

private nonisolated final class AppcastReleaseNotesParser: NSObject, XMLParserDelegate {
  private let data: Data
  private var entries: [ReleaseNoteEntry] = []

  private var inItem = false
  private var currentElement = ""
  private var buffer = ""

  private var shortVersion = ""
  private var buildVersion = ""
  private var pubDate = ""
  private var descriptionHTML = ""

  init(data: Data) {
    self.data = data
  }

  func parse() -> [ReleaseNoteEntry] {
    let xml = XMLParser(data: data)
    xml.delegate = self
    _ = xml.parse()
    return entries
  }

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String] = [:]
  ) {
    let name = qName ?? elementName
    if name == "item" {
      inItem = true
      shortVersion = ""
      buildVersion = ""
      pubDate = ""
      descriptionHTML = ""
    }
    currentElement = name
    buffer = ""
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    guard inItem else { return }
    buffer += string
  }

  func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
    guard inItem, let text = String(data: CDATABlock, encoding: .utf8) else { return }
    buffer += text
  }

  func parser(
    _ parser: XMLParser,
    didEndElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?
  ) {
    let name = qName ?? elementName
    guard inItem else { return }

    let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
    switch name {
    case "sparkle:shortVersionString":
      shortVersion = value
    case "sparkle:version":
      buildVersion = value
    case "pubDate":
      pubDate = Self.formatPubDate(value)
    case "description":
      descriptionHTML = value
    case "item":
      inItem = false
      if !shortVersion.isEmpty {
        let (headline, items) = Self.extractHighlights(from: descriptionHTML)
        entries.append(ReleaseNoteEntry(
          version: shortVersion,
          build: buildVersion,
          date: pubDate,
          headline: headline,
          highlights: items
        ))
      }
    default:
      break
    }
    buffer = ""
  }

  private static func formatPubDate(_ raw: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z"] {
      formatter.dateFormat = format
      if let date = formatter.date(from: raw) {
        let out = DateFormatter()
        out.dateFormat = "yyyy-MM-dd"
        return out.string(from: date)
      }
    }
    return raw
  }

  private static func extractHighlights(from html: String) -> (String, [String]) {
    var headline = ""
    if let h3Range = html.range(of: #"<h3[^>]*>(.*?)</h3>"#, options: [.regularExpression, .caseInsensitive]) {
      headline = stripHTML(String(html[h3Range]))
    }
    var items: [String] = []
    let pattern = #"<li[^>]*>([\s\S]*?)</li>"#
    if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
      let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
      for match in regex.matches(in: html, range: nsRange) {
        if let range = Range(match.range(at: 1), in: html) {
          let cleaned = stripHTML(String(html[range]))
          if !cleaned.isEmpty { items.append(cleaned) }
        }
      }
    }
    return (headline, items)
  }

  private static func stripHTML(_ raw: String) -> String {
    raw
      .replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: "", options: [.regularExpression, .caseInsensitive])
      .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: "&amp;", with: "&")
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
