//
//  CollageSaliencyAnalyzer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Vision (VNGenerateAttentionBasedSaliencyImageRequest) 与 CoreGraphics。
 * [OUTPUT]: 提供 CollageSaliencyAnalyzer.attentionFocalPoint(of:)，返回归一化左上角坐标系焦点 (0...1, 0...1)。
 * [POS]: Composer 拼图模式的离主线程视觉显著性分析器，用于智能 Fill 裁切自动保留画面核心主体。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation
import Vision

nonisolated enum CollageSaliencyAnalyzer {
  /// 默认偏向左上中上部（0.5, 0.28），更贴合界面与人像截图阅读重心。
  static let defaultFocalPoint = CGPoint(x: 0.5, y: 0.28)

  /// 分析单张图片的视觉显著区中心，转换为左上角原点归一化坐标 `(0...1, 0...1)`。
  static func attentionFocalPoint(of image: CGImage) -> CGPoint {
    guard image.width >= 24, image.height >= 24 else {
      return defaultFocalPoint
    }

    let request = VNGenerateAttentionBasedSaliencyImageRequest()
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    do {
      try handler.perform([request])
      guard let observation = request.results?.first as? VNSaliencyImageObservation,
            let salientObjects = observation.salientObjects,
            !salientObjects.isEmpty else {
        return defaultFocalPoint
      }

      var weightedX: CGFloat = 0
      var weightedY: CGFloat = 0
      var totalWeight: CGFloat = 0
      for object in salientObjects {
        let rect = object.boundingBox
        let area = max(rect.width * rect.height, 0.0001)
        let weight = CGFloat(object.confidence) * area
        // Vision boundingBox 为左下角原点，转换为左上角原点 (0...1)。
        weightedX += rect.midX * weight
        weightedY += (1.0 - rect.midY) * weight
        totalWeight += weight
      }

      guard totalWeight > 0 else { return defaultFocalPoint }
      let nx = min(max(weightedX / totalWeight, 0.05), 0.95)
      let ny = min(max(weightedY / totalWeight, 0.05), 0.95)
      return CGPoint(x: nx, y: ny)
    } catch {
      return defaultFocalPoint
    }
  }
}
