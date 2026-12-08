//
//  AIProviderPresetCatalog.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, CustomOCRModel, EndpointProtocolKind, AIProviderOAuthFlow, AIProviderOAuthService, OpenAIResponsesOAuthAdapter, OpenAICompatibleChatClient, OCRKeychainStoring, PreferencesKeys, AgentProviderSelection, TranslationEngineSelection, TranslationEngineResolver, CloudASRConfigurationStore, L10n, and URLSessionProtocol
 * [OUTPUT]: provides AIProviderPresetGroup, AIProviderPreset, LocalServerProbeStatus, and AIProviderPresetCatalog (complete SubCast/Capwise preset directory with OAuth flows, live-first popular preset ordering, protocol/OAuth-aware model discovery, 1.2s local server probe, and 1-click multi-surface wiring)
 * [POS]: unified provider catalog inside Features/Agent; powers Settings › AI, Settings › Translate, and Custom OCR Endpoint sheets across account sign-ins, relay gateways, official providers, local servers, and custom protocols
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

nonisolated enum AIProviderPresetGroup: String, CaseIterable, Identifiable, Sendable {
  case account
  case relay
  case provider
  case local
  case custom

  var id: String { rawValue }

  static let sidebarOrder: [AIProviderPresetGroup] = [.account, .relay, .local, .provider, .custom]

  var localizedTitle: String {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    let isHant = raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") || raw.hasPrefix("zh-mo")
    let isZh = raw.hasPrefix("zh")
    switch self {
    case .account:
      if isHant { return "帳號登錄 · 免填 API Key" }
      return isZh ? "账号登录 · 免填 API Key" : "Account Sign-In · No API Key"
    case .relay:
      if isHant { return "中轉平台 · 一個 Key 用多家模型" }
      return isZh ? "中转平台 · 一个 Key 用多家模型" : "Relay Gateways · One Key, Many Models"
    case .provider:
      if isHant { return "模型廠商與套餐 · 國內外官方接口" }
      return isZh ? "模型厂商与套餐 · 国内外官方接口" : "Official Providers & Plans"
    case .local:
      if isHant { return "本機運行 · 免 API Key" }
      return isZh ? "本机运行 · 免 API Key" : "Local Servers · No API Key"
    case .custom:
      if isHant { return "自定義兼容接口" }
      return isZh ? "自定义兼容接口" : "Custom Compatible"
    }
  }
}

nonisolated struct AIProviderPreset: Identifiable, Equatable, Sendable {
  let id: String
  let nameZh: String
  let nameEn: String
  let group: AIProviderPresetGroup
  let baseURL: String
  let protocolKind: EndpointProtocolKind
  let recommendedModels: [String]
  let visionModels: [String]
  let apiKeyURL: String?
  let requiresKey: Bool
  let oauthFlow: AIProviderOAuthFlow?
  let matchingCloudASRID: String?
  let noteZh: String
  let noteEn: String

  var name: String {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    return raw.hasPrefix("zh") ? nameZh : nameEn
  }

  var note: String {
    let raw = (L10n.overrideLocaleIdentifier ?? Locale.preferredLanguages.first ?? "en").lowercased()
    return raw.hasPrefix("zh") ? noteZh : noteEn
  }

  var defaultModel: String { recommendedModels.first ?? "" }

  init(
    id: String,
    nameZh: String,
    nameEn: String? = nil,
    group: AIProviderPresetGroup,
    baseURL: String,
    protocolKind: EndpointProtocolKind = .openAICompatible,
    recommendedModels: [String],
    visionModels: [String] = [],
    apiKeyURL: String? = nil,
    requiresKey: Bool = true,
    oauthFlow: AIProviderOAuthFlow? = nil,
    matchingCloudASRID: String? = nil,
    noteZh: String,
    noteEn: String
  ) {
    self.id = id
    self.nameZh = nameZh
    self.nameEn = nameEn ?? nameZh
    self.group = group
    self.baseURL = baseURL
    self.protocolKind = protocolKind
    self.recommendedModels = recommendedModels
    self.visionModels = visionModels
    self.apiKeyURL = apiKeyURL
    self.requiresKey = requiresKey
    self.oauthFlow = oauthFlow
    self.matchingCloudASRID = matchingCloudASRID
    self.noteZh = noteZh
    self.noteEn = noteEn
  }
}

nonisolated struct LocalServerProbeStatus: Equatable, Sendable {
  let presetID: String
  let isRunning: Bool
  let models: [String]

  var modelCount: Int { models.count }
}

enum AIProviderPresetCatalog {
  nonisolated static let localPriorityOrder: [String] = [
    "magpie",
    "ollama",
    "lmstudio",
    "mlx-local",
    "vllm-local",
  ]

  nonisolated static let popularPresetIDs: [String] = [
    "tokendance",
    "openrouter",
    "deepseek",
    "siliconflow",
    "codex-oauth",
    "chatgpt-oauth",
    "openai",
    "anthropic",
  ]

  nonisolated static func preset(id: String?) -> AIProviderPreset? {
    guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
      return nil
    }
    return presets.first { $0.id == id }
  }

  nonisolated static func liveLocalPresets(
    in localStatuses: [String: LocalServerProbeStatus]
  ) -> [(preset: AIProviderPreset, status: LocalServerProbeStatus)] {
    var seen = Set<String>()
    var live: [(preset: AIProviderPreset, status: LocalServerProbeStatus)] = []

    for id in localPriorityOrder {
      if let item = preset(id: id),
         let status = localStatuses[id],
         status.isRunning,
         seen.insert(id).inserted {
        live.append((item, status))
      }
    }
    for item in presets where item.group == .local {
      if let status = localStatuses[item.id],
         status.isRunning,
         seen.insert(item.id).inserted {
        live.append((item, status))
      }
    }
    return live
  }

  nonisolated static func preferredLiveLocalPreset(
    in localStatuses: [String: LocalServerProbeStatus]
  ) -> (preset: AIProviderPreset, status: LocalServerProbeStatus)? {
    liveLocalPresets(in: localStatuses).first
  }

  nonisolated static func unconfiguredLiveLocalPresets(
    in localStatuses: [String: LocalServerProbeStatus],
    existingModels: [CustomOCRModel]
  ) -> [(preset: AIProviderPreset, status: LocalServerProbeStatus)] {
    let configuredOrigins = Set(existingModels.compactMap { normalizedLoopbackOrigin($0.baseURL) })
    return liveLocalPresets(in: localStatuses).filter { entry in
      guard let origin = normalizedLoopbackOrigin(entry.preset.baseURL) else { return true }
      return !configuredOrigins.contains(origin)
    }
  }

  private nonisolated static func normalizedLoopbackOrigin(_ rawURL: String) -> String? {
    let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard let url = URL(string: trimmed), let rawHost = url.host else { return nil }
    let host = (rawHost == "localhost" || rawHost == "::1") ? "127.0.0.1" : rawHost
    let port = url.port ?? (url.scheme == "https" ? 443 : 80)
    return "\(host):\(port)"
  }

  nonisolated static func popularPresets(
    localStatuses: [String: LocalServerProbeStatus] = [:]
  ) -> [AIProviderPreset] {
    var seen = Set<String>()
    var result: [AIProviderPreset] = []

    for live in liveLocalPresets(in: localStatuses) {
      if seen.insert(live.preset.id).inserted {
        result.append(live.preset)
      }
    }

    for id in popularPresetIDs {
      if let item = preset(id: id), seen.insert(item.id).inserted {
        result.append(item)
      }
    }

    return result
  }

  nonisolated static let presets: [AIProviderPreset] = [
    AIProviderPreset(id: "codex-oauth", nameZh: "Codex (账号登录)", nameEn: "Codex (Account Sign-In)", group: .account,
                     baseURL: "https://chatgpt.com/backend-api/codex",
                     recommendedModels: ["gpt-5.3-codex", "codex-mini-latest", "gpt-5"],
                     visionModels: ["gpt-5.3-codex", "gpt-5"],
                     oauthFlow: .codexAccount,
                     noteZh: "使用 OpenAI / ChatGPT 账号浏览器一键登录，免填 API Key，自动续期并调用 Codex 与 GPT-5 模型。",
                     noteEn: "One-click browser sign-in with your OpenAI / ChatGPT account for Codex & GPT-5 models; tokens refresh automatically."),
    AIProviderPreset(id: "chatgpt-oauth", nameZh: "ChatGPT (账号登录)", nameEn: "ChatGPT (Account Sign-In)", group: .account,
                     baseURL: "https://api.openai.com/v1",
                     recommendedModels: ["gpt-5", "gpt-4.1", "gpt-4o-mini"],
                     visionModels: ["gpt-5", "gpt-4.1", "gpt-4o-mini"],
                     oauthFlow: .chatGPTAccount,
                     noteZh: "使用 ChatGPT 订阅账号浏览器一键授权直连 OpenAI 模型，免填 API Key。",
                     noteEn: "One-click browser sign-in with your ChatGPT account to access OpenAI models without an API key."),

    // Relay Gateways
    AIProviderPreset(id: "tokendance", nameZh: "词元跳动 (TokenDance)", nameEn: "TokenDance (词元跳动)", group: .relay,
                     baseURL: "https://tokendance.space/gateway/v1",
                     recommendedModels: ["deepseek-chat", "deepseek-v4-flash", "qwen3.8-flash", "kimi-k3"],
                     apiKeyURL: "https://tokendance.space/keys", oauthFlow: .tokenDance,
                     noteZh: "国内高速聚合网关，支持一键网页授权获取 Key，调用 DeepSeek、Qwen、Kimi 等主流模型。",
                     noteEn: "Unified low-latency gateway for DeepSeek, Qwen, and Kimi with 1-click browser key sign-in."),
    AIProviderPreset(id: "siliconflow", nameZh: "硅基流动 (SiliconFlow)", nameEn: "SiliconFlow (硅基流动)", group: .relay,
                     baseURL: "https://api.siliconflow.cn/v1",
                     recommendedModels: ["deepseek-ai/DeepSeek-V3", "Qwen/Qwen3-32B", "Qwen/Qwen2.5-VL-72B-Instruct"],
                     visionModels: ["Qwen/Qwen2.5-VL-72B-Instruct"],
                     apiKeyURL: "https://cloud.siliconflow.cn/account/ak", matchingCloudASRID: "siliconflow",
                     noteZh: "一个 Key 同时打通对话、截图翻译、视觉 OCR 与云端语音转写。",
                     noteEn: "One key covers Chat, Translation, Vision OCR, and Cloud Qwen3-ASR."),
    AIProviderPreset(id: "openrouter", nameZh: "OpenRouter", group: .relay,
                     baseURL: "https://openrouter.ai/api/v1",
                     recommendedModels: ["anthropic/claude-sonnet-4", "google/gemini-2.5-flash", "openai/gpt-4.1-mini"],
                     visionModels: ["anthropic/claude-sonnet-4", "google/gemini-2.5-flash", "openai/gpt-4.1-mini"],
                     apiKeyURL: "https://openrouter.ai/settings/keys", oauthFlow: .openRouter,
                     noteZh: "聚合全球 300+ Claude、Gemini、GPT 与开源模型，支持一键网页授权自动获取 Key。",
                     noteEn: "Unified router to 300+ Claude, Gemini, OpenAI, and open-weight models with 1-click browser sign-in."),
    AIProviderPreset(id: "opencode-go", nameZh: "OpenCode Go", group: .relay,
                     baseURL: "https://opencode.ai/zen/go/v1",
                     recommendedModels: ["deepseek-v4.1-flash", "glm-5.3-flash", "kimi-k3", "longcat-2.0", "mimo-v2.6-flash"],
                     apiKeyURL: "https://opencode.ai/auth",
                     noteZh: "OpenCode Zen/Go 聚合模型通道（自动附带 x-opencode-session 会话头）。",
                     noteEn: "OpenCode Zen/Go gateway with automatic x-opencode-session header handling."),

    // Official Providers & Plans
    AIProviderPreset(id: "deepseek", nameZh: "DeepSeek", group: .provider,
                     baseURL: "https://api.deepseek.com/v1",
                     recommendedModels: ["deepseek-chat", "deepseek-reasoner"],
                     apiKeyURL: "https://platform.deepseek.com/api_keys",
                     noteZh: "高性价比中英互译与深度推理官方接口。",
                     noteEn: "Fast, cost-effective official DeepSeek translation and reasoning API."),
    AIProviderPreset(id: "openai", nameZh: "OpenAI", group: .provider,
                     baseURL: "https://api.openai.com/v1",
                     recommendedModels: ["gpt-4.1-mini", "gpt-4o", "o4-mini"],
                     visionModels: ["gpt-4.1-mini", "gpt-4o"],
                     apiKeyURL: "https://platform.openai.com/api-keys", matchingCloudASRID: "openai",
                     noteZh: "OpenAI 官方 GPT-4.1 / GPT-4o 视觉、工具与音频转写接口。",
                     noteEn: "Official GPT-4.1/4o Vision, Tools, and Audio Transcription."),
    AIProviderPreset(id: "anthropic", nameZh: "Claude (Anthropic)", group: .provider,
                     baseURL: "https://api.anthropic.com/v1", protocolKind: .anthropicMessages,
                     recommendedModels: ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-5"],
                     visionModels: ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-5"],
                     apiKeyURL: "https://console.anthropic.com/settings/keys",
                     noteZh: "Anthropic 原生 Messages API（x-api-key + /v1/messages 多模态直连）。",
                     noteEn: "Native Anthropic Messages API (/v1/messages with x-api-key and vision support)."),
    AIProviderPreset(id: "google-gemini", nameZh: "Google Gemini", group: .provider,
                     baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
                     recommendedModels: ["gemini-2.5-flash", "gemini-2.5-pro"],
                     visionModels: ["gemini-2.5-flash", "gemini-2.5-pro"],
                     apiKeyURL: "https://aistudio.google.com/app/apikey",
                     noteZh: "Google AI Studio 官方多模态 OpenAI 兼容接口。",
                     noteEn: "Official Google AI Studio OpenAI-compatible multimodal endpoint."),
    AIProviderPreset(id: "moonshot", nameZh: "Kimi (月之暗面)", nameEn: "Kimi (Moonshot)", group: .provider,
                     baseURL: "https://api.moonshot.cn/v1",
                     recommendedModels: ["kimi-k2-0905-preview", "moonshot-v1-8k-vision-preview"],
                     visionModels: ["moonshot-v1-8k-vision-preview"],
                     apiKeyURL: "https://platform.moonshot.cn/console/api-keys",
                     noteZh: "月之暗面 Kimi K2 与视觉理解官方接口。",
                     noteEn: "Moonshot Kimi K2 and vision endpoints."),
    AIProviderPreset(id: "kimi-code", nameZh: "Kimi Code 套餐", nameEn: "Kimi Code Plan", group: .provider,
                     baseURL: "https://api.kimi.com/coding/v1",
                     recommendedModels: ["kimi-for-coding"],
                     apiKeyURL: "https://www.kimi.com/code/console",
                     noteZh: "Kimi Code 编程订阅套餐专属接口。",
                     noteEn: "Dedicated endpoint for Kimi Code subscription plan."),
    AIProviderPreset(id: "zhipu", nameZh: "智谱 GLM", nameEn: "Zhipu GLM", group: .provider,
                     baseURL: "https://open.bigmodel.cn/api/paas/v4",
                     recommendedModels: ["glm-4.5-air", "glm-4v-plus", "glm-4-flash"],
                     visionModels: ["glm-4v-plus"],
                     apiKeyURL: "https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys", matchingCloudASRID: "glm",
                     noteZh: "智谱开放平台对话、GLM-4V 视觉与语音识别接口。",
                     noteEn: "Zhipu BigModel Chat, GLM-4V Vision, and ASR gateway."),
    AIProviderPreset(id: "glm-coding", nameZh: "智谱 GLM · Coding Plan", nameEn: "Zhipu GLM · Coding Plan", group: .provider,
                     baseURL: "https://open.bigmodel.cn/api/coding/paas/v4",
                     recommendedModels: ["glm-4.5", "glm-4.5-air"],
                     apiKeyURL: "https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys",
                     noteZh: "智谱 GLM Coding Plan 包月套餐专属通道。",
                     noteEn: "Zhipu GLM Coding Plan subscription endpoint."),
    AIProviderPreset(id: "zai", nameZh: "Z.ai", group: .provider,
                     baseURL: "https://api.z.ai/api/paas/v4",
                     recommendedModels: ["glm-4.5", "glm-4.5-air"],
                     apiKeyURL: "https://api.z.ai",
                     noteZh: "Z.ai 国际版 GLM 模型接口。",
                     noteEn: "Z.ai global GLM endpoint."),
    AIProviderPreset(id: "qwen-cn", nameZh: "通义千问 (阿里百炼)", nameEn: "Qwen (Alibaba Bailian CN)", group: .provider,
                     baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                     recommendedModels: ["qwen-plus", "qwen-vl-max", "qwen-turbo"],
                     visionModels: ["qwen-vl-max"],
                     apiKeyURL: "https://bailian.console.aliyun.com/?apiKey=1",
                     noteZh: "阿里云百炼国内站 Qwen Plus / Qwen-VL Max 官方接口。",
                     noteEn: "Alibaba Bailian (Mainland China) Qwen & Qwen-VL endpoint."),
    AIProviderPreset(id: "qwen-intl", nameZh: "通义千问 (国际版)", nameEn: "Qwen (DashScope International)", group: .provider,
                     baseURL: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
                     recommendedModels: ["qwen-plus", "qwen-turbo"],
                     apiKeyURL: "https://modelstudio.console.alibabacloud.com",
                     noteZh: "阿里云 Model Studio 国际站兼容接口。",
                     noteEn: "Alibaba Cloud Model Studio international endpoint."),
    AIProviderPreset(id: "bailian-plan", nameZh: "百炼 · Token Plan", nameEn: "Bailian · Token Plan", group: .provider,
                     baseURL: "https://token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
                     recommendedModels: ["qwen3-coder-plus", "qwen-plus"],
                     apiKeyURL: "https://bailian.console.aliyun.com",
                     noteZh: "阿里百炼 Token 套餐包专属接入点。",
                     noteEn: "Alibaba Bailian Token Plan dedicated endpoint."),
    AIProviderPreset(id: "doubao", nameZh: "豆包 (火山方舟)", nameEn: "Doubao (Volcengine Ark)", group: .provider,
                     baseURL: "https://ark.cn-beijing.volces.com/api/v3",
                     recommendedModels: ["doubao-seed-1-6-250615", "doubao-1-5-pro-32k-250115"],
                     visionModels: ["doubao-seed-1-6-250615"],
                     apiKeyURL: "https://console.volcengine.com/ark",
                     noteZh: "火山引擎方舟豆包多模态与高速翻译接口。",
                     noteEn: "Volcengine Ark Doubao multimodal and text models."),
    AIProviderPreset(id: "doubao-coding", nameZh: "火山方舟 · Coding Plan", nameEn: "Volcengine Ark · Coding Plan", group: .provider,
                     baseURL: "https://ark.cn-beijing.volces.com/api/coding/v3",
                     recommendedModels: ["doubao-seed-1-6-250615"],
                     apiKeyURL: "https://console.volcengine.com/ark",
                     noteZh: "火山方舟 Coding Plan 编程套餐专属接入点。",
                     noteEn: "Volcengine Ark Coding Plan subscription endpoint."),
    AIProviderPreset(id: "minimax-cn", nameZh: "MiniMax", group: .provider,
                     baseURL: "https://api.minimaxi.com/v1",
                     recommendedModels: ["MiniMax-M1", "MiniMax-Text-01"],
                     apiKeyURL: "https://platform.minimaxi.com/user-center/basic-information/interface-key",
                     noteZh: "MiniMax 长上下文推理与多语种翻译接口。",
                     noteEn: "Long-context MiniMax reasoning and translation models."),
    AIProviderPreset(id: "stepfun", nameZh: "阶跃星辰 (StepFun)", nameEn: "StepFun (阶跃星辰)", group: .provider,
                     baseURL: "https://api.stepfun.com/v1",
                     recommendedModels: ["step-2-mini", "step-1v-8k"],
                     visionModels: ["step-1v-8k"],
                     apiKeyURL: "https://platform.stepfun.com/interface-key", matchingCloudASRID: "stepfun",
                     noteZh: "支持 Step 对话、多模态视觉与语音识别。",
                     noteEn: "Supports Step Chat, Vision, and StepAudio ASR."),
    AIProviderPreset(id: "qianfan", nameZh: "百度千帆", nameEn: "Baidu Qianfan", group: .provider,
                     baseURL: "https://qianfan.baidubce.com/v2",
                     recommendedModels: ["ernie-4.5-turbo-128k", "deepseek-v3"],
                     apiKeyURL: "https://console.bce.baidu.com/qianfan",
                     noteZh: "百度智能云千帆 v2 OpenAI 兼容接口。",
                     noteEn: "Baidu Qianfan v2 OpenAI-compatible gateway."),
    AIProviderPreset(id: "hunyuan", nameZh: "腾讯混元", nameEn: "Tencent Hunyuan", group: .provider,
                     baseURL: "https://api.hunyuan.cloud.tencent.com/v1",
                     recommendedModels: ["hunyuan-turbos-latest", "hunyuan-lite"],
                     apiKeyURL: "https://console.cloud.tencent.com/hunyuan/api-key",
                     noteZh: "腾讯混元大模型 OpenAI 兼容接口。",
                     noteEn: "Tencent Hunyuan OpenAI-compatible API."),
    AIProviderPreset(id: "mimo", nameZh: "小米 MiMo", nameEn: "Xiaomi MiMo", group: .provider,
                     baseURL: "https://api.xiaomimimo.com/v1",
                     recommendedModels: ["mimo-7b-rl"],
                     apiKeyURL: "https://platform.xiaomimimo.com",
                     noteZh: "小米 MiMo 推理模型开放平台。",
                     noteEn: "Xiaomi MiMo reasoning model platform."),
    AIProviderPreset(id: "xai", nameZh: "xAI Grok", group: .provider,
                     baseURL: "https://api.x.ai/v1",
                     recommendedModels: ["grok-3-mini", "grok-2-vision-1212"],
                     visionModels: ["grok-2-vision-1212"],
                     apiKeyURL: "https://console.x.ai",
                     noteZh: "xAI Grok 推理与多模态视觉官方接口。",
                     noteEn: "xAI Grok reasoning and vision endpoints."),
    AIProviderPreset(id: "mistral", nameZh: "Mistral", group: .provider,
                     baseURL: "https://api.mistral.ai/v1",
                     recommendedModels: ["mistral-small-latest", "mistral-large-latest"],
                     apiKeyURL: "https://console.mistral.ai/api-keys",
                     noteZh: "Mistral 欧洲多语种高速模型官方接口。",
                     noteEn: "Official Mistral multilingual inference API."),
    AIProviderPreset(id: "groq", nameZh: "Groq", group: .provider,
                     baseURL: "https://api.groq.com/openai/v1",
                     recommendedModels: ["llama-3.3-70b-versatile", "meta-llama/llama-4-scout-17b-16e-instruct"],
                     visionModels: ["meta-llama/llama-4-scout-17b-16e-instruct"],
                     apiKeyURL: "https://console.groq.com/keys", matchingCloudASRID: "groq",
                     noteZh: "超低延迟 LPU 推理与 Whisper 高速转写。",
                     noteEn: "Ultra-fast LPU inference and Whisper speech recognition."),
    AIProviderPreset(id: "perplexity", nameZh: "Perplexity", group: .provider,
                     baseURL: "https://api.perplexity.ai",
                     recommendedModels: ["sonar", "sonar-pro"],
                     apiKeyURL: "https://www.perplexity.ai/settings/api",
                     noteZh: "Perplexity Sonar 联网检索与问答模型接口。",
                     noteEn: "Perplexity Sonar reasoning and search API."),
    AIProviderPreset(id: "nvidia", nameZh: "NVIDIA NIM", group: .provider,
                     baseURL: "https://integrate.api.nvidia.com/v1",
                     recommendedModels: ["deepseek-ai/deepseek-r1", "meta/llama-3.3-70b-instruct"],
                     apiKeyURL: "https://build.nvidia.com/settings/api-keys",
                     noteZh: "NVIDIA NIM 托管开源大模型云端接口。",
                     noteEn: "NVIDIA NIM hosted open-model inference catalog."),
    AIProviderPreset(id: "together", nameZh: "Together AI", group: .provider,
                     baseURL: "https://api.together.xyz/v1",
                     recommendedModels: ["Qwen/Qwen2.5-72B-Instruct-Turbo"],
                     apiKeyURL: "https://api.together.xyz/settings/api-keys",
                     noteZh: "Together AI 高吞吐开源模型推理平台。",
                     noteEn: "Together AI open-weight inference cloud."),
    AIProviderPreset(id: "fireworks", nameZh: "Fireworks AI", group: .provider,
                     baseURL: "https://api.fireworks.ai/inference/v1",
                     recommendedModels: ["accounts/fireworks/models/deepseek-v3"],
                     apiKeyURL: "https://fireworks.ai/account/api-keys",
                     noteZh: "Fireworks AI 低延迟开源大模型服务。",
                     noteEn: "Fireworks AI fast open-model inference endpoint."),
    AIProviderPreset(id: "cerebras", nameZh: "Cerebras", group: .provider,
                     baseURL: "https://api.cerebras.ai/v1",
                     recommendedModels: ["llama-3.3-70b"],
                     apiKeyURL: "https://cloud.cerebras.ai",
                     noteZh: "Cerebras 晶圆级芯片超高速生成接口。",
                     noteEn: "Cerebras wafer-scale ultra-fast LLM inference."),
    AIProviderPreset(id: "bilibili-free", nameZh: "B 站 Index-Translate 35B（免费）", nameEn: "Bilibili Index-Translate 35B (Free)",
                     group: .provider, baseURL: "https://index-translate.bilibili.com/v1",
                     recommendedModels: ["Index-Translate-35B-A3B"], requiresKey: false,
                     noteZh: "免 API Key 免费多语种字幕与文本翻译大模型。",
                     noteEn: "Zero-key free subtitle and text translation LLM."),

    // Local Servers
    AIProviderPreset(id: "magpie", nameZh: "Magpie · 本机网关", nameEn: "Magpie · Local Gateway", group: .local,
                     baseURL: "http://127.0.0.1:3425/v1",
                     recommendedModels: ["default"], visionModels: ["default"], requiresKey: false,
                     noteZh: "连接本机 127.0.0.1:3425 Magpie 模型网关（无 Key 自动补 Bearer magpie）。",
                     noteEn: "Local Magpie model gateway on 127.0.0.1:3425 (sends Bearer magpie automatically)."),
    AIProviderPreset(id: "ollama", nameZh: "Ollama · 本机", nameEn: "Ollama · Local", group: .local,
                     baseURL: "http://127.0.0.1:11434/v1",
                     recommendedModels: ["qwen3:8b", "gemma3:12b", "qwen2.5vl:7b"],
                     visionModels: ["gemma3:12b", "qwen2.5vl:7b"], requiresKey: false,
                     noteZh: "本机 127.0.0.1:11434 Ollama 服务，免 Key 自动拉取已下载模型。",
                     noteEn: "Local Ollama server at 127.0.0.1:11434 with automatic /api/tags discovery."),
    AIProviderPreset(id: "lmstudio", nameZh: "LM Studio · 本机", nameEn: "LM Studio · Local", group: .local,
                     baseURL: "http://127.0.0.1:1234/v1",
                     recommendedModels: ["local-model"], visionModels: ["local-model"], requiresKey: false,
                     noteZh: "连接 LM Studio 本机 OpenAI 兼容服务（端口 1234），自动探测已加载模型。",
                     noteEn: "Connects to LM Studio's local server on 127.0.0.1:1234."),
    AIProviderPreset(id: "mlx-local", nameZh: "MLX / llama.cpp · 本机", nameEn: "MLX / llama.cpp · Local", group: .local,
                     baseURL: "http://127.0.0.1:8080/v1",
                     recommendedModels: ["local-model"], visionModels: ["local-model"], requiresKey: false,
                     noteZh: "连接 Apple Silicon 本机 mlx_lm.server 或 llama-server（端口 8080）。",
                     noteEn: "Connects to local mlx_lm.server or llama-server on 127.0.0.1:8080."),
    AIProviderPreset(id: "vllm-local", nameZh: "vLLM · 本机", nameEn: "vLLM · Local", group: .local,
                     baseURL: "http://127.0.0.1:8000/v1",
                     recommendedModels: ["local-model"], visionModels: ["local-model"], requiresKey: false,
                     noteZh: "连接本机或局域网 vLLM / SGLang 推理服务（端口 8000）。",
                     noteEn: "Connects to local vLLM / SGLang server on 127.0.0.1:8000."),

    // Custom Compatible
    AIProviderPreset(id: "custom-openai", nameZh: "自定义 OpenAI 兼容接口", nameEn: "Custom OpenAI-Compatible", group: .custom,
                     baseURL: "https://api.example.com/v1", protocolKind: .openAICompatible,
                     recommendedModels: [], requiresKey: true,
                     noteZh: "任意支持 /v1/chat/completions 的自建网关、NewAPI 或企业私有部署。",
                     noteEn: "Any endpoint speaking the OpenAI /v1/chat/completions protocol."),
    AIProviderPreset(id: "custom-anthropic", nameZh: "自定义 Anthropic Messages 接口", nameEn: "Custom Anthropic Messages", group: .custom,
                     baseURL: "https://api.anthropic.com/v1", protocolKind: .anthropicMessages,
                     recommendedModels: ["claude-sonnet-4-5"], visionModels: ["claude-sonnet-4-5"], requiresKey: true,
                     noteZh: "任意兼容 Anthropic /v1/messages（x-api-key + anthropic-version）的网关。",
                     noteEn: "Any endpoint speaking the Anthropic /v1/messages protocol."),
  ]

  nonisolated static func discoverModels(
    baseURL: String,
    apiKey: String?,
    protocolKind: EndpointProtocolKind? = nil,
    modelID: UUID? = nil,
    keychainStore: OCRKeychainStoring? = nil,
    session: URLSessionProtocol = URLSession.shared,
    timeout: TimeInterval = 15,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    defaults: UserDefaults = .standard
  ) async throws -> [String] {
    let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedURL.isEmpty else { throw URLError(.badURL) }

    if let apiKey, AIProviderOAuthService.isEncodedCredentials(apiKey) {
      return try await OpenAIResponsesOAuthAdapter.discoverModels(
        storedCredentials: apiKey,
        baseURL: trimmedURL,
        modelID: modelID,
        keychainStore: keychainStore,
        session: session,
        timeout: timeout
      )
    }

    let effectiveProtocol = protocolKind ?? EndpointProtocolKind.inferred(fromBaseURL: trimmedURL)

    if isOllamaNativeTagsPath(trimmedURL),
       let tagsURL = ollamaTagsEndpointURL(forBaseURL: trimmedURL) {
      return try await fetchModelIDs(
        from: tagsURL, baseURL: trimmedURL, apiKey: apiKey, protocolKind: .openAICompatible,
        session: session, timeout: timeout, environment: environment, defaults: defaults
      )
    }

    guard let modelsURL = modelsEndpointURL(forBaseURL: trimmedURL, protocolKind: effectiveProtocol) else {
      throw URLError(.badURL)
    }

    do {
      let discovered = try await fetchModelIDs(
        from: modelsURL, baseURL: trimmedURL, apiKey: apiKey, protocolKind: effectiveProtocol,
        session: session, timeout: timeout, environment: environment, defaults: defaults
      )
      if !discovered.isEmpty { return discovered }
      if shouldAttemptOllamaTagsFallback(trimmedURL),
         let tagsURL = ollamaTagsEndpointURL(forBaseURL: trimmedURL) {
        return try await fetchModelIDs(
          from: tagsURL, baseURL: trimmedURL, apiKey: apiKey, protocolKind: .openAICompatible,
          session: session, timeout: timeout, environment: environment, defaults: defaults
        )
      }
      return discovered
    } catch {
      if shouldAttemptOllamaTagsFallback(trimmedURL),
         let tagsURL = ollamaTagsEndpointURL(forBaseURL: trimmedURL) {
        return try await fetchModelIDs(
          from: tagsURL, baseURL: trimmedURL, apiKey: apiKey, protocolKind: .openAICompatible,
          session: session, timeout: timeout, environment: environment, defaults: defaults
        )
      }
      throw error
    }
  }

  nonisolated private static func fetchModelIDs(
    from url: URL,
    baseURL: String,
    apiKey: String?,
    protocolKind: EndpointProtocolKind,
    session: URLSessionProtocol,
    timeout: TimeInterval,
    environment: [String: String],
    defaults: UserDefaults
  ) async throws -> [String] {
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = timeout
    OpenAICompatibleChatClient.applyAuthenticationAndVendorHeaders(
      to: &request, baseURL: baseURL, protocolKind: protocolKind,
      explicitKey: apiKey, environment: environment, defaults: defaults
    )

    let (data, response) = try await session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200 ... 299).contains(status),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
    }

    let items = (root["data"] as? [[String: Any]]) ?? (root["models"] as? [[String: Any]]) ?? []
    var seen = Set<String>()
    let ids = items.compactMap { item -> String? in
      let candidate = (item["id"] as? String) ?? (item["model"] as? String) ?? (item["name"] as? String)
      guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
      let cleaned = raw.hasPrefix("models/") ? String(raw.dropFirst("models/".count)) : raw
      return (!cleaned.isEmpty && seen.insert(cleaned).inserted) ? cleaned : nil
    }
    return ids.sorted()
  }

  nonisolated static func modelsEndpointURL(
    forBaseURL baseURL: String,
    protocolKind: EndpointProtocolKind? = nil
  ) -> URL? {
    var normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    while normalized.hasSuffix("/") { normalized.removeLast() }
    guard !normalized.isEmpty else { return nil }
    if normalized.hasSuffix("/chat/completions") {
      normalized = String(normalized.dropLast("/chat/completions".count))
    } else if normalized.hasSuffix("/messages") {
      normalized = String(normalized.dropLast("/messages".count))
    }
    if normalized.hasSuffix("/models") { return URL(string: normalized) }

    let resolvedProtocol = protocolKind ?? EndpointProtocolKind.inferred(fromBaseURL: normalized)
    if resolvedProtocol == .anthropicMessages {
      return URL(string: normalized.hasSuffix("/v1") ? normalized + "/models" : normalized + "/v1/models")
    }
    if !OpenAICompatibleChatClient.hasVersionedAPISuffix(normalized) {
      normalized += "/v1"
    }
    return URL(string: normalized + "/models")
  }

  nonisolated private static func isOllamaNativeTagsPath(_ baseURL: String) -> Bool {
    let lower = baseURL.lowercased()
    return lower.hasSuffix("/api/tags") || lower.hasSuffix("/api") || lower.hasSuffix("/api/")
  }

  nonisolated private static func shouldAttemptOllamaTagsFallback(_ baseURL: String) -> Bool {
    let lower = baseURL.lowercased()
    return lower.contains(":11434") || lower.contains("ollama") || isOllamaNativeTagsPath(lower)
  }

  nonisolated static func ollamaTagsEndpointURL(forBaseURL baseURL: String) -> URL? {
    let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parsed = URL(string: trimmed), let scheme = parsed.scheme, let host = parsed.host else {
      return URL(string: "http://127.0.0.1:11434/api/tags")
    }
    let portSuffix = parsed.port.map { ":\($0)" } ?? ""
    return URL(string: "\(scheme)://\(host)\(portSuffix)/api/tags")
  }

  nonisolated static func probeLocalServers(
    session: URLSessionProtocol = URLSession.shared
  ) async -> [String: LocalServerProbeStatus] {
    let localPresets = presets.filter { $0.group == .local }
    return await withTaskGroup(of: LocalServerProbeStatus.self) { group in
      for preset in localPresets {
        group.addTask {
          do {
            let models = try await discoverModels(
              baseURL: preset.baseURL, apiKey: nil, protocolKind: preset.protocolKind,
              session: session, timeout: 1.2
            )
            return LocalServerProbeStatus(presetID: preset.id, isRunning: true, models: models)
          } catch {
            return LocalServerProbeStatus(presetID: preset.id, isRunning: false, models: [])
          }
        }
      }
      var statuses: [String: LocalServerProbeStatus] = [:]
      for await item in group { statuses[item.presetID] = item }
      return statuses
    }
  }

  @MainActor
  static func applyModelAcrossTasks(
    model: CustomOCRModel,
    preset: AIProviderPreset? = nil,
    rawAPIKey: String? = nil,
    defaults: UserDefaults = .standard
  ) {
    let endpointTag = "endpoint:\(model.id.uuidString)"
    defaults.set(endpointTag, forKey: PreferencesKeys.aiGlobalDefaultProvider)
    defaults.set(AgentProviderSelection.followGlobalDefault.persistedValue, forKey: PreferencesKeys.annotateAgentProvider)
    TranslationEngineResolver(defaults: defaults).selectSingleEngine(.followGlobalDefault)

    let lowerID = model.modelIdentifier.lowercased()
    let supportsVision = preset?.visionModels.contains(model.modelIdentifier) == true
      || lowerID.contains("vl") || lowerID.contains("vision")
      || lowerID.contains("gpt-4") || lowerID.contains("gemini") || lowerID.contains("claude")
    if supportsVision {
      defaults.set("custom:\(model.id.uuidString)", forKey: PreferencesKeys.ocrSelectedModel)
    }

    if let asrID = preset?.matchingCloudASRID,
       let key = rawAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
       !key.isEmpty,
       !AIProviderOAuthService.isEncodedCredentials(key) {
      try? CloudASRConfigurationStore.shared.update(providerID: asrID, apiKey: key)
    }
  }
}
