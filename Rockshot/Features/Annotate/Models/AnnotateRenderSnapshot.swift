//
//  AnnotateRenderSnapshot.swift
//  Rockshot
//
//  Immutable value-type snapshot of everything final-image rendering needs.
//

import AppKit

/// Frozen copy of every `AnnotateState` input used by `AnnotateExporter` rendering.
/// Built on the main actor (lazy caches pre-warmed, background images pre-resolved),
/// then consumed from any queue — rendering never touches live state.
///
/// Contract: the referenced `NSImage` instances are treated as immutable during render
/// (state replaces rather than mutates them post-load).
struct AnnotateRenderSnapshot {
  var sourceImage: NSImage
  var editorMode: AnnotateState.EditorMode
  var isCombineMode: Bool
  var effectiveContentBounds: CGRect
  var cropRect: CGRect?
  var annotations: [AnnotationItem]
  var embeddedImages: [UUID: NSImage]
  var embeddedCGImages: [UUID: CGImage]

  var backgroundStyle: BackgroundStyle
  var isBlurredBackgroundEffectActive: Bool
  var blurredBackgroundEffect: BlurredBackgroundEffect
  /// Wallpaper/blurred background for the active `backgroundStyle` URL, resolved on main
  /// (cache + sandbox access + blur are main-bound). Nil for `.none`/`.gradient`/preset URLs.
  var resolvedBackgroundImage: NSImage?
  /// Look for `.gradient` styles, resolved on main (`.auto` reads the screenshot palette).
  var backdropSpec: BackdropSpec?
  /// Fill for canvas areas outside the screenshot pixels (auto-balance). Nil leaves them
  /// showing the backdrop.
  var canvasFill: RGBAColor?
  var frameStyle: CanvasFrameStyle
  var frameTitle: String = ""
  var canvasWatermark: String = ""
  var lightingStyle: BackdropLightingStyle = .none
  var lightingIntensity: CGFloat = 0.45
  var usesAmbientShadow: Bool = false
  var wallpaperAdjustments: WallpaperAdjustments = .default

  var padding: CGFloat
  var cornerRadius: CGFloat
  /// Inner clip radius for the screenshot inside an inset border when edges aren't solid.
  var innerScreenshotCornerRadius: CGFloat = 0
  /// Resolved backdrop corner radius (automatic already applied); 0 = square.
  var outerCornerRadius: CGFloat
  var shadowIntensity: CGFloat
  var imageAlignment: ImageAlignment
  var aspectRatio: AspectRatioOption
  var aspectRatioOrientation: AspectRatioOrientation

  var mockupRotationX: CGFloat
  var mockupRotationY: CGFloat
  var mockupRotationZ: CGFloat
  var mockupPerspective: CGFloat
  var mockupShadowRadius: CGFloat
  var mockupShadowOffsetX: CGFloat
  var mockupShadowOffsetY: CGFloat
}
