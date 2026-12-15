//
//  BackdropIOSurfaceBuilder.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics、CoreVideo、Foundation 与 IOSurface
 * [OUTPUT]: 提供 BackdropIOSurfaceBuilder.makeSurface(from:)
 * [POS]: Services/Capture 的零拷贝显存底图构造器；将截屏 CGImage 转为带 kIOSurfaceColorSpace 的 32BGRA IOSurface，使 CALayer.contents 直接交给 WindowServer GPU 合成，绕开主线程 CPU 色域转换
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import CoreVideo
import Foundation
import IOSurface

nonisolated enum BackdropIOSurfaceBuilder {
  /// Converts `image` into a 64-byte-aligned 32BGRA `IOSurface` carrying the source image's
  /// color space (`kIOSurfaceColorSpace`). Safe to call on a background thread during capture
  /// preparation so main-thread `CALayer.contents` assignment avoids synchronous CPU color conversion.
  static func makeSurface(from image: CGImage) -> IOSurface? {
    let width = image.width
    let height = image.height
    guard width > 0, height > 0 else { return nil }

    let (rowBytes, rowOverflow) = width.multipliedReportingOverflow(by: 4)
    guard !rowOverflow else { return nil }
    let (paddedRowBytes, padOverflow) = rowBytes.addingReportingOverflow(63)
    guard !padOverflow else { return nil }
    let bytesPerRow = paddedRowBytes & ~63
    let (allocSize, allocOverflow) = bytesPerRow.multipliedReportingOverflow(by: height)
    guard !allocOverflow else { return nil }

    let properties: [IOSurfacePropertyKey: Any] = [
      .width: width,
      .height: height,
      .bytesPerElement: 4,
      .bytesPerRow: bytesPerRow,
      .allocSize: allocSize,
      .pixelFormat: kCVPixelFormatType_32BGRA,
    ]
    guard let surface = IOSurface(properties: properties) else { return nil }

    if let colorSpace = image.colorSpace {
      // Standard spaces (sRGB, Display P3) by name; calibrated display profiles have
      // no name, so they go as the property list Apple documents for kIOSurfaceColorSpace.
      if let name = colorSpace.name {
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, name)
      } else if let propertyList = colorSpace.copyPropertyList() {
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, propertyList)
      } else if let iccData = colorSpace.copyICCData() {
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, iccData)
      }
    }

    let lockResult = surface.lock(options: [], seed: nil)
    guard lockResult == kIOReturnSuccess else { return nil }
    defer { surface.unlock(options: [], seed: nil) }

    if isLittleEndianBGRA32(image),
       let cfData = image.dataProvider?.data,
       let srcBase = CFDataGetBytePtr(cfData) {
      let srcBytesPerRow = image.bytesPerRow
      let dataLength = CFDataGetLength(cfData)
      if srcBytesPerRow >= rowBytes, dataLength >= srcBytesPerRow * height {
        let dstBase = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        if srcBytesPerRow == bytesPerRow {
          memcpy(dstBase, srcBase, allocSize)
        } else {
          for row in 0 ..< height {
            memcpy(dstBase + row * bytesPerRow, srcBase + row * srcBytesPerRow, rowBytes)
          }
        }
        return surface
      }
    }

    let targetColorSpace = image.colorSpace
      ?? CGColorSpace(name: CGColorSpace.sRGB)
      ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let context = CGContext(
      data: surface.baseAddress,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: targetColorSpace,
      bitmapInfo: bitmapInfo
    ) else {
      return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return surface
  }

  private static func isLittleEndianBGRA32(_ image: CGImage) -> Bool {
    guard image.bitsPerComponent == 8,
          image.bitsPerPixel == 32,
          image.bitmapInfo.contains(.byteOrder32Little) else {
      return false
    }
    return image.alphaInfo == .premultipliedFirst || image.alphaInfo == .noneSkipFirst
  }
}
