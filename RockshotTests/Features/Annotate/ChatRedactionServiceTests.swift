//
//  ChatRedactionServiceTests.swift
//  RockshotTests
//
/**
 * [INPUT]: 依赖 XCTest、AppKit、CoreGraphics 与 @testable import Rockshot。
 * [OUTPUT]: 提供 ChatRedactionServiceTests 单元测试套件（覆盖微信群聊真人头像 + 动物/几何非人脸头像 + 发送者灰色昵称识别、
 *           居中时间戳与聊天气泡正文保护、高斯头像模糊 + 骨架条昵称打码及单步 ⌘Z 撤销）。
 * [POS]: 微信/飞书/IM 聊天隐私一键脱敏的全链路自动化验收门禁。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import XCTest
@testable import Rockshot

@MainActor
final class ChatRedactionServiceTests: XCTestCase {
  private static var retainedStates: [AnnotateState] = []

  private func makeState() -> AnnotateState {
    let state = AnnotateState(defaults: UserDefaultsFactory.make())
    Self.retainedStates.append(state)
    return state
  }

  private struct SyntheticWeChatFixture {
    let image: NSImage
    let imageSize: CGSize
    // Expected annotate-space (bottom-left) rects for verification
    let topTimestampAnnotateRect: CGRect
    let midTimestampAnnotateRect: CGRect
    let portraitAvatarAnnotateRect: CGRect
    let animalAvatarAnnotateRect: CGRect
    let rightAvatarAnnotateRect: CGRect
    let makoNicknameAnnotateRect: CGRect
    let liuCongNicknameAnnotateRect: CGRect
    let bubble1AnnotateRect: CGRect
    let bubble2AnnotateRect: CGRect
    let bubble3AnnotateRect: CGRect
  }

  /// Builds a realistic 420×560pt (@2x = 840×1120px) WeChat group-chat screenshot in top-left layout:
  /// - Uniform `#EDEDED` chat background
  /// - Centered timestamps (`昨天 00:07`, `星期四 23:43`)
  /// - Left portrait avatar + grey nickname `Mako` + white speech bubble
  /// - Left cat/lynx geometric non-face avatar + grey nickname `刘聪 NLP` + white speech bubble
  /// - Right sender avatar + green `#95EC69` speech bubble (no nickname above self message)
  private func makeSyntheticWeChatGroupChat() throws -> SyntheticWeChatFixture {
    let size = CGSize(width: 420, height: 560)
    let scale: CGFloat = 2.0
    let rep = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(size.width * scale),
      pixelsHigh: Int(size.height * scale),
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ))
    rep.size = size

    // Helper converting top-left rect -> bottom-left AppKit/annotate rect
    func bl(_ topLeft: CGRect) -> CGRect {
      CGRect(
        x: topLeft.minX,
        y: size.height - topLeft.maxY,
        width: topLeft.width,
        height: topLeft.height
      )
    }

    let topTS = CGRect(x: 168, y: 26, width: 84, height: 18)
    let portraitAvatar = CGRect(x: 16, y: 74, width: 40, height: 40)
    let makoNick = CGRect(x: 68, y: 74, width: 48, height: 16)
    let bubble1 = CGRect(x: 68, y: 96, width: 224, height: 44)

    let animalAvatar = CGRect(x: 16, y: 176, width: 40, height: 40)
    let liuNick = CGRect(x: 68, y: 176, width: 84, height: 16)
    let bubble2 = CGRect(x: 68, y: 198, width: 238, height: 44)

    let midTS = CGRect(x: 158, y: 278, width: 104, height: 18)

    let rightAvatar = CGRect(x: 364, y: 332, width: 40, height: 40)
    let bubble3 = CGRect(x: 162, y: 332, width: 190, height: 44)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // 1. Uniform WeChat #EDEDED chat canvas
    NSColor(srgbRed: 0.929, green: 0.929, blue: 0.929, alpha: 1).setFill()
    NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()

    // 2. Centered timestamps (grey text on #EDEDED)
    let tsAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .regular),
      .foregroundColor: NSColor(srgbRed: 0.56, green: 0.56, blue: 0.56, alpha: 1),
    ]
    ("昨天 00:07" as NSString).draw(in: bl(topTS), withAttributes: tsAttrs)
    ("星期四 23:43" as NSString).draw(in: bl(midTS), withAttributes: tsAttrs)

    // 3. Avatar 1: Multi-tone portrait avatar (warm sky background + dark hair + peach face + shoulders)
    let av1BL = bl(portraitAvatar)
    NSGraphicsContext.current?.saveGraphicsState()
    NSBezierPath(roundedRect: av1BL, xRadius: 5, yRadius: 5).addClip()
    NSColor(srgbRed: 0.24, green: 0.45, blue: 0.72, alpha: 1).setFill()
    NSBezierPath(rect: av1BL).fill()
    // Shoulders
    NSColor(srgbRed: 0.16, green: 0.20, blue: 0.30, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: av1BL.minX + 4, y: av1BL.minY - 8, width: 32, height: 22)).fill()
    // Hair + head
    NSColor(srgbRed: 0.14, green: 0.11, blue: 0.10, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: av1BL.minX + 9, y: av1BL.minY + 13, width: 22, height: 23)).fill()
    NSColor(srgbRed: 0.94, green: 0.76, blue: 0.65, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: av1BL.minX + 11, y: av1BL.minY + 12, width: 18, height: 19)).fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    // 4. Avatar 2: Cat / Lynx geometric non-face avatar (amber/teal stripes + pointed cat ears, zero human face!)
    let av2BL = bl(animalAvatar)
    NSGraphicsContext.current?.saveGraphicsState()
    NSBezierPath(roundedRect: av2BL, xRadius: 5, yRadius: 5).addClip()
    NSColor(srgbRed: 0.18, green: 0.36, blue: 0.34, alpha: 1).setFill()
    NSBezierPath(rect: av2BL).fill()
    // Cat ears + head polygon
    let catPath = NSBezierPath()
    catPath.move(to: CGPoint(x: av2BL.minX + 7, y: av2BL.minY + 8))
    catPath.line(to: CGPoint(x: av2BL.minX + 9, y: av2BL.maxY - 5))
    catPath.line(to: CGPoint(x: av2BL.minX + 17, y: av2BL.maxY - 12))
    catPath.line(to: CGPoint(x: av2BL.maxX - 17, y: av2BL.maxY - 12))
    catPath.line(to: CGPoint(x: av2BL.maxX - 9, y: av2BL.maxY - 5))
    catPath.line(to: CGPoint(x: av2BL.maxX - 7, y: av2BL.minY + 8))
    catPath.close()
    NSColor(srgbRed: 0.88, green: 0.58, blue: 0.22, alpha: 1).setFill()
    catPath.fill()
    // Emerald cat eyes
    NSColor(srgbRed: 0.15, green: 0.88, blue: 0.55, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: av2BL.minX + 12, y: av2BL.minY + 16, width: 5, height: 5)).fill()
    NSBezierPath(ovalIn: CGRect(x: av2BL.maxX - 17, y: av2BL.minY + 16, width: 5, height: 5)).fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    // 5. Avatar 3: Right-side geometric brand avatar
    let av3BL = bl(rightAvatar)
    NSColor(srgbRed: 0.32, green: 0.28, blue: 0.78, alpha: 1).setFill()
    NSBezierPath(roundedRect: av3BL, xRadius: 5, yRadius: 5).fill()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: av3BL.insetBy(dx: 10, dy: 10)).fill()

    // 6. Sender nicknames in muted grey (#787878) directly on #EDEDED above bubbles
    let nickAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .regular),
      .foregroundColor: NSColor(srgbRed: 0.46, green: 0.46, blue: 0.46, alpha: 1),
    ]
    ("Mako" as NSString).draw(in: bl(makoNick), withAttributes: nickAttrs)
    ("刘聪 NLP" as NSString).draw(in: bl(liuNick), withAttributes: nickAttrs)

    // 7. Speech bubbles (#FFFFFF incoming, #95EC69 outgoing) with crisp dark body text
    let bodyAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 15, weight: .regular),
      .foregroundColor: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1),
    ]

    NSColor.white.setFill()
    NSBezierPath(roundedRect: bl(bubble1), xRadius: 6, yRadius: 6).fill()
    ("下午三点评审新版本设计稿" as NSString).draw(
      in: bl(bubble1.insetBy(dx: 12, dy: 11)),
      withAttributes: bodyAttrs
    )

    NSColor.white.setFill()
    NSBezierPath(roundedRect: bl(bubble2), xRadius: 6, yRadius: 6).fill()
    ("收到，测试数据已经准备好" as NSString).draw(
      in: bl(bubble2.insetBy(dx: 12, dy: 11)),
      withAttributes: bodyAttrs
    )

    NSColor(srgbRed: 0.584, green: 0.925, blue: 0.412, alpha: 1).setFill()
    NSBezierPath(roundedRect: bl(bubble3), xRadius: 6, yRadius: 6).fill()
    ("太棒了准时开始" as NSString).draw(
      in: bl(bubble3.insetBy(dx: 12, dy: 11)),
      withAttributes: bodyAttrs
    )

    NSGraphicsContext.restoreGraphicsState()

    let nsImage = NSImage(size: size)
    nsImage.addRepresentation(rep)

    return SyntheticWeChatFixture(
      image: nsImage,
      imageSize: size,
      topTimestampAnnotateRect: bl(topTS),
      midTimestampAnnotateRect: bl(midTS),
      portraitAvatarAnnotateRect: bl(portraitAvatar),
      animalAvatarAnnotateRect: bl(animalAvatar),
      rightAvatarAnnotateRect: bl(rightAvatar),
      makoNicknameAnnotateRect: bl(makoNick),
      liuCongNicknameAnnotateRect: bl(liuNick),
      bubble1AnnotateRect: bl(bubble1),
      bubble2AnnotateRect: bl(bubble2),
      bubble3AnnotateRect: bl(bubble3)
    )
  }

  func testWeChatGroupChat_redactsPortraitAndAnimalAvatarsAndGreyNicknamesWhilePreservingBubblesAndTimestamps() async throws {
    let fixture = try makeSyntheticWeChatGroupChat()

    let result = try await AnnotateChatRedactionService.detectChatElements(
      in: fixture.image,
      preferredLanguageIdentifier: "zh-Hans"
    )

    // 1. Both left avatars (portrait + animal/geometric) AND right avatar must be caught!
    let avatars = result.avatarRegions
    XCTAssertGreaterThanOrEqual(avatars.count, 2)
    XCTAssertTrue(
      avatars.contains { $0.bounds.intersects(fixture.portraitAvatarAnnotateRect) },
      "Portrait avatar must be detected"
    )
    XCTAssertTrue(
      avatars.contains { $0.bounds.intersects(fixture.animalAvatarAnnotateRect) },
      "Animal / non-face geometric avatar must be detected by gutter tile detector"
    )
    XCTAssertTrue(
      avatars.contains { $0.bounds.intersects(fixture.rightAvatarAnnotateRect) },
      "Right-gutter outgoing avatar must be detected"
    )

    // 2. Both grey sender nicknames (`Mako` and `刘聪 NLP`) must be detected!
    let names = result.nameRegions
    XCTAssertEqual(names.count, 2, "Both sender nicknames must be matched (got \(names))")
    XCTAssertTrue(
      names.contains { $0.bounds.intersects(fixture.makoNicknameAnnotateRect) },
      "Nickname 'Mako' must be redacted"
    )
    XCTAssertTrue(
      names.contains { $0.bounds.intersects(fixture.liuCongNicknameAnnotateRect) },
      "Nickname '刘聪 NLP' must be redacted"
    )

    // 3. Centered timestamps (`昨天 00:07`, `星期四 23:43`) and speech-bubble body centers MUST stay untouched!
    let bubbleInteriorCenters = [
      CGPoint(x: fixture.bubble1AnnotateRect.midX, y: fixture.bubble1AnnotateRect.midY),
      CGPoint(x: fixture.bubble2AnnotateRect.midX, y: fixture.bubble2AnnotateRect.midY),
      CGPoint(x: fixture.bubble3AnnotateRect.midX, y: fixture.bubble3AnnotateRect.midY),
    ]
    for region in result.regions {
      XCTAssertFalse(
        region.bounds.intersects(fixture.topTimestampAnnotateRect),
        "Centered timestamp '昨天 00:07' must never be redacted"
      )
      XCTAssertFalse(
        region.bounds.intersects(fixture.midTimestampAnnotateRect),
        "Centered timestamp '星期四 23:43' must never be redacted"
      )
      for center in bubbleInteriorCenters {
        XCTAssertFalse(
          region.bounds.contains(center),
          "Speech-bubble body text must never be redacted"
        )
      }
    }

    // 4. Verify single-undo batch application: .gaussian on avatars, .skeleton on names by default (or .pixelated when blurType == .pixelated).
    let state = makeState()
    state.loadImage(fixture.image)
    state.blurType = .gaussian

    let inserted = state.applyChatRedactionResult(result)
    XCTAssertEqual(inserted, result.count)
    XCTAssertEqual(state.annotations.count, result.count)

    let avatarBlurItems = state.annotations.filter { item in
      avatars.contains { $0.bounds.intersects(item.bounds) }
    }
    let nameBlurItems = state.annotations.filter { item in
      names.contains { $0.bounds.intersects(item.bounds) }
    }
    XCTAssertTrue(avatarBlurItems.allSatisfy { $0.type == .blur(.gaussian) })
    XCTAssertTrue(nameBlurItems.allSatisfy { $0.type == .blur(.skeleton) })

    // Single ⌘Z reverts all avatar + nickname blurs together!
    state.undo()
    XCTAssertTrue(state.annotations.isEmpty)

    // When user's current blurType == .pixelated, nicknames use .pixelated while avatars stay soft .gaussian.
    state.blurType = .pixelated
    _ = state.applyChatRedactionResult(result)
    let pixelatedNameItems = state.annotations.filter { item in
      names.contains { $0.bounds.intersects(item.bounds) }
    }
    XCTAssertTrue(pixelatedNameItems.allSatisfy { $0.type == .blur(.pixelated) })
  }

  func testTimestampFilter_strictlyExcludesChineseAndEnglishChatTimestamps() {
    let pane = CGRect(x: 0, y: 0, width: 420, height: 600)
    let samples = [
      "昨天 00:07",
      "星期四 23:43",
      "12:30",
      "前天 09:05",
      "Yesterday 10:24",
      "以下为新消息",
    ]
    for s in samples {
      let line = AnnotateChatRedactionService.OCRLine(
        text: s,
        topLeftBounds: CGRect(x: 160, y: 200, width: 100, height: 16),
        confidence: 0.99
      )
      XCTAssertTrue(
        AnnotateChatRedactionService.isTimestampOrSystemNotice(line: line, chatPane: pane, imageHeight: 600),
        "Expected '\(s)' to be recognized as timestamp/system notice"
      )
    }
  }

  func testInFlightChatRedactionScan_isCancelledWhenReplacingOrResettingSourceImage() throws {
    let fixture = try makeSyntheticWeChatGroupChat()
    let state = makeState()
    state.loadImage(fixture.image)

    // Start an async chat redaction scan, then immediately replace the source image (as inline area resize does).
    state.autoRedactChat()
    XCTAssertTrue(state.isChatRedactionScanning)
    XCTAssertNotNil(state.chatRedactionRuntime.operationID)

    state.replaceSourceImagePreservingAnnotations(fixture.image)
    XCTAssertFalse(state.isChatRedactionScanning, "Replacing source image must cancel in-flight chat redaction scan")
    XCTAssertNil(state.chatRedactionRuntime.operationID)
    XCTAssertNil(state.chatRedactionRuntime.task)

    // Also verify full base-image reset (`loadImage`) cancels in-flight chat redaction scan.
    state.autoRedactChat()
    XCTAssertTrue(state.isChatRedactionScanning)

    state.loadImage(fixture.image)
    XCTAssertFalse(state.isChatRedactionScanning, "Loading a new base image must cancel in-flight chat redaction scan")
    XCTAssertNil(state.chatRedactionRuntime.operationID)
    XCTAssertNil(state.chatRedactionRuntime.task)
  }

  func testApplyChatRedactionResult_leavesBlocksUnselectedSoSingleBlockCanBeDeletedIndependently() throws {
    let fixture = try makeSyntheticWeChatGroupChat()
    let state = makeState()
    state.loadImage(fixture.image)

    let regions = [
      AnnotateChatRedactionRegion(kind: .avatar, bounds: CGRect(x: 20, y: 20, width: 40, height: 40), confidence: 0.95),
      AnnotateChatRedactionRegion(kind: .avatar, bounds: CGRect(x: 340, y: 20, width: 40, height: 40), confidence: 0.95),
      AnnotateChatRedactionRegion(kind: .nickname, bounds: CGRect(x: 70, y: 40, width: 60, height: 16), confidence: 0.90),
    ]
    let inserted = state.applyChatRedactionResult(AnnotateChatRedactionResult(regions: regions))
    XCTAssertEqual(inserted, 3)
    XCTAssertEqual(state.selectedTool, .selection)
    XCTAssertTrue(
      state.selectedAnnotationIds.isEmpty,
      "Auto-applied chat redactions must not start multi-selected so clicking one block deletes only that block"
    )

    // User selects their own avatar block and deletes only that one block.
    let ownAvatarBlock = try XCTUnwrap(state.annotations.first(where: { $0.bounds.minX > 300 }))
    state.setSelectedAnnotationIds([ownAvatarBlock.id])
    state.deleteSelectedAnnotation()

    XCTAssertEqual(state.annotations.count, 2, "Deleting one selected redaction block must preserve all other blocks")
    XCTAssertFalse(state.annotations.contains(where: { $0.id == ownAvatarBlock.id }))
  }

  func testDetectInlineConversationNames_coversMentionsSystemNoticesQuotesAndKnownNicknames() {
    let pane = CGRect(x: 0, y: 0, width: 420, height: 600)
    let size = CGSize(width: 420, height: 600)
    let lines: [AnnotateChatRedactionService.OCRLine] = [
      .init(text: "@向阳乔木 下午三点一起评审", topLeftBounds: CGRect(x: 70, y: 100, width: 220, height: 18), confidence: 0.96),
      .init(text: "张三撤回了一条消息", topLeftBounds: CGRect(x: 130, y: 150, width: 160, height: 16), confidence: 0.95),
      .init(text: "你拍了拍\"李四\"的肩膀", topLeftBounds: CGRect(x: 120, y: 190, width: 180, height: 16), confidence: 0.95),
      .init(text: "王明：昨天那个方案已经发你了", topLeftBounds: CGRect(x: 70, y: 240, width: 240, height: 18), confidence: 0.94),
      .init(text: "刚才问过刘聪，他也同意这个设计", topLeftBounds: CGRect(x: 70, y: 290, width: 260, height: 18), confidence: 0.94),
      .init(text: "提示：明天准时上线", topLeftBounds: CGRect(x: 70, y: 340, width: 180, height: 18), confidence: 0.94),
      .init(text: "昨天 00:07", topLeftBounds: CGRect(x: 170, y: 390, width: 80, height: 16), confidence: 0.99),
    ]

    let matches = AnnotateChatRedactionService.detectInlineConversationNames(
      ocrLines: lines,
      claimedLineIndices: [],
      knownNicknames: ["刘聪 NLP"],
      chatPane: pane,
      imageSize: size
    )

    // Expect hits on: @向阳乔木, 张三, 李四, 王明, 刘聪 — and NO hit on `提示：明天准时上线` or `昨天 00:07`.
    XCTAssertTrue(matches.contains { abs($0.rect.minY - 100) < 2 && $0.rect.width < 120 }, "@mention should be redacted as a sub-range")
    XCTAssertTrue(matches.contains { abs($0.rect.minY - 150) < 2 }, "Recalled message sender name should be redacted")
    XCTAssertTrue(matches.contains { abs($0.rect.minY - 190) < 2 }, "Poked target name should be redacted")
    XCTAssertTrue(matches.contains { abs($0.rect.minY - 240) < 2 && $0.rect.width < 100 }, "Quoted reply sender prefix should be redacted")
    XCTAssertTrue(matches.contains { abs($0.rect.minY - 290) < 2 && $0.rect.width < 120 }, "Known sender nickname recurrence should be redacted")
    XCTAssertFalse(matches.contains { abs($0.rect.minY - 340) < 2 }, "Generic label prefix '提示：' must not be redacted")
    XCTAssertFalse(matches.contains { abs($0.rect.minY - 390) < 2 }, "Timestamp must never be redacted")
  }
}
