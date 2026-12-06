# 跨平台约定（macOS ⇄ Windows）

> 父级: /CLAUDE.md · 功能对照: [WINDOWS_PARITY.md](WINDOWS_PARITY.md)

macOS 版（本仓库）与 Windows 版（github.com/joeseesun/rockshot-windows）不共用代码。
两边共用本文件的约定。改动约定时，两个仓库在同一天各提一个 PR。

## 1. 身份与路径

| 项 | macOS | Windows |
| --- | --- | --- |
| 应用名 | Rockshot | Rockshot |
| 标识 | Bundle ID `ai.qiaomu.rockshot` | AppUserModelID `ai.qiaomu.rockshot` |
| 数据目录 | `~/Library/Application Support/Rockshot` | `%LOCALAPPDATA%\Rockshot` |
| 日志 | `~/Library/Logs/Rockshot` | `%LOCALAPPDATA%\Rockshot\Logs` |
| 配置文件 | `~/.config/rockshot/config.toml` | `%USERPROFILE%\.config\rockshot\config.toml` |
| URL scheme | `rockshot://` | `rockshot://`（HKCU 注册） |
| 默认导出目录 | `~/Desktop` | `%USERPROFILE%\Pictures\Rockshot` |

## 2. 快捷键映射

修饰键按 ⌘ → Ctrl、⌥ → Alt、⌃ → Ctrl+Alt 映射，数字键不变。
Windows 的 Win 键组合大多被系统占用，默认值不用 Win 键。

| 动作 | macOS | Windows |
| --- | --- | --- |
| 区域截图 | ⇧⌘4 | Ctrl+Shift+4 |
| 全屏截图 | ⇧⌘3 | Ctrl+Shift+3 |
| 重复上次区域 | ⌃⇧⌘4 | Ctrl+Alt+Shift+4 |
| 当前窗口 | ⇧⌘9 | Ctrl+Shift+9 |
| 识别文字 | ⇧⌘2 | Ctrl+Shift+2 |
| 剪贴板面板 | ⇧⌘V | Ctrl+Shift+V |
| 打开标注 | ⇧⌘A | Ctrl+Shift+A |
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
| contentHash | 文本 | SHA-256 十六进制，去重键。macOS 对全部表示求值；Windows 按语义求值（文本、文件路径或图片像素），因为 Windows 同一内容的表示集合随来源程序变化。hash 只在本机库内比较，两端不互相比较 |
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
show_cursor = false
delayed_capture_seconds = 3
show_magnifier_by_default = true

[capture.after.screenshot]
save = true
quick_access = true
copy_file = true
open_annotate = false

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
countdown_seconds = 3        # Windows 独有：开录前倒数，0 不倒数（macOS 存在偏好里）
hide_desktop_icons = false   # Windows 独有：录制时隐藏桌面图标

[annotate]
watermark_text = ""          # Windows 独有：水印文字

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
- 两端都有来源应用排除名单，默认含主流密码管理器。
- 本应用从面板回写剪贴板时不再入库。

## 7. 发布

两端版本号各自独立，同一功能在两端的 CHANGELOG 用同一个名字。
Windows 安装包与更新源在 rockshot-windows 的 GitHub Releases，不进本仓库的 appcast。
