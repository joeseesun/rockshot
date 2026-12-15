//
//  AnnotateAnnotationRenderer.swift
//  Rockshot
//
//  Handles rendering annotations to CGContext
//

import AppKit
import CoreGraphics
import SwiftUI

/// Renders annotations to a CGContext
nonisolated struct AnnotationRenderer {
  private static let livePreviewFullQualityAreaThreshold: CGFloat = 120_000

  let context: CGContext
  var editingTextId: UUID?
  var sourceImage: NSImage?
  /// Pre-resolved `sourceImage` CGImage; avoids re-resolving per blur per frame.
  var sourceCGImage: CGImage?
  var blurCacheManager: BlurCacheManager?
  private var interactiveBlurAnnotationIds: Set<UUID>
  var interactiveEmbeddedImageAnnotationId: UUID?
  var embeddedImageProvider: ((UUID) -> NSImage?)?
  var embeddedCGImageProvider: ((UUID) -> CGImage?)?
  /// Where `sourceImage`'s bottom-left corner sits in this context. Export paths shift
  /// annotations by the crop origin and padding; magnifiers use this to find source pixels.
  var sourceImageOrigin: CGPoint
  /// Blur/redact annotations in image space, baked into magnified pixels so a lens never
  /// reveals what a blur hides. Empty for renderers that draw no magnifiers.
  var magnifierBlurItems: [AnnotationItem]

  init(
    context: CGContext,
    editingTextId: UUID? = nil,
    sourceImage: NSImage? = nil,
    sourceCGImage: CGImage? = nil,
    blurCacheManager: BlurCacheManager? = nil,
    interactiveBlurAnnotationId: UUID? = nil,
    interactiveBlurAnnotationIds: Set<UUID> = [],
    interactiveEmbeddedImageAnnotationId: UUID? = nil,
    embeddedImageProvider: ((UUID) -> NSImage?)? = nil,
    embeddedCGImageProvider: ((UUID) -> CGImage?)? = nil,
    sourceImageOrigin: CGPoint = .zero,
    magnifierBlurItems: [AnnotationItem] = []
  ) {
    self.context = context
    self.editingTextId = editingTextId
    self.sourceImage = sourceImage
    self.sourceCGImage = sourceCGImage
    self.blurCacheManager = blurCacheManager
    var normalizedInteractiveBlurIds = interactiveBlurAnnotationIds
    if let interactiveBlurAnnotationId {
      normalizedInteractiveBlurIds.insert(interactiveBlurAnnotationId)
    }
    self.interactiveBlurAnnotationIds = normalizedInteractiveBlurIds
    self.interactiveEmbeddedImageAnnotationId = interactiveEmbeddedImageAnnotationId
    self.embeddedImageProvider = embeddedImageProvider
    self.embeddedCGImageProvider = embeddedCGImageProvider
    self.sourceImageOrigin = sourceImageOrigin
    self.magnifierBlurItems = magnifierBlurItems
  }

  func draw(_ annotation: AnnotationItem) {
    // Skip rendering text that is being edited (overlay handles display)
    if case .text = annotation.type, annotation.id == editingTextId {
      return
    }

    // Rotated items draw their unrotated local frame under the rotation, so
    // every type-specific path below stays axis-aligned.
    if let transform = annotation.rotationTransform {
      context.saveGState()
      context.concatenate(transform)
      draw(annotation.unrotatedLocalItem)
      context.restoreGState()
      return
    }

    let strokeColor = NSColor(annotation.properties.strokeColor).cgColor
    let fillColor = NSColor(annotation.properties.fillColor).cgColor

    context.setStrokeColor(strokeColor)
    context.setFillColor(fillColor)
    context.setLineWidth(annotation.properties.strokeWidth)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    switch annotation.type {
    case .rectangle:
      context.addPath(Self.roundedRectPath(in: annotation.bounds, cornerRadius: annotation.properties.cornerRadius))
      strokeCurrentPath(lineStyle: annotation.properties.lineStyle, strokeWidth: annotation.properties.strokeWidth)

    case .filledRectangle:
      context.addPath(Self.roundedRectPath(in: annotation.bounds, cornerRadius: annotation.properties.cornerRadius))
      strokeCurrentPath(lineStyle: annotation.properties.lineStyle, strokeWidth: annotation.properties.strokeWidth, mode: .fillStroke)

    case .oval:
      context.addEllipse(in: annotation.bounds)
      strokeCurrentPath(lineStyle: annotation.properties.lineStyle, strokeWidth: annotation.properties.strokeWidth)

    case .arrow(let geometry):
      drawArrow(
        geometry,
        strokeWidth: annotation.properties.strokeWidth,
        strokeColor: annotation.properties.strokeColor,
        lineStyle: annotation.properties.lineStyle
      )

    case .line(let start, let end):
      context.move(to: start)
      context.addLine(to: end)
      strokeCurrentPath(lineStyle: annotation.properties.lineStyle, strokeWidth: annotation.properties.strokeWidth)

    case .path(let points), .highlight(let points):
      drawPath(
        points: points,
        isHighlight: annotation.type.isHighlight,
        strokeWidth: annotation.properties.strokeWidth
      )

    case .counter(let value):
      if let geometry = annotation.counterArrowGeometry {
        drawArrow(geometry, strokeWidth: annotation.properties.strokeWidth, strokeColor: annotation.properties.strokeColor)
      }
      drawCounter(value: value, in: annotation.bounds, properties: annotation.properties)

    case .blur(let blurType):
      drawBlur(
        bounds: annotation.bounds,
        annotationId: annotation.id,
        blurType: blurType,
        controlValue: annotation.properties.strokeWidth
      )

    case .text(let content):
      drawText(content, in: annotation.bounds, properties: annotation.properties)

    case .watermark(let content):
      drawWatermark(content, in: annotation.bounds, properties: annotation.properties)

    case .embeddedImage(let assetId):
      drawEmbeddedImage(
        assetId: assetId,
        annotationId: annotation.id,
        in: annotation.bounds,
        cropRect: annotation.properties.imageCropRect
      )

    case .spotlight:
      // Spotlight is rendered as a unified overlay pass, skip per-item drawing
      break

    case .measurement:
      AnnotateMeasureRenderer.draw(annotation, color: strokeColor, in: context)

    case .magnifier:
      AnnotateMagnifierRenderer.draw(
        annotation,
        sourceImage: sourceImage,
        sourceCGImage: sourceCGImage ?? sourceImage?.cgImage(forProposedRect: nil, context: nil, hints: nil),
        sourceImageOrigin: sourceImageOrigin,
        blurItems: magnifierBlurItems,
        in: context
      )

    case .translation(let block):
      drawTranslation(block, annotation: annotation)

    case .stamp(let stamp):
      AnnotateStampRenderer.draw(stamp, in: annotation.bounds, opacity: annotation.properties.opacity, context: context)
    }
  }

  private func drawTranslation(_ block: TranslatedTextBlock, annotation: AnnotationItem) {
    let bounds = annotation.bounds.standardized
    guard bounds.width > 0, bounds.height > 0 else { return }

    switch block.cover {
    case .solid:
      context.saveGState()
      context.setFillColor(NSColor(annotation.properties.fillColor).cgColor)
      context.addPath(AnnotateTranslationTextLayout.coverPath(in: bounds))
      context.fillPath()
      context.restoreGState()
    case .frosted:
      context.saveGState()
      context.addPath(AnnotateTranslationTextLayout.coverPath(in: bounds))
      context.clip()
      drawBlur(bounds: bounds, annotationId: annotation.id, blurType: .gaussian, controlValue: 12)
      context.setFillColor(NSColor(annotation.properties.fillColor).withAlphaComponent(0.72).cgColor)
      context.fill(bounds)
      context.restoreGState()
    case .none:
      break
    }

    // Text being edited is shown by the inline editor.
    guard annotation.id != editingTextId else { return }
    AnnotateTranslationTextLayout.drawText(
      block,
      in: bounds,
      fontSize: annotation.properties.fontSize,
      fontName: annotation.properties.fontName,
      color: NSColor(annotation.properties.strokeColor),
      context: context
    )
  }

  func drawCurrentStroke(
    tool: AnnotationToolType,
    start: CGPoint,
    currentPath: [CGPoint],
    strokeColor: Color,
    strokeWidth: CGFloat,
    fillColor: Color = .clear,
    arrowStyle: ArrowStyle = .straight,
    arrowType: ArrowType = .tapered,
    arrowOutline: Bool = true,
    arrowBendDirection: ArrowBendDirection = .primary,
    arrowStartHead: ArrowEndpointStyle = .none,
    arrowEndHead: ArrowEndpointStyle = .arrow,
    lineStyle: LineDashStyle = .solid,
    rectangleCornerRadius: CGFloat = 0,
    watermarkText: String = "Rockshot",
    watermarkStyle: WatermarkStyle = .diagonal,
    watermarkOpacity: CGFloat = 0.22,
    watermarkRotationDegrees: CGFloat = -24,
    watermarkFontSize: CGFloat = 36
  ) {
    context.setStrokeColor(NSColor(strokeColor).cgColor)
    context.setLineWidth(strokeWidth)
    context.setLineCap(.round)

    switch tool {
    case .pencil, .highlighter:
      if tool == .highlighter {
        context.setAlpha(0.4)
        context.setLineWidth(strokeWidth * 3)
      }
      guard currentPath.count > 1 else { return }
      context.move(to: currentPath[0])
      for point in currentPath.dropFirst() {
        context.addLine(to: point)
      }
      context.strokePath()
      context.setAlpha(1.0)

    case .rectangle:
      let currentPoint = currentPath.last ?? start
      let rect = makeRect(from: start, to: currentPoint)
      context.addPath(Self.roundedRectPath(in: rect, cornerRadius: rectangleCornerRadius))
      strokeCurrentPath(lineStyle: lineStyle, strokeWidth: strokeWidth)

    case .filledRectangle:
      let currentPoint = currentPath.last ?? start
      let rect = makeRect(from: start, to: currentPoint)
      let resolvedFillColor = fillColor == .clear ? strokeColor.opacity(1) : fillColor
      context.setFillColor(NSColor(resolvedFillColor).cgColor)
      context.addPath(Self.roundedRectPath(in: rect, cornerRadius: rectangleCornerRadius))
      strokeCurrentPath(lineStyle: lineStyle, strokeWidth: strokeWidth, mode: .fillStroke)
      context.setFillColor(NSColor.clear.cgColor)

    case .oval:
      let currentPoint = currentPath.last ?? start
      let rect = makeRect(from: start, to: currentPoint)
      context.addEllipse(in: rect)
      strokeCurrentPath(lineStyle: lineStyle, strokeWidth: strokeWidth)

    case .line:
      let currentPoint = currentPath.last ?? start
      context.move(to: start)
      context.addLine(to: currentPoint)
      strokeCurrentPath(lineStyle: lineStyle, strokeWidth: strokeWidth)

    case .arrow:
      let currentPoint = currentPath.last ?? start
      let initialStyle = arrowStyle
      let resolvedStyle: ArrowStyle
      if arrowBendDirection == .alternate {
        if initialStyle == .curvedRight {
          resolvedStyle = .curvedLeft
        } else if initialStyle == .curvedLeft {
          resolvedStyle = .curvedRight
        } else {
          resolvedStyle = initialStyle
        }
      } else {
        resolvedStyle = initialStyle
      }
      let resolvedDirection: ArrowBendDirection = (resolvedStyle == .curvedLeft) ? .primary : .alternate
      let resolvedStart: CGPoint
      let resolvedEnd: CGPoint
      let resolvedWaypoints: [CGPoint]
      if resolvedStyle == .polyline, currentPath.count >= 2 {
        resolvedStart = currentPath[0]
        resolvedEnd = currentPath[currentPath.count - 1]
        resolvedWaypoints = Array(currentPath.dropFirst().dropLast())
      } else {
        resolvedStart = start
        resolvedEnd = currentPoint
        resolvedWaypoints = []
      }
      drawArrow(
        ArrowGeometry(
          start: resolvedStart,
          end: resolvedEnd,
          style: resolvedStyle,
          bendDirection: resolvedDirection,
          waypoints: resolvedWaypoints,
          arrowType: arrowType,
          startHead: arrowStartHead,
          endHead: arrowEndHead,
          hasOutline: arrowOutline
        ),
        strokeWidth: strokeWidth,
        strokeColor: strokeColor,
        lineStyle: lineStyle
      )

    case .watermark:
      let currentPoint = currentPath.last ?? start
      let rect = makeRect(from: start, to: currentPoint)
      guard rect.width >= 24, rect.height >= 24 else { return }
      drawWatermark(
        watermarkText,
        in: rect,
        properties: AnnotationProperties(
          strokeColor: strokeColor,
          fillColor: .clear,
          strokeWidth: strokeWidth,
          fontSize: watermarkFontSize,
          opacity: watermarkOpacity,
          rotationDegrees: watermarkRotationDegrees,
          watermarkStyle: watermarkStyle
        )
      )

    default:
      break
    }
  }

  /// Live preview of text-snapped highlighter bars. Routed through the same
  /// path drawing the committed annotations use, so the preview is pixel
  /// identical to what `mouseUp` creates.
  func drawSnappedHighlightPreview(segments: [AnnotateTextSnapSegment], strokeColor: Color) {
    guard !segments.isEmpty else { return }
    context.setStrokeColor(NSColor(strokeColor).cgColor)
    context.setLineCap(.round)
    for segment in segments {
      drawPath(points: segment.highlightPoints, isHighlight: true, strokeWidth: segment.strokeWidth)
    }
  }

  // MARK: - Private Drawing Helpers

  private func drawPath(points: [CGPoint], isHighlight: Bool, strokeWidth: CGFloat) {
    guard points.count > 1 else { return }
    if isHighlight {
      context.setAlpha(0.4)
      context.setLineWidth(strokeWidth * 3)
    } else {
      context.setLineWidth(strokeWidth)
    }
    context.move(to: points[0])
    for point in points.dropFirst() {
      context.addLine(to: point)
    }
    context.strokePath()
    context.setAlpha(1.0)
  }

  /// Corner radius the rectangle path actually uses: never negative and never
  /// more than half the shorter side.
  static func clampedCornerRadius(_ cornerRadius: CGFloat, in rect: CGRect) -> CGFloat {
    max(0, min(cornerRadius, min(rect.width, rect.height) / 2))
  }

  /// Outline of a (filled) rectangle annotation. Shared with hit testing so a
  /// click lands on the same rounded corners the canvas draws.
  static func roundedRectPath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    let clampedCornerRadius = Self.clampedCornerRadius(cornerRadius, in: rect)
    guard clampedCornerRadius > 0 else {
      return CGPath(rect: rect, transform: nil)
    }
    return CGPath(
      roundedRect: rect,
      cornerWidth: clampedCornerRadius,
      cornerHeight: clampedCornerRadius,
      transform: nil
    )
  }

  /// Strokes the current path, applying the dash pattern for `lineStyle`.
  /// Dash state is always reset so later drawing (counter, text, blur) stays solid.
  private func strokeCurrentPath(
    lineStyle: LineDashStyle,
    strokeWidth: CGFloat,
    mode: CGPathDrawingMode = .stroke
  ) {
    context.setLineDash(phase: 0, lengths: lineStyle.dashLengths(for: strokeWidth))
    context.drawPath(using: mode)
    context.setLineDash(phase: 0, lengths: [])
  }

  /// Picks a high-contrast halo color for an arrow based on sRGB perceived luma:
  /// light strokes (white, bright yellow) receive a dark charcoal halo; darker or saturated
  /// strokes receive a crisp white halo.
  nonisolated static func arrowOutlineColor(for strokeColor: Color) -> CGColor {
    if let srgb = NSColor(strokeColor).usingColorSpace(.sRGB) {
      let luma = 0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent
      if luma > 0.72 {
        return CGColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 0.88)
      }
    }
    return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96)
  }

  private func drawArrow(
    _ geometry: ArrowGeometry,
    strokeWidth: CGFloat,
    strokeColor: Color,
    lineStyle: LineDashStyle = .solid
  ) {
    guard geometry.isRenderable else { return }

    switch geometry.arrowType {
    case .classic:
      let cgStrokeColor = NSColor(strokeColor).cgColor
      let shaftPath = geometry.path()
      let dashLengths = lineStyle.dashLengths(for: strokeWidth)

      context.saveGState()
      context.setLineJoin(.round)
      context.setLineCap(.round)

      if geometry.hasOutline {
        let outlineWidth = ArrowGeometry.outlineWidth(for: strokeWidth, arrowType: .classic)
        let outlineColor = Self.arrowOutlineColor(for: strokeColor)
        let outlineAlpha = outlineColor.alpha
        let opaqueOutlineColor = outlineColor.copy(alpha: 1.0) ?? outlineColor

        // Composite the full halo (shaft + endpoints) in one transparency layer so joints
        // share a single outer drop shadow and uniform opacity without self-shadowing.
        context.saveGState()
        context.setShadow(
          offset: CGSize(width: 0, height: -1.0),
          blur: 2.5,
          color: NSColor.black.withAlphaComponent(0.22).cgColor
        )
        context.setAlpha(outlineAlpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setStrokeColor(opaqueOutlineColor)
        context.setFillColor(opaqueOutlineColor)
        context.setLineWidth(strokeWidth + outlineWidth * 2)
        context.setLineDash(phase: 0, lengths: dashLengths)
        context.addPath(shaftPath)
        context.strokePath()

        context.setLineDash(phase: 0, lengths: [])
        drawArrowEndpoint(
          geometry.endHead,
          at: geometry.end,
          outwardAngle: geometry.tangentAngleAtEnd(),
          strokeWidth: strokeWidth,
          outlineExpansion: outlineWidth
        )
        drawArrowEndpoint(
          geometry.startHead,
          at: geometry.start,
          outwardAngle: geometry.tangentAngleAtStart(),
          strokeWidth: strokeWidth,
          outlineExpansion: outlineWidth
        )
        context.endTransparencyLayer()
        context.restoreGState()
      } else {
        context.setShadow(
          offset: CGSize(width: 0, height: -1.0),
          blur: 2.0,
          color: NSColor.black.withAlphaComponent(0.20).cgColor
        )
      }

      context.setStrokeColor(cgStrokeColor)
      context.setFillColor(cgStrokeColor)
      context.setLineWidth(strokeWidth)
      context.setLineDash(phase: 0, lengths: dashLengths)
      context.addPath(shaftPath)
      context.strokePath()

      // Endpoint decorations (arrowhead, circle) always stay solid.
      context.setLineDash(phase: 0, lengths: [])
      drawArrowEndpoint(
        geometry.endHead,
        at: geometry.end,
        outwardAngle: geometry.tangentAngleAtEnd(),
        strokeWidth: strokeWidth
      )
      drawArrowEndpoint(
        geometry.startHead,
        at: geometry.start,
        outwardAngle: geometry.tangentAngleAtStart(),
        strokeWidth: strokeWidth
      )
      context.restoreGState()

    case .tapered:
      let arrowPath = geometry.taperedArrowPath(strokeWidth: strokeWidth)
      let metrics = geometry.taperedMetrics(strokeWidth: strokeWidth)

      context.saveGState()

      if geometry.hasOutline {
        context.setShadow(
          offset: CGSize(width: 0, height: -1.5),
          blur: 4.0,
          color: NSColor.black.withAlphaComponent(0.26).cgColor
        )
        context.addPath(arrowPath)
        context.setStrokeColor(Self.arrowOutlineColor(for: strokeColor))
        // Inner half is covered by the fill; 2× stroke leaves true `metrics.outlineWidth` outside.
        context.setLineWidth(metrics.outlineWidth * 2)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.strokePath()

        context.setShadow(offset: .zero, blur: 0, color: nil)
      } else {
        context.setShadow(
          offset: CGSize(width: 0, height: -2.0),
          blur: 4.5,
          color: NSColor.black.withAlphaComponent(0.30).cgColor
        )
      }

      context.addPath(arrowPath)
      context.setFillColor(NSColor(strokeColor).cgColor)
      context.fillPath()

      context.restoreGState()
    }
  }

  /// Draws a classic-arrow endpoint decoration at `tip`.
  /// `outwardAngle` points away from the arrow body so the V head opens outward.
  /// Assumes stroke + fill colors, line width, caps and joins are already configured.
  private func drawArrowEndpoint(
    _ style: ArrowEndpointStyle,
    at tip: CGPoint,
    outwardAngle angle: CGFloat,
    strokeWidth: CGFloat,
    outlineExpansion: CGFloat = 0
  ) {
    switch style {
    case .none:
      break

    case .arrow:
      let arrowLength = min(max(strokeWidth * 3.5, 12), 24)
      let arrowAngle: CGFloat = .pi / 6

      let point1 = CGPoint(
        x: tip.x - arrowLength * cos(angle - arrowAngle),
        y: tip.y - arrowLength * sin(angle - arrowAngle)
      )
      let point2 = CGPoint(
        x: tip.x - arrowLength * cos(angle + arrowAngle),
        y: tip.y - arrowLength * sin(angle + arrowAngle)
      )

      context.move(to: point1)
      context.addLine(to: tip)
      context.addLine(to: point2)
      context.strokePath()

    case .circle:
      let radius = min(max(strokeWidth * 1.9, 5), 14) + outlineExpansion
      let rect = CGRect(
        x: tip.x - radius,
        y: tip.y - radius,
        width: radius * 2,
        height: radius * 2
      )
      context.fillEllipse(in: rect)
    }
  }

  private func drawCounter(value: Int, in bounds: CGRect, properties: AnnotationProperties) {
    let rect: CGRect
    if bounds.standardized.isEmpty {
      let size = AnnotationProperties.counterDiameter(for: properties.strokeWidth)
      rect = CGRect(x: bounds.origin.x - size / 2, y: bounds.origin.y - size / 2, width: size, height: size)
    } else {
      rect = bounds.standardized
    }

    context.setFillColor(NSColor(properties.strokeColor).cgColor)
    context.fillEllipse(in: rect)

    let fontSize = min(max(rect.height * 0.5, 11), 56)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
      .foregroundColor: NSColor.white,
    ]
    let text = "\(value)" as NSString
    let textSize = text.size(withAttributes: attributes)
    let textPoint = CGPoint(
      x: rect.midX - textSize.width / 2,
      y: rect.midY - textSize.height / 2
    )
    text.draw(at: textPoint, withAttributes: attributes)
  }

  private func drawText(_ content: String, in bounds: CGRect, properties: AnnotationProperties) {
    let displayText = content.isEmpty ? "" : content
    let fontResult = AnnotateTextLayout.resolvedFont(
      size: properties.fontSize,
      fontName: properties.fontName,
      isBold: properties.isBold
    )
    let font = fontResult.font

    // The text bounds are the bubble itself, so the surface grows in lockstep
    // with the text instead of leaving a separate, fixed-size background behind.
    if properties.textPresentation != .plain, properties.fillColor != .clear {
      context.setFillColor(NSColor(properties.fillColor).cgColor)
      let bgRect = bounds.standardized
      let cornerRadius = properties.cornerRadius > 0
        ? min(properties.cornerRadius, min(bgRect.width, bgRect.height) * 0.46)
        : TextBubbleGeometry.cornerRadius(in: bgRect, fontSize: font.pointSize)
      context.addPath(
        TextBubbleGeometry.bubblePath(
          in: bgRect,
          cornerRadius: cornerRadius,
          tailTarget: properties.textPresentation == .callout ? properties.calloutTailTarget : nil,
          fontSize: font.pointSize
        )
      )
      context.fillPath()
    }

    // Draw text with word wrapping within bounds
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = .byWordWrapping

    let textColor = NSColor(properties.strokeColor)
    var fillAttributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: textColor,
      .paragraphStyle: paragraphStyle,
    ]
    if fontResult.needsSyntheticBold {
      fillAttributes[.strokeColor] = textColor
      fillAttributes[.strokeWidth] = -2.0
    }

    let textBounds = bounds.standardized
    let textRect = AnnotateTextLayout.textRect(
      for: content,
      font: font,
      in: textBounds,
      presentation: properties.textPresentation
    )
    let text = displayText as NSString
    context.saveGState()
    context.clip(to: textBounds)
    if properties.hasTextOutline {
      let outlineWidthPercent = min(max(12.0 + (24.0 / max(font.pointSize, 8.0)) * 4.0, 12.0), 22.0)
      let outlineAttributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .strokeColor: AnnotateTextLayout.outlineColor(for: properties.strokeColor),
        .strokeWidth: outlineWidthPercent,
        .paragraphStyle: paragraphStyle,
      ]
      context.setLineJoin(.round)
      context.setLineCap(.round)
      text.draw(in: textRect, withAttributes: outlineAttributes)
    }
    text.draw(in: textRect, withAttributes: fillAttributes)
    context.restoreGState()
  }

  private func drawWatermark(_ content: String, in bounds: CGRect, properties: AnnotationProperties) {
    let resolvedText = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !resolvedText.isEmpty else { return }

    let visibleBounds = bounds.standardized
    guard visibleBounds.width > 0, visibleBounds.height > 0 else { return }

    let font = NSFontManager.shared.convert(
      AnnotateTextLayout.font(size: properties.fontSize, fontName: properties.fontName),
      toHaveTrait: .boldFontMask
    )
    let alpha = AnnotationProperties.clampedOpacity(properties.opacity)
    let text = resolvedText as NSString
    let attributes = watermarkAttributes(
      font: font,
      color: NSColor(properties.strokeColor).withAlphaComponent(alpha)
    )
    let textSize = text.size(withAttributes: attributes)

    context.saveGState()
    context.clip(to: visibleBounds)

    switch properties.watermarkStyle {
    case .single:
      drawCenteredWatermarkText(
        text,
        textSize: textSize,
        attributes: attributes,
        in: visibleBounds,
        rotationDegrees: properties.rotationDegrees
      )

    case .diagonal:
      drawCenteredWatermarkText(
        text,
        textSize: textSize,
        attributes: attributes,
        in: visibleBounds,
        rotationDegrees: properties.rotationDegrees
      )

    case .tiled:
      drawTiledWatermarkText(
        text,
        textSize: textSize,
        attributes: attributes,
        in: visibleBounds,
        rotationDegrees: properties.rotationDegrees
      )
    }

    context.restoreGState()
  }

  private func watermarkAttributes(font: NSFont, color: NSColor) -> [NSAttributedString.Key: Any] {
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 1.5
    shadow.shadowOffset = .zero
    shadow.shadowColor = NSColor.black.withAlphaComponent(min(color.alphaComponent * 0.35, 0.12))

    return [
      .font: font,
      .foregroundColor: color,
      .kern: font.pointSize * 0.04,
      .shadow: shadow,
    ]
  }

  private func drawCenteredWatermarkText(
    _ text: NSString,
    textSize: CGSize,
    attributes: [NSAttributedString.Key: Any],
    in bounds: CGRect,
    rotationDegrees: CGFloat
  ) {
    context.saveGState()
    context.translateBy(x: bounds.midX, y: bounds.midY)
    context.rotate(by: rotationDegrees * .pi / 180)
    text.draw(
      at: CGPoint(x: -textSize.width / 2, y: -textSize.height / 2),
      withAttributes: attributes
    )
    context.restoreGState()
  }

  private func drawTiledWatermarkText(
    _ text: NSString,
    textSize: CGSize,
    attributes: [NSAttributedString.Key: Any],
    in bounds: CGRect,
    rotationDegrees: CGFloat
  ) {
    let span = hypot(bounds.width, bounds.height)
    let xStep = max(textSize.width + textSize.height * 2.4, 120)
    let yStep = max(textSize.height * 3.4, 72)

    context.saveGState()
    context.translateBy(x: bounds.midX, y: bounds.midY)
    context.rotate(by: rotationDegrees * .pi / 180)

    var y = -span
    while y <= span {
      var x = -span
      while x <= span {
        text.draw(at: CGPoint(x: x - textSize.width / 2, y: y - textSize.height / 2), withAttributes: attributes)
        x += xStep
      }
      y += yStep
    }

    context.restoreGState()
  }

  private func drawEmbeddedImage(
    assetId: UUID,
    annotationId: UUID,
    in bounds: CGRect,
    cropRect: CGRect? = nil
  ) {
    let isInteractive = interactiveEmbeddedImageAnnotationId == annotationId
    let interpolationQuality: CGInterpolationQuality = isInteractive ? .low : .high
    let normalizedCrop = EmbeddedImageCropMath.normalizedOrNil(cropRect)

    if let cgImage = embeddedCGImageProvider?(assetId) {
      let resolvedImage: CGImage
      if let crop = normalizedCrop {
        let pixelRect = EmbeddedImageCropMath.pixelCropRect(
          normalized: crop,
          imageWidth: cgImage.width,
          imageHeight: cgImage.height
        )
        resolvedImage = cgImage.cropping(to: pixelRect) ?? cgImage
      } else {
        resolvedImage = cgImage
      }
      context.saveGState()
      context.interpolationQuality = interpolationQuality
      context.draw(resolvedImage, in: bounds)
      context.restoreGState()
      return
    }

    guard let image = embeddedImageProvider?(assetId) else { return }
    let sourceRect: CGRect
    if let crop = normalizedCrop {
      sourceRect = CGRect(
        x: crop.minX * image.size.width,
        y: (1 - crop.maxY) * image.size.height,
        width: crop.width * image.size.width,
        height: crop.height * image.size.height
      )
    } else {
      sourceRect = CGRect(origin: .zero, size: image.size)
    }
    context.saveGState()
    context.interpolationQuality = interpolationQuality
    image.draw(
      in: bounds,
      from: sourceRect,
      operation: .sourceOver,
      fraction: 1.0
    )
    context.restoreGState()
  }

  private func makeRect(from start: CGPoint, to end: CGPoint) -> CGRect {
    CGRect(
      x: min(start.x, end.x),
      y: min(start.y, end.y),
      width: abs(end.x - start.x),
      height: abs(end.y - start.y)
    )
  }

  private func drawBlur(bounds: CGRect, annotationId: UUID, blurType: BlurType, controlValue: CGFloat) {
    let visibleBounds = bounds.standardized
    guard visibleBounds.width > 0, visibleBounds.height > 0 else { return }

    guard let sourceImage else {
      // Fallback when no source image available
      BlurEffectRenderer.drawBlurPreview(
        in: context,
        region: visibleBounds,
        strokeColor: NSColor.gray.cgColor
      )
      return
    }

    let renderBounds = alignToSourcePixelGrid(visibleBounds, sourceImage: sourceImage)
    let effectValue = blurEffectValue(for: blurType, controlValue: controlValue)
    let shouldAllowApproximateReuse = interactiveBlurAnnotationIds.contains(annotationId)

    context.saveGState()
    context.clip(to: visibleBounds)
    defer { context.restoreGState() }

    // Editor preview path: never do exact work inside draw(). A cache miss schedules
    // async refinement and returns immediately with a friendly placeholder.
    // NOTE: the export path never passes a blurCacheManager, so this main-isolated
    // cache is only touched from the interactive (main-actor) canvas.
    if let cacheManager = blurCacheManager {
      if let cachedImage = MainActor.assumeIsolated({
        cacheManager.getCachedBlur(
          for: annotationId,
          bounds: renderBounds,
          sourceImage: sourceImage,
          blurType: blurType,
          effectValue: effectValue,
          allowApproximateReuse: shouldAllowApproximateReuse,
          renderSynchronously: false,
          quality: shouldAllowApproximateReuse ? .interactive : .settled,
          resolvedSourceCGImage: sourceCGImage
        )
      }) {
        switch blurType {
        case .pixelated:
          context.saveGState()
          context.setAllowsAntialiasing(false)
          context.setShouldAntialias(false)
          context.interpolationQuality = .none
          context.draw(cachedImage, in: renderBounds)
          context.restoreGState()
        case .gaussian, .skeleton, .secureRedact, .hexagonal, .crystallized, .pointillism, .halftone, .tape, .washi:
          context.interpolationQuality = .high
          context.draw(cachedImage, in: renderBounds)
        }
      } else {
        BlurEffectRenderer.drawBlurPlaceholder(in: context, region: visibleBounds)
      }
      return
    }

    // Export/fallback path: render deterministically when no preview cache manager exists.
    switch blurType {
    case .pixelated:
      BlurEffectRenderer.drawPixelatedRegion(
        in: context,
        sourceImage: sourceImage,
        region: renderBounds,
        pixelSize: effectValue
      )
    case .gaussian:
      BlurEffectRenderer.drawGaussianRegion(
        in: context,
        sourceImage: sourceImage,
        region: renderBounds,
        radius: Double(effectValue)
      )
    case .skeleton:
      AnnotateRedactionStyleRenderer.drawSkeletonRegion(
        in: context,
        sourceImage: sourceImage,
        sourceRegion: renderBounds,
        destRegion: renderBounds,
        controlValue: effectValue
      )
    case .secureRedact:
      AnnotateRedactionStyleRenderer.drawSecureRedactRegion(
        in: context,
        sourceImage: sourceImage,
        sourceRegion: renderBounds,
        destRegion: renderBounds,
        controlValue: effectValue
      )
    case .hexagonal:
      BlurEffectRenderer.drawHexagonalRegion(
        in: context,
        sourceImage: sourceImage,
        region: renderBounds,
        scale: Double(effectValue)
      )
    case .crystallized:
      BlurEffectRenderer.drawCrystallizedRegion(
        in: context,
        sourceImage: sourceImage,
        region: renderBounds,
        radius: Double(effectValue)
      )
    case .pointillism:
      BlurEffectRenderer.drawPointillismRegion(
        in: context,
        sourceImage: sourceImage,
        region: renderBounds,
        radius: Double(effectValue)
      )
    case .halftone:
      BlurEffectRenderer.drawHalftoneRegion(
        in: context,
        sourceImage: sourceImage,
        region: renderBounds,
        width: Double(effectValue)
      )
    case .tape:
      BlurEffectRenderer.drawTapeRegion(
        in: context,
        region: renderBounds,
        patternSpacing: effectValue
      )
    case .washi:
      BlurEffectRenderer.drawWashiRegion(
        in: context,
        region: renderBounds,
        patternSpacing: effectValue
      )
    }
  }

  private func alignToSourcePixelGrid(_ rect: CGRect, sourceImage: NSImage) -> CGRect {
    let resolvedCGImage = sourceCGImage ?? sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
    guard sourceImage.size.width > 0,
          sourceImage.size.height > 0,
          let cgImage = resolvedCGImage,
          cgImage.width > 0,
          cgImage.height > 0 else {
      return rect
    }

    let scaleX = CGFloat(cgImage.width) / sourceImage.size.width
    let scaleY = CGFloat(cgImage.height) / sourceImage.size.height
    let minX = floor(rect.minX * scaleX) / scaleX
    let maxX = ceil(rect.maxX * scaleX) / scaleX
    let minY = floor(rect.minY * scaleY) / scaleY
    let maxY = ceil(rect.maxY * scaleY) / scaleY
    let aligned = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    return aligned.standardized
  }

  /// Draw blur preview during drag operation
  func drawBlurPreview(
    start: CGPoint,
    currentPoint: CGPoint,
    strokeColor: Color,
    blurType: BlurType,
    controlValue: CGFloat
  ) {
    let rect = makeRect(from: start, to: currentPoint)
    guard rect.width > 0, rect.height > 0 else { return }

    if (rect.width * rect.height) >= Self.livePreviewFullQualityAreaThreshold {
      BlurEffectRenderer.drawBlurPreview(
        in: context,
        region: rect,
        strokeColor: NSColor(strokeColor).cgColor
      )
      return
    }

    if let sourceImage {
      let effectValue = blurEffectValue(for: blurType, controlValue: controlValue)
      // Show preview based on selected blur type
      switch blurType {
      case .pixelated:
        BlurEffectRenderer.drawPixelatedRegion(
          in: context,
          sourceImage: sourceImage,
          region: rect,
          pixelSize: effectValue
        )
      case .gaussian:
        BlurEffectRenderer.drawGaussianRegion(
          in: context,
          sourceImage: sourceImage,
          region: rect,
          radius: Double(effectValue)
        )
      case .skeleton:
        AnnotateRedactionStyleRenderer.drawSkeletonRegion(
          in: context,
          sourceImage: sourceImage,
          sourceRegion: rect,
          destRegion: rect,
          controlValue: effectValue
        )
      case .secureRedact:
        AnnotateRedactionStyleRenderer.drawSecureRedactRegion(
          in: context,
          sourceImage: sourceImage,
          sourceRegion: rect,
          destRegion: rect,
          controlValue: effectValue
        )
      case .hexagonal:
        BlurEffectRenderer.drawHexagonalRegion(
          in: context,
          sourceImage: sourceImage,
          region: rect,
          scale: Double(effectValue)
        )
      case .crystallized:
        BlurEffectRenderer.drawCrystallizedRegion(
          in: context,
          sourceImage: sourceImage,
          region: rect,
          radius: Double(effectValue)
        )
      case .pointillism:
        BlurEffectRenderer.drawPointillismRegion(
          in: context,
          sourceImage: sourceImage,
          region: rect,
          radius: Double(effectValue)
        )
      case .halftone:
        BlurEffectRenderer.drawHalftoneRegion(
          in: context,
          sourceImage: sourceImage,
          region: rect,
          width: Double(effectValue)
        )
      case .tape:
        BlurEffectRenderer.drawTapeRegion(
          in: context,
          region: rect,
          patternSpacing: effectValue
        )
      case .washi:
        BlurEffectRenderer.drawWashiRegion(
          in: context,
          region: rect,
          patternSpacing: effectValue
        )
      }
    }

    // Draw border indicator
    BlurEffectRenderer.drawBlurPreview(
      in: context,
      region: rect,
      strokeColor: NSColor(strokeColor).cgColor
    )
  }

  private func blurEffectValue(for blurType: BlurType, controlValue: CGFloat) -> CGFloat {
    switch blurType {
    case .pixelated:
      AnnotationProperties.pixelatedBlurSize(for: controlValue)
    case .gaussian:
      AnnotationProperties.gaussianBlurRadius(for: controlValue)
    case .skeleton, .secureRedact:
      AnnotationProperties.clampedControlValue(controlValue)
    case .hexagonal:
      AnnotationProperties.hexagonalScale(for: controlValue)
    case .crystallized:
      AnnotationProperties.crystallizeRadius(for: controlValue)
    case .pointillism:
      AnnotationProperties.pointillismRadius(for: controlValue)
    case .halftone:
      AnnotationProperties.halftoneWidth(for: controlValue)
    case .tape:
      AnnotationProperties.tapePatternSpacing(for: controlValue)
    case .washi:
      AnnotationProperties.washiPatternSpacing(for: controlValue)
    }
  }
}

// MARK: - AnnotationType Extension

extension AnnotationType {
  nonisolated var isHighlight: Bool {
    if case .highlight = self { return true }
    return false
  }
}
