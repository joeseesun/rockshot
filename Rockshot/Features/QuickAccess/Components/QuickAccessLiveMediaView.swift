//
//  QuickAccessLiveMediaView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、AVFoundation、SwiftUI 与 SandboxFileAccessManager
 * [OUTPUT]: 提供 QuickAccessAnimatedGIFView（快访浮卡原生 GIF 动图直放）与 QuickAccessLoopingVideoView（快访浮卡静音循环视频直放）
 * [POS]: Features/QuickAccess 的媒体直播视图；所有命中测试返回 nil，不拦截卡片拖拽与悬停，且销毁时彻底释放播放器
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import AVFoundation
import SwiftUI

struct QuickAccessAnimatedGIFView: NSViewRepresentable {
  let url: URL
  let isPlaying: Bool

  func makeNSView(context _: Context) -> QuickAccessGIFImageView {
    let view = QuickAccessGIFImageView()
    view.imageScaling = .scaleProportionallyUpOrDown
    view.animates = isPlaying
    view.canDrawSubviewsIntoLayer = true
    loadImage(into: view)
    return view
  }

  func updateNSView(_ view: QuickAccessGIFImageView, context _: Context) {
    if view.loadedURL != url {
      loadImage(into: view)
    }
    if view.animates != isPlaying {
      view.animates = isPlaying
    }
  }

  static func dismantleNSView(_ view: QuickAccessGIFImageView, coordinator _: ()) {
    view.animates = false
    view.image = nil
  }

  private func loadImage(into view: QuickAccessGIFImageView) {
    view.loadedURL = url
    view.image = SandboxFileAccessManager.shared.withScopedAccess(to: url) {
      NSImage(contentsOf: url)
    }
  }
}

final class QuickAccessGIFImageView: NSImageView {
  var loadedURL: URL?

  override func hitTest(_ _: NSPoint) -> NSView? {
    nil
  }
}

struct QuickAccessLoopingVideoView: NSViewRepresentable {
  let url: URL
  let isPlaying: Bool

  func makeNSView(context _: Context) -> QuickAccessPlayerLayerView {
    let view = QuickAccessPlayerLayerView()
    view.load(url: url, isPlaying: isPlaying)
    return view
  }

  func updateNSView(_ view: QuickAccessPlayerLayerView, context _: Context) {
    view.load(url: url, isPlaying: isPlaying)
  }

  static func dismantleNSView(_ view: QuickAccessPlayerLayerView, coordinator _: ()) {
    view.teardown()
  }
}

final class QuickAccessPlayerLayerView: NSView {
  private let playerLayer = AVPlayerLayer()
  private var player: AVQueuePlayer?
  private var looper: AVPlayerLooper?
  private var scopedAccess: SandboxFileAccessManager.ScopedAccess?
  private var loadedURL: URL?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    playerLayer.videoGravity = .resizeAspectFill
    layer?.addSublayer(playerLayer)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ _: NSPoint) -> NSView? {
    nil
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    playerLayer.frame = bounds
    CATransaction.commit()
  }

  func load(url: URL, isPlaying: Bool) {
    if loadedURL != url {
      teardown()
      loadedURL = url
      scopedAccess = SandboxFileAccessManager.shared.beginAccessingURL(url)
      let asset = AVURLAsset(url: url)
      let item = AVPlayerItem(asset: asset)
      let queuePlayer = AVQueuePlayer()
      queuePlayer.isMuted = true
      queuePlayer.actionAtItemEnd = .none
      let playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: item)
      player = queuePlayer
      looper = playerLooper
      playerLayer.player = queuePlayer
    }

    if isPlaying {
      player?.play()
    } else {
      player?.pause()
    }
  }

  func teardown() {
    player?.pause()
    looper?.disableLooping()
    player?.removeAllItems()
    playerLayer.player = nil
    looper = nil
    player = nil
    loadedURL = nil
    scopedAccess?.stop()
    scopedAccess = nil
  }
}
