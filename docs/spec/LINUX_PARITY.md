# Linux 版功能对照表

> 父级: [docs/spec/CROSS_PLATFORM.md](CROSS_PLATFORM.md)
> Linux 仓库: `rockshot-linux`（github.com/joeseesun/rockshot-linux）

Linux 版基于 `.NET 10 + Avalonia UI 11 + SkiaSharp` 构建，复用与 Windows 版同源的纯逻辑层 `Rockshot.Core`，并增加独立的 Linux 平台抽象层 `Rockshot.Linux`（覆盖 X11 与 Wayland 双后端）。

## X11 vs Wayland 兼容策略

| 能力 | X11 | Wayland (KDE 6 / Hyprland / Sway) | Wayland (GNOME) |
| --- | --- | --- | --- |
| 全屏 / 区域截图 | `XGetImage` / `import` / `scrot` 无感冻结 | `grim` / `xdg-desktop-portal` | `xdg-desktop-portal` / `gnome-screenshot` |
| 窗口列表吸附 | `_NET_CLIENT_LIST` + `XGetWindowAttributes` | `hyprctl` / `swaymsg` / KWin IPC | 降级为自由框选 |
| 全局快捷键 | X11 `XGrabKey` 后台事件循环 | `xdg-desktop-portal` GlobalShortcuts + CLI 绑定引导 | CLI 绑定引导（`rockshot capture area` 等） |
| 后台剪贴板监听 | `xclip` / X11 Selection 监听 + `_NET_WM_PID` 来源识别 | `wl-paste --watch` + `x-kde-passwordManagerHint` | Avalonia 剪贴板同步 + 可选 `wl-paste` |
| 自动回贴 (`Ctrl+V`) | `xdotool` / `XTest` | `wtype` / `ydotool` | 复制到剪贴板并提示 |
| 置顶钉图与右侧暂存架 | 全功能支持精确坐标定位与边缘收纳 | 支持置顶与暂存架 | 置顶浮窗可用（定位受 Mutter 策略约束） |
| 录屏 / GIF | `ffmpeg x11grab` + PulseAudio/PipeWire 混音 | PipeWire / `wf-recorder` / `ffmpeg` + Portal | PipeWire / `ffmpeg` + Portal |

## 全功能对照表

| 模块 | 功能 | Linux 实现 | 状态 |
| --- | --- | --- | --- |
| 截图 | 全屏 / 区域 / 重复上次区域 / 当前窗口 / 延时截图 / 取色器 / 屏幕标尺 / 包含 Rockshot 自身开关 | `LinuxScreenGrabber`（X11/grim/scrot/portal 多路探测）+ Avalonia `SelectionOverlay`（双对比准星、8x 像素放大镜、四角与全边 8 向缩放指针、`C`/`X`/`Space`/`T`）+ `[capture.screenshot].include_rockshot` / `area_selection_style` | 已实现（v0.6.11 同步） |
| 截图 | 滚动截图 | `ScrollStitcher`（Core）+ `xdotool`/`ydotool` 自动滚轮或手动滚动增量拼接 | 已实现 |
| 截图 | OCR / 可编辑结果窗 / 结构化表格（TSV/HTML/Markdown）/ 代码去行号 / 二维码 | `LinuxOcrService`（Tesseract TSV 词框 + PaddleOCR CLI/ONNX 优先链）+ `ZXing.Net` + Core `OcrStructuredAnalyzer` & `OcrResultSession`（`[capture.ocr]` 可配置直接复制或可编辑结果窗、`Alt` 松手单次反转、`Ctrl+T` 原地接力翻译窗） | 已实现 |
| 截图 | Bob 式截图翻译 & AI/本机模型生态 & PKCE OAuth & TTS | `TranslationCard`（即用即走/`Ctrl+P` 钉住/`Ctrl+R` 重截/双向互译/同语种胶囊/多引擎对比）+ 免费 Google/B 站 Index 35B/全量 API/本机服务自动探测/PKCE OAuth + Google Neural TTS / `espeak-ng` | 已实现 |
| 标注 | 全部矢量工具（选/矩/实/圆/箭/线/笔/荧光/文/序号/马赛克/聚光灯/裁剪）+ 水印/放大镜/印章/测量 + 曲线箭头/虚线/骨架屏打码 + 富文字 + 原位改字 + 旋转翻转 + 图像调整 + 美化引擎 2.0（渐变/8 套纹理/壁纸/纯色 + 5 套光影 + 8 比例 + 同心 Inset + 环境阴影）+ 自动敏感信息打码 | 统一 `SkiaSharp` 渲染引擎（`AnnotateRenderer`）+ `AnnotateCanvas` + Core `BackdropStudioMath`/`AnnotateMath`/`InPlaceTextPatch`/`SensitiveDataDetector` | 已实现（v0.6.10 美化 2.0） |
| 标注 | 3D Mockup | `MockupWindow`（SkiaSharp 3D 透视变换 + 渐变背景 + 投影，8 个跨平台预设） | 已实现 |
| 拼图 | 拼图工作室（拼接、前后对比、Bento、步骤流程、长图切片）+ 剪贴板选图器 | `ComposerRenderer`（SkiaSharp）+ `ComposerWindow` + Core `ComposerLayout`/`SmartSlicer` | 已实现 |
| 剪贴板 | 剪贴板与截图融合资料库、7 类分类、文件族细分、SHA-256 去重、斜杠智能搜索、准入守卫与配额淘汰、12 种文本变换、复制给 AI / Markdown、暂停 30 分钟/忽略下一次、密码管理器隐私保护、`Ctrl+1..9` 快拷 | `Rockshot.Core` 规则与 SQLite + `LinuxClipboardMonitor` + Avalonia `ClipboardPanel` | 已实现 |
| 剪贴板 | 连续粘贴栈（FIFO / LIFO） | Core `PasteQueue` + `PasteQueueService` 浮动胶囊 | 已实现 |
| 快访/钉图 | 角落快速访问浮卡栈、超级钉图（缩放/透明度/边框美化/划词 OCR/≥300% 像素网格/`T` 翻译/**`A` 原地标注**/`Ctrl+E` 完整编辑器/`E` 暂存）、右侧统一堆叠暂存架 | `QuickAccessManager` + `PinWindow` + `PinAnnotateToolbarWindow`（复用 `AnnotateDocument` + `AnnotateRenderer` + `AnnotateTextHandles` + 行内 `TextBox`，非破坏性叠于干净原图） + `PinShelfWindow` + Core `PinRules` | 已实现 |
| 录屏 | MP4 / GIF 录屏、倒计时、麦克风电平试音、5 秒静音防翻车、一键重录/丢弃保护、系统音频+麦克风混音 | `LinuxScreenRecorder`（FFmpeg + PipeWire/PulseAudio + Core `GifEncoder`/`RecordingGuards`）+ `RecordingController` | 已实现 |
| 云分享 | S3 / Cloudflare R2（SigV4）、WebDAV、Imgbb、Custom HTTP | `CloudShareService`（纯 .NET HttpClient + HMAC-SHA256 SigV4） | 已实现 |
| 应用外壳 | 系统托盘、7 页卡片式设置、中英双语、开机启动（XDG autostart）、`rockshot://` URI（`.desktop` + `xdg-mime`）、Unix Socket 单实例 + CLI、新手引导、GitHub Releases 更新检查、`--selftest` | Avalonia `TrayIcon` + `SettingsWindow` + `WelcomeWindow` + `LinuxSystemIntegration` + `SingleInstance` + `SelfTest` | 已实现 |
| 打包与 CI | `.deb`、`AppImage`、本地 `install.sh`、GitHub Actions `ubuntu-latest` + `xvfb-run` 真机自检 | `packaging/` + `.github/workflows/ci.yml` + `release.yml` | 已实现 |
