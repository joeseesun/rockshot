/**
 * [INPUT]: depends on Foundation and L10n.overrideLocaleIdentifier
 * [OUTPUT]: provides localized copy under L10n.Translate for browser one-click OAuth/PKCE sign-in, account status rows, and live local server auto-discovery banners
 * [POS]: localization extension in Shared/Localization; keeps L10n+BobTranslation.swift under the 800-line file limit
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

nonisolated extension L10n.Translate {
  private static func oauthLocalized(zhHans: String, zhHant: String? = nil, en: String) -> String {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    if raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") || raw.hasPrefix("zh-mo") {
      return zhHant ?? zhHans
    }
    if raw.hasPrefix("zh") {
      return zhHans
    }
    return en
  }

  static func presetLocalLiveReadyBanner(_ count: Int) -> String {
    if count > 0 {
      return oauthLocalized(
        zhHans: "本机服务在线 · 免 API Key · 已自动加载 \(count) 个模型",
        zhHant: "本機服務在線 · 免 API Key · 已自動載入 \(count) 個模型",
        en: "Local server online · No API key · Auto-loaded \(count) models"
      )
    }
    return oauthLocalized(
      zhHans: "本机服务在线 · 免 API Key 直连",
      zhHant: "本機服務在線 · 免 API Key 直連",
      en: "Local server online · Direct connection without API key"
    )
  }

  static func aiLiveLocalDiscoveryBanner(name: String, modelCount: Int) -> String {
    if modelCount > 0 {
      return oauthLocalized(
        zhHans: "检测到本机 \(name) 在线（\(modelCount) 个模型）· 一键添加",
        zhHant: "偵測到本機 \(name) 在線（\(modelCount) 個模型）· 一鍵新增",
        en: "\(name) running on this Mac (\(modelCount) models) · Add in 1 click"
      )
    }
    return oauthLocalized(
      zhHans: "检测到本机 \(name) 在线 · 一键添加",
      zhHant: "偵測到本機 \(name) 在線 · 一鍵新增",
      en: "\(name) running on this Mac · Add in 1 click"
    )
  }

  static var oauthWebAuthorizeButton: String {
    oauthLocalized(zhHans: "一键网页授权", zhHant: "一鍵網頁授權", en: "Sign in with Browser")
  }

  static var oauthAccountSignInButton: String {
    oauthLocalized(zhHans: "浏览器一键登录", zhHant: "瀏覽器一鍵登錄", en: "Sign in with Browser")
  }

  static var oauthAccountReauthButton: String {
    oauthLocalized(zhHans: "重新登录", zhHant: "重新登錄", en: "Sign in Again")
  }

  static var oauthWaitingInBrowser: String {
    oauthLocalized(
      zhHans: "请在浏览器中完成授权…",
      zhHant: "請在瀏覽器中完成授權…",
      en: "Complete authorization in your browser…"
    )
  }

  static var oauthCancelAuthorizeButton: String {
    oauthLocalized(zhHans: "取消", zhHant: "取消", en: "Cancel")
  }

  static var oauthFieldAccountLabel: String {
    oauthLocalized(zhHans: "账号授权", zhHant: "帳號授權", en: "Account")
  }

  static func oauthSignedInAs(_ label: String) -> String {
    oauthLocalized(zhHans: "已登录：\(label)", zhHant: "已登錄：\(label)", en: "Signed in: \(label)")
  }

  static var oauthKeyAcquiredSuccess: String {
    oauthLocalized(
      zhHans: "网页授权成功，已自动填入 API Key 并拉取模型列表。",
      zhHant: "網頁授權成功，已自動填入 API Key 並拉取模型列表。",
      en: "Browser authorization succeeded. API key filled and fetching models."
    )
  }

  static func oauthAccountSignedInSuccess(_ label: String) -> String {
    oauthLocalized(
      zhHans: "账号登录成功（\(label)），正在拉取可用模型…",
      zhHant: "帳號登錄成功（\(label)），正在拉取可用模型…",
      en: "Signed in (\(label)). Fetching available models…"
    )
  }

  static func oauthErrorPortBusy(_ port: Int) -> String {
    oauthLocalized(
      zhHans: "本机回调端口 \(port) 已被占用，请关闭其他正在登录的终端或应用后重试。",
      zhHant: "本機回調連接埠 \(port) 已被佔用，請關閉其他正在登錄的終端或應用後重試。",
      en: "Local callback port \(port) is busy. Close other pending sign-ins and try again."
    )
  }

  static var oauthErrorCancelled: String {
    oauthLocalized(zhHans: "已取消网页授权。", zhHant: "已取消網頁授權。", en: "Browser authorization cancelled.")
  }

  static var oauthErrorTimedOut: String {
    oauthLocalized(zhHans: "网页授权等待超时，请重试。", zhHant: "網頁授權等待逾時，請重試。", en: "Browser sign-in timed out. Please try again.")
  }

  static var oauthErrorStateMismatch: String {
    oauthLocalized(zhHans: "OAuth 安全校验（state/nonce）不匹配，请重新发起授权。", zhHant: "OAuth 安全校驗不匹配，請重新發起授權。", en: "OAuth state/nonce verification failed. Please try again.")
  }

  static var oauthErrorIncomplete: String {
    oauthLocalized(zhHans: "授权服务返回的数据不完整，请重试。", zhHant: "授權服務返回的數據不完整，請重試。", en: "Incomplete authorization response from provider.")
  }

  static var oauthErrorMissingPlanScope: String {
    oauthLocalized(
      zhHans: "当前 ChatGPT 账号未返回直连模型权限（需有效订阅或改用 Codex 账号登录）。",
      zhHant: "目前 ChatGPT 帳號未返回直連模型權限（需有效訂閱或改用 Codex 帳號登錄）。",
      en: "This ChatGPT account lacks direct token scope (try Codex Sign-In or an API key)."
    )
  }

  static func oauthErrorExpired(_ provider: String) -> String {
    oauthLocalized(
      zhHans: "\(provider) 登录态已过期，请点击「重新登录」刷新授权。",
      zhHant: "\(provider) 登錄態已過期，請點擊「重新登錄」刷新授權。",
      en: "\(provider) session expired. Please sign in again."
    )
  }

  static func oauthErrorNetwork(_ detail: String) -> String {
    oauthLocalized(
      zhHans: "授权网络请求失败：\(detail)",
      zhHant: "授權網路請求失敗：\(detail)",
      en: "Authorization network error: \(detail)"
    )
  }

  static func oauthErrorHTTP(status: Int, reason: String) -> String {
    let suffix = reason.isEmpty ? "" : " · \(reason)"
    return oauthLocalized(
      zhHans: "授权兑换失败（HTTP \(status)）\(suffix)",
      zhHant: "授權兌換失敗（HTTP \(status)）\(suffix)",
      en: "Token exchange failed (HTTP \(status))\(suffix)"
    )
  }
}
