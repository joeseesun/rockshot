//
//  QuickAccessPinAnnotateOverlay.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AppKit、CoreGraphics、QuickAccessPinWindowState 与 L10n.SuperPin。
 * [OUTPUT]: 提供 QuickAccessPinAnnotateOverlay（钉图表面原地快速标注层与轻量玻璃工具条，提交后直接渲染写回钉图）。
 * [POS]: Features/QuickAccess/Components 的就地标注模块，满足"截完即钉、钉完随手画两笔"的零跳转体验。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import SwiftUI

enum QuickAccessPinAnnotateTool: String, CaseIterable, Identifiable {
  case arrow
  case rectangle
  case pen
  case mosaic
  case counter

  var id: String { rawValue }

  var systemName: String {
    switch self {
    case .arrow: return "arrow.up.right"
    case .rectangle: return "rectangle"
    case .pen: return "pencil.line"
    case .mosaic: return "square.grid.3x3.fill"
    case .counter: return "1.circle"
    }
  }

  var title: String {
    switch self {
    case .arrow: return L10n.Annotate.arrowTool
    case .rectangle: return L10n.Annotate.rectangleTool
    case .pen: return L10n.Annotate.pencilTool
    case .mosaic: return L10n.Annotate.blurTool
    case .counter: return L10n.Annotate.counterTool
    }
  }
}

struct QuickAccessPinStroke: Identifiable {
  let id = UUID()
  let tool: QuickAccessPinAnnotateTool
  let color: NSColor
  /// 全部坐标归一化到 [0, 1]（左上角原点），保证任意缩放比下所见即所得。
  var points: [CGPoint]
  var counterNumber: Int = 1
}

struct QuickAccessPinAnnotateOverlay: View {
  @ObservedObject var state: QuickAccessPinWindowState
  let onCommit: (NSImage) -> Void
  let onCancel: () -> Void

  @State private var selectedTool: QuickAccessPinAnnotateTool = .arrow
  @State private var selectedColorIndex = 0
  @State private var strokes: [QuickAccessPinStroke] = []
  @State private var draftStroke: QuickAccessPinStroke?
  @State private var nextCounter = 1

  private static let palette: [(color: NSColor, name: () -> String)] = [
    (NSColor(srgbRed: 0.96, green: 0.26, blue: 0.21, alpha: 1), { L10n.SuperPin.colorRed }),
    (NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1), { L10n.SuperPin.colorOrange }),
    (NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), { L10n.SuperPin.colorGreen }),
    (NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), { L10n.SuperPin.colorBlue }),
    (NSColor.white, { L10n.SuperPin.colorWhite }),
  ]

  private var activeColor: NSColor {
    Self.palette[min(max(selectedColorIndex, 0), Self.palette.count - 1)].color
  }

  var body: some View {
    GeometryReader { proxy in
      let canvasSize = proxy.size
      ZStack(alignment: .bottom) {
        Canvas { context, size in
          for stroke in strokes {
            draw(stroke, in: &context, size: size)
          }
          if let draftStroke {
            draw(draftStroke, in: &context, size: size)
          }
        }
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { value in
              guard canvasSize.width > 1, canvasSize.height > 1 else { return }
              let norm = CGPoint(
                x: min(max(value.location.x / canvasSize.width, 0), 1),
                y: min(max(value.location.y / canvasSize.height, 0), 1)
              )
              if selectedTool == .counter {
                draftStroke = QuickAccessPinStroke(
                  tool: .counter,
                  color: activeColor,
                  points: [norm],
                  counterNumber: nextCounter
                )
              } else if var existing = draftStroke {
                if selectedTool == .pen {
                  existing.points.append(norm)
                } else {
                  if existing.points.count >= 2 {
                    existing.points[1] = norm
                  } else {
                    existing.points.append(norm)
                  }
                }
                draftStroke = existing
              } else {
                draftStroke = QuickAccessPinStroke(
                  tool: selectedTool,
                  color: activeColor,
                  points: [norm, norm],
                  counterNumber: nextCounter
                )
              }
            }
            .onEnded { _ in
              guard let finished = draftStroke else { return }
              draftStroke = nil
              if finished.tool == .counter {
                strokes.append(finished)
                nextCounter += 1
              } else if finished.points.count >= 2 {
                let first = finished.points[0]
                let last = finished.points[finished.points.count - 1]
                if hypot(last.x - first.x, last.y - first.y) > 0.004 || finished.points.count > 3 {
                  strokes.append(finished)
                }
              }
            }
        )

        floatingToolbar
          .padding(.bottom, 10)
      }
    }
    .onReceive(state.quickAnnotateUndoRequested) {
      undoLastStroke()
    }
    .onReceive(state.quickAnnotateCommitRequested) {
      commitAnnotations()
    }
  }

  private func undoLastStroke() {
    if let removed = strokes.popLast(), removed.tool == .counter {
      nextCounter = max(1, nextCounter - 1)
    }
  }

  private func commitAnnotations() {
    guard !strokes.isEmpty else {
      onCancel()
      return
    }
    if let rendered = Self.render(strokes: strokes, onto: state.image) {
      onCommit(rendered)
    } else {
      onCancel()
    }
  }

  private var floatingToolbar: some View {
    HStack(spacing: 6) {
      ForEach(QuickAccessPinAnnotateTool.allCases) { tool in
        Button {
          selectedTool = tool
        } label: {
          Image(systemName: tool.systemName)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(selectedTool == tool ? Color.white : Color.primary)
            .frame(width: 24, height: 24)
            .background(
              Circle().fill(selectedTool == tool ? Color.accentColor : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .tip(tool.title)
      }

      Divider().frame(height: 14)

      HStack(spacing: 4) {
        ForEach(Array(Self.palette.enumerated()), id: \.offset) { index, swatch in
          Button {
            selectedColorIndex = index
          } label: {
            Circle()
              .fill(Color(nsColor: swatch.color))
              .frame(width: 12, height: 12)
              .overlay(
                Circle()
                  .stroke(Color.primary.opacity(selectedColorIndex == index ? 0.9 : 0.25), lineWidth: selectedColorIndex == index ? 2 : 1)
              )
          }
          .buttonStyle(.plain)
          .tip(swatch.name())
        }
      }

      Divider().frame(height: 14)

      Button(action: undoLastStroke) {
        Image(systemName: "arrow.uturn.backward")
          .font(.system(size: 11, weight: .semibold))
          .frame(width: 22, height: 22)
      }
      .buttonStyle(.plain)
      .disabled(strokes.isEmpty)
      .opacity(strokes.isEmpty ? 0.35 : 1)
      .tip("\(L10n.Common.undo)  ⌘Z")

      Button(action: onCancel) {
        Image(systemName: "xmark")
          .font(.system(size: 10, weight: .bold))
          .frame(width: 22, height: 22)
      }
      .buttonStyle(.plain)
      .tip("\(L10n.Common.cancel)  Esc")

      Button(action: commitAnnotations) {
        Image(systemName: "checkmark")
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 24, height: 24)
          .background(Circle().fill(Color.accentColor))
      }
      .buttonStyle(.plain)
      .tip("\(L10n.Common.done)  ↩")
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
    .overlay(
      Capsule(style: .continuous)
        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
    )
    .shadow(color: .black.opacity(0.22), radius: 10, x: 0, y: 4)
  }

  private func draw(_ stroke: QuickAccessPinStroke, in context: inout GraphicsContext, size: CGSize) {
    let color = Color(nsColor: stroke.color)
    let pts = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
    guard let first = pts.first else { return }

    switch stroke.tool {
    case .pen:
      var path = Path()
      path.move(to: first)
      for pt in pts.dropFirst() { path.addLine(to: pt) }
      context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    case .rectangle:
      guard let last = pts.last else { return }
      let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
      context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(color), lineWidth: 2.5)
    case .mosaic:
      guard let last = pts.last else { return }
      let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
      context.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(Color.gray.opacity(0.75)))
      context.stroke(Path(roundedRect: rect, cornerRadius: 5), with: .color(Color.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
    case .arrow:
      guard let last = pts.last else { return }
      var path = Path()
      path.move(to: first)
      path.addLine(to: last)
      let angle = atan2(last.y - first.y, last.x - first.x)
      let headLength: CGFloat = 12
      let headAngle: CGFloat = .pi / 6
      let p1 = CGPoint(x: last.x - headLength * cos(angle - headAngle), y: last.y - headLength * sin(angle - headAngle))
      let p2 = CGPoint(x: last.x - headLength * cos(angle + headAngle), y: last.y - headLength * sin(angle + headAngle))
      path.move(to: last)
      path.addLine(to: p1)
      path.move(to: last)
      path.addLine(to: p2)
      let outlineColor = Color(cgColor: AnnotationRenderer.arrowOutlineColor(for: color))
      context.stroke(path, with: .color(outlineColor), style: StrokeStyle(lineWidth: 2.8 + 2.8, lineCap: .round, lineJoin: .round))
      context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
    case .counter:
      let r: CGFloat = 11
      let circleRect = CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2)
      context.fill(Path(ellipseIn: circleRect), with: .color(color))
      context.stroke(Path(ellipseIn: circleRect), with: .color(.white), lineWidth: 1.5)
      let label = Text("\(stroke.counterNumber)")
        .font(.system(size: 11, weight: .bold))
        .foregroundColor(stroke.color == .white ? .black : .white)
      context.draw(label, at: first, anchor: .center)
    }
  }

  /// 将矢量标注在原生像素分辨率下合成到钉图上（左上角归一化坐标转 CoreGraphics 像素坐标）。
  static func render(strokes: [QuickAccessPinStroke], onto image: NSImage) -> NSImage? {
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let width = cgImage.width
    let height = cgImage.height
    guard width > 0, height > 0 else { return nil }

    let colorSpace = cgImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
    ctx.draw(cgImage, in: fullRect)

    let scale = max(CGFloat(width) / max(image.size.width, 1), 1)
    let w = CGFloat(width)
    let h = CGFloat(height)

    // 翻转到左上角原点绘制，与 SwiftUI Canvas 坐标完全一致
    ctx.saveGState()
    ctx.translateBy(x: 0, y: h)
    ctx.scaleBy(x: 1, y: -1)

    for stroke in strokes {
      let pts = stroke.points.map { CGPoint(x: $0.x * w, y: $0.y * h) }
      guard let first = pts.first else { continue }
      ctx.setStrokeColor(stroke.color.cgColor)
      ctx.setFillColor(stroke.color.cgColor)
      ctx.setLineCap(.round)
      ctx.setLineJoin(.round)

      switch stroke.tool {
      case .pen:
        ctx.setLineWidth(3 * scale)
        ctx.beginPath()
        ctx.move(to: first)
        for pt in pts.dropFirst() { ctx.addLine(to: pt) }
        ctx.strokePath()
      case .rectangle:
        guard let last = pts.last else { continue }
        let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
        ctx.setLineWidth(2.5 * scale)
        let path = CGPath(roundedRect: rect, cornerWidth: 4 * scale, cornerHeight: 4 * scale, transform: nil)
        ctx.addPath(path)
        ctx.strokePath()
      case .mosaic:
        guard let last = pts.last else { continue }
        let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y), width: abs(last.x - first.x), height: abs(last.y - first.y))
        // 不可逆马赛克像素块遮挡
        let blockSize = max(8 * scale, 10)
        let cols = max(1, Int(ceil(rect.width / blockSize)))
        let rows = max(1, Int(ceil(rect.height / blockSize)))
        ctx.saveGState()
        let clipPath = CGPath(roundedRect: rect, cornerWidth: 5 * scale, cornerHeight: 5 * scale, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()
        for r in 0..<rows {
          for c in 0..<cols {
            let shade: CGFloat = ((r + c) % 2 == 0) ? 0.42 : 0.56
            ctx.setFillColor(CGColor(gray: shade, alpha: 0.96))
            ctx.fill(CGRect(x: rect.minX + CGFloat(c) * blockSize, y: rect.minY + CGFloat(r) * blockSize, width: blockSize, height: blockSize))
          }
        }
        ctx.restoreGState()
      case .arrow:
        guard let last = pts.last else { continue }
        let angle = atan2(last.y - first.y, last.x - first.x)
        let headLength = 12 * scale
        let headAngle: CGFloat = .pi / 6
        let arrowPath = CGMutablePath()
        arrowPath.move(to: first)
        arrowPath.addLine(to: last)
        arrowPath.move(to: last)
        arrowPath.addLine(to: CGPoint(x: last.x - headLength * cos(angle - headAngle), y: last.y - headLength * sin(angle - headAngle)))
        arrowPath.move(to: last)
        arrowPath.addLine(to: CGPoint(x: last.x - headLength * cos(angle + headAngle), y: last.y - headLength * sin(angle + headAngle)))

        ctx.saveGState()
        ctx.setStrokeColor(AnnotationRenderer.arrowOutlineColor(for: Color(nsColor: stroke.color)))
        ctx.setLineWidth((2.8 + 2.8) * scale)
        ctx.addPath(arrowPath)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setLineWidth(2.8 * scale)
        ctx.addPath(arrowPath)
        ctx.strokePath()
      case .counter:
        let radius = 11 * scale
        let circleRect = CGRect(x: first.x - radius, y: first.y - radius, width: radius * 2, height: radius * 2)
        ctx.fillEllipse(in: circleRect)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5 * scale)
        ctx.strokeEllipse(in: circleRect)

        let text = "\(stroke.counterNumber)" as NSString
        let font = NSFont.systemFont(ofSize: 11 * scale, weight: .bold)
        let textColor = stroke.color == .white ? NSColor.black : NSColor.white
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let textSize = text.size(withAttributes: attrs)
        let graphics = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        text.draw(
          at: CGPoint(x: first.x - textSize.width / 2, y: first.y - textSize.height / 2),
          withAttributes: attrs
        )
        NSGraphicsContext.restoreGraphicsState()
      }
    }
    ctx.restoreGState()

    guard let outputCG = ctx.makeImage() else { return nil }
    return NSImage(cgImage: outputCG, size: image.size)
  }
}
