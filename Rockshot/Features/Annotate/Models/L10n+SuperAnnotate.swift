//
//  L10n+SuperAnnotate.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Shared/Localization/L10n.swift 的 L10n.string；键前缀 "annotate." 映射至 Annotate.xcstrings。
 * [OUTPUT]: 提供 L10n.SuperAnnotate 命名空间（焦点放大卡片、磨砂骨架屏脱敏、一键聊天头像昵称打码、马赛克更多样式、原位改字、窗口顶栏边框本地化文案）。
 * [POS]: Annotate 模块专属增强文案入口，避免修改共享 L10n.swift。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation

nonisolated extension L10n {
  enum SuperAnnotate {
    static let arrowOutline = L10n.string(
      "annotate.arrow-outline",
      defaultValue: "Outline",
      comment: "Inspector toggle label for auto-contrast arrow outline"
    )
    static let arrowOutlineHelp = L10n.string(
      "annotate.arrow-outline-help",
      defaultValue: "Auto-contrast outline so arrows stand out on any background",
      comment: "Tooltip explaining the auto-contrast arrow outline toggle"
    )

    static let calloutCard = L10n.string(
      "annotate.super.magnifier.callout-card",
      defaultValue: "Callout Card",
      comment: "Editorial rounded-rect callout card style for magnifier"
    )
    static let circleLoupe = L10n.string(
      "annotate.super.magnifier.circle-loupe",
      defaultValue: "Circle Loupe",
      comment: "Classic circular loupe style for magnifier"
    )
    static let ambientDim = L10n.string(
      "annotate.super.magnifier.ambient-dim",
      defaultValue: "Dim Outside Card",
      comment: "Subtle ambient canvas dim outside callout card"
    )

    static let skeletonRedact = L10n.string(
      "annotate.super.blur.skeleton",
      defaultValue: "Skeleton Bar",
      comment: "Frosted UI skeleton pill redaction style"
    )
    static let secureRedact = L10n.string(
      "annotate.super.blur.secure-redact",
      defaultValue: "Solid Redact",
      comment: "Irreversible solid rounded pill redaction style"
    )
    static let privacyShield = L10n.string(
      "annotate.super.privacy-shield",
      defaultValue: "1-Click Privacy Shield",
      comment: "One-click sensitive data auto-redaction action"
    )
    static let privacyShieldSkeleton = L10n.string(
      "annotate.super.privacy-shield-skeleton",
      defaultValue: "Privacy Shield (Skeleton)",
      comment: "One-click sensitive data redaction using frosted skeleton bars"
    )
    static let chatRedact = L10n.string(
      "annotate.super.chat-redact",
      defaultValue: "Redact Chat Avatars & Names",
      comment: "One-click IM chat avatar and sender nickname redaction action"
    )
    static let chatRedactScanning = L10n.string(
      "annotate.super.chat-redact-scanning",
      defaultValue: "Scanning chat avatars & nicknames…",
      comment: "Progress toast while detecting chat avatars and sender nicknames"
    )
    static let chatRedactNoMatches = L10n.string(
      "annotate.super.chat-redact-no-matches",
      defaultValue: "No chat avatars or nicknames detected",
      comment: "Warning toast when no chat avatars or nicknames are found"
    )
    static let moreBlurStyles = L10n.string(
      "annotate.super.blur.more-styles",
      defaultValue: "More Styles",
      comment: "Overflow menu button for secondary artistic and tape blur styles"
    )

    static let editImageText = L10n.string(
      "annotate.super.in-place-text",
      defaultValue: "Edit Image Text",
      comment: "In-place magic text surgery action"
    )
    static let editImageTextHint = L10n.string(
      "annotate.super.in-place-text-hint",
      defaultValue: "Click or drag over image text to edit in place",
      comment: "Banner/toast hint when selecting text region for in-place surgery"
    )
    static let editImageTextScanning = L10n.string(
      "annotate.super.in-place-text-scanning",
      defaultValue: "Reading text for in-place edit…",
      comment: "Progress toast during Vision OCR for in-place text surgery"
    )
    static let editImageTextNoText = L10n.string(
      "annotate.super.in-place-text-no-text",
      defaultValue: "No editable text found in this area",
      comment: "Warning toast when OCR finds no text in selected region"
    )
    static let editImageTextReady = L10n.string(
      "annotate.super.in-place-text-ready",
      defaultValue: "Ready to edit image text in place",
      comment: "Success toast when in-place editable text is placed"
    )

    static let frameMacOSLight = L10n.string(
      "annotate.super.frame.macos-light",
      defaultValue: "macOS Light",
      comment: "Clean macOS light window chrome frame style"
    )
    static let frameMacOSDark = L10n.string(
      "annotate.super.frame.macos-dark",
      defaultValue: "macOS Dark",
      comment: "Clean macOS dark window chrome frame style"
    )
    static let frameArcMinimal = L10n.string(
      "annotate.super.frame.arc-minimal",
      defaultValue: "Arc Minimal",
      comment: "Clean Arc minimal window chrome frame style"
    )

    // MARK: - Smart Redaction Policy

    static var redactionSectionTitle: String {
      L10n.string("annotate.redaction.section-title", defaultValue: "Smart Privacy Redaction", comment: "Settings section title for configurable auto-redaction rules")
    }
    static var redactionCategoriesTitle: String {
      L10n.string("annotate.redaction.categories-title", defaultValue: "Auto-Detect Rules", comment: "Setting row title for sensitive data categories")
    }
    static var redactionCategoriesDescription: String {
      L10n.string("annotate.redaction.categories-description", defaultValue: "Choose which sensitive items 1-Click Privacy Shield redacts by default.", comment: "Setting row description for sensitive data categories")
    }
    static var redactionRuleCredentials: String {
      L10n.string("annotate.redaction.rule.credentials", defaultValue: "API Keys & Tokens", comment: "Redaction rule category: credentials and tokens")
    }
    static var redactionRulePhone: String {
      L10n.string("annotate.redaction.rule.phone", defaultValue: "Phone Numbers", comment: "Redaction rule category: phone numbers")
    }
    static var redactionRuleEmail: String {
      L10n.string("annotate.redaction.rule.email", defaultValue: "Email Addresses", comment: "Redaction rule category: email addresses")
    }
    static var redactionRuleCardAndID: String {
      L10n.string("annotate.redaction.rule.card-id", defaultValue: "Cards & IDs", comment: "Redaction rule category: bank cards and national IDs")
    }
    static var redactionRulePersonName: String {
      L10n.string("annotate.redaction.rule.person-name", defaultValue: "Person Names", comment: "Redaction rule category: general personal names")
    }
    static var redactionRulePersonNameDescription: String {
      L10n.string("annotate.redaction.rule.person-name-desc", defaultValue: "Detects Chinese and English names locally. May occasionally match brand or proper nouns.", comment: "Description explaining person name detection trade-offs")
    }
    static var redactionRuleURLAndIP: String {
      L10n.string("annotate.redaction.rule.url-ip", defaultValue: "URLs & IP Addresses", comment: "Redaction rule category: URLs and IPv4 addresses")
    }
    static var redactionRuleURLAndIPDescription: String {
      L10n.string("annotate.redaction.rule.url-ip-desc", defaultValue: "Off by default so docs and reference links stay readable.", comment: "Description explaining URL and IP detection default")
    }
    static var redactionRuleCustomTerm: String {
      L10n.string("annotate.redaction.rule.custom-term", defaultValue: "Custom Terms", comment: "Redaction rule category: user custom sensitive terms")
    }
    static var redactionShortCredentials: String {
      L10n.string("annotate.redaction.short.credentials", defaultValue: "Keys", comment: "Short summary label for credentials")
    }
    static var redactionShortPhone: String {
      L10n.string("annotate.redaction.short.phone", defaultValue: "Phones", comment: "Short summary label for phone numbers")
    }
    static var redactionShortEmail: String {
      L10n.string("annotate.redaction.short.email", defaultValue: "Emails", comment: "Short summary label for email addresses")
    }
    static var redactionShortCardAndID: String {
      L10n.string("annotate.redaction.short.card-id", defaultValue: "Cards/IDs", comment: "Short summary label for cards and IDs")
    }
    static var redactionShortPersonName: String {
      L10n.string("annotate.redaction.short.person-name", defaultValue: "Names", comment: "Short summary label for person names")
    }
    static var redactionShortURLAndIP: String {
      L10n.string("annotate.redaction.short.url-ip", defaultValue: "URLs/IPs", comment: "Short summary label for URLs and IPs")
    }
    static var redactionShortCustomTerm: String {
      L10n.string("annotate.redaction.short.custom-term", defaultValue: "Custom", comment: "Short summary label for custom terms")
    }
    static var redactionDefaultStyleTitle: String {
      L10n.string("annotate.redaction.default-style-title", defaultValue: "Default Mask Style", comment: "Setting row title for default auto-redaction mask style")
    }
    static var redactionDefaultStyleDescription: String {
      L10n.string("annotate.redaction.default-style-description", defaultValue: "Visual style applied by 1-Click Privacy Shield.", comment: "Setting row description for default auto-redaction mask style")
    }
    static var redactionCustomTermsTitle: String {
      L10n.string("annotate.redaction.custom-terms-title", defaultValue: "Custom Sensitive Terms", comment: "Disclosure title for custom sensitive terms list")
    }
    static var redactionCustomTermsPlaceholder: String {
      L10n.string("annotate.redaction.custom-terms-placeholder", defaultValue: "One term per line (e.g. company name, project codename, internal domain)", comment: "Placeholder hint for custom sensitive terms editor")
    }
    static var redactionMenuTitle: String {
      L10n.string("annotate.redaction.menu-title", defaultValue: "Privacy Shield Options", comment: "Tooltip for auto-redaction options dropdown")
    }
    static var redactionScanWithNames: String {
      L10n.string("annotate.redaction.scan-with-names", defaultValue: "Scan Including Person Names", comment: "One-off scan action that also detects personal names")
    }
    static var redactionScanWithURLs: String {
      L10n.string("annotate.redaction.scan-with-urls", defaultValue: "Scan Including URLs & IPs", comment: "One-off scan action that also detects URLs and IPs")
    }
    static var redactionManageDefaults: String {
      L10n.string("annotate.redaction.manage-defaults", defaultValue: "Configure Default Rules…", comment: "Menu button to open Smart Privacy Redaction preferences")
    }
    static func redactionCompleteBreakdown(_ count: Int, _ breakdown: String) -> String {
      L10n.format(
        "annotate.redaction.complete-breakdown",
        defaultValue: "Redacted %d items (%@)",
        comment: "Toast reporting redacted count with category breakdown",
        count,
        breakdown
      )
    }
  }
}
