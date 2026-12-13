//
//  Replay CoreText pages through the same burst API as manual capture.
//  The reference image comes from a single crop of the original document.
//  No screen-recording permission, app process, or external fixtures required.
//

import AppKit
import CoreText
import Foundation

private let colorSpace = CGColorSpaceCreateDeviceRGB()
private let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
private let viewport = 820

private func context(_ width: Int, _ height: Int) -> CGContext {
  let c = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
    bitmapInfo: bitmapInfo
  )!
  c.interpolationQuality = .none
  return c
}

private func color(_ rgb: Int) -> CGColor {
  CGColor(
    colorSpace: colorSpace,
    components: [CGFloat(rgb >> 16) / 255, CGFloat((rgb >> 8) & 255) / 255, CGFloat(rgb & 255) / 255, 1]
  )!
}

private func fill(_ c: CGContext, _ rgb: Int, _ x: Int, _ top: Int, _ w: Int, _ h: Int, _ radius: Int = 0) {
  let rect = CGRect(x: x, y: c.height - top - h, width: w, height: h)
  c.setFillColor(color(rgb))
  if radius > 0 {
    c.addPath(CGPath(roundedRect: rect, cornerWidth: CGFloat(radius), cornerHeight: CGFloat(radius), transform: nil))
    c.fillPath()
  } else {
    c.fill(rect)
  }
}

private func line(
  _ c: CGContext, _ s: String, _ x: Int, _ baseline: Int, _ pt: Int, _ rgb: Int = 0x212C38, _ bold: Bool = false
) {
  let f = NSFont.systemFont(ofSize: CGFloat(pt), weight: bold ? .semibold : .regular)
  let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor(cgColor: color(rgb))!])
  c.textPosition = CGPoint(x: x, y: c.height - baseline)
  CTLineDraw(CTLineCreateWithAttributedString(a), c)
}

private enum Page: String, CaseIterable { case article, cards, table, duplicate }

private func makePage(_ mode: Page) -> CGImage {
  let w = 1080
  let h = 9200
  let c = context(w, h)
  fill(c, mode == .cards ? 0xEFF2F5 : 0xFFFFFF, 0, 0, w, h)
  let subjects = [
    "山间的邮递员", "沿途的灯塔", "周末的海风", "早市的第一班车", "图书馆里的夏日", "从天台看日落", "雨后的轨道", "走过安静的小巷", "水边的散步路线", "高楼之间的晨雾",
    "新的轮渡班次", "森林修复札记", "沙丘与大海", "一站一景的旅程", "清晨开放的面馆", "旧街的居民",
  ]
  let parts = [
    "傍晚，铺子前排起了长队，从门口一直排到街角。屋里的热气冲出窗子，连招牌都被水汽盖住了。",
    "We marked the ferry terminal on a paper map and asked the driver where the last bus turned around.",
    "沿河走了十来分钟，一路经过菜场、老书店和居民楼。前面的路窄了，车子也只好慢了下来。",
    "A shopkeeper had moved a wooden bench out onto the pavement. The keys were still in the front door.",
    "这条支线原来只在早晚高峰运行，现在每天有十几班车。收班前最后一趟还会绕到码头接人。",
    "One neighbour told me he had walked across this bridge every morning since his first week at school.",
    "午后的阳光正好照进车厢，玻璃上映出一串街道的名字。车走了不远，就到了老城南边的终点。",
    "By the time we reached the station the sun was gone. Three bicycles remained against the west wall.",
    "骑车的人从北边的小巷拐进来，路边的几只麻雀接连飞起来。码头已经亮了灯，船还没到。",
    "The timetable displayed two extra sailings, one at sunrise and another after the evening rush.",
    "从起点站往北看，能看见远处山坡上的水塔。下雨的日子，它会完全消失在一片灰白的雾里。",
    "The next train brought a dozen passengers. Only the youngest two stopped for ice cream on the way.",
  ]
  var y = 12
  var i = 0
  // Use a fixed selection sequence, including lines that repeat within one viewport.
  var seed: UInt64 = 42
  func pick(_ list: [String]) -> String {
    seed = seed &* 6_364_136_223_846_793_005 &+ 12345
    return list[Int(seed >> 33) % list.count]
  }
  while y < h {
    let heading = pick(subjects)
    switch mode {
    case .article:
      line(c, "第 \(i + 1) 节　\(heading)", 44, y + 34, 25, 0x141A22, true)
      let count = 3 + (i * 17) % 5
      for j in 0..<count {
        line(c, pick(parts), 44, y + 74 + 31 * j, 18)
      }
      y += 88 + count * 31
    case .cards:
      fill(c, 0xFFFFFF, 18, y, w - 36, 154, 16)
      fill(c, [0x175DC3, 0x1C8965, 0xCC6842, 0x8466BB][i % 4], 40, y + 16, 34, 34, 17)
      line(c, String((i + 1) % 10), 52, y + 39, 15, 0xFFFFFF, true)
      line(c, "\(heading)　·　步行手记 \(120 + i)", 88, y + 40, 19, 0x141A22, true)
      line(c, String(format: "2026-12-%02d　%02d:%02d", i % 27 + 1, i % 24, (i * 7) % 60), w - 228, y + 40, 15, 0x536479)
      line(c, pick(parts), 42, y + 80, 17)
      line(c, pick(parts), 42, y + 108, 17)
      line(c, "收藏　   回复 \(7 * i + 5)　   进度 \(i + 2)/120　   查看详情", 42, y + 136, 14, 0x2364C2)
      y += 166
    case .table, .duplicate:
      let key = mode == .duplicate ? 0 : i
      if i % 2 == 0 { fill(c, 0xF1F5F9, 0, y, w, 44) }
      line(c, String(format: "RK-%06d", 4000 + key), 24, y + 28, 16)
      line(c, "采集任务　\(key % 12 + 1)", 222, y + 28, 16)
      line(c, "处理完成", 438, y + 28, 16, 0x1C8965)
      line(c, String(format: "2026-12-%02d %02d:%02d", key % 27 + 1, key % 24, (key * 7) % 60), 678, y + 28, 16)
      line(c, String(format: "¥ %.2f", 12 + Double(key * 23) / 17), 925, y + 28, 16)
      y += 44
    }
    i += 1
  }
  let page = c.makeImage()!
  if mode == .duplicate {
    // Ensure the first viewport is periodic too, including its top margin.
    func crop(_ y: Int) -> CGImage { page.cropping(to: CGRect(x: 0, y: y, width: w, height: viewport))! }
    precondition(Difference(crop(0), crop(88)).pixels == 0)
  }
  return page
}

// Each group holds absolute offsets sampled between commits. Only the last
// group is settled. The wheel estimate can be unavailable or wildly off.
private struct Scenario {
  enum Hint {
    case measured, unavailable
    case fixed(Int)
  }

  let name: String
  let groups: [[Int]]
  let hint: Hint
  let expected: [Int]

  init(_ name: String, _ groups: [[Int]], hint: Hint = .measured, expected: [Int]? = nil) {
    self.name = name
    self.groups = groups
    self.hint = hint
    self.expected = expected ?? groups.map { $0.last! }
    precondition(self.expected.count == groups.count && !groups.isEmpty)
  }

  static let regular = [
    Scenario(
      "normal",
      [
        [39, 84, 129], [185, 226, 270], [303, 378, 431], [488, 517, 593],
        [653, 716, 774], [803, 894, 951], [1000, 1047, 1124], [1185, 1239, 1290],
      ]),
    Scenario("fast", [[46], [643], [1240], [1801], [2410], [3072]], hint: .fixed(66)),
    Scenario(
      "burst", [[311, 648, 1090, 1410, 1833, 2280, 2740, 3150], [3502, 3873, 4204, 4615, 5077, 5586]],
      hint: .unavailable),
    Scenario("jump", [[440, 1054, 1682, 2235, 2799, 3344, 3902, 4530, 5092, 5710, 6210, 6800]]),
    Scenario("tail", [[118], [122], [123]], hint: .unavailable),
    Scenario("gap", [[2230, 2750, 2940]], hint: .unavailable, expected: [0]),
    Scenario("gapFast", [[2345, 2890, 3540]], expected: [0]),
    Scenario("gapRecover", [[2897], [226, 450, 722, 1000]], hint: .unavailable, expected: [0, 1000]),
    Scenario("short", [[676], [1352], [2028], [2704]], hint: .fixed(62)),
  ]

  // Every pair of table rows is identical. No displacement can be inferred
  // without a prior, even when a large region matches the previous frame.
  static let ambiguous = [
    Scenario("periodic", [[157, 327, 591]], hint: .unavailable, expected: [0]),
    Scenario("periodicGap", [[1234, 2708]], hint: .unavailable, expected: [0]),
  ]
}

private struct Difference {
  var rows = 0
  var pixels = 0
  var first = -1

  init(_ actual: CGImage, _ expected: CGImage) {
    let a = ScrollAccuracyRGBA(cgImage: actual)!
    let b = ScrollAccuracyRGBA(cgImage: expected)!
    precondition(a.width == b.width)
    let common = min(a.height, b.height)
    rows = abs(a.height - b.height)
    pixels = rows * a.width
    a.pixels.withUnsafeBytes { lhs in
      b.pixels.withUnsafeBytes { rhs in
        let l = lhs.bindMemory(to: UInt32.self)
        let r = rhs.bindMemory(to: UInt32.self)
        for row in 0..<common {
          let start = row * a.width
          guard memcmp(l.baseAddress! + start, r.baseAddress! + start, a.bytesPerRow) != 0 else { continue }
          if first < 0 { first = row }
          rows += 1
          for i in start..<(start + a.width) where l[i] != r[i] { pixels += 1 }
        }
      }
    }
    if first < 0 && rows > 0 { first = common }
  }
}

private func milliseconds(_ value: Double) -> String { String(format: "%.1fms", value * 1_000) }

private func run(_ page: Page, _ source: CGImage, _ scenario: Scenario, sticky: Bool) -> Bool {
  let width = source.width
  let header = sticky ? 54 : 0
  let footer = sticky ? 38 : 0
  func frame(_ offset: Int, _ height: Int = viewport) -> CGImage {
    let rows = height - header - footer
    let img = source.cropping(to: CGRect(x: 0, y: offset, width: width, height: rows))!
    if !sticky { return img }
    let c = context(width, height)
    c.draw(img, in: CGRect(x: 0, y: footer, width: width, height: rows))
    fill(c, 0x293447, 0, 0, width, header)
    line(c, "旅行 · 走访日志　　　　文档　　　　数据　　　　共享", 19, 34, 18, 0xFFFFFF, true)
    fill(c, 0xD8E0EA, 0, height - footer, width, footer)
    line(c, "返回上一页　　　　上次同步　10:32　　　　全部记录均已保存", 17, height - 12, 15, 0x516279)
    return c.makeImage()!
  }

  let clock = ProcessInfo.processInfo
  let label = "\(page.rawValue)-\(sticky ? "sticky" : "plain")-\(scenario.name)"
  let stitcher = ScrollingCaptureStitcher()
  _ = stitcher.start(with: frame(0))
  var duration = 0.0
  var trace = [String]()
  var flags = [String]()
  for (index, batch) in scenario.groups.enumerated() {
    let frames = batch.map { frame($0) }
    let previous = stitcher.outputHeight - viewport
    let hint: Int?
    switch scenario.hint {
    case .measured: hint = previous - batch.last!
    case .unavailable: hint = nil
    case .fixed(let delta): hint = -delta
    }
    let settled = index == scenario.groups.count - 1
    let start = clock.systemUptime
    let result = stitcher.appendBurst(
      frames, maxOutputHeight: 32_768, expectedSignedDeltaPixels: hint, settled: settled
    )
    let elapsed = clock.systemUptime - start
    duration += elapsed
    let offset = stitcher.outputHeight - viewport
    let anchor = result.acceptedIndex.map { batch[$0] } ?? previous
    if offset != anchor { flags.append("wrong-anchor=\(anchor) got=\(offset)") }
    // A live 4 px movement can be deferred. Once settled, include the very last pixel.
    let target = scenario.expected[index]
    let deferred = !settled && offset == previous && (1...4).contains(target - previous)
    if !deferred && offset != target { flags.append("short=\(target - offset)") }
    let path = result.update?.alignmentDebug?.path.rawValue ?? "none"
    trace.append("\(batch.last!):\(offset)@\(result.acceptedIndex ?? -1)/\(path)/\(milliseconds(elapsed))")
  }
  let start = clock.systemUptime
  guard let output = stitcher.mergedImage() else {
    print("FAIL \(label) missing merged image \(trace.joined(separator: " "))")
    return false
  }
  let render = clock.systemUptime - start
  let expected = frame(0, viewport + scenario.expected.last!)
  let diff = Difference(output, expected)
  let ok = diff.pixels == 0 && flags.isEmpty
  let summary =
    "\(ok ? "OK" : "FAIL") \(label) height=\(output.height)/\(expected.height)"
    + " pixels=\(diff.pixels == 0 ? "exact" : "mismatch") diffRows=\(diff.rows)"
    + " first=\(diff.first) diffPixels=\(diff.pixels)"
    + " stitch=\(milliseconds(duration)) render=\(milliseconds(render))"
  print(([summary] + trace + flags).joined(separator: " "))
  fflush(stdout)
  return ok
}

@main
private struct Replay {
  static func main() {
    let args = CommandLine.arguments.dropFirst()
    let pages = Page.allCases.map { "p=" + $0.rawValue }
    let scenarios = (Scenario.regular + Scenario.ambiguous).map { "s=" + $0.name }
    let usage = """
      ./scripts/run-scrolling-capture-text-replay.sh [p=PAGE ...] [s=SCENARIO ...]
        \(pages.joined(separator: " "))
        \(scenarios.joined(separator: " "))
      Per burst: target:actual@acceptedIndex/path/time. Index -1 means rejected.
      """
    if args.contains("--help") {
      print(usage)
      return
    }
    if !Set(args).isSubset(of: pages + scenarios) {
      print(usage)
      exit(2)
    }
    func selected(_ key: String, _ value: String) -> Bool {
      !args.contains(where: { $0.hasPrefix(key) }) || args.contains(key + value)
    }
    var total = 0
    var failed = 0
    for page in Page.allCases where selected("p=", page.rawValue) {
      let tests = (page == .duplicate ? Scenario.ambiguous : Scenario.regular).filter { selected("s=", $0.name) }
      guard !tests.isEmpty else { continue }
      let doc = makePage(page)
      for sticky in [false, true] {
        for test in tests {
          let ok = autoreleasepool { run(page, doc, test, sticky: sticky) }
          total += 1
          if !ok { failed += 1 }
        }
      }
    }
    guard total > 0 else {
      print("No matching cases.\n" + usage)
      exit(2)
    }
    print("\(total - failed)/\(total) passed")
    if failed > 0 { exit(1) }
  }
}
