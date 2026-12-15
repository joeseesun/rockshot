//
//  ThumbnailGenerator.swift
//  Rockshot
//
//  Efficient thumbnail generation from image and video files
//

import AppKit
import AVFoundation
import Foundation
import ImageIO
import os.log

private nonisolated let logger = Logger(subsystem: "Rockshot", category: "ThumbnailGenerator")

/// Result of thumbnail generation containing optional thumbnail and duration
nonisolated struct ThumbnailResult {
  let thumbnail: NSImage?
  let duration: TimeInterval?
}

/// Off-main thumbnail generator using in-memory capture cache and ImageIO downsampling
/// so post-capture Quick Access presentation never decodes full Retina PNGs on `@MainActor`.
nonisolated enum ThumbnailGenerator {

  private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

  private static func isVideoFile(_ url: URL) -> Bool {
    videoExtensions.contains(url.pathExtension.lowercased())
  }

  /// Generate thumbnail from image or video URL off `@MainActor`.
  static func generate(from url: URL, maxSize: CGFloat = 200) async -> ThumbnailResult {
    let (scopedAccess, displayScale) = await MainActor.run {
      (
        SandboxFileAccessManager.shared.beginAccessingURL(url),
        max(NSScreen.main?.backingScaleFactor ?? 2.0, 1.0)
      )
    }
    defer { scopedAccess.stop() }

    return await Task.detached(priority: .userInitiated) {
      if isVideoFile(url) {
        return await generateFromVideo(url: url, maxSize: maxSize, displayScale: displayScale)
      } else {
        let thumbnail = await generateFromImage(url: url, maxSize: maxSize, displayScale: displayScale)
        return ThumbnailResult(thumbnail: thumbnail, duration: nil)
      }
    }.value
  }

  /// Generate thumbnail from image file (backward compatible).
  static func generateImageThumbnail(from url: URL, maxSize: CGFloat = 200) async -> NSImage? {
    let displayScale = await MainActor.run {
      max(NSScreen.main?.backingScaleFactor ?? 2.0, 1.0)
    }
    return await Task.detached(priority: .userInitiated) {
      await generateFromImage(url: url, maxSize: maxSize, displayScale: displayScale)
    }.value
  }

  /// Generate a simple placeholder thumbnail for failed loads without AppKit `lockFocus()`.
  static func placeholderThumbnail(size: CGFloat = 200) -> NSImage {
    let pixelDim = max(1, Int(size.rounded()))
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    if let ctx = CGContext(
      data: nil,
      width: pixelDim,
      height: pixelDim,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) {
      ctx.setFillColor(CGColor(gray: 0.5, alpha: 0.3))
      let outer = CGPath(roundedRect: CGRect(x: 0, y: 0, width: size, height: size), cornerWidth: 8, cornerHeight: 8, transform: nil)
      ctx.addPath(outer)
      ctx.fillPath()
      ctx.setFillColor(CGColor(gray: 0.5, alpha: 0.5))
      ctx.fillEllipse(in: CGRect(x: size * 0.3, y: size * 0.3, width: size * 0.4, height: size * 0.4))
      if let cgImage = ctx.makeImage() {
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
      }
    }
    return NSImage(size: NSSize(width: size, height: size))
  }

  // MARK: - Private Methods

  private static func generateFromImage(url: URL, maxSize: CGFloat, displayScale: CGFloat) async -> NSImage? {
    if let cached = CaptureInMemoryImageStore.shared.entry(for: url) {
      return downsampleCGImage(cached.cgImage, maxPointSize: maxSize, scaleFactor: max(cached.scaleFactor, displayScale))
    }

    let delays: [UInt64] = [0, 80, 240]
    let targetMaxPixels = max(1, Int((maxSize * max(displayScale, 2.0)).rounded()))
    let thumbOptions: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: targetMaxPixels,
    ]

    for (attempt, delayMs) in delays.enumerated() {
      if delayMs > 0 {
        try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
      }

      guard !url.path.hasPrefix("/Volumes/") || (try? url.checkResourceIsReachable()) == true else {
        return nil
      }
      guard FileManager.default.fileExists(atPath: url.path) else {
        logger.warning("File not found on attempt \(attempt + 1): \(url.lastPathComponent)")
        continue
      }

      if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
         let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
        let pointSize = logicalThumbnailSize(for: cgThumb, maxPointSize: maxSize, displayScale: displayScale)
        return NSImage(cgImage: cgThumb, size: pointSize)
      }

      if let image = NSImage(contentsOf: url),
         let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        return downsampleCGImage(cgImage, maxPointSize: maxSize, scaleFactor: displayScale)
      }

      logger.warning("Image thumbnail decode failed on attempt \(attempt + 1): \(url.lastPathComponent)")
    }

    logger.error("Thumbnail generation failed after \(delays.count) attempts: \(url.lastPathComponent)")
    return nil
  }

  private static func generateFromVideo(url: URL, maxSize: CGFloat, displayScale: CGFloat) async -> ThumbnailResult {
    let asset = AVURLAsset(url: url)

    let duration: TimeInterval?
    do {
      let cmDuration = try await asset.load(.duration)
      duration = CMTimeGetSeconds(cmDuration)
    } catch {
      duration = nil
    }

    let imageGenerator = AVAssetImageGenerator(asset: asset)
    imageGenerator.appliesPreferredTrackTransform = true
    let pixelCap = maxSize * max(displayScale, 2.0)
    imageGenerator.maximumSize = CGSize(width: pixelCap, height: pixelCap)
    imageGenerator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
    imageGenerator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

    let time = CMTimeMakeWithSeconds(0, preferredTimescale: 600)
    do {
      let (cgImage, _) = try await imageGenerator.image(at: time)
      let pointSize = logicalThumbnailSize(for: cgImage, maxPointSize: maxSize, displayScale: displayScale)
      return ThumbnailResult(thumbnail: NSImage(cgImage: cgImage, size: pointSize), duration: duration)
    } catch {
      logger.error("Failed to generate video thumbnail: \(error.localizedDescription)")
      return ThumbnailResult(thumbnail: nil, duration: duration)
    }
  }

  private static func downsampleCGImage(_ cgImage: CGImage, maxPointSize: CGFloat, scaleFactor: CGFloat) -> NSImage {
    let pointSize = logicalThumbnailSize(for: cgImage, maxPointSize: maxPointSize, displayScale: scaleFactor)
    let targetW = max(1, Int((pointSize.width * max(scaleFactor, 1.0)).rounded()))
    let targetH = max(1, Int((pointSize.height * max(scaleFactor, 1.0)).rounded()))
    if cgImage.width <= targetW && cgImage.height <= targetH {
      return NSImage(cgImage: cgImage, size: pointSize)
    }
    let colorSpace = (cgImage.colorSpace?.model == .rgb ? cgImage.colorSpace : nil)
      ?? CGColorSpace(name: CGColorSpace.sRGB)
      ?? CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
      data: nil,
      width: targetW,
      height: targetH,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ) else {
      return NSImage(cgImage: cgImage, size: pointSize)
    }
    context.interpolationQuality = .high
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
    guard let scaled = context.makeImage() else {
      return NSImage(cgImage: cgImage, size: pointSize)
    }
    return NSImage(cgImage: scaled, size: pointSize)
  }

  private static func logicalThumbnailSize(for cgImage: CGImage, maxPointSize: CGFloat, displayScale: CGFloat) -> NSSize {
    let scale = max(displayScale, 1.0)
    let logicalW = CGFloat(cgImage.width) / scale
    let logicalH = CGFloat(cgImage.height) / scale
    guard logicalW > 0, logicalH > 0 else {
      return NSSize(width: maxPointSize, height: maxPointSize)
    }
    let factor = min(1.0, maxPointSize / max(logicalW, logicalH))
    return NSSize(width: max(1, logicalW * factor), height: max(1, logicalH * factor))
  }
}
