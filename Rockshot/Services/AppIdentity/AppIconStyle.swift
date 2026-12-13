//
//  AppIconStyle.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation，无 UI 或系统框架依赖
 * [OUTPUT]: 对外提供 AppIconStyle、AppIconSuperpower、AppIconProgressSnapshot、AppIconUnlockRules、
 *           AppIconUnlockProgress 与纯函数评测器 AppIconUnlockEvaluator
 * [POS]: Services/AppIdentity 的纯领域模型层，定义 5 套应用图标、三阶解锁规则与怀旧彩蛋契约，供 AppIconManager、
 *        设置页图标选择器和单测共用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation

/// Rockshot 可切换应用图标目录。
/// `rawValue` 持久化于 UserDefaults，禁止随意改名。
nonisolated enum AppIconStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
  /// 默认主 Logo：黑底白色摇滚手势 🤘（Rockshot.icon）
  case rockDark
  /// 阶梯一 · 破冰探索：纯蓝极简取景框（Rockshot4.icon）
  case minimalBlue
  /// 阶梯二 · 传播推荐官：电光蓝工程蓝图 R（Rockshot2.icon）
  case blueprintR
  /// 阶梯三 · 重度玩家勋章：暗底冰蓝网点卷角贴纸（Rockshot3.icon）
  case peelSticker
  /// 隐藏彩蛋 · 怀旧限定：经典海军蓝像素 R
  case classicPixelR

  var id: String { rawValue }

  /// Assets.xcassets/AppIcons 下的高清预览与 Dock 图标名。
  var assetName: String {
    switch self {
    case .rockDark: return "AppIconRockDark"
    case .minimalBlue: return "AppIconMinimalBlue"
    case .blueprintR: return "AppIconBlueprintR"
    case .peelSticker: return "AppIconPeelSticker"
    case .classicPixelR: return "AppIconClassicPixelR"
    }
  }

  /// 配套菜单栏模板图名（Assets.xcassets）。
  var pairedMenuBarAssetName: String {
    switch self {
    case .rockDark: return "MenubarIcon"
    case .minimalBlue: return "MenubarIconMinimalBlue"
    case .blueprintR: return "MenubarIconBlueprintR"
    case .peelSticker: return "MenubarIconPeelSticker"
    case .classicPixelR: return "MenubarIconClassicPixelR"
    }
  }

  var isDefault: Bool { self == .rockDark }

  /// 未解锁前在列表中保持隐藏（彩蛋款）。
  var isSecretUntilUnlocked: Bool { self == .classicPixelR }

  var displayName: String {
    switch self {
    case .rockDark: return "暗夜摇滚"
    case .minimalBlue: return "极简取景"
    case .blueprintR: return "工程蓝图"
    case .peelSticker: return "冰蓝贴纸"
    case .classicPixelR: return "经典像素 R"
    }
  }

  var subtitle: String {
    switch self {
    case .rockDark: return "默认主图标"
    case .minimalBlue: return "全能首秀解锁"
    case .blueprintR: return "推荐官 / 实力双轨"
    case .peelSticker: return "重度玩家勋章"
    case .classicPixelR: return "怀旧隐藏彩蛋"
    }
  }

  var tierTag: String {
    switch self {
    case .rockDark: return "默认"
    case .minimalBlue: return "探索"
    case .blueprintR: return "分享"
    case .peelSticker: return "里程碑"
    case .classicPixelR: return "彩蛋"
    }
  }

  var unlockRuleDescription: String {
    switch self {
    case .rockDark:
      return "出厂即拥有，Rockshot 全新暗夜摇滚主图标。"
    case .minimalBlue:
      return "体验 4 项核心招式中的任意 \(AppIconUnlockRules.requiredSuperpowerCount) 项即可解锁。"
    case .blueprintR:
      return "生成并分享你的 Rockshot 战绩卡秒解锁；或累计活跃 \(AppIconUnlockRules.ambassadorActiveDays) 天 / 截图与剪贴复用满 \(AppIconUnlockRules.ambassadorCombinedActions) 次自动解锁。"
    case .peelSticker:
      return "累计截图、钉图或录屏达 \(AppIconUnlockRules.powerUserCaptures) 次，或剪贴板累计复用达 \(AppIconUnlockRules.powerUserClipReuses) 次即可解锁。"
    case .classicPixelR:
      return "在「关于」页连续点击黑色摇滚 Logo 8 次唤醒的怀旧经典款。"
    }
  }
}

/// 阶梯一「全能首秀」追踪的 4 项核心能力。
nonisolated enum AppIconSuperpower: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
  case annotate
  case pinOrShelf
  case ocrOrTranslate
  case recordOrClipboardSearch

  var id: String { rawValue }

  var title: String {
    switch self {
    case .annotate: return "截图美化与标注"
    case .pinOrShelf: return "超级钉图 / 临时中转架"
    case .ocrOrTranslate: return "OCR 取字 / 截图翻译"
    case .recordOrClipboardSearch: return "录屏 / 剪贴板检索"
    }
  }
}

/// 单一事实源：全部解锁门槛常量。
nonisolated enum AppIconUnlockRules {
  static let requiredSuperpowerCount = 3
  static let ambassadorActiveDays = 7
  static let ambassadorCombinedActions = 200
  static let powerUserCaptures = 500
  static let powerUserClipReuses = 1000
  static let easterEggTapCount = 8
}

/// 持久化于本机的成就进度快照（只增不减，清空历史不会收回已解锁图标）。
nonisolated struct AppIconProgressSnapshot: Codable, Equatable, Sendable {
  var totalCaptures: Int = 0
  var totalClipReuses: Int = 0
  var activeDayKeys: Set<String> = []
  var triedSuperpowers: Set<AppIconSuperpower> = []
  var hasSharedStatsCard: Bool = false
  var easterEggUnlocked: Bool = false
  var unlockedIcons: Set<AppIconStyle> = [.rockDark]
  var didBackfillHistory: Bool = false

  mutating func recordActiveDay(_ date: Date, calendar: Calendar = .current) {
    activeDayKeys.insert(Self.dayKey(for: date, calendar: calendar))
  }

  static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
    let comps = calendar.dateComponents([.year, .month, .day], from: date)
    let y = comps.year ?? 1970
    let m = comps.month ?? 1
    let d = comps.day ?? 1
    return String(format: "%04d-%02d-%02d", y, m, d)
  }
}

/// 单个图标面向界面的实时进度视图模型。
nonisolated struct AppIconUnlockProgress: Equatable, Sendable {
  struct ChecklistItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let completed: Bool
  }

  let style: AppIconStyle
  let isUnlocked: Bool
  /// 0.0...1.0，用于进度条展示。
  let fraction: Double
  /// 简短状态文案（如 `已体验 2 / 3 项`、`已解锁`）。
  let summary: String
  /// 可选子任务清单（阶梯一展示 4 项招式勾选态）。
  let checklist: [ChecklistItem]
  /// 是否提供「生成战绩卡」快车道按钮。
  let supportsStatsCardFastTrack: Bool
}

/// 纯函数解锁规则评测器：给定快照，产出完整解锁集合与每款图标的进度。
nonisolated enum AppIconUnlockEvaluator {
  static func evaluatedUnlockedSet(for snapshot: AppIconProgressSnapshot) -> Set<AppIconStyle> {
    var result = snapshot.unlockedIcons
    result.insert(.rockDark)

    if snapshot.triedSuperpowers.count >= AppIconUnlockRules.requiredSuperpowerCount {
      result.insert(.minimalBlue)
    }

    let combinedActions = snapshot.totalCaptures + snapshot.totalClipReuses
    if snapshot.hasSharedStatsCard
      || snapshot.activeDayKeys.count >= AppIconUnlockRules.ambassadorActiveDays
      || combinedActions >= AppIconUnlockRules.ambassadorCombinedActions {
      result.insert(.blueprintR)
    }

    if snapshot.totalCaptures >= AppIconUnlockRules.powerUserCaptures
      || snapshot.totalClipReuses >= AppIconUnlockRules.powerUserClipReuses {
      result.insert(.peelSticker)
    }

    if snapshot.easterEggUnlocked {
      result.insert(.classicPixelR)
    }

    return result
  }

  static func progress(for style: AppIconStyle, snapshot: AppIconProgressSnapshot) -> AppIconUnlockProgress {
    let unlocked = evaluatedUnlockedSet(for: snapshot).contains(style)

    switch style {
    case .rockDark:
      return AppIconUnlockProgress(
        style: style,
        isUnlocked: true,
        fraction: 1.0,
        summary: "默认已解锁",
        checklist: [],
        supportsStatsCardFastTrack: false
      )

    case .minimalBlue:
      let done = min(snapshot.triedSuperpowers.count, AppIconUnlockRules.requiredSuperpowerCount)
      let target = AppIconUnlockRules.requiredSuperpowerCount
      let items = AppIconSuperpower.allCases.map { power in
        AppIconUnlockProgress.ChecklistItem(
          id: power.rawValue,
          title: power.title,
          completed: snapshot.triedSuperpowers.contains(power)
        )
      }
      return AppIconUnlockProgress(
        style: style,
        isUnlocked: unlocked,
        fraction: unlocked ? 1.0 : Double(done) / Double(target),
        summary: unlocked ? "已完成全能首秀" : "已体验 \(done) / \(target) 项核心招式",
        checklist: items,
        supportsStatsCardFastTrack: false
      )

    case .blueprintR:
      let days = snapshot.activeDayKeys.count
      let combined = snapshot.totalCaptures + snapshot.totalClipReuses
      let dayRatio = min(1.0, Double(days) / Double(AppIconUnlockRules.ambassadorActiveDays))
      let actionRatio = min(1.0, Double(combined) / Double(AppIconUnlockRules.ambassadorCombinedActions))
      let bestFraction = unlocked ? 1.0 : max(dayRatio, actionRatio)
      let summary: String
      if unlocked {
        summary = snapshot.hasSharedStatsCard ? "已通过战绩卡分享解锁" : "已通过活跃实力解锁"
      } else {
        summary = "分享战绩卡秒解锁 · 或活跃 \(days)/\(AppIconUnlockRules.ambassadorActiveDays) 天 · 累计 \(combined)/\(AppIconUnlockRules.ambassadorCombinedActions) 次"
      }
      return AppIconUnlockProgress(
        style: style,
        isUnlocked: unlocked,
        fraction: bestFraction,
        summary: summary,
        checklist: [],
        supportsStatsCardFastTrack: true
      )

    case .peelSticker:
      let captures = snapshot.totalCaptures
      let reuses = snapshot.totalClipReuses
      let capRatio = min(1.0, Double(captures) / Double(AppIconUnlockRules.powerUserCaptures))
      let reuseRatio = min(1.0, Double(reuses) / Double(AppIconUnlockRules.powerUserClipReuses))
      let bestFraction = unlocked ? 1.0 : max(capRatio, reuseRatio)
      let summary = unlocked
        ? "已达成重度玩家里程碑"
        : "截图录屏 \(captures)/\(AppIconUnlockRules.powerUserCaptures) 次 · 或剪贴复用 \(reuses)/\(AppIconUnlockRules.powerUserClipReuses) 次"
      return AppIconUnlockProgress(
        style: style,
        isUnlocked: unlocked,
        fraction: bestFraction,
        summary: summary,
        checklist: [],
        supportsStatsCardFastTrack: false
      )

    case .classicPixelR:
      return AppIconUnlockProgress(
        style: style,
        isUnlocked: unlocked,
        fraction: unlocked ? 1.0 : 0.0,
        summary: unlocked ? "🤘 Rock Never Dies" : "隐藏彩蛋尚未唤醒",
        checklist: [],
        supportsStatsCardFastTrack: false
      )
    }
  }
}
