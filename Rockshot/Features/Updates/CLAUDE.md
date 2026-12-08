# Features/Updates/
> L2 | 父级: /CLAUDE.md

版本更新说明窗口：解析 Sparkle appcast 与内置版本日志，承接自动升级后的非打扰提示、菜单栏入口与偏好设置关于页入口。

成员清单
ReleaseNotesCatalog.swift: 版本日志数据源，另存上游 Snapzy 仓库与 README 谱系锚点链接；合并 appcast.xml 在线条目与离线内置条目，按 lastSeenAppVersion 判定跨版本升级提示
ReleaseNotesWindowController.swift: 自定义 SwiftUI 独立窗口，只列版本更新说明，直连 UpdaterManager 检查更新。Snapzy 谱系说明不进应用，关于页「开源致谢与演进」与 rockshot://release-notes?tab=snapzy 都打开 GitHub README 对应章节；关于页页脚保留 BSD-3-Clause 上游署名

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
