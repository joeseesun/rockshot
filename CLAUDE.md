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
Rockshot/App/ - 启动、AppCoordinator、菜单栏、deep link 路由
Rockshot/Features/ - 界面模块（Annotate, Capture, ClipboardLibrary, History, Onboarding, Preferences, Recording, VideoEditor 等）
Rockshot/Services/ - 无界面服务（Capture, ClipboardLibrary, History, Shortcuts, Configuration, Migration 等）
Rockshot/Shared/ - 共享组件与 L10n 字符串入口
Rockshot/Resources/ - Info.plist、Localization/*.xcstrings 与 manifest.json
RockshotTests/ - XCTest，目录镜像 Rockshot/
RockshotCLI/ + Packages/RockshotCLIKit/ - 命令行工具 rockshot
scripts/ - 构建、运行、发布脚本
docs/ - 设计与研究文档；docs/spec/ 是与 Windows 版（joeseesun/rockshot-windows）共用的跨平台约定与功能对照表
</directory>

<config>
Rockshot.xcodeproj - 文件系统同步组，新文件自动入项目；*.md 须加入 membershipExceptions，否则会被拷进 app
Rockshot/Resources/Localization/manifest.json - xcstrings 分片清单，新增分片必须登记
scripts/build_and_run.sh - 已停用，转调 install_local.sh；不再启动 Debug 版
scripts/install_local.sh - 构建签名版，替换 /Applications/Rockshot.app 并重启，旧版备份到 .build/app-backups/
scripts/import-lucide-glyphs.py - 界面图标唯一导入入口，生成 Assets.xcassets/Glyphs/lucide.*；代码经 Shared/Styles/Glyph.swift 解析。Lucide 许可见 THIRD_PARTY_NOTICES.md
assets/brand/rockshot-icon-1024.png - 品牌图标源（海军蓝像素 R）；AppIcon.appiconset 由它缩放生成
Rockshot/Resources/Sounds/ - 截图快门音效 shutter-*.wav，由 Shared/Services/ScreenshotSound.swift 读取。文件须先处理成单声道 48 kHz、开头无静音、峰值 -6 dBFS；来源与许可见 THIRD_PARTY_NOTICES.md
Rockshot/Resources/Fonts/ - 标注文字工具的 6 款内置 OFL 字体，由 Features/Annotate/Models/AnnotateTextFont.swift 注册到本进程。许可见 FONT-LICENSES.txt 与 THIRD_PARTY_NOTICES.md
Rockshot/Resources/Assets.xcassets/MenubarIcon - 6×7 像素 R 模板图，字形高占画布 75.28%，与 MenuBarIconRenderer 常量一致
</config>

<fusion>
剪贴板历史与截图历史融合为同一个 feed：截图是一种 Clip。
macOS 15.4+ 读剪贴板需「始终允许」。ClipboardMonitor 只在已始终允许时读内容，否则只轮询 changeCount，不弹询问。
授权入口：引导第 4 步、剪贴板面板横幅、偏好设置 ▸ 剪贴板，均走 ClipboardAccess。
详见 Rockshot/Services/ClipboardLibrary/CLAUDE.md 与 Rockshot/Features/ClipboardLibrary/CLAUDE.md。
</fusion>

<annotate>
截图背景（丝绸流体渐变、自动配色、自动平衡、补边、边框）由同一个 CoreGraphics 渲染器画出。画布预览、导出、Mockup 与视频共用它。
详见 Rockshot/Features/Annotate/CLAUDE.md 与 docs/ANNOTATE.md。
</annotate>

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
测试: 用独立目录 -derivedDataPath .build/test-derived-data 再改 test，追加 CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=""
注意: 测试产物是 ad-hoc 签名，只放 .build/test-derived-data。
日常使用: 测试与日常同一个 app，即 /Applications/Rockshot.app（ai.qiaomu.rockshot）。验证改动用 scripts/install_local.sh，不启动 Debug 版。
禁止: 构建后启动 Debug 产物，或用 build_and_run.sh、Xcode Run、open 打开 "Rockshot Debug.app"。Debug 与正式版同时运行会抢全局快捷键。
测试宿主: xcodebuild test 仍会生成 Debug 宿主，但 XCTest 下 RockshotApp 不建界面、不注册快捷键；跑完删掉 .build/test-derived-data 里的 "Rockshot Debug.app"。
注意: 默认 actor 隔离是 MainActor，纯函数工具标 nonisolated。
注意: 少数上游测试断言英文字符串，中文系统下会失败。
</build>
