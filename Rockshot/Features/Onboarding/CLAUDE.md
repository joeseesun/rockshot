# Onboarding/
> L2 | 父级: /CLAUDE.md

首次启动引导：4 步玻璃风窗口（认识 Rockshot → 快速访问 → 快捷键 → 权限）。
当前步骤存在 UserDefaults `onboarding.activeStep`；调试时直接写这个键跳到某一步。
权限步与快捷键卡片是 Rockshot 自有设计，参照 Capwise：一次只讲一件事，文案一句话。

成员清单
RockshotOnboardingStep.swift: 4 步定义与每步挑战；权限步挑战 = 屏幕录制 + 辅助功能
RockshotOnboardingState.swift: 当前步骤、已完成挑战、左栏挑战点击与窗口内快捷键驱动（⇧⌘4/⇧⌘5/⌘S/⌘E/Space）。第 3 步冲突状态取自系统真实值（SystemScreenshotShortcutManager），演示窗勾选与“一键解决”真改系统设置并同步启用全局快捷键；不可用时打开系统设置
RockshotOnboardingView.swift / RockshotOnboardingWindowController.swift: 引导窗口与根视图；支持引导页内切换语言即时刷新全部文案（L10n.overrideLocaleIdentifier），拦截全局热键闭环演练；finish() 在首次完成且用户未显式关闭快捷键时开启全局快捷键，屏幕录制需要时重启 app
Components/RockshotOnboardingInstructionPanel.swift: 左栏叙述与可点击演练挑战清单；第 3 步嵌入快捷键卡片
Managers/OnboardingLocalizationController.swift: 引导流程语言切换控制器，联动 AppLanguageManager 与 L10n.overrideLocaleIdentifier 实现免重启即时语言切换
Components/RockshotOnboardingShortcutsCard.swift: 区域/全屏/录屏/剪贴板 4 个快捷键，复用 ShortcutRecorderView 与 ShortcutValidationService，与偏好设置同一条保存路径；保存后回调让第 3 步重新核对冲突
Components/RockshotOnboardingPermissionsView.swift: 第 4 步。左清单（含核心就绪徽章）+ 右单一舞台卡片（含纯 SwiftUI 矢量能力微缩插画与系统设置开关实时引导图，兼容外层 drawingGroup 120fps 合成），只渲染 RockshotPermissionCenter 的状态
Components/RockshotOnboardingCompletionCard.swift: 完成页。实时读取用户配置的区域截图、录屏、剪贴板与 OCR 快捷键，点击开始后执行图标飞入菜单栏动效
Components/RockshotPermissionDragGuide.swift: 系统设置停在屏幕录制/辅助功能页时，浮在其下方的拖拽授权浮窗，可把 Rockshot.app 拖进列表
Managers/RockshotPermissionCenter.swift: 权限状态机（引导第 4 步与偏好设置 ▸ 权限页共用）。五项权限（屏幕录制、剪贴板必需；辅助功能推荐；麦克风、通知可选），1.5s 轮询，授权落地 1.1s 后自动前进
Components/Onboarding*.swift: 上游旧版分步引导组件（语言、诊断、配置访问等），由 OnboardingFlowView 使用
DesignSystem/: 玻璃风令牌（RockshotSpace、RockshotGlassInk、RockshotOnboardingType）、键帽、动效
Mockups/: 引导内演示用的模拟截图与标注窗口

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
