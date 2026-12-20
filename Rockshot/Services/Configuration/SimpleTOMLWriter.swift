//
//  SimpleTOMLWriter.swift
//  Rockshot
//
//  Deterministic TOML string helpers for Rockshot configuration export.
//
//  [INPUT]: Foundation JSONEncoder
//  [OUTPUT]: SimpleTOMLWriter（root / section / value / stringArray / json）
//  [POS]: Configuration 导出的唯一 TOML 拼接器。输出必须逐字节稳定：
//         配置同步用导出内容的 SHA256 判断「有没有变化」，任何不稳定都会让同步无限循环。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import Foundation

struct SimpleTOMLWriter {
  private var lines: [String] = []

  var output: String {
    lines.joined(separator: "\n") + "\n"
  }

  mutating func root(_ key: String, _ value: Int) {
    lines.append("\(key) = \(value)")
  }

  mutating func root(_ key: String, _ value: String) {
    lines.append("\(key) = \(quote(value))")
  }

  mutating func section(_ name: String) {
    if !lines.isEmpty, lines.last != "" {
      lines.append("")
    }
    lines.append("[\(name)]")
  }

  mutating func value(_ key: String, _ value: String) {
    lines.append("\(key) = \(quote(value))")
  }

  mutating func value(_ key: String, _ value: Bool) {
    lines.append("\(key) = \(value ? "true" : "false")")
  }

  mutating func value(_ key: String, _ value: Int) {
    lines.append("\(key) = \(value)")
  }

  mutating func value(_ key: String, _ value: Double) {
    let formatted = value.rounded() == value ? String(format: "%.1f", value) : String(value)
    lines.append("\(key) = \(formatted)")
  }

  /// 内嵌 JSON 一律按键排序。JSONEncoder 默认的键顺序每次编码都可能不同，
  /// 会让导出签名每次都变，配置同步因此每 1.4 秒自触发一次（2026-12-05 实测）。
  mutating func json<T: Encodable>(_ key: String, _ value: T) {
    guard let data = try? Self.stableEncoder.encode(value),
          let json = String(data: data, encoding: .utf8) else { return }
    lines.append("\(key) = \(quote(json))")
  }

  private static let stableEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }()

  mutating func stringArray(_ key: String, _ values: [String]) {
    let encoded = values.map(quote).joined(separator: ", ")
    lines.append("\(key) = [\(encoded)]")
  }

  private func quote(_ value: String) -> String {
    let escaped = value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\r", with: "\\r")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: "\t", with: "\\t")
    return "\"\(escaped)\""
  }
}
