//
//  ArrowInspectorIcons.swift
//  Rockshot
//
//  [INPUT]: 依赖 SwiftUI 与 ArrowStyle / ArrowType / ArrowEndpointStyle 模型、LiquidGlassTokens
//  [OUTPUT]: 提供 ArrowPathIcon、ArrowBodyIcon、ArrowOutlineIcon、ArrowEndpointIcon 与 ArrowEndpointPopoverButton
//  [POS]: 箭头检查器（主编辑器浮动检查器 + 区域内标注栏）共用的矢量图标与端点弹出选择器
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

/// 箭头路径形状：直线 / 左弯 / 右弯。三者共用同一对角起终点，方向一目了然。
struct ArrowPathIcon: View {
  let style: ArrowStyle

  var body: some View {
    Path { path in
      let start = CGPoint(x: 2.5, y: 11.5)
      let end = CGPoint(x: 13.5, y: 2.5)
      path.move(to: start)

      let tangentAngle: CGFloat
      switch style {
      case .straight:
        path.addLine(to: end)
        tangentAngle = atan2(end.y - start.y, end.x - start.x)
      case .curvedLeft:
        let control = CGPoint(x: 2.5, y: 2.5)
        path.addQuadCurve(to: end, control: control)
        tangentAngle = atan2(end.y - control.y, end.x - control.x)
      case .curvedRight:
        let control = CGPoint(x: 13.5, y: 11.5)
        path.addQuadCurve(to: end, control: control)
        tangentAngle = atan2(end.y - control.y, end.x - control.x)
      case .elbow:
        let midX = (start.x + end.x) / 2
        path.addLine(to: CGPoint(x: midX, y: start.y))
        path.addLine(to: CGPoint(x: midX, y: end.y))
        path.addLine(to: end)
        tangentAngle = 0
      case .polyline:
        let p1 = CGPoint(x: 5.5, y: 4.5)
        let p2 = CGPoint(x: 9.5, y: 10.5)
        path.addLine(to: p1)
        path.addLine(to: p2)
        path.addLine(to: end)
        tangentAngle = atan2(end.y - p2.y, end.x - p2.x)
      }

      addOpenArrowhead(to: &path, tip: end, angle: tangentAngle, wingLength: 4.5)
    }
    .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
    .frame(width: 16, height: 14)
  }
}

/// 箭头本体样式：经典细线 / 渐宽实心。全部采用直线对角，不与弯曲方向混淆。
struct ArrowBodyIcon: View {
  let type: ArrowType

  var body: some View {
    Group {
      switch type {
      case .classic:
        Path { path in
          let start = CGPoint(x: 2.5, y: 11.5)
          let end = CGPoint(x: 13.5, y: 2.5)
          path.move(to: start)
          path.addLine(to: end)
          addOpenArrowhead(to: &path, tip: end, angle: atan2(end.y - start.y, end.x - start.x), wingLength: 4.6)
        }
        .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

      case .tapered:
        taperedArrowIconPath(
          start: CGPoint(x: 2.0, y: 12.0),
          tip: CGPoint(x: 14.0, y: 2.0),
          neckDistance: 5.2,
          tailHalf: 0.7,
          neckHalf: 2.0,
          wingHalf: 4.3
        )
        .fill()
      }
    }
    .frame(width: 16, height: 14)
  }
}

/// 箭头自动对比描边开关图标：外层清晰描边环绕内层实心箭头，明暗模式下均可直觉识别。
struct ArrowOutlineIcon: View {
  let isActive: Bool

  var body: some View {
    ZStack {
      taperedArrowIconPath(
        start: CGPoint(x: 1.8, y: 12.2),
        tip: CGPoint(x: 14.2, y: 1.8),
        neckDistance: 5.6,
        tailHalf: 1.2,
        neckHalf: 2.6,
        wingHalf: 4.9
      )
      .stroke(style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round))
      .opacity(isActive ? 0.95 : 0.72)

      taperedArrowIconPath(
        start: CGPoint(x: 3.3, y: 10.9),
        tip: CGPoint(x: 12.2, y: 3.5),
        neckDistance: 3.9,
        tailHalf: 0.45,
        neckHalf: 1.15,
        wingHalf: 2.6
      )
      .fill()
      .opacity(isActive ? 0.95 : 0.65)
    }
    .frame(width: 16, height: 14)
  }
}

private func taperedArrowIconPath(
  start: CGPoint,
  tip: CGPoint,
  neckDistance: CGFloat,
  tailHalf: CGFloat,
  neckHalf: CGFloat,
  wingHalf: CGFloat
) -> Path {
  Path { path in
    let dx = tip.x - start.x
    let dy = tip.y - start.y
    let length = hypot(dx, dy)
    let dir = CGPoint(x: dx / length, y: dy / length)
    let perp = CGPoint(x: -dir.y, y: dir.x)

    let neck = CGPoint(x: tip.x - dir.x * neckDistance, y: tip.y - dir.y * neckDistance)

    path.move(to: CGPoint(x: start.x + perp.x * tailHalf, y: start.y + perp.y * tailHalf))
    path.addLine(to: CGPoint(x: neck.x + perp.x * neckHalf, y: neck.y + perp.y * neckHalf))
    path.addLine(to: CGPoint(x: neck.x + perp.x * wingHalf, y: neck.y + perp.y * wingHalf))
    path.addLine(to: tip)
    path.addLine(to: CGPoint(x: neck.x - perp.x * wingHalf, y: neck.y - perp.y * wingHalf))
    path.addLine(to: CGPoint(x: neck.x - perp.x * neckHalf, y: neck.y - perp.y * neckHalf))
    path.addLine(to: CGPoint(x: start.x - perp.x * tailHalf, y: start.y - perp.y * tailHalf))
    path.closeSubpath()
  }
}

/// 箭头端点装饰示意图：`isStart` 在左侧画端点（◀— / ●—），终点在右侧（—▶ / —●）。
struct ArrowEndpointIcon: View {
  let style: ArrowEndpointStyle
  let isStart: Bool

  var body: some View {
    ZStack {
      Path { path in
        switch style {
        case .none:
          path.move(to: CGPoint(x: 2, y: 7))
          path.addLine(to: CGPoint(x: 14, y: 7))
        case .arrow:
          if isStart {
            path.move(to: CGPoint(x: 6.5, y: 7))
            path.addLine(to: CGPoint(x: 14, y: 7))
          } else {
            path.move(to: CGPoint(x: 2, y: 7))
            path.addLine(to: CGPoint(x: 9.5, y: 7))
          }
        case .circle:
          if isStart {
            path.move(to: CGPoint(x: 6.5, y: 7))
            path.addLine(to: CGPoint(x: 14, y: 7))
          } else {
            path.move(to: CGPoint(x: 2, y: 7))
            path.addLine(to: CGPoint(x: 9.5, y: 7))
          }
        }
      }
      .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round))

      switch style {
      case .none:
        EmptyView()
      case .arrow:
        Path { path in
          if isStart {
            path.move(to: CGPoint(x: 1.5, y: 7))
            path.addLine(to: CGPoint(x: 7.5, y: 3.5))
            path.addLine(to: CGPoint(x: 7.5, y: 10.5))
          } else {
            path.move(to: CGPoint(x: 14.5, y: 7))
            path.addLine(to: CGPoint(x: 8.5, y: 3.5))
            path.addLine(to: CGPoint(x: 8.5, y: 10.5))
          }
          path.closeSubpath()
        }
        .fill()
      case .circle:
        Path { path in
          let centerX: CGFloat = isStart ? 4.3 : 11.7
          path.addEllipse(in: CGRect(x: centerX - 2.6, y: 7 - 2.6, width: 5.2, height: 5.2))
        }
        .fill()
      }
    }
    .frame(width: 16, height: 14)
  }
}

/// 紧凑的端点选择按钮：图标带小箭头，点击展开文字+图标列表，避免一排塞 6 个小按钮。
struct ArrowEndpointPopoverButton: View {
  let title: String
  @Binding var selection: ArrowEndpointStyle
  let isStart: Bool
  let height: CGFloat

  @State private var showsPopover = false

  var body: some View {
    Button {
      showsPopover.toggle()
    } label: {
      HStack(spacing: 3) {
        ArrowEndpointIcon(style: selection, isStart: isStart)
        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .semibold))
          .foregroundColor(.secondary)
      }
      .foregroundColor(LiquidGlassTokens.inkPrimary)
      .frame(width: 36, height: height)
      .liquidGlassControl(isActive: showsPopover, activeGlassTint: nil)
    }
    .buttonStyle(.plain)
    .tip("\(title): \(selection.displayName)")
    .accessibilityLabel("\(title): \(selection.displayName)")
    .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.system(size: 10, weight: .semibold))
          .foregroundColor(.secondary)
          .padding(.horizontal, 8)
          .padding(.top, 4)
          .padding(.bottom, 2)

        ForEach(ArrowEndpointStyle.allCases) { head in
          Button {
            selection = head
            showsPopover = false
          } label: {
            HStack(spacing: 8) {
              ArrowEndpointIcon(style: head, isStart: isStart)
              Text(head.displayName)
                .font(.system(size: 12))
              Spacer(minLength: 10)
              if selection == head {
                Image(systemName: "checkmark")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundColor(.accentColor)
              }
            }
            .foregroundColor(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(minWidth: 112, alignment: .leading)
            .background(
              Radius.rect(Radius.controlXS)
                .fill(selection == head ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(6)
    }
  }
}

private func addOpenArrowhead(to path: inout Path, tip: CGPoint, angle: CGFloat, wingLength: CGFloat) {
  let spread: CGFloat = .pi * 0.78
  let left = CGPoint(x: tip.x + cos(angle + spread) * wingLength, y: tip.y + sin(angle + spread) * wingLength)
  let right = CGPoint(x: tip.x + cos(angle - spread) * wingLength, y: tip.y + sin(angle - spread) * wingLength)
  path.move(to: left)
  path.addLine(to: tip)
  path.addLine(to: right)
}
