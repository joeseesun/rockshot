//
//  CustomOCRModel.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation (UUID, Date, URL, Codable)
 * [OUTPUT]: provides EndpointProtocolKind and CustomOCRModel (shared AI/Translate/OCR endpoint configuration with backward-compatible protocol inference)
 * [POS]: foundational endpoint identity model in Services/Media/OCR; persisted in UserDefaults/TOML without secrets (API keys stay in Keychain via OCRKeychainStore)
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

nonisolated enum EndpointProtocolKind: String, Codable, CaseIterable, Identifiable, Sendable {
  case openAICompatible = "openai"
  case anthropicMessages = "anthropic"

  var id: String { rawValue }

  init(from decoder: Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    switch raw {
    case "anthropic", "anthropicmessages", "anthropic_messages", "anthropic-messages":
      self = .anthropicMessages
    default:
      self = .openAICompatible
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  static func inferred(fromBaseURL baseURL: String) -> EndpointProtocolKind {
    var normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    while normalized.hasSuffix("/") { normalized.removeLast() }
    let lower = normalized.lowercased()
    if lower.hasSuffix("/messages") {
      return .anthropicMessages
    }
    if let host = URL(string: normalized)?.host?.lowercased(),
       host.contains("api.anthropic.com") {
      return .anthropicMessages
    }
    if lower.contains("api.anthropic.com") {
      return .anthropicMessages
    }
    return .openAICompatible
  }
}

nonisolated struct CustomOCRModel: Codable, Equatable, Identifiable, Sendable {
  var id: UUID
  var name: String
  var baseURL: String
  var modelIdentifier: String
  var prompt: String?
  var protocolKind: EndpointProtocolKind?
  var hasAPIKey: Bool
  var createdAt: Date
  var updatedAt: Date

  var effectiveProtocolKind: EndpointProtocolKind {
    protocolKind ?? EndpointProtocolKind.inferred(fromBaseURL: baseURL)
  }

  init(
    id: UUID = UUID(),
    name: String,
    baseURL: String,
    modelIdentifier: String,
    prompt: String? = nil,
    protocolKind: EndpointProtocolKind? = nil,
    hasAPIKey: Bool = false,
    createdAt: Date = Date(),
    updatedAt: Date = Date()
  ) {
    self.id = id
    self.name = name
    self.baseURL = baseURL
    self.modelIdentifier = modelIdentifier
    self.prompt = prompt
    self.protocolKind = protocolKind
    self.hasAPIKey = hasAPIKey
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    baseURL = try container.decode(String.self, forKey: .baseURL)
    modelIdentifier = try container.decode(String.self, forKey: .modelIdentifier)
    prompt = try container.decodeIfPresent(String.self, forKey: .prompt)
    protocolKind = try? container.decodeIfPresent(EndpointProtocolKind.self, forKey: .protocolKind)
    hasAPIKey = try container.decodeIfPresent(Bool.self, forKey: .hasAPIKey) ?? false
    createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
  }
}
