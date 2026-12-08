//
//  ScreenshotSoundTests.swift
//  RockshotTests
//
//  [INPUT]: ScreenshotSound、ScreenshotSoundSynth、SoundManager 与 app 包内的 shutter-*.wav
//  [OUTPUT]: 截图音效选项读取、快门与复制/保存微交互合成波形、WAV 编码与内置音效文件的回归测试
//  [POS]: 截图快门声的纯函数测试，不实际出声。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import XCTest
@testable import Rockshot

@MainActor
final class ScreenshotSoundTests: XCTestCase {
  func testCurrentFallsBackToDefault() {
    let defaults = UserDefaults(suiteName: "ScreenshotSoundTests")!
    defaults.removePersistentDomain(forName: "ScreenshotSoundTests")
    XCTAssertEqual(ScreenshotSound.current(defaults: defaults), .cameraA)
    defaults.set("tick", forKey: PreferencesKeys.screenshotSound)
    XCTAssertEqual(ScreenshotSound.current(defaults: defaults), .tick)
    // 已删除的旧选项回落到默认。
    defaults.set("soft", forKey: PreferencesKeys.screenshotSound)
    XCTAssertEqual(ScreenshotSound.current(defaults: defaults), .cameraA)
    defaults.set("bogus", forKey: PreferencesKeys.screenshotSound)
    XCTAssertEqual(ScreenshotSound.current(defaults: defaults), .cameraA)
  }

  func testSynthesizedSoundsAreShortAndNeverClip() {
    for samples in [
      ScreenshotSoundSynth.tick(),
      ScreenshotSoundSynth.copyChime(),
      ScreenshotSoundSynth.saveChime()
    ] {
      XCTAssertLessThan(Double(samples.count) / Double(ScreenshotSoundSynth.sampleRate), 0.2)
      let peak = samples.map(abs).max() ?? 0
      XCTAssertGreaterThan(peak, 0.1, "audible")
      XCTAssertLessThan(peak, 1, "no clipping")
      XCTAssertLessThan(abs(samples.last ?? 1), 0.001, "clean fade-out without end pop")
    }
  }

  func testCopyAndSaveConfirmationChimesDecodeAndArticulateTwoAscendingNotes() throws {
    let copySamples = ScreenshotSoundSynth.copyChime()
    let sr = ScreenshotSoundSynth.sampleRate
    // Immediate attack within first 10ms, distinct second-note onset peak after 32ms.
    let firstWindowPeak = copySamples[0 ..< (sr / 100)].map(abs).max() ?? 0
    let secondNotePeak = copySamples[Int(Double(sr) * 0.032) ..< Int(Double(sr) * 0.055)].map(abs).max() ?? 0
    XCTAssertGreaterThan(firstWindowPeak, 0.15)
    XCTAssertGreaterThan(secondNotePeak, 0.20)

    let copySound = try XCTUnwrap(SoundManager.makeCopySound())
    let saveSound = try XCTUnwrap(SoundManager.makeSaveSound())
    XCTAssertLessThan(copySound.duration, 0.20)
    XCTAssertLessThan(saveSound.duration, 0.20)
  }

  func testBundledSoundsShipAndDecode() {
    let bundled = ScreenshotSound.allCases.filter { $0.bundledResourceName != nil }
    XCTAssertEqual(bundled.count, 6)
    for sound in bundled {
      let url = Bundle.main.url(forResource: sound.bundledResourceName, withExtension: "wav")
      XCTAssertNotNil(url, "\(sound) missing from app bundle")
      let decoded = sound.makeSound()
      XCTAssertNotNil(decoded, "\(sound) failed to decode")
      // 快门声要短：超过 1 秒就像在放音乐，连拍会糊成一片。
      XCTAssertLessThan(decoded?.duration ?? 9, 1)
    }
  }

  func testWavHeaderAndLength() {
    let data = ScreenshotSoundSynth.wav([0, 0.5, -0.5])
    XCTAssertEqual(data.count, 44 + 6)
    XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
    XCTAssertNotNil(ScreenshotSound.tick.makeSound())
    XCTAssertNil(ScreenshotSound.silent.makeSound())
  }
}

final class ClipboardPanelResizeTests: XCTestCase {
  private let start = CGRect(x: 100, y: 100, width: 800, height: 600)
  private let minimum = CGSize(width: 600, height: 400)

  func testRightTopGrowKeepsOrigin() {
    let frame = ClipboardPanelResizeHandles.resized(start, edges: [.right, .top], delta: CGVector(dx: 50, dy: 40), minimum: minimum)
    XCTAssertEqual(frame, CGRect(x: 100, y: 100, width: 850, height: 640))
  }

  func testLeftBottomPinsOppositeEdges() {
    let frame = ClipboardPanelResizeHandles.resized(start, edges: [.left, .bottom], delta: CGVector(dx: 30, dy: 20), minimum: minimum)
    XCTAssertEqual(frame.maxX, start.maxX)
    XCTAssertEqual(frame.maxY, start.maxY)
    XCTAssertEqual(frame.size, CGSize(width: 770, height: 580))
  }

  func testMinimumSizeHolds() {
    let frame = ClipboardPanelResizeHandles.resized(start, edges: [.left], delta: CGVector(dx: 900, dy: 0), minimum: minimum)
    XCTAssertEqual(frame.width, 600)
    XCTAssertEqual(frame.maxX, start.maxX)
  }

  func testHandleFramesSitOnEdges() {
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    XCTAssertEqual(ClipboardPanelResizeHandles.frame(for: [.top, .right], in: bounds), CGRect(x: 776, y: 576, width: 24, height: 24))
    XCTAssertEqual(ClipboardPanelResizeHandles.frame(for: .left, in: bounds), CGRect(x: 0, y: 24, width: 8, height: 552))
  }
}
