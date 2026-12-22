<div align="center">

<img src="assets/brand/rockshot-icon-1024.png" width="96" height="96" alt="Rockshot Icon" />

# Rockshot

**截下来的，复制过的，都找得到。**  
*Everything you captured or copied, one shortcut away.*

**中文** | [English](#english)

<p>
  <a href="https://github.com/joeseesun/rockshot/releases/latest"><img alt="下载最新版 DMG" src="https://img.shields.io/github/v/release/joeseesun/rockshot?label=%E4%B8%8B%E8%BD%BD%20DMG&style=flat-square&color=111827" /></a>
  <a href="https://rockshot.qiaomu.ai"><img alt="官方网站" src="https://img.shields.io/badge/%E5%AE%98%E7%BD%91-rockshot.qiaomu.ai-111827?style=flat-square" /></a>
  <img alt="平台支持" src="https://img.shields.io/badge/macOS-13%2B%20(Apple%20Silicon%20%2B%20Intel)-111827?style=flat-square" />
  <img alt="Apple 公证" src="https://img.shields.io/badge/Apple-Developer%20ID%20%2B%20Notarized-0F766E?style=flat-square" />
  <a href="https://github.com/joeseesun/rockshot-windows/releases"><img alt="Windows 版" src="https://img.shields.io/badge/Windows-10%2F11%20v0.6.14-334155?style=flat-square" /></a>
  <a href="https://github.com/joeseesun/rockshot-linux/releases/latest"><img alt="Linux 版" src="https://img.shields.io/badge/Linux-X11%2FWayland%20v0.6.15-1E293B?style=flat-square" /></a>
  <a href="LICENSE"><img alt="开源协议" src="https://img.shields.io/badge/License-BSD--3--Clause-475569?style=flat-square" /></a>
</p>

<p>
  <a href="#快速安装">快速安装</a> ·
  <a href="#完整功能导览与官网对齐">完整功能导览</a> ·
  <a href="#命令行与-ai-自动化教程生成">CLI 与 AI 工作流</a> ·
  <a href="#与开源项目-snapzy-的关系及新增能力">与 Snapzy 的关系</a> ·
  <a href="#常用快捷键">快捷键</a> ·
  <a href="#隐私与安全边界">隐私安全</a> ·
  <a href="#english">English</a>
</p>

<img src="docs/assets/clipboard.webp" width="880" alt="Rockshot 剪贴板与截图融合面板" />

<sub>剪贴板与截图融合面板（<code>⌘⇧V</code>）：复制过的文字、链接、代码、色值、图片与截图按天分组，本机 Vision 自动建立全文索引。</sub>

</div>

---

## 这是什么

**Rockshot** 是一款开源、本机优先的 **macOS 菜单栏截图、录屏、标注美化与剪贴板历史一体化工具**（同时提供 Windows 10/11 与 Linux X11/Wayland 独立版本）。

多数时候，「刚截的图」与「刚复制的一段代码、链接或报错」属于同一件工作，却散落在两个互不相通的软件里。Rockshot 将**全能截图/录屏工作室**与**全类型剪贴板历史面板**合并进同一个菜单栏入口：

- 按 `⇧⌘4` 框选截图、美化丝绸渐变背景、打码聊天昵称、原位改字，或一键把截图压好尺寸送进 Claude / ChatGPT / Cursor / Antigravity；
- 按 `⌘⇧V` 随时唤出不抢焦点的剪贴板面板，搜出几天前截过的图或复制过的命令，回车直接粘回当前窗口；
- 终端与 AI Agent 可直接通过内置 `rockshot` CLI 无头截窗口、加背景框、用 OCR 文字定位打上 `① ② ③` 步骤角标，全自动产出图文混排操作教程。

---

## 核心能力速览

| 模块 | 你能直接得到什么 |
| :--- | :--- |
| **全场景截图、一体化悬浮条、超级钉图与Drop Shelf** | 默认开启**冻结屏幕所见即所截**，`⇧⌘4` 默认松手即拍（可在设置切悬浮样式），`⇧⌘7` 展开 PixPin/QQ 式单行下沿悬浮条（集成标注、**1 次点击直录视频/GIF**、OCR/翻译/长图/贴图/美化跳转），选区与录屏框四角与全长四边呈现**微信式 8 向悬停缩放指针**；底部磨砂模式胶囊一键或按 `A` / 拖拽前 `Space` 切窗口、`F` 切冻结/实况；`⇧⌘8` 直钉桌面，滚轮缩放低至 `5%`，支持 Hover 顶部移动控制条、Live Text 划词取字与**统一便携临时中转浮岛（Drop Shelf）** |
| **统一小巧自适应 OCR 与截图翻译 / 划词翻译** | `⇧⌘2` 识字默认以 `440pt` 紧凑卡片呈现并按文本行数自适应高度（支持分别记住单/双栏手调尺寸，右上角一键展开原图对照），`⇧⌘1` 截图翻译保持独立入口并共享双栏壳体：OCR 左栏支持原图直接划词联动、右栏改字/合并换行（`⌘⇧J`）/`⌘T` 携图原地切翻译；翻译左栏支持**原图 / 原图译文**原位切换与复制译图、右栏多引擎对照与朗读；另支持全局划词翻译（`⌥⇧D`）、表格/代码结构化 OCR、放大镜取色（`X`/`C`）与像素标尺 |
| **剪贴板融合面板与防膨胀护栏** | 文本/链接/代码/颜色/图片/音视频/文件自动分类（截图与文本同样支持**标签编辑与 `#tag` 筛选**、双层中性卡片与列表分栏检查器）；原生 AppKit 文件拖出与微信 PNG 物化；`1/7/30天/永久` 四档保留与跨应用语义去重；斜杠秒筛、即敲即算/净链/脱敏灵动动作、连续粘贴栈与三档防膨胀护栏 |
| **标注美化 2.0 与多图同画布拼接** | **Backdrop Studio 2.0**（渐变 / 8 套程序化影棚纹理 / 壁纸填充+模糊压暗 / 纯色、5 套自然光影叠加、8 种社交比例、`Inset` 同心留边与环境染色阴影）、macOS/Arc 窗口顶栏外框、一键隐私脱敏与聊天头像昵称打码、原位擦字重写、焦点放大卡，未选中对象按 `⌘C` 直接拷整图、非编辑态按 `Enter`/`⌘Enter` 复制并关闭，支持多图拖入与「从剪贴板添加拼接图片」同画布自由排布 |
| **AI 标注、一键发送 AI 与 38 套模型预设** | 编辑器内 `⌘K` 一句话调用本机 Apple Intelligence / 38 套云端与本机免 Key 模型（DeepSeek、词元跳动、硅基流动、OpenRouter、OpenCode Go、Claude Anthropic、Ollama、Magpie、LM Studio、MLX 等）/ Claude Code / Codex 动手标注；卡片右键一键发给桌面 AI 应用 |
| **截图原位翻译（`⇧⌘1`）** | 框选后在原图上显示译文，支持对照原图、切换语言和引擎、复制译图。按住 `⌥` 松开鼠标可用原来的文字翻译窗口。 |
| **长图语义切片与 Bento 拼图（`⌥⇧B`）** | 原生浅/深色自适应工作室，内置最近剪贴板快选胶片条与画廊选择器；长截图按小红书 `3:4`、`4:5`、`1:1`、`16:9` 零断行切片（左侧切线图点击跳页）；6 种矢量示意 Bento / 前后对比版式 |
| **防翻车录屏、6 套点击特效与无损 GIF Studio** | 录前实时摄像头画中画预览与磁吸摆放、麦克风电平监测、静音提醒；快访浮卡与剪贴板历史原位动态播放视频/GIF；录后自带弹簧跟随运镜、动态模糊、**6 套鼠标点击特效与左右键分色**，GIF 全程保留无损底片与点击轨迹可随时替换重导，以及本机双语字幕 |
| **无头 CLI 与极致速度内存表现** | 默认就绪 `~/.local/bin/rockshot`，支持无遮挡截窗口、丝绸美化与 OCR 步骤标注；截后零盘往返内存直传、阴影与背景 10× 渲染提速与 48MB 缓存上限、裁切后瞬时释放冻结底图、无字画面 `<1ms` 预筛免唤 OCR，Vision 子进程闲置 10s 自动归还约 `135MB` 权重内存 |

---

## 快速安装

### 方式一：Homebrew（推荐，自动同步最新版并链接 `rockshot` CLI）

```bash
brew install --cask joeseesun/tap/rockshot
```

### 方式二：下载公证版安装包（macOS 13+，Apple 芯片与 Intel 通用）

1. 前往 **[GitHub Releases](https://github.com/joeseesun/rockshot/releases/latest)** 或官网 **[rockshot.qiaomu.ai](https://rockshot.qiaomu.ai)** 下载最新 `Rockshot-v*.dmg`。
2. 双击打开 `.dmg`，顺着窗口箭头将 **Rockshot** 拖入 `Applications`（即使直接在磁盘映像里双击运行，应用也会提示一键移入「应用程序」并自动推出安装盘）。
3. 首次启动跟随 4 步引导：
   - **一键接管系统截图键**：点击「一键解决」即可将 `⇧⌘3 / ⇧⌘4 / ⇧⌘5` 从系统截图交由 Rockshot 接管（随时可在「设置 ▸ 快捷键」一键还原）；
   - **逐项开启权限**：点击按钮自动跳转到对应系统设置页，并浮出可直接拖入列表的 Rockshot 图标；
   - **默认即用**：开机自启、`~/.local/bin/rockshot` 命令行符号链接与 Sparkle 后台增量自动更新开箱即配好。

> **Windows 10/11（64 位）同步版本（v0.6.14）**：可前往 [joeseesun/rockshot-windows/releases](https://github.com/joeseesun/rockshot-windows/releases) 下载独立安装包，已同步上线**统一超级钉图原地标注**（`A` 外挂悬浮工具条复用主标注引擎与多行 IME 文字/样式条）、**鼠标滚轮双层调参**、**文本框四边自由调换行宽与最小高度**、**Backdrop Studio 2.0**（渐变/8 套影棚纹理/壁纸/纯色、5 套自然光影、8 种比例、边缘感知 Inset 与环境染色阴影）、自拍包含 Rockshot 窗口开关（`include_rockshot`）、区域/全屏/窗口/滚动长截图（默认冻结屏幕所见即所截、底部居中磨砂模式切换胶囊 `区域 / 窗口 A / 重冻 F`、`A` 或拖拽前 `Space` 切窗口、`F` 就地重新冻结、高对比度暗色胶囊滚动 HUD）、防翻车录屏（MP4/GIF）、标注与 3D 样机（含 `Ctrl+C` 直拷成品图与 `Enter`/`Ctrl+Enter` 复制退出）、长图切片与 Bento 拼图工作室、超级钉图、**统一可折叠双栏 OCR 与截图翻译对照窗（左栏原图一键折叠、`Alt` 单次反转、`Ctrl+T` 携图原地接力翻译与防提示词泄露加固）**、剪贴板截图标签编辑、快捷键一键清空置空、连续粘贴栈与防膨胀护栏，且与 Mac 版共享同一套 `config.toml` 配置契约。
>
> **Linux（X11 / Wayland，amd64 & arm64）完整版（v0.6.15）**：可前往 [joeseesun/rockshot-linux/releases/latest](https://github.com/joeseesun/rockshot-linux/releases/latest) 直接下载 `.deb`（Ubuntu/Debian）或便携 `.tar.gz`，基于 `.NET 10 + Avalonia + SkiaSharp` 构建，已同步上线**统一超级钉图原地标注**（`A` 外挂悬浮工具条复用 `AnnotateDocument` / `AnnotateRenderer` 与行内多行 `TextBox`）、**鼠标滚轮双层调参**、**文本框四边自由调换行宽与最小高度**、**Backdrop Studio 2.0**（四类背景源、8 套纹理、5 套自然光影、8 种比例、Inset 与环境染色阴影）与自拍包含开关，覆盖区域/全屏/窗口/滚动截图（默认冻结屏幕、底部居中磨砂模式胶囊 `区域 / 窗口 A / 重冻 F`、`A` 或拖拽前 `Space` 切窗口、`F` 就地重新冻结）、全套 SkiaSharp 标注（内置霞鹜文楷/思源字体、自动打码、原位改字、3D 样机、`Ctrl+C` / `Enter` 复制退出）、拼图与长图切片工作室、**统一可折叠双栏 OCR 与截图翻译对照窗（左栏原图一键折叠、`Alt` 单次反转、`Ctrl+T` 携图原地接力翻译与防提示词泄露加固）**、融合剪贴板资料库（支持截图标签编辑）与连续粘贴栈、超级钉图与暂存架、FFmpeg/PipeWire 录屏与 GIF、S3/R2/WebDAV/Imgbb 云分享及 `rockshot` CLI，并与 Mac/Windows 共享 `config.toml` 配置契约。

<details>
<summary><strong>从源码构建 / 卸载与权限重置命令</strong></summary>

#### 从源码构建
需要 macOS 13+、Xcode 16+ 与 Swift 6：

```bash
git clone https://github.com/joeseesun/rockshot.git
cd rockshot
open Rockshot.xcodeproj
# 或使用命令行运行测试：
swift test --package-path Packages/RockshotCLIKit
```
详细构建、签名与公证打包流程见 [docs/BUILD.md](docs/BUILD.md)。

#### 卸载 Mac 版
```bash
curl -fsSL https://raw.githubusercontent.com/joeseesun/rockshot/master/uninstall.sh | bash
```
脚本会询问是否保留 `~/Library/Application Support/Rockshot` 中的历史截图与剪贴板数据，输入 `n` 即可安全保留。

#### 重置 macOS 权限缓存
若系统升级后屏幕录制或辅助功能权限状态异常，可执行：
```bash
curl -fsSL https://raw.githubusercontent.com/joeseesun/rockshot/master/reset-permissions.sh | bash
```

</details>

---

## 完整功能导览（与官网对齐）

以下完整列出官网 [rockshot.qiaomu.ai](https://rockshot.qiaomu.ai) 全部 13 大功能模块与细节说明（英文完整对照见下方 **[# English](#english)**）：

### 1. 截图（Capture）
<img src="docs/assets/settings-capture.webp" width="760" alt="Rockshot 截图与录屏设置" />

- **全维度所见即所截**：默认开启**冻结屏幕**，触发截图瞬间定格第三方菜单栏弹窗、通知中心与正在播放的视频帧；底部居中磨砂模式胶囊支持点击或按 `A` / 拖拽前 `Space` 在区域与窗口模式间切换（拖拽中按 `Space` 仍平移选区）、按 `F` 随时切换冻结/实况；覆盖全屏（`⇧⌘3`）、区域（`⇧⌘4`）、应用窗口（`⇧⌘9`）与单个按钮/卡片智能元素吸附，并自动滤除第三方软件光标图层。
- **去重滚动长截图（`⇧⌘6`）**：边滚边拼并实时预览，自动识别网页吸顶导航栏与右下角悬浮按钮，长图里只保留一次、不重复堆叠。
- **高频连拍细节**：`⌃⌘⇧4` 重复上一次框选区域，做系列教程截图无需反复对齐；支持截图时自动隐藏桌面图标与小组件，保持桌面干净。

### 2. 识别文字、结构化表格/代码 OCR、取色、抠图、标尺
<img src="docs/assets/ocr-table.webp" width="760" alt="结构化表格 OCR 识别" />

- **冻帧识字与自定义 OCR（`⇧⌘2`）**：按下快捷键瞬间冻结屏幕（支持 `F` 切换实况），视频字幕与瞬态浮层稳定框选；默认调用本机 Apple Vision 离线高速识字，也可在设置中切换至任意 OpenAI 兼容视觉接口。
- **图文分析窗口**：在「设置 → 截屏 → OCR → 识别完成后」选择「自动复制」或「打开分析窗口」。默认自动复制，框选松手时按住 `⌥` 可仅本次打开窗口并保留原剪贴板。左侧可缩放截图、拖选文字、双击选词，右侧可校对和编辑。原文未改动时两侧选区同步。按 `⌘C` 复制并保留窗口，`⌘T` 翻译选中内容。
- **结构化表格与代码还原**：框选表格自动还原行列结构，浮出卡片一键复制为 **Excel / 飞书多维表格 TSV**、**Markdown 表格**或 **CSV**；框选代码自动剥离行号并保留缩进层级；普通段落照常复制纯文本。
- **实时放大镜取色**：选框阶段默认浮现像素级放大镜（含非冻结实时模式），鼠标悬停按 `X` 实时切换 `#HEX` / `rgb(r, g, b)`，按 `C` 直接复制色值并即刻退出；独立取色窗额外支持复制为 `HSL`、`HSB`、`CMYK`、`OKLCH` 或 `SwiftUI Color` 代码。
- **主体一键抠图（`⇧⌘1`）**：将人物或物体从背景中分离，支持安全自动裁除四周空白透明边。
- **屏幕标尺（`⌥⇧M`）**：悬停自动测量元素边缘间距，拖框自动贴合内容边界，测量标注可钉在屏幕上、复制数值或连同截图导出。

### 3. 剪贴板历史与截图融合面板
<img src="docs/assets/clipboard-grid.webp" width="760" alt="剪贴板面板分类与卡片网格" />

- **一处收纳全部记录**：截图历史与剪贴板历史合为同一面板，采用双层中性卡片与列表分栏检查器（Inspector），自动采集每次复制并按**文本、链接、代码、颜色、图片、视频、音频、文件**分类及按天分组；跨应用文本按语义去重，支持原生 AppKit 文件/图片拖出（含微信朋友圈 PNG 自动物化）与 `⌘R` 在访达中显示。
- **无感唤出与极速回贴**：`⌘⇧V` 唤出面板但**不抢当前应用焦点**，列表虚拟化与单窗口指针追踪确保大库流畅滚动，回车或双击直接粘回原处；按住快捷键连按可循环切条，松开即复制；`⌘1`–`⌘9` 直选前九条，空格大屏预览，`⌘⇧E` 一键放入中转架。
- **斜杠令牌与图片内文字检索**：输入 `/shot` `/img` `/code` `/link` `/color` `/fav` `/today` 秒筛，支持 `#标签`、`app:微信`、`from:`、`>1000` 像素尺寸过滤；所有截图与图片均由本机 Vision 建立离线文字索引，搜图内词句即刻命中。
- **连续粘贴栈与收集篮**：一次勾选多条按正序（FIFO）或倒序（LIFO）连按 `⌘V` 逐条吐出；或开启「收集篮」边逛边复制，最后一次性粘贴。
- **12 种文本变换、四档保留与防膨胀护栏**：内置即敲即算结果条、追踪参数净链、API Key 一键脱敏、Unix 时间戳/JWT 离线解析与全宽色卡工作台；支持 **1 天 / 7 天 / 30 天 / 永久**四档实时淘汰（收藏豁免）、**全量 / 轻量 / 仅收集**三档采集模式、单条与总磁盘配额上限、自动剥离微信/Office 伴随冗余位图、按应用过滤图片及 30 分钟定时暂停；「复制给 AI」自动将大图等比缩至长边 `≤1568px`。

### 4. 标注、丝绸背景美化与聊天隐私打码
<img src="docs/assets/annotate-redact.webp" width="760" alt="一键聊天打码与磨砂骨架块" />

- **完整标注、自定义工具栏与开源字体**：箭头、矩形、椭圆、文字、递增序号、画笔、像素马赛克、聚光灯、水印及常用评审贴纸（`Approved`、`LGTM`、`Bug` 及中文状态签）；支持通过 `...` 菜单末尾、工具栏右键或设置自定义工具栏显隐与拖拽排序（隐藏工具仍保留单键快捷键），`⇧⌘7` 截图并标注工具条支持选区上方 / 下方可选；内置**霞鹜文楷、思源宋体、思源黑体、得意黑、Caveat、JetBrains Mono** 六款开源字体，画布预览与最终导出共用同一渲染管线，严格所见即所得。
- **丝绸流体渐变与窗口外框**：内置 25 款丝绸流体渐变、桌面壁纸与纯色背景；「自动」配色从截图主色提取渐变，「自动平衡」智能均分四边视觉留白；支持套上 **macOS 亮/暗色**或 **Arc 极简**窗口顶栏外框，并可保存个人样式预设。
- **一键聊天打码**：自动识别微信、飞书、Slack 等聊天截图中的**头像、昵称与群名**一键成组打码，精准避开时间戳与聊天正文；提供「磨砂骨架屏」样式，告别杂乱马赛克。
- **原位改字（In-place Text Edit）**：双击截图内原有文字即可直接修改——本机 OCR 自动擦除原字背景，并匹配 Mac 上最接近的字重与字体原位重写。
- **焦点放大卡、3D 样机与拼图**：框选局部生成圆角放大镜卡片；支持图片内测距（`U`）、移除背景、3D 透视样机与多图自由拼接。

### 5. AI 标注与一键发送到 AI 应用
<img src="docs/assets/settings-ai.webp" width="760" alt="AI 与翻译设置" />

- **自然语言驱动画布（`⌘K`）**：在标注编辑器按下 `⌘K`，输入诸如「圈出登录按钮，给三个操作步骤编号，把邮箱打码」，AI 直接调用 Rockshot 原生标注工具完成绘制——生成的每一处都是普通可编辑图层，一句话对应一步 `⌘Z` 撤销。
- **全生态 38 套云端与本机模型预设 + 渐进披露三栏设置**：除本机 **Apple Intelligence** 与自动探测的 **Claude Code、Codex、OpenCode、Gemini CLI、Kimi CLI、Qwen CLI、Antigravity** 外，内置 **词元跳动、硅基流动、OpenRouter、OpenCode Go** 4 大聚合中转，**DeepSeek、OpenAI、原生 Claude Anthropic、Google Gemini、Kimi / Kimi Code、智谱 GLM / Coding Plan、通义千问 / 百炼、豆包火山方舟、MiniMax、Groq、B 站 Index-Translate** 等 27+ 服务商，以及 **Magpie、Ollama、LM Studio、MLX / llama.cpp、vLLM** 5 套本机免 Key 服务（实时端口探测与一键拉取模型列表）；所有配置按「截图翻译 · AI 模型 · 语音字幕」三栏渐进披露，普通用户开箱零配置，进阶玩法按需展开。
- **浏览器一键授权与本机自动发现**：词元跳动、OpenRouter 点「一键网页授权」自动取回 Key；Codex 与 ChatGPT 支持账号登录免填 Key；本机运行 Magpie 或 Ollama 时，「添加服务商」自动亮绿点、选中并带出模型列表，一键保存即同时用于截图翻译与标注问答。
- **一键发送到桌面 AI**：在截图快速访问卡片或剪贴板面板右键选择「发送到 AI」，自动发现本机已装的 **Claude、ChatGPT、Antigravity、Cursor、Cherry Studio、Windsurf、豆包**，将图片智能压缩至 `≤1568px` 唤起目标应用并自动粘贴（终端 Agent CLI 支持一键复制 `@路径`）。

### 6. 长图语义切片与 Bento 拼图工作室
<img src="docs/assets/composer-slicer.webp" width="760" alt="长图语义切片与 Bento 工作室" />

- **不切字的长图切片**：将网页或文章长截图拖入工作室，按小红书 `3:4`、`4:5`、`1:1` 或 `16:9` 自动切成多页组图；语义切线自动落在段落留白处，**绝不把一行文字拦腰截断**，每页自动套上渐变画框与 `1 / N` 页码角标，一键导出整套。
- **Bento 与前后对比拼图**：支持左右/上下「修改前 vs 修改后」对比图，以及多图 Bento 网格与步骤流共 6 种版式，可通过菜单栏、卡片右键或 `rockshot://open/slicer`、`rockshot://open/bento` 直达。

### 7. 录屏与 GIF（防翻车设计）
- **`⇧⌘5` 区域/单应用/全屏录制**：选区阶段开启摄像头即可**实时预览构图**并磁吸摆放画中画位置（支持圆形/方形/16:9 画幅与 iPhone 连续互通相机，开录无缝衔接不重连）；同时采集系统内录音频与麦克风人声，支持鼠标点击波纹、按键字幕提示与屏幕实时涂鸦。
- **防翻车细节**：录前实时显示麦克风电平条，开录 5 秒未检测到声音主动温和提醒；`3·2·1` 倒计时可随时跳过，`⌘⇧R` 一键丢弃当前废片立即重录；支持录制时用壁纸遮盖桌面杂乱图标，内置高画质轻量 GIF 导出预设。

### 8. 视频编辑器（弹簧运镜与双语字幕）
- **录完即剪**：内置时间轴裁剪、缩放片段与变速片段（如将漫长构建等待加速 `4×`），也可按 `⌘K` 让 AI 自动剪除静音停顿。
- **Studio 弹簧运镜与丝滑光标**：「跟随鼠标」自动平滑光标轨迹并配合点击推进镜头、叠加自然动态模糊，背景留白与圆角与截图美化保持同一视觉体系。
- **本机双语字幕**：离线语音识别生成时间轴字幕，一键翻译为中外双语，内置四套字幕样式与霞鹜文楷/思源黑体等开源字体，预览画面中直接拖拽摆放。

### 9. 截图原位翻译（`⇧⌘1`）

| 原始截图 | 原位翻译 |
| --- | --- |
| ![英文通知设置示例](docs/assets/screenshot-translation-before.png) | ![保留原布局的中文译图](docs/assets/screenshot-translation-after.png) |

- 框选屏幕后，Rockshot 用本机 Vision 识别文字区域，按原图布局回填译文。截图和标注、快速访问、钉图与剪贴板中的图片也可直接翻译。长图可纵向滚动。
- 在窗口中对照原图、切换目标语言或引擎。使用在线引擎时，仅向所选引擎提交待译文字。没译出的区域保留原图，可单独重试。
- `⌘C` 复制译图，`⌘↩` 复制译图并关闭，`⌘P` 钉住，`⌘R` 重新框选。需要多引擎文字对照、PDF 断行合并或朗读时，框选后按住 `⌥` 松开鼠标，或在译图窗口切换到文字模式。

### 10. 快速访问悬浮卡、超级钉图与统一临时中转架（Drop Shelf）
- **快速访问卡片**：截完在屏幕角落浮出轻量卡片，悬停即按 `⌘C` 复制、`⌘S` 保存、`⌘E` 编辑、`⌘U` 上传、`⌘P` 钉图、`⌘⌫` 删除，或直接拖进微信、飞书、邮件与 Finder。
- **超级钉图（Super Pins）**：按 `⇧⌘8` 一键区域截图并钉到桌面（或选区内按 `⌘T`/`T`），亦支持把剪贴板里的图片、色值或代码片段直接贴到桌面；支持滚轮 `5%–400%` 窗口随图像缩放（≥`300%` 显示像素网格）、**Hover 顶部专属移动控制条**与按住 `Space` 临时抓手拖窗、随尺寸自动切换的**全功能 / 紧凑 / 微缩三档响应式控件**（微缩态自动暂停 Live Text 整图可拖）、边框美化开关与双击快速关闭。
- **右侧统一临时中转架（Drop Shelf）**：与钉图暂存架合一，支持将桌面钉图与任意格式文件/网页图/文本拖到菜单栏图标（按住 `⌥` 触发自动化、`⇧` 建 Stack）、拖向屏幕右缘磁吸唤醒放入，或从剪贴板按 `⌘⇧E` 送入；支持锁定无限复用 vs 未锁定拖出自动销毁、多文件 Stack 合并/拆分、一键打包 ZIP 与微信兼容 PNG 转换。

### 11. 自动化流水线（Automations）
- 一个快捷键串起完整动作链：内置**快速复制、云端分享、文档截图、发送到 AI、GIF 分享、截图翻译**预设；也可自由拼装「套用样式预设 → 缩放尺寸 → 转换格式 → 剥离 EXIF 元数据 → OCR / 翻译 → 上传云端 → 按 Markdown/HTML 模板复制链接 → 存盘通知」，上传偶发失败时图片照常进剪贴板并在通知里提供一键重试。

### 12. 上传到你自己的云（BYOC）
- 仅在你主动点击上传或触发云分享自动化时连接网络，文件**直传你自己的 AWS S3、Cloudflare R2、Google Drive 或 imgbb**，绝不经过任何 Rockshot 中转服务器；所有 Access Key 与 OAuth 令牌仅存于 macOS 系统钥匙串（Keychain）。

### 13. 丝滑增量自动更新与配置漫游
- **无打扰增量升级**：基于 Sparkle 2 + EdDSA 签名校验，支持后台静默拉取 `.delta` 二进制差分包（日常小版本升级仅数 MB），绝不在你工作时强抢菜单栏焦点；升级重启后通过轻量胶囊提示展示**内置版本更新说明**。
- **跨设备配置同步**：偏好设置自动同步至 `~/.config/rockshot/config.toml`（不含任何密钥与隐私历史），换新 Mac 复制文件即可还原全部顺手习惯。

---

## 命令行与 AI 自动化教程生成

Rockshot 内嵌完整无头命令行工具 `rockshot`（首次启动自动链接至 `~/.local/bin/rockshot`）。屏幕录制权限保留在 `Rockshot.app` 内，终端或 AI Agent 首次调用时由 Rockshot 弹出知情授权框（**始终允许 / 仅允许一次 / 拒绝**）。

### 常用 CLI 命令示例

```bash
# 1. 环境自检与窗口枚举（JSON 输出供脚本/Agent 解析）
rockshot doctor
rockshot list windows --json

# 2. 无遮挡截取指定应用窗口，一步套用丝绸流体背景与 macOS 窗口顶栏
rockshot capture window --app "Safari" --beautify auto --chrome macos -o step1.png

# 3. 无头标注：直接用界面上的可见文字（本机 OCR 定位）打上步骤序号、高亮框与气泡说明！
rockshot annotate raw.png \
  --beautify auto \
  --step "1@通用" \
  --step "2@检查更新" \
  --box "检查更新" \
  --callout "点击这里立即升级@检查更新" \
  -o step2-annotated.png

# 4. 像素级 UI 间距测量与定时录屏
rockshot measure point --x 420 --y 260 --json
rockshot record window --app "Cursor" --duration 8 --gif -o demo.gif
```

配合仓库内置及通用的 `rockshot-tutorial-maker` Agent Skill，你可以直接对 Claude Code / Antigravity / Codex 说：**「帮我打开某款软件，走一遍配置流程并截屏美化，生成一份带步骤序号的图文混排操作教程」**——Agent 即可自动唤起目标软件、无遮挡截窗、按按钮文字打标美化并输出完整 Markdown / HTML 教程文档。详细协议见 [docs/CLI.md](docs/CLI.md)。

---

## 与开源项目 Snapzy 的关系及新增能力

### 开源谱系说明

**Rockshot** 最初分支自 [Trong Duong Duc (@duongductrong)](https://github.com/duongductrong) 创建的优秀开源项目 **[Snapzy](https://github.com/duongductrong/Snapzy)**，严格遵循 **BSD-3-Clause** 开源协议，在 [LICENSE](LICENSE)、应用内「设置 ▸ 关于 ▸ 开源致谢与演进」以及官方网站 [rockshot.qiaomu.ai](https://rockshot.qiaomu.ai) 中完整保留原作者版权声明与上游致谢。

为了避免给用户造成困扰，我们移除了仓库内继承自上游的外部榜单徽章、社区链接与旧版脚本，并将产品独立演进为由 **向阳乔木（[@joeseesun](https://github.com/joeseesun)）** 维护的 **Rockshot**（独立 Bundle ID `ai.qiaomu.rockshot`、Apple Developer ID 公证分发与独立更新源）。

### 相比 Snapzy，Rockshot 新增与重写了哪些核心能力？

| 演进维度 | Rockshot 在 Snapzy 基础上的新增与重写内容 |
| :--- | :--- |
| **1. 剪贴板历史与截图大一统面板** | 全新构建 GRDB + 磁盘分层存储的 `⌘⇧V` 剪贴板历史系统，将截图历史与复制的文本、链接、代码、色值、音视频、文件合并为同一时间流；新增 `/shot` `/code` `app:` `>1000` 斜杠智能检索、本机 Vision 图片全文索引、**FIFO/LIFO 连续粘贴栈与收集篮**、12 种开发者文本变换，以及 macOS 15.4+ 系统剪贴板隐私合规门禁与微信特殊剪贴板缩略图自愈。 |
| **2. 超级标注、原位改字与聊天打码** | 新增 **一键聊天隐私打码**（自动识别头像/昵称/群名并跳过时间戳与正文，首创磨砂骨架屏打码样式）、**OCR 原位擦字重写（自动匹配本机字重与字体）**、**焦点局部放大卡**、**macOS 亮暗 / Arc 极简窗口外框**、25 款丝绸流体渐变自动取色平衡，以及霞鹜文楷/思源宋体/思源黑体/得意黑等 6 款开源中文字体内置排版。 |
| **3. 结构化表格 / 代码 OCR** | 重写识字后处理管线：框选表格自动还原行列结构，一键导出 Excel / 飞书 TSV、Markdown 表格或 CSV；框选代码自动剥离行号并保留缩进。 |
| **4. 长图语义切片与 Bento 工作室** | 全新 `Composer` 工作室：长图按小红书 `3:4`、`4:5`、`1:1`、`16:9` 智能多页切片（语义切线避开文字行 + 自动页码角标），以及前后对比与 6 种 Bento 拼图版式；滚动长截图新增吸顶栏与悬浮按钮自动去重。 |
| **5. AI 标注、一键发给 AI 与无头教程 CLI** | 新增编辑器与视频剪辑器内 `⌘K` 自然语言 AI 代理（支持 Apple Intelligence、OpenAI 兼容接口及本机 Claude Code / Codex / OpenCode CLI）；新增卡片右键 **一键压缩并发送到桌面 AI 应用**；扩展 `rockshot` CLI 支持 `--beautify`、`--chrome` 与 `rockshot annotate` 无头 OCR/坐标步骤标注，开箱默认就绪 `~/.local/bin/rockshot`。 |
| **6. 防翻车录屏、弹簧运镜与双语字幕** | 新增录前实时麦克风电平条与 5 秒静音提醒、`⌘⇧R` 一键重录、超级钉图（半透明鼠标穿透 + 300% 像素网格 + 贴边自动折叠）；视频编辑器新增 **点击触发弹簧运镜、丝滑光标轨迹、动态模糊与本机离线双语字幕**。 |
| **7. 双架构公证分发与丝滑增量更新** | 构建 **Apple Silicon + Intel Universal 通用公证安装包**；实现 Sparkle `.delta` 增量后台静默更新、不抢焦点的温和提醒、升级后交互式胶囊提示与内置双栏更新说明窗口；同步推出独立跨平台预览仓库 `rockshot-windows`。 |

---

## 常用快捷键

所有快捷键均可在「设置 ▸ 快捷键」中自由修改或一键交还系统：

| 快捷键 | 功能 | 快捷键 | 功能 |
| :--- | :--- | :--- | :--- |
| `⇧⌘4` | 区域截图（`A`/`Space` 切窗口，`F` 切冻结） | `⌘⇧V` | 唤出剪贴板与截图融合面板 |
| `⇧⌘3` | 全屏截图 | `⇧⌘2` | 识别文字 / 结构化表格代码 OCR |
| `⇧⌘9` | 截取当前活动窗口 | `⇧⌘1` | 框选截图原位翻译 |
| `⇧⌘6` | 滚动长截图（吸顶栏自动去重） | `⇧⌘1` | 提取图像主体（一键抠图） |
| `⇧⌘7` | 统一悬浮标注与一键录视频/GIF控制条 | `⇧⌘8` | 区域截图并直接钉到桌面（Super Pin） |
| `⇧⌘5` | 开始 / 停止录屏或 GIF | `⌥⇧B` | 打开拼图对比工作室（Bento Studio） |
| `⌃⌘⇧4` | 重复上一次区域截图 | `⌥⇧M` / `⌘K` | 像素级屏幕标尺 / 编辑器内 AI 标注剪辑 |

---

## 隐私与安全边界

- **100% 本机优先，零遥测**：所有截图、录屏与剪贴板数据仅保存在你的 Mac 本地（`~/Library/Application Support/Rockshot`），内置 OCR 与语音识别均由 Apple Vision / Speech 在本机离线完成，无账号体系、无统计埋点。
- **克制的剪贴板采集**：默认排除 1Password、Bitwarden、Keychain 等主流密码管理器，自动跳过标记为 `org.nspasteboard.ConcealedType` / `TransientType` 的敏感与临时内容；在 macOS 15.4+ 上严格遵循系统剪贴板读取授权。
- **透明的网络边界**：除 Sparkle 检查 GitHub `appcast.xml` 更新外，Rockshot 仅在你主动点击云上传（直连你配置的 S3 / R2 / Google Drive / imgbb）或主动调用你配置的第三方 AI / 翻译接口时发起请求，API Key 与云凭据仅保存在 macOS 钥匙串中。完整安全说明见 [SECURITY.md](SECURITY.md)。

---

## 关于向阳乔木

由 **向阳乔木（Joe / 乔向阳）** 持续维护与迭代，把前沿 AI 与效率工具打磨成真正顺手的日常工作流。

- 个人主页：[qiaomu.ai](https://qiaomu.ai)
- 乔木博客：[blog.qiaomu.ai](https://blog.qiaomu.ai)
- 乔木推荐与作品集：[tuijian.qiaomu.ai](https://tuijian.qiaomu.ai/)
- X (Twitter)：[@vista8](https://x.com/vista8)
- GitHub：[@joeseesun](https://github.com/joeseesun)

<div align="center">

| 微信公众号「向阳乔木推荐看」 | 赞赏支持开源开发 |
| :---: | :---: |
| <img src="docs/assets/wechat-qr.webp" width="180" alt="微信公众号：向阳乔木推荐看" /> | <img src="docs/assets/reward-qr.webp" width="180" alt="赞赏支持向阳乔木" /> |
| 关注获取最新 AI 工具与实战工作流 | Rockshot 免费开源，欢迎请作者喝杯咖啡 |

</div>

---

<a id="english"></a>

# English

<div align="center">

**Everything you captured or copied, one shortcut away.**  
[中文说明](#rockshot) · [Official Website (rockshot.qiaomu.ai)](https://rockshot.qiaomu.ai) · [Download Latest DMG](https://github.com/joeseesun/rockshot/releases/latest) · [Windows Preview](https://github.com/joeseesun/rockshot-windows/releases) · [Linux (.deb / tar.gz)](https://github.com/joeseesun/rockshot-linux/releases/latest)

</div>

## What is Rockshot?

**Rockshot** is a free, open-source (**BSD-3-Clause**), local-first **macOS menu bar app that unifies screenshots, screen recording, studio annotation, and clipboard history** (with companion Windows 10/11 and Linux X11/Wayland builds).

Most of the time, the screenshot you just took and the snippet of code, URL, or error log you just copied belong to the same task—yet live in separate tools. Rockshot brings them together:

- Capture any region, window, UI element, or scrolling page (`⇧⌘4` / `⇧⌘6`), wrap it in a silk-flow gradient backdrop, redact chat avatars & names in one click, edit text inside screenshots in place, or send downscaled `≤1568px` captures straight into **Claude, ChatGPT, Cursor, or Antigravity**;
- Press `⌘⇧V` to summon a non-focus-stealing **Clipboard & Capture History** panel where screenshots sit right alongside copied text, links, code, colors, and files—all searchable via on-device Apple Vision OCR;
- Drive headless window captures, silk beautification, and OCR-targeted numbered tutorial callouts from scripts or AI agents via the built-in `rockshot` CLI.

---

## Quick Install

Install via Homebrew (automatically links the embedded `rockshot` CLI onto `PATH`):

```bash
brew install --cask joeseesun/tap/rockshot
```

Or install manually:

1. Download the latest signed & Apple-notarized Universal `.dmg` (**macOS 13+**, Apple Silicon + Intel) from **[GitHub Releases](https://github.com/joeseesun/rockshot/releases/latest)** or **[rockshot.qiaomu.ai](https://rockshot.qiaomu.ai)**.
2. Open the `.dmg` and drag **Rockshot** into `Applications` (if launched directly from the disk image, Rockshot offers a one-click move to `/Applications` and auto-ejects the volume).
3. Follow the 4-step onboarding to hand over `⇧⌘3 / ⇧⌘4 / ⇧⌘5` in one click (restorable anytime in **Settings ▸ Shortcuts**) and grant Screen Recording / Accessibility permissions. Launch at Login, `~/.local/bin/rockshot` CLI access, and Sparkle delta background updates are ready out of the box.

---

## Complete Feature Guide (Aligned with Official Website)

### 1. Capture
- **WYSIWYG Freeze & PixPin-Style Unified Floating Bar (`⇧⌘7`)**: Screen freezing is enabled by default so transient popovers and video frames lock instantly; `⇧⌘4` keeps fast release-to-capture (switchable in Settings), while `⇧⌘7` docks a single-row floating capsule below the selection combining inline markup tools, **1-click immediate MP4/GIF recording** (hold `⌥` for pre-record setup), scrolling capture, OCR, Translate, Pin, and Beautify handoff—with **WeChat-style 8-way corner & full-edge resize hover cursors**. A bottom-center frosted mode pill (`Region` / `Window A` / `Frozen F`) lets you click or press `A` / pre-drag `Space` to toggle Region ⇄ Window mode and `F` to toggle Frozen ⇄ Live in place. Supports fullscreen (`⇧⌘3`), area (`⇧⌘4`), window (`⇧⌘9`), Smart Element snapping, and software cursor filtering.
- **De-duplicated Scrolling Capture (`⇧⌘6`)**: Starts capturing immediately on selection with a high-contrast dark capsule HUD (`Auto Scroll` | `Cancel` · `Finish & Annotate` · `Done`), one-click Auto Scroll that warps the pointer into the safe interior and activates the target app, 620ms inertia tail tracking, and automatic sticky-header / floating-button removal.
- **Series-friendly workflow**: Repeat the last region with `⌃⌘⇧4`, and optionally hide desktop icons & widgets during captures.

### 2. Text (Structured OCR), Color Picker, Subject Cutout & Screen Ruler
- **Screenshot OCR (`⇧⌘2`)** uses Apple Vision by default and supports custom vision endpoints. Choose **Copy Automatically** or **Open Analysis Window**. Hold `⌥` when releasing the mouse to switch for one capture. Drag over text in the original image on the left or edit the transcript on the right. Selections stay in sync until you edit the text. Use `⌘C` to copy without closing, `⌘⇧J` to merge lines, or `⌘T` to translate the selection.
- **Structured Table & Code OCR**: Capturing a table reconstructs rows and columns ready to paste into **Excel, Feishu/Lark, Markdown, or CSV**; capturing code strips line numbers while preserving indentation.
- **Magnifier Color Picker**: Active by default in area selection (including live non-frozen mode)—press `X` to toggle `#HEX` / `rgb(r, g, b)` live and `C` to copy & exit immediately, or open the full result card for `HSL`, `HSB`, `CMYK`, `OKLCH`, and `SwiftUI` code.
- **Subject Cutout (`⇧⌘1`) & Screen Ruler (`⌥⇧M`)**: Lift subjects from backgrounds with safe transparent-edge auto-crop; measure pixel/point gaps between UI edges with content snapping and exportable guides.

### 3. Unified Clipboard & Capture History (`⌘⇧V`)
- **One unified timeline**: Every copy and screenshot sits in a calm two-tier panel with a split list inspector, neutral solid cards, full-width color swatches, native AppKit file/image drag-out (auto-materializing PNGs for WeChat), and `⌘R` Reveal in Finder—organized into **Text, Links, Code, Colors, Images, Video, Audio, and Files** by day.
- **Zero focus theft & virtualized speed**: `⌘⇧V` opens without stealing focus; virtualized list rows, a single-window pointer tracker, background disk reconciliation, and cross-app semantic text deduplication keep large histories smooth. Press `Return` to paste back, `⌘1`–`⌘9` for quick slots, `Space` to preview, or `⌘⇧E` to send to Drop Shelf.
- **Slash filters & on-device image text index**: Filter instantly with `/shot`, `/img`, `/code`, `/link`, `/color`, `/fav`, `/today`, `#tag`, `app:Safari`, or `>1000` dimension queries; text inside images and screenshots is indexed locally with Vision.
- **Paste Stack & Collection Basket**: Queue multiple items and paste them sequentially (FIFO or LIFO) with `⌘V`, or open a collection basket as you copy across apps.
- **Smart Intents, Retention Tiers & Guardrails**: Inline math evaluation, tracking-URL cleaner, API-key redaction, Unix timestamp/JWT decoder, and multi-space color workbench; **1d / 7d / 30d / Unlimited** retention tiers with live eviction (favorites exempt), **All / Light / Collect-only** capture modes, storage MB quotas, companion-bitmap stripping, per-app image rules, and `≤1568px` AI downscaling.

### 4. Annotate, Silk Beautify & Chat Privacy Redaction
- **Rich tools, customizable toolbar & open-source typography**: Arrows, shapes, counters, highlighter, pixelate, spotlight, watermarks, and review stickers (`Approved`, `LGTM`, `Bug`); customize which tools stay pinned on the toolbar or tuck into `...` via drag-and-drop (hidden tools keep their single-key shortcuts), and choose above or below placement for the `⇧⌘7` Capture Markup toolbar; 6 bundled open-source fonts (**LXGW WenKai, Noto Serif SC, Noto Sans SC, Smiley Sans, Caveat, JetBrains Mono**) rendered identically on canvas and export.
- **25 Silk-flow gradients & Window Frames**: Auto-extract palette colors from your capture, balance four-side visual margins automatically, add **macOS Light/Dark** or **Arc Minimal** window title bars, and save reusable style presets.
- **One-click Chat Redaction**: Automatically detects avatars, display names, and group titles in chat screenshots and covers them with clean **frosted skeleton blocks** while leaving timestamps and message text untouched.
- **Edit Text in Place**: Erase original words in a screenshot via on-device OCR and rewrite them in the closest font family and weight installed on your Mac.
- **Zoom Callout Cards, 3D Mockups & Multi-image Combine**: Magnify UI details into rounded zoom cards, measure distances (`U`), apply 3D perspective mockups, or stitch multiple images.

### 5. AI Markup (`⌘K`) & One-Click Send to AI Apps
- **Natural-language canvas editing**: Press `⌘K` in the Annotate or Video editor and type *"circle the Sign in button, number the three steps, blur the email"*. The agent uses Rockshot's native tools so every output is a standard, selectable annotation with single-step `⌘Z` undo. Supports on-device **Apple Intelligence**, **38 built-in cloud & key-free local model presets** (`TokenDance`, `SiliconFlow`, `OpenRouter`, `OpenCode Go`, `DeepSeek`, `OpenAI`, native `Anthropic Claude`, `Gemini`, `Kimi`, `GLM`, `Qwen`, `Doubao`, `Ollama`, `Magpie`, `LM Studio`, `MLX`, `vLLM` with live port probing & `/v1/models` discovery), and local **Claude Code, Codex, OpenCode, Gemini, Kimi, and Qwen** CLIs—all organized in a calm, progressive 3-tab **AI & Translate** settings hub.
- **Browser sign-in & local auto-discovery**: One-click browser sign-in fetches TokenDance and OpenRouter keys over PKCE, and Codex or ChatGPT accounts sign in without a key. When Magpie or Ollama runs on your Mac, **Add Provider** shows it with a green online dot, selects it, and loads its models; one save wires it into both Screenshot Translation and AI Markup.
- **Send to AI Desktop Apps**: Right-click any Quick Access card or clipboard item and pick **Send to AI** to downscale (`≤1568px`), activate **Claude, ChatGPT, Antigravity, Cursor, Cherry Studio, or Windsurf**, and paste automatically (or copy `@path` for terminal agents).

### 6. Long-Image Semantic Slicer & Bento Studio (`⌥⇧B`)
- **Native adaptive studio + instant Clipboard Picker**: Matches Rockshot's light/dark macOS chrome with an inline recent-clipboard filmstrip and full gallery picker, plus universal drag-and-drop for both files and copied clipboard/browser images.
- **Never cut through a line of text**: Slice tall web or article captures into `3:4`, `4:5`, `1:1`, or `16:9` carousel pages with a clickable cut-map navigator, gradient frames, and `1 / N` badges.
- **Before/After & Bento Collages**: 6 multi-image layouts with visual vector layout glyphs, accessible via `⌥⇧B`, the menu bar, clipboard multi-select, or `rockshot://open/slicer` and `rockshot://open/bento`.

### 7. Foolproof Recording & GIF (`⇧⌘5`)
- **Live pre-record camera preview**: Frame, resize, mirror, and magnetically snap your Continuity/webcam overlay inside the selected region *before* pressing Record, with zero-restart handoff into recording; record system audio + microphone, click ripples, keystroke HUD, and live screen drawing.
- **No ruined takes**: Live pre-roll mic level meter, 5-second silence warning, skippable `3-2-1` countdown, `⌘⇧R` instant discard-and-retake, wallpaper desktop hider, and chat-friendly GIF presets.

### 8. Video Editor (Spring Camera & Bilingual Captions)
- Trim segments, add zoom and speed ramps, enable **Follow Mouse** spring camera tracking with smooth cursor paths and motion blur, and generate on-device speech-to-text **bilingual captions** in 4 customizable styles.

### 9. Unified Collapsible OCR & Screenshot Translation (`⇧⌘1` / `⇧⌘2` / `⌥⇧D`)

- OCR (`⇧⌘2`) and Screenshot Translation (`⇧⌘1`) stay distinct entries sharing one resizable collapsible dual-pane comparison shell: OCR opens by default as a sleek 440pt compact card with content-adaptive height (separately remembering compact and split resized dimensions), and expands the left image pane anytime from the top-right toggle (preference persisted).
- In Translation mode, toggle the left pane between **Original** and **Translated Image** (in-place Vision-anchored overlay + one-click copy translated image) while the right pane shows parallel multi-engine text translations, PDF line-break merging, and neural TTS. In OCR mode, drag-select text directly on the screenshot or edit on the right, and hit `⌘T` to hand off text + image in place to Translation.
- Also supports global **Selection Translate (`⌥⇧D`)** and hardened custom-API prompt boundaries to prevent prompt leakage on smaller models.

### 10. Quick Access Cards, Super Pins & Unified Drop Shelf
- Act immediately after capture (`⌘C` copy, `⌘S` save, `⌘E` edit, `⌘U` upload, `⌘P` pin, or drag-and-drop).
- **Super Pins (`⇧⌘8`)**: Capture & Pin straight to the desktop (`⇧⌘8` globally or `⌘T` / `T` in selection), or pin clipboard images, color swatches, and text/code reference cards. Features GPU-smooth `5%–400%` window-follows-image zoom, a **hover top Move Control Bar** and hold-`Space` hand-drag mode that bypass Live Text for effortless repositioning, **3-tier responsive controls** (`Full` / `Compact` / `Micro`, auto-pausing Live Text when tiny so the whole micro thumbnail drags cleanly), optional **border beautify toggle** (default OFF, persisted), quick in-place annotation (`A`), and double-click to close.
- **Unified Floating Drop Shelf & Menu Bar Dropzone**: Start dragging any file, folder, image, or text to pop up a cursor-adjacent floating drop box (`28pt` right of pointer, auto-flipping near the screen edge; shake twice or tap `Space` anytime to summon it back, or approach the menu bar icon's expanded 96pt Dropzone). Both share the same **Stash + Annotate / Collage / Translate / Compress** actions, Finder natural file ordering, draggable positioning, lock-to-reuse vs. auto-clear on drag-out, one-click minimal right-edge docking, and `⌘⇧E` stashing from the clipboard panel.

### 11. Automations & 12. Bring-Your-Own-Cloud Uploads
- Chain capture, style preset, resize, format conversion, metadata stripping, OCR/translation, cloud upload, and templated link copying behind a single shortcut.
- Direct, relay-free uploads to **AWS S3, Cloudflare R2, Google Drive, or imgbb** with credentials stored strictly in the macOS Keychain.

### 13. Headless `rockshot` CLI & Automated Tutorial Generation
- Linked to `~/.local/bin/rockshot` by default, protected by per-caller consent prompts in `Rockshot.app`.
- Supports `rockshot capture screen|window|area --beautify auto --chrome macos`, `rockshot annotate <img.png> --step "1@Sign in" --box "Sign in" --callout "Click here@Sign in"`, `rockshot measure`, and `rockshot record`—enabling AI agents to open any macOS app, capture clean windows, add OCR-anchored numbered callouts, and output ready-to-publish Markdown/HTML tutorials. See [docs/CLI.md](docs/CLI.md).

---

## Relationship to Snapzy & What's New in Rockshot

**Rockshot** originated as a fork of the open-source **[Snapzy](https://github.com/duongductrong/Snapzy)** project created by **Trong Duong Duc (@duongductrong)** under the **BSD-3-Clause** license. Full copyright notices and upstream credits are preserved in [LICENSE](LICENSE), **Settings ▸ About**, and on [rockshot.qiaomu.ai](https://rockshot.qiaomu.ai). All Snapzy-specific badges, trending links, and community widgets have been removed so the two projects are never confused.

Beyond upstream Snapzy, **Rockshot** adds and rewrites major subsystems:

1. **Unified Clipboard & Capture History (`⌘⇧V`)**: GRDB-backed multi-type clipboard manager, slash smart filters (`/shot`, `/code`, `app:`, `>1000`), on-device Vision OCR indexing, FIFO/LIFO Paste Stack & Collection Basket, 12 developer text transforms, WeChat clipboard thumbnail self-healing, and macOS 15.4+ clipboard privacy compliance.
2. **Super Annotation & Privacy Redaction**: One-click Chat Redaction with frosted skeleton blocks, in-place OCR text replacement matching installed Mac fonts, zoom callout cards, macOS/Arc window title-bar frames, 25 silk-flow auto-balanced backdrops, and 6 bundled open-source CJK/code fonts.
3. **Structured Table & Code OCR**: Table row/column reconstruction for Excel/Feishu/Markdown/CSV and line-number-stripped code extraction.
4. **Long-Image Semantic Slicer, Bento Studio & De-duplicated Scrolling Capture**: Paragraph-aware carousel slicing (`3:4`, `4:5`, `1:1`, `16:9`), 6 Bento/comparison layouts, and sticky-header removal in scrolling captures.
5. **AI Markup (`⌘K`), Send-to-AI & Headless `rockshot annotate` CLI**: Multi-provider AI canvas/video agent, one-click compressed paste into desktop AI apps (Claude, ChatGPT, Antigravity, Cursor, Cherry Studio), and headless CLI beautification & OCR step callout rendering.
6. **Studio Video Polish & Smooth Delta Updates**: Pre-roll mic level check & silence alert, spring camera tracking with motion blur, on-device bilingual captions, Universal (`arm64` + `x86_64`) notarized builds, and non-intrusive Sparkle `.delta` background updates with built-in release notes.

---

## License

Released under the [BSD-3-Clause License](LICENSE).  
Copyright (c) Trong Duong Duc (original Snapzy project) · Copyright (c) 向阳乔木 / Joe (`@joeseesun`, Rockshot enhancements & subsystems).
