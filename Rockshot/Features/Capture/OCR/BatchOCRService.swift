//
//  BatchOCRService.swift
//  Rockshot
//
//  Sequential multi-image OCR pipeline that reuses a single OCRService invocation at a
//  time so recognizing many screenshots never spikes Vision memory.
//

import CoreGraphics
import Foundation
import ImageIO

enum BatchOCRPageStatus: Equatable {
  case pending
  case running
  case succeeded
  case failed(String)
}

enum BatchOCRSeparator: String, CaseIterable, Identifiable {
  case blankLine
  case rule
  case fileHeading

  var id: String { rawValue }

  var title: String {
    let zh = AreaSelectionStyleOption.prefersChinese
    switch self {
    case .blankLine: return zh ? "空行" : "Blank line"
    case .rule: return zh ? "横线 ---" : "Rule ---"
    case .fileHeading: return zh ? "文件名标题" : "Filename heading"
    }
  }
}

struct BatchOCRPageItem: Identifiable, Equatable {
  let id: UUID
  let index: Int
  let url: URL
  let title: String
  var status: BatchOCRPageStatus
  var editableText: String

  init(
    id: UUID = UUID(),
    index: Int,
    url: URL,
    title: String,
    status: BatchOCRPageStatus = .pending,
    editableText: String = ""
  ) {
    self.id = id
    self.index = index
    self.url = url
    self.title = title
    self.status = status
    self.editableText = editableText
  }
}

enum BatchOCRService {
  nonisolated static func combineText(
    items: [(title: String, text: String)],
    separator: BatchOCRSeparator
  ) -> String {
    let cleaned = items.compactMap { item -> (String, String)? in
      let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return nil }
      return (item.title, text)
    }
    guard !cleaned.isEmpty else { return "" }
    switch separator {
    case .blankLine:
      return cleaned.map(\.1).joined(separator: "\n\n")
    case .rule:
      return cleaned.map(\.1).joined(separator: "\n\n---\n\n")
    case .fileHeading:
      return cleaned.map { "## \($0.0)\n\n\($0.1)" }.joined(separator: "\n\n")
    }
  }

  nonisolated static func loadCGImage(at url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(
      url as CFURL,
      [kCGImageSourceShouldCache: false] as CFDictionary
    ) else { return nil }
    return CGImageSourceCreateImageAtIndex(
      source,
      0,
      [kCGImageSourceShouldCache: false] as CFDictionary
    )
  }

  static func recognizePage(at url: URL) async throws -> String {
    guard let cgImage = await Task.detached(priority: .userInitiated, operation: {
      loadCGImage(at: url)
    }).value else {
      throw OCRError.imageConversionFailed
    }
    do {
      return try await OCRService.shared.recognizeText(
        from: cgImage,
        preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
        contentType: .interfaceText
      )
    } catch OCRError.noTextFound {
      return ""
    }
  }
}
