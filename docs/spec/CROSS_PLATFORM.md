# 跨平台约定（macOS ⇄ Windows ⇄ Linux）

> 父级: /CLAUDE.md · 功能对照: [WINDOWS_PARITY.md](WINDOWS_PARITY.md) · [LINUX_PARITY.md](LINUX_PARITY.md)

macOS 版（本仓库）、Windows 版（github.com/joeseesun/rockshot-windows）与 Linux 版（github.com/joeseesun/rockshot-linux）各自独立仓库，共用本文件的约定。改动约定时，各仓库同步更新。

## 1. 身份与路径

| 项 | macOS | Windows | Linux |
| --- | --- | --- | --- |
| 应用名 | Rockshot | Rockshot | Rockshot |
| 标识 | Bundle ID `ai.qiaomu.rockshot` | AppUserModelID `ai.qiaomu.rockshot` | Desktop ID `ai.qiaomu.rockshot` |
| 数据目录 | `~/Library/Application Support/Rockshot` | `%LOCALAPPDATA%\Rockshot` | `$XDG_DATA_HOME/Rockshot`（默认 `~/.local/share/Rockshot`） |
| 日志 | `~/Library/Logs/Rockshot` | `%LOCALAPPDATA%\Rockshot\Logs` | `$XDG_DATA_HOME/Rockshot/Logs` |
| 配置文件 | `~/.config/rockshot/config.toml` | `%USERPROFILE%\.config\rockshot\config.toml` | `$XDG_CONFIG_HOME/rockshot/config.toml`（默认 `~/.config/rockshot/config.toml`） |
| URL scheme | `rockshot://` | `rockshot://`（HKCU 注册） | `rockshot://`（`.desktop` + `xdg-mime`） |
| 默认导出目录 | `~/Desktop` | `%USERPROFILE%\Pictures\Rockshot` | `~/Pictures/Rockshot` |

## 2. 快捷键映射

修饰键按 ⌘ → Ctrl、⌥ → Alt、⌃ → Ctrl+Alt 映射，数字键不变。
Windows 与 Linux 的 Super/Win 键组合大多被桌面环境占用，默认值不用 Super/Win 键。

| 动作 | macOS | Windows / Linux |
| --- | --- | --- |
| 区域截图 | ⇧⌘4 | Ctrl+Shift+4 |
| 全屏截图 | ⇧⌘3 | Ctrl+Shift+3 |
| 重复上次区域 | ⌃⇧⌘4 | Ctrl+Alt+Shift+4 |
| 当前窗口 | ⇧⌘9 | Ctrl+Shift+9 |
| 识别文字 | ⇧⌘2 | Ctrl+Shift+2 |
| 截图翻译 | ⇧⌘1 | Ctrl+Shift+1 |
| 剪贴板面板 | ⇧⌘V | Ctrl+Shift+V |
| 打开标注 | ⇧⌘A | Ctrl+Shift+A |
| 拼图对比 | ⌥⇧B | Ctrl+Alt+Shift+B |
| 历史 | ⇧⌘H | 并入剪贴板面板「截图」分类 |

## 3. 数据模型

剪贴历史与截图历史是两张表，在读取侧合成一条 feed。截图是一种 Clip。

`clipRecord` 表字段（两端同名，snake_case 仅用于 Windows 的 SQLite 列名）:

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | UUID 文本 | 主键；载荷目录名 |
| kind | 文本 | `text` `richText` `link` `code` `color` `image` `file` |
| title | 文本 | 单行摘要，最长 280 字符 |
| plainText | 文本? | 完整纯文本；图片与文件为空 |
| ocrText | 文本? | 图片识别文字 |
| contentHash | 文本 | SHA-256 十六进制，去重键。macOS 与 Windows 均对纯文本/富文本按语义纯文本求值（消除跨应用动态 HTML/RTF 元数据引发的重复条目），图片与文件按有效表示求值。hash 只在本机库内比较，两端不互相比较 |
| sourceAppID / sourceAppName | 文本? | macOS 存 Bundle ID；Windows 存进程 exe 名（小写，如 `code.exe`） |
| createdAt / lastUsedAt | 时间 | 同 hash 再次复制时刷新 createdAt |
| useCount | 整数 | |
| isFavorite | 布尔 | |
| tagsStorage | 文本 | `,a,b,`；标签规范化：去 `#`、小写、空格与逗号换成 `-` |
| byteSize | 整数 | |
| imageWidth / imageHeight | 整数? | |
| filePaths | 文本? | 换行分隔 |

截图收藏表 `captureFavorite(captureID)`。截图历史表 `captureHistory(id, filePath, fileName, captureType, capturedAt, width, height, byteSize)`，`captureType` 取 `screenshot` 或 `video`。

### 分类规则（ClipClassifier）

顺序固定: 文件/图片 → 颜色 → 链接 → 代码打分 → 富文本 → 纯文本。
- 文件全是图片扩展名 → `image`，否则 `file`。
- 颜色: `#RGB` `#RRGGBB` `#RRGGBBAA`、不带 `#` 的 6/8 位非纯数字十六进制、`rgb()` `rgba()` `hsl()` `hsla()`，长度 ≤ 40。
- 链接: 无空白、≤ 4096 字符；`www.` 开头，或 http/https/ftp/sftp 带主机，或 mailto/tel/file，或自定义 `scheme://`。
- 代码: 打分 ≥ 5。关键字命中最多 3 个各 +2；符号密度 > 0.04 +2、> 0.08 再 +1；多行且三分之一缩进 +2；有行以 `{` `;` `:` 结尾 +1；来源是 IDE 或终端 +3；超过 12 个词且以句号结尾 −3。
- Windows 的 IDE/终端来源名单按 exe 名: `code.exe` `cursor.exe` `windsurf.exe` `devenv.exe` `rider64.exe` `idea64.exe` `pycharm64.exe` `webstorm64.exe` `goland64.exe` `clion64.exe` `sublime_text.exe` `zed.exe` `windowsterminal.exe` `wt.exe` `powershell.exe` `pwsh.exe` `cmd.exe` `conhost.exe` `wezterm-gui.exe` `alacritty.exe` `warp.exe`。
- Linux 的 IDE/终端来源名单按进程名（小写无后缀）: `code` `cursor` `windsurf` `rider` `idea` `pycharm` `webstorm` `goland` `clion` `sublime_text` `zed` `nvim` `vim` `emacs` `gnome-terminal` `gnome-terminal-server` `konsole` `kitty` `alacritty` `wezterm-gui` `foot` `ghostty` `tilix` `terminator` `xfce4-terminal` `xterm` `tmux`。

### feed 分类

侧栏四组: 资料库（全部、收藏、截图）/ 内容（文本、链接、代码、颜色）/ 媒体（图片、视频、音频）/ 文件（文件及 PDF、文档、表格、演示、网页、压缩包子类）。
截图同时归入「截图」与「图片」或「视频」。视频与音频文件归媒体，不计入「文件」。
文件细分按扩展名表，多文件全同族才取该族；扩展名表见 macOS `ClipFileFamily.swift`。

### 搜索语法

空白分词，所有词须全部命中，大小写与变音不敏感。
`#tag` 标签精确匹配；`type:x` 匹配类别别名、文件扩展名或文件族别名；`from:x` 匹配来源名或标识的子串；`is:fav` `is:favorite` `is:starred` 只看收藏；其余为全文词。

## 4. 命名模板

默认: 截图 `Rockshot_{datetime}_{ms}`，录屏 `Rockshot_Recording_{datetime}`。
令牌: `{datetime}`=`yyyy-MM-dd_HH-mm-ss` `{date}`=`yyyy-MM-dd` `{year}` `{yearShort}`/`{year_short}`/`{yy}` `{month}`=`MM` `{monthName}`/`{month_name}` `{monthShort}`/`{month_short}` `{day}`=`dd` `{time}`=`HH-mm-ss` `{ms}`=`SSS` `{timestamp}`=Unix 秒 `{type}` `{appName}`/`{app_name}` `{windowTitle}`/`{window.title}`（≤ 80 字符，`/` 换成 `-`）。
`/` 建子目录；每段清理非法字符，丢弃 `.` 与 `..` 段；去掉模板里写死的媒体扩展名；重名追加 `_2`、`_3`。

## 5. config.toml

两端读写同一份 schema（见 [CONFIGURATION.md](../CONFIGURATION.md)）。未知键忽略；任一错误则整份不导入。
Windows v0.1 读写这些键，其余键原样保留、不报错:

```toml
schema_version = 1

[general]
language = "system"          # "system" | "en" | "zh-Hans"
play_sounds = true
start_at_login = false
export_location = "~/Pictures/Rockshot"   # ~ 两端都展开为用户主目录

[capture.naming]
screenshot_template = "Rockshot_{datetime}_{ms}"

[capture.screenshot]
format = "png"               # Windows: "png" | "jpeg" | "webp"
lossy_quality = 0.95         # macOS: 0.70..1.00，控制 JPEG / WebP / HEIC / AVIF 有损压缩质量（WebP 为 1.0 时启用无损）
area_selection_style = "instant"         # "instant"（默认松手即拍，⇧⌘7 走悬浮工具条） | "floating"（主区域截图也走选区悬浮工具条）
show_cursor = false
include_rockshot = false     # true 时允许截图中包含 Rockshot 自身窗口与悬浮 UI
delayed_capture_seconds = 3
show_magnifier_by_default = true

[capture.after.screenshot]
save = true
quick_access = true
copy_file = true
open_annotate = false

[capture.ocr]
after_action = "copy"        # "copy"（直接复制） | "window"（打开可编辑结果窗）
window_auto_copy = false     # after_action = "window" 时是否同步自动写入剪贴板

[capture.comparison_window]
shows_image_pane = true      # OCR 与截图翻译统一双栏对照窗默认展开左图栏（顶栏一键折叠持久化）

[capture.translate]
selected_engine = "free:google"     # 主引擎，默认免费 Google；可选 "free:bilibili" | "builtin" | "global" | "endpoint" | "custom:<uuid>" | "cli:<kind>"
enabled_engines = ["free:google"]   # Bob 式多服务并列列表：可同时勾选 Google 免费、Index-Translate 35B 与自定义大模型同屏对比
primary_language = "system"         # 第一语言（母语）："system"（中文环境→简体中文，其他→英文）或显式语言码
secondary_language = "en"           # 第二语言（常用互译外语）：当原文已是第一语言时自动译为第二语言
target_language = ""                # 空串表示按「第一语言 ⇄ 第二语言」自动双向互译；非空表示固定译为该语言

[quick_access]
enabled = true
position = "bottomTrailing"  # "topLeading" | "topTrailing" | "bottomLeading" | "bottomTrailing"
auto_dismiss = true
auto_dismiss_delay = 8.0
pause_countdown_on_hover = true

[history]
enabled = true
retention_days = 30
max_count = 500

[clipboard]                  # 新增段；macOS 尚存在 UserDefaults，迁入本段时沿用这些键
enabled = true
capture_mode = "all"         # "all" | "light"（仅文本与本机截图） | "collectOnly"（仅连续收集/本机截图）
capture_text = true          # 收录文本、富文本、链接、代码、颜色
capture_images = true        # 收录外部复制的图片（不影响本软件自身截图）
capture_files = true         # 收录外部复制的文件与文件夹（仅存路径引用）
max_item_mb = 15             # 单条体积上限（MB，0 表示不限）
max_storage_mb = 500         # 剪贴板载荷总磁盘配额（MB，0 表示不限；超限按最旧非收藏项淘汰）
ignore_small_images = false  # 忽略宽高小于 32px 的外部碎图
strip_companion_images = true # 含可读文本且无图片文件时剥离富文本/表格伴生位图
app_filter_mode = "exclude"  # "exclude"（黑名单） | "include"（白名单）
max_count = 1000
retention_days = 30
paste_on_select = true
recognize_image_text = true
index_video_text = true      # 后台抽帧识别录屏文字并合并同名 SRT/VTT 字幕纳入全文检索
include_captures = true
paste_queue_order = "fifo"   # Windows 独有："fifo" | "lifo"（macOS 存在偏好 pasteQueueOrder）
excluded_apps = ["1password.exe", "keepass.exe", "keepassxc.exe", "bitwarden.exe", "dashlane.exe"]
allowed_apps = []            # app_filter_mode = "include" 时的白名单应用
image_excluded_apps = []     # 仅跳过来自这些应用的图片，仍收录其文本与链接

[recording]                  # 前六个键与 macOS 同名
output_mode = "video"        # "video" | "gif"
quality = "high"             # "high" | "medium" | "low"
fps = 30
capture_system_audio = true
capture_microphone = true
show_cursor = true
include_rockshot = false     # true 时允许录屏 / GIF 中包含 Rockshot 自身非录制控件窗口
countdown_seconds = 3        # Windows 独有：开录前倒数，0 不倒数（macOS 存在偏好里）
hide_desktop_icons = false   # Windows 独有：录制时隐藏桌面图标

[annotate]
watermark_text = ""          # Windows 独有：水印文字
scroll_wheel_adjust_enabled = true # 三端通用：标注时允许鼠标滚轮直接调参（⌘/Ctrl+滚轮仍缩放画布）
toolbar_pinned_slots = [...]  # macOS 独有：编辑器工具栏钉住的槽位 ID（family.<族> / tool.<工具>），其余进「更多」
inline_toolbar_side = "below" # macOS 独有：截图并标注工具条偏好侧 "above" | "below"，放不下时换侧（默认 below）
inline_toolbar_pinned_actions = ["pin", "ocr", "record_video", "beautify"] # macOS 独有：截图并标注工具条常驻动作（record_video | record_gif | scrolling_capture | ocr | translate | pin | beautify），其余在「更多」
last_solid_color = "#1E293B"  # 记忆上次选择的非白色纯色背景 HEX（首次默认深色而非刺眼纯白）
last_inset_color = "#0F172A"  # 记忆上次选择的非白色内嵌留边 HEX
show_sidebar_on_open = true   # 标注编辑窗打开时是否默认展开左侧美化边框属性栏（默认 true，开箱即见美化边框工作室）
stroke_width = 4.0            # Windows/Linux：记忆上次标注线宽（macOS 存在 UserDefaults 并隔离 blur/counter）
color = "#EF4444"             # Windows/Linux：记忆上次标注颜色 HEX
dash_style = "solid"          # Windows/Linux：solid | dashed | dotted
corner_radius = 3.0           # Windows/Linux：记忆上次矩形圆角
blur_intensity = 10           # Windows/Linux：记忆上次打码强度（与线宽隔离）
font_size = 22.0              # Windows/Linux：记忆上次文字字号
font_bold = true              # Windows/Linux：记忆上次文字加粗
blur_style = "pixelated"      # Windows/Linux：pixelated | gaussian | skeleton | solid
arrow_path_style = "straight" # Windows/Linux：straight | curvedLeft | curvedRight
arrow_body_style = "tapered"  # Windows/Linux：classic | tapered
arrow_outline = true          # Windows/Linux：箭头描边开关

[shortcuts]                  # 新增段；值为平台各自的写法，另一端遇到时跳过
area = "Ctrl+Shift+4"
fullscreen = "Ctrl+Shift+3"
repeat_area = "Ctrl+Alt+Shift+4"
active_window = "Ctrl+Shift+9"
ocr = "Ctrl+Shift+2"
clipboard = "Ctrl+Shift+V"
annotate = "Ctrl+Shift+A"
```

## 6. 剪贴板隐私

两端都跳过「声明不入历史」的剪贴内容:
- macOS: nspasteboard.org 的 `org.nspasteboard.ConcealedType` `TransientType` `AutoGeneratedType`。
- Windows: 剪贴板含 `ExcludeClipboardContentFromMonitorProcessing`，或 `CanIncludeInClipboardHistory` 值为 0，或 `Clipboard Viewer Ignore`。
- Linux: 剪贴板 MIME 含 `x-kde-passwordManagerHint`（值为 `secret`）或 `application/x-rockshot-internal`；默认排除进程名单含 `1password` `keepassxc` `keepass` `bitwarden` `enpass` `pass` `seahorse`。
- 两端都有来源应用排除名单，默认含主流密码管理器。
- 本应用从面板回写剪贴板时不再入库。

## 7. 发布

两端版本号各自独立，同一功能在两端的 CHANGELOG 用同一个名字。
Windows 安装包与更新源在 rockshot-windows 的 GitHub Releases，不进本仓库的 appcast。

## 8. 选区光标与放大镜视觉契约

- **主次视觉层级**：屏幕上真实鼠标热点永远是第一视觉焦点；放大镜是无色相的高精度配角，禁止在放大镜中心使用红色或其他高饱和色块抢夺焦点或污染取色判断。
- **全屏双对比光学引导线**：悬停未拖拽时显示无闪烁连续双对比细线（暗衬底 `1.5pt` `@28%` + 亮芯 `0.75pt` `@65%`），在光标周围留 `±18pt/DIP` 呼吸空窗且位于放大镜图层下方（`z=5 < magnifier z=20`），开始拖出选区后自动隐藏。
- **主选区准星**：双端均采用手术刀级**黑外框（`2.4pt`）+ 白内芯（`1.0pt`）+ `8pt` 镂空靶环**双对比度十字准星（不依赖背景亮暗假设），中心 `6×6pt` 透明视窗不遮挡目标像素。
- **放大镜预览**：默认放大倍率 `8×`，采用中性灰像素网格（白底/黑底均可见）、极低权重留隙双对比细引导线（中心框外留 `3pt` 呼吸间隙）、毛玻璃弱化键帽，以及像素外侧亮度自适应**双层无色相空心中心框**（最小内腔 `≥4pt/DIP`，100% 完整露出目标像素原色）。

## 9. Bob 式截图翻译交互契约

- **产品定位（纯粹文本转译，不改原图）**：对标 Bob 经典截图翻译体验，只读取框选区域中的文本并转换为目标语言展示在轻量悬浮翻译窗中，不涂抹或修改原图。
- **专属快捷键与全触点直达**：
  - 全局默认激活 `⌥⇧2`（Windows `Alt+Shift+2`，可在快捷键设置中自定义为 `⌥S` 等任意组合）。
  - 辅助触点（均打开同一个悬浮翻译窗）：常规截图后角落快访浮卡上的「翻译」按钮、超级钉图按 `T`（或顶栏翻译按钮）、剪贴板面板对图片或文本右键「翻译」。
- **默认语言对、自动双向互译与同语种目标引导**：
  - 用户可配置「第一语言（母语，默认跟随系统如简体中文）」与「第二语言（常用外语，默认英语）」。
  - 当目标语言设为「自动互译」（默认 `target_language = ""`）时：若识别文本主体已是第一语言（第一语言为中文时，不含 `≥ 15%` 假名/谚文且汉字占字母字符 `≥ 30%`，覆盖含 `AI`、`API` 等技术英文词的中文句子），自动译为第二语言（英语）；否则自动译为第一语言（中文）。
  - 悬浮窗内临时切换 `[目标语言 ▾]` 仅作用于当前会话，不悄悄覆盖全局「自动互译」偏好；同时下拉菜单内提供快捷修改全局默认互译对入口。
  - **同语种引导**：当用户未启用自动互译（锁定了单一目标语言如中文）且识别原文已是该语言时，在语言栏下方展示显式交互引导条（「原文已是中文，需要翻译成其他语言吗？」+ 一键语种胶囊与开启自动互译按钮）；当已按自动互译将中文译为第二语言时，亦展示轻量快捷语种切换胶囊，提示用户可点击目标语言下拉框改译其他语言。
- **即用即走、钉住常驻与设置直达**：
  - 未钉住状态（默认）：点击翻译窗外部任意应用或按 `Esc` 自动关闭窗口；按 `⌘↩`（`Ctrl+Enter`）复制首条译文并关闭窗口。
  - 钉住状态（左上角图钉 `⌘P` / `Ctrl+P`）：窗口保持置顶不随失焦关闭，支持点「重新截图」（`⌘R` / `Ctrl+R`）连续框选查读。
  - 点击右上角「设置」齿轮按钮，不得恢复前序外部应用焦点遮挡设置窗，必须将偏好设置窗口置顶激活并直接展开定位到「翻译（默认互译语言对与服务管理）」区域。
- **全选区无损识别、自然神经语音朗读与 SubCast 全量模型生态**：
  - **无损选区提取**：截图翻译始终基于完整框选像素 OCR（不因稀疏辅助功能点采样提前截断丢失兄弟控件文本），免费翻译按段落与句界分块请求，严禁截断长文或丢失换行。

## 10. OCR 识别结果窗口交互契约

- **后台可配置交付模式（`[capture.ocr]`）**：
  - `after_action`：`"copy"`（默认，保持极速静默复制）或 `"window"`（打开轻量可编辑结果窗口）。
  - `window_auto_copy`：默认 `false`；仅在 `after_action = "window"` 时生效，控制打开结果窗的同时是否自动把识别原文写入剪贴板。
  - **单次临时反转**：框选 OCR 区域松手时按住 `⌥`（Windows `Alt`），当次临时反转 `copy ⇄ window`，不改全局偏好。
- **macOS 图文分析窗口**在获取选区像素后打开。左侧显示可缩放的原图，右侧展示可编辑的识别文本。原文未改动时支持双向选区高亮。改字后从图片选择会取原文，保留右侧编辑。按 `⌘C` 复制并保留窗口，只复制片段时仍保护未复制的编辑。远程 OCR 的文本定位由本机 Vision 提供，无法定位时仍可在右侧选字。
- **同源轻量悬浮窗体验**：
  - 视觉与窗口生命周期对齐第 9 节 Bob 式翻译窗：选区释放即刻弹出识别中骨架屏，识别完成后直接落入可编辑文本框；支持 `⌘P` / `Ctrl+P` 钉住常驻、`⌘R` / `Ctrl+R` 连续重截、`Esc` 关闭、右上角齿轮直达文字识别设置页。
  - **防误丢保护**：未钉住状态下，正文未修改时点窗口外部自动关闭；用户已手动改字但尚未复制时，点窗口外部不自动丢弃编辑内容。
  - **选区感知与排版微工具**：支持局部改字与鼠标拖选；`⌘↩` / `Ctrl+Enter` 复制当前选区（无选区则复制全文），未钉住时复制后自动关闭，钉住时就地反馈「已复制」；提供合并断行（`⌘⇧J` / `Ctrl+Shift+J`）与还原原文；识别出表格/代码或链接/二维码实体时收敛展示在窗口内，不额外叠弹独立浮条。
  - **一键原地接力翻译（方案 A）**：点击「翻译」或按 `⌘T` / `Ctrl+T` 时，优先取当前选中片段（否则取修改后全文），关闭 OCR 窗并在同一位置无缝切换为 Bob 式翻译卡片（沿用钉住状态），完整复用现有多引擎翻译与语音朗读。
  - **自然语音朗读**：主界面朗读按钮始终朗读**翻译结果**（原文朗读仅置于展开后的原文抽屉内）；优先使用在线自然神经网络语音（Google Neural TTS MP3 流，失败或离线自动回退至系统最高品质 Enhanced/Premium 语音）。
  - **SubCast / Capwise 全量 API 与本机模型目录**：AI 与翻译设置页均内置完整服务商与本机模型预设目录，支持一键探测本机运行服务与 `/v1/models`、`/api/tags` 模型拉取：
    - **中转平台**：词元跳动（TokenDance）、硅基流动（SiliconFlow）、OpenRouter、OpenCode Go（自动附带 `x-opencode-session` 会话头）。
    - **官方服务商与套餐**：DeepSeek、OpenAI、Claude（Anthropic 原生 `/v1/messages` 协议）、Google Gemini、Kimi（月之暗面及 Kimi Code 套餐）、智谱 GLM（及 Coding Plan / Z.ai）、通义千问（阿里百炼国内/国际及 Token Plan）、豆包（火山方舟及 Coding Plan）、MiniMax、阶跃星辰、百度千帆、腾讯混元、小米 MiMo、xAI Grok、Mistral、Groq、Perplexity、NVIDIA NIM、Together AI、Fireworks AI、Cerebras、B 站 Index-Translate 35B（免费免 Key）。
    - **本机运行（免 Key，自动探测存活状态）**：Magpie 本机网关（`127.0.0.1:3425`，空 Key 自动补 `Bearer magpie`）、Ollama（`127.0.0.1:11434`，兼容 `/v1/models` 与 `/api/tags`）、LM Studio（`127.0.0.1:1234`）、MLX / llama.cpp（`127.0.0.1:8080`）、vLLM（`127.0.0.1:8000`），以及 macOS 已装本机智能体 CLI / ACP（Claude Code、Codex、Antigravity、Gemini CLI、Qwen Code、Kimi Code、OpenCode）。
    - **本机在线自动点亮**：添加服务商弹窗打开即探测本机服务；在线服务显示绿点与模型数，按 Magpie → Ollama → LM Studio → MLX → vLLM 顺序置顶「常用推荐」，其后依次为 TokenDance、OpenRouter、DeepSeek、硅基流动、Codex 账号、ChatGPT 账号、OpenAI、Claude。用户未手动改动时自动选中首个在线服务、填入实时模型列表并选首个模型；AI 模型页对未保存的在线本机服务显示一键添加横幅。
    - **一键保存跨功能生效**：「保存并启用」同时写入全局默认 `aiGlobalDefaultProvider = endpoint:<uuid>`、AI 标注 `annotateAgentProvider = global`、截图翻译单引擎 `global`；截图翻译页添加时同样遵循该开关。
    - **浏览器一键授权（OAuth + RFC 7636 PKCE S256）**：回调监听仅绑定 `127.0.0.1`，路径 `/auth/callback`，其余路径回 404，取消或关闭弹窗立即释放端口。
      - TokenDance：临时端口，`https://tokendance.space/auth` → `POST /portal/api/v1/auth/keys` 换取普通 API Key。
      - OpenRouter：临时端口 + `state` 校验，`https://openrouter.ai/auth` → `POST /api/v1/auth/keys` 换取普通 API Key。
      - Codex 账号（`codex-oauth`）：端口 1455，`redirect_uri = http://localhost:1455/auth/callback`，`client_id = app_EMoamEEZ73f0CkXaXp7hrann`，请求走 `chatgpt.com/backend-api/codex/responses` SSE。
      - ChatGPT 账号（`chatgpt-oauth`）：端口 1455，`dynamic_agent_client` + 持久 `ai.chatgptAgentHostID`（`urn:uuid:`），校验 `iss`/`aud`/`nonce` 与 `chatgpt.tokens.use.direct` 授权，请求走 `api.openai.com/v1/responses` SSE。
      - 账号凭据存为 `oauth:<base64 JSON>`（字段 `kind`/`client_id`/`access`/`refresh`/`expires` 毫秒/`account_id`/`email`/`plan`），与 API Key 同一钥匙串槽位；距过期 ≤ 180 秒时串行刷新并写回。

## 11. 截图美化引擎 2.0（Backdrop Studio 跨端契约）

- **四种背景源（`BackdropSourceKind`）**：`Gradient`（多色/丝绸渐变）、`Pattern`（8 套程序化矢量纹理：`Dots` / `Grid` / `Diagonal` / `Crosshatch` / `Ripples` / `Topo` / `Paper` / `Fluted`）、`Wallpaper`（自定义图片 + `Fill`/`Fit`/`Tile` 填充模式 + 模糊 + 暗化压底）、`Solid`（纯色 HEX）。
- **5 套自然光影遮罩（`BackdropLightingKind`）**：`None`、`WindowFrame`（窗框透光）、`Foliage`（树影斑驳）、`Blinds`（百叶窗条纹）、`StudioBeam`（影棚聚光束）、`Prism`（棱镜柔光）。
- **画布比例（`BackdropAspectRatio`）与同心内圆角（`InnerCornerRadius`）**：
  - 比例预设：`Auto`、`1:1`（`Square1x1`）、`4:3`、`3:4`、`16:9`、`9:16`、`1.91:1`、`2.35:1`。
  - 统一布局计算（`BackdropStudioMath.ComputeLayout`）：当 `Inset > 0` 且检测到截图外缘非纯色（`HasSolidOuterEdges == false`）时，内图圆角按 `clamp(max(outerR - inset * 0.35, min(outerR, 10)), 0, min(w, h) * 0.5)` 收窄形成同心圆角；外缘纯色时保持内角 `0` 避免露出黑三角。
- **装饰与投影**：支持 `WindowChrome` 窗口标题栏（32px/32pt 顶栏 + 三色窗口点）及 `AmbientShadow` 基于边缘/背景主色计算的低饱和环境染色投影。
- **默认展开左侧美化边框栏与记忆上次纯色**：打开标注编辑器时按截图尺寸 + 左侧美化边框栏自适应计算工作区上限（`≤88%`）内的窗口尺寸，并默认展开左侧美化边框栏（`show_sidebar_on_open = true`）；拖滑块自动开启背景或切换纯色/Inset 时，沿用 `last_solid_color` / `last_inset_color`（默认深灰蓝而非纯白）。

## 13. 选区悬浮条统一截图录屏 & 8 向边框缩放指针契约

- **双模式区域入口（`capture.screenshot.area_selection_style`）**：默认 `"instant"`（主快捷键 `⇧⌘4` 松手即拍），`⇧⌘7` 为统一 PixPin/QQ 式单行悬浮工具条（停靠选区下方，按需切 `"floating"` 可让 `⇧⌘4` 也进入悬浮条）；悬浮条点击录制视频/GIF 默认 **1 次点击直接开录**（免二次工具条），按住 `⌥ Option` 点击可先进入录前参数栏。
- **微信式选区四角与全边框缩放光标**：选区与录屏框四角（24pt/12dip）及四条全长边框（14pt/7dip）悬停统一切换为 `↖↘` / `↗↙` / `↕` / `↔` 方向调整指针，框内切换移动抓手，明确提示可直接拖拽微调。
- **视频/GIF 原位播放与 6 套点击特效**：快访浮卡与剪贴板历史直接动态播放 GIF/视频；录屏 Studio 与无损 GIF 底片均支持 6 套鼠标点击动效与左右键分色。

## 12. 标注扩展属性与拼图工作室 2.0 跨端契约

- **标注工具扩展（`AnnotationProperties` / `ArrowGeometry`）**：
  - 文字：`isBold: Bool`（支持真粗体回退合成加粗，macOS `⌘B` / Win `Ctrl+B`）与 `hasTextOutline: Bool`（双通道高对比外描边；在 `.blur` 区域上方创建文字时自动启用加粗 + 外描边）；**四边自由调整宽高**：拖左右边柄/左右边带调整换行宽度（锚定对边），拖上下边柄/上下边带调整显式最小高度 `minimumTextHeight` / `MinHeight`（文字垂直居中，不裁切文字；压矮到文本内容高度即自动归 `nil` 恢复自动高度），拖四角保持字号+宽高+`minimumTextHeight` 等比缩放；局部未旋转坐标系命中采用「旋转柄 → 四角 → 四边带（外扩 `6pt`/内收 `2–4pt`）→ 本体」，确保 `20pt` 单行极矮文本框不发生角柄吞噬边柄。
  - 箭头样式（`ArrowStyle`）：`straight`、`curvedLeft`、`curvedRight`、`elbow`（自适应 90° H-V-H / V-H-V 直角折线）、`polyline`（多顶点手绘折线，`Shift` 吸附 45°/90°，支持逐点拖拽与 `cornerRadius` 圆角过渡）；`ArrowGeometry` 持久化 `waypoints` 与 `cornerRadius`。
  - 单图局部非破坏裁剪：`AnnotationProperties.imageCropRect`（左上角原点归一化 `0...1`），支持双击嵌入式贴图拖拽四边/四角裁剪与「还原裁剪」，不销毁原图像素。
  - 默认参数隔离与即时记忆：`counterSize`（编号大小）与 `blurIntensity` 独立于线条 `strokeWidth`；在选中编号/箭头/文本框状态下微调字号、大小、颜色、加粗、描边或圆角，同步记为后续新建默认样式。
  - **鼠标滚轮调参双层契约（`annotate.scroll_wheel_adjust_enabled`）**：
    - 直接滚轮（主参数）：矩形/椭圆/直线/箭头/画笔/荧光笔 → `strokeWidth`（`1–20`）；实心矩形 → `cornerRadius`；模糊 → `blurIntensity`（`1–20`）；聚光灯 → `spotlightOpacity`（`10%–90%`）；序号 → `counterSize`（`1–20`）；文字（非编辑态）→ `fontSize`（`8–144`）；放大镜 → `zoom`；贴纸/嵌入图 → 等比缩放（`±8%`）；水印 → `opacity`（`5%–65%`）。
    - `⌥ Option` / `Alt + 滚轮` 或横向滚动（`Shift + 滚轮` / 倾斜滚轮）（次参数）：矩形/聚光灯/折线箭头 → `cornerRadius`；放大镜 → `strokeWidth`；实心矩形/椭圆/文字/贴纸/嵌入图/水印 → `rotationDegrees`（`5°` 步进并吸附 `0°/90°/180°/270°`）。
    - 优先级裁决：`⌘/Ctrl + 滚轮` 始终为画布缩放；文本编辑与可滚动 UI 容器原样放行；触控板可平移画布空白区保留原生平移；其余场景步进调参（吞掉惯性、光标旁轻 HUD 胶囊 `0.8s` 淡出、连续滚动按 `450ms` 空闲窗口合并单步撤销，并在撤销/切换工具/选区变更前强制刷新提交）；支持画前无选中时预调工具默认参数。
- **拼图与前后对比工作室 2.0（`ComposerState` / `BentoComposerEngine`）**：
  - 12 种版式分组：长图与步骤（`verticalStrip`、`horizontalStrip`、`verticalStepFlow`、`stepFlow`）、网格与便当（`autoGrid`、`justifiedMasonry` Flickr 等高行打包、`bentoDuo`、`bentoHeroStack`、`topHeroBottomStack`、`bentoGrid`）、前后对比（`beforeAfterSideBySide`、`beforeAfterSplit`）。
  - 容量上限提升至 `12` 张，支持 Vision 显著性智能焦点居中（`Fill`）、`Fit` 完整显示、单卡缩放/平移/局部裁剪/底部说明文字、可拖拽 BSP 与对比分割线，以及「去标注」一键无缝转入 Annotate。

## 14. 高频体验增强契约（Wave 1：边缘吸附 / 找茬对比 / 合并识字 / 安全 PDF / 无痕复制 / 双击修饰键）

- **选区 `B` 键贴合内容边缘（Fit to Content）**：在框选/就地标注阶段按 `B`（无修饰键），使用 1D 边缘扫描器将选区向内收紧至清晰 UI 边界（最小边长 `16pt/DIP`，无清晰边缘或变化 `< 1pt` 时保持原选区）；再次按 `B` 恢复吸附前原选区。选区面积 `> 250,000` 物理像素时在后台线程执行且移动/关闭时取消。
- **两图找茬对比窗（Compare Selected Screenshots）**：历史与剪贴板多选恰好 2 张图片时可开启；「原地瞬切」模式下两图共享基于尺寸并集的外接视口与缩放倍率，左上角像素对齐，**按住 `Space` 瞬切且零像素位移**；支持「并排对比」模式、`1/2` 锁定、滚轮/捏合缩放、拖拽平移、`⌘0`/`Ctrl+0` 适应、`⌘1`/`Ctrl+1` 100%、`Esc` 关闭。
- **批量合并 OCR（Combined OCR）**：多选 `>= 2` 张图片时按顺序逐页识别（避免并发拉起多份模型内存峰值），支持单页重试、自定义分隔符（「空行」/「横线 `---`」/「文件名标题」）与一键复制全文。
- **安全可搜索 PDF 导出（Searchable PDF）**：支持 `picture` / `A4` / `Letter`（横向图自动旋转纸张方向）；开启本地 OCR 透明可搜索文字层时，**任何与打码区域（外扩 `2px` 安全边距）相交的文本行必须整行剔除**，严禁写入 PDF 文本流，杜绝底层敏感信息泄露。
- **无痕复制（Copy Without History）**：就地标注工具条「更多」动作与快捷键 `⌥⇧⌘C`（`Ctrl+Alt+Shift+C`），写入剪贴板时携带隐私/临时标记（macOS `org.nspasteboard.TransientType` + `ConcealedType`），不入历史、不落盘、不上传。
- **双击修饰键全局快捷键（`⌘⌘` / `⌥⌥` / `⌃⌃` / `⇧⇧`）**：`ShortcutConfig` 使用哨兵键码 `0xFFFF`（TOML `key = "DOUBLE_TAP"`）表示单一修饰键双击；单次按键时长 `≤ 250ms`、两次间隔 `≤ 350ms`，中间插入任何普通按键/鼠标事件立即重置；**无双击绑定时严禁安装全局监听**，保证零空闲开销。
- **编辑解绑旧分享链接 & 自定义 HTTP 远端删除**：文件覆写编辑后立即清除历史云上传完成态并标记 Quick Access 卡片 `isCloudStale = true`（保留云端上传历史记录）；自定义 HTTP（`.sxcu`）上传器支持配置 `deletionMethod`（`DELETE` / `GET` / `POST`，旧配置默认 `DELETE`），复用解析后的鉴权请求头（排除 `Content-Type` / `Content-Length`）真实执行远端删除。

## 15. 连续 OCR 与翻译体验契约（零额外认知负担）

- **跨页连续流（钉住即追加，手风琴纸带）**：钉住 OCR（`⇧⌘2` / `Ctrl+Shift+2`）或翻译（`⇧⌘1` / `Ctrl+Shift+1`）结果窗（`⌘P` / `Ctrl+P` 或点击钉住图标）后，再次触发截图识别、划词翻译或图片翻译均自动原地追加到同一结果窗（不销毁重建、不跳位），≥ 2 条自动展开为「手风琴纸带」圆角卡片流（无左竖线、无 ✨ 图标，圆形序号徽章）：旧条目自动收起为单行摘要（点击可展开/收起全文），仅最新一条保持完整展开并自动滚到底部、播放 `1.3s` 柔和到达高光与 `新` 徽章；底部 `复制全部 (N)` 同步闪烁确认并按 1→N 顺序复制全文。
- **未钉住 5 分钟回溯栈**：即使未提前钉住，5 分钟内连续的 OCR / 翻译结果仍保留在独立会话栈中（上限 `20` 条，过期自动裁剪）；≥ 2 条时顶部显示 `‹ N/N ›`（`⌘[` / `⌘]`）翻阅与「合并」展开按钮。
- **零拖拽原区刷新**：记忆上次有效选区 `lastCaptureRect`（`清空` 时保留）：
  - 再次进入 `⇧⌘1` / `⇧⌘2` 框选时，在空闲态绘制浅蓝虚线幽灵框与提示胶囊（「上次选区 · 敲 ↩ 刷原区，或拖拽新框」），敲 `Return` 直接重截原区，拖拽新框自动忽略。
  - 结果窗顶部显示 `↻`（`arrow.clockwise`，`⇧⌘R` / `Ctrl+Shift+R`），**无全屏变暗**原地重截 `lastCaptureRect`（仅播放 `0.28s` 浅蓝边框闪动覆盖层）。
- **同屏连选批量（`连选` / `Shift`）**：在 `⇧⌘1` / `⇧⌘2` 框选阶段，底部居中模式胶囊提供 `连选`（`Multi-select`）开关（≥ 1 个入队选区后显示 `完成 (N)`）；按住 `Shift` 松手或开启 `连选` 后松手即可将选区标号 `1` / `2` / `3` 入队并立即启动后台并行 OCR 预识别，松开 `Shift` 完成最后一框、敲 `Return` 或点击 `完成 (N)` 即可一次汇总打开连续结果流（批量结果按入队顺序排列，翻译流后台并发补齐译文）。

## 16. 钉图统一原地标注契约（Unified Super Pin In-Place Annotation）

- **统一入口与引擎**：所有入口产生的桌面钉图（macOS `⇧⌘8`、选区标注 `⌘T`、快访卡片钉住、`⌥⇧T` 剪贴板贴图；Windows/Linux 对应入口）共享同一套原地标注体验——**直接复用各自平台的主标注引擎与矢量文档模型**，禁止另起简陋的独立画板。
- **触发方式**：钉图获焦且未编辑文字时按 `A`、点击钉图工具条铅笔按钮或右键菜单「原地标注」进入/退出标注态；`⌘E` / `Ctrl+E` 一键转入完整标注编辑器（保留全部矢量标注继续编辑）。
- **工具集合**：
  - 选择（`V`）、矩形（`R`）、实心矩形（`F`）、椭圆（`O`）、箭头（`A`）、直线（`L`）、文字（`T` — 行内多行输入、完整 IME 中文输入法与字体/字号/粗体/背景胶囊样式）、画笔（`P`）、荧光笔（`H`）、模糊/马赛克（`B` — 真实像素格/高斯模糊/骨架屏/纯色）、聚光灯（`S`）、序号（`N`）。
  - 动作：撤销（`⌘Z` / `Ctrl+Z`）、重做（`⇧⌘Z` / `Ctrl+Y` / `Ctrl+Shift+Z`）、复制（`⌘C` / `Ctrl+C`）、完整编辑器（`⌘E` / `Ctrl+E`）、取消（`Esc` — 先清选中再退标注）、完成（`↩` / `Enter`，非文字编辑态）。
- **非破坏性数据模型**：标注始终挂载在钉图的**干净原图（未套边框美化）**上，在钉图生命周期内持久化保留，再次按 `A` 可继续选中/拖动/修改已有文字与形状；边框美化在退出标注后动态包裹渲染，严禁把美化边距烤死进可编辑底图。
- **外挂悬浮工具条**：进入标注态时隐藏常规钉图悬停控件（含锁定角标），将高频工具条 + 上下文属性条挂在钉图窗口**外侧**（优先正下方；若靠近屏幕底边被裁切则自动翻到正上方，并做水平屏幕边界夹紧），确保小尺寸钉图也不遮挡内容。


