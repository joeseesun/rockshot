/**
 * [INPUT]: depends on PreferencesKeys and SmartAutoZoomStyle
 * [OUTPUT]: provides VideoEditorAutoPreparationPreferences for reading/writing auto-zoom and auto-caption defaults
 * [POS]: preference accessor model inside Features/VideoEditor/Models, consumed by VideoEditorState, RecordingToolbar, and Preferences
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import CoreGraphics
import Foundation

nonisolated enum VideoEditorAutoPreparationPreferences {
  static let defaultAutoZoomEnabled = true
  static let defaultAutoCaptionsEnabled = true
  static let defaultAutoZoomStyle: SmartAutoZoomStyle = .balanced
  static let defaultZoomLevelRange: ClosedRange<Double> = 1.20 ... 2.80

  static func isAutoZoomEnabled(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: PreferencesKeys.videoEditorAutoZoomEnabled) as? Bool
      ?? defaultAutoZoomEnabled
  }

  static func setAutoZoomEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
    defaults.set(enabled, forKey: PreferencesKeys.videoEditorAutoZoomEnabled)
  }

  static func autoZoomStyle(defaults: UserDefaults = .standard) -> SmartAutoZoomStyle {
    guard let raw = defaults.string(forKey: PreferencesKeys.videoEditorAutoZoomStyle),
          let style = SmartAutoZoomStyle(rawValue: raw)
    else {
      return defaultAutoZoomStyle
    }
    return style
  }

  static func setAutoZoomStyle(_ style: SmartAutoZoomStyle, syncZoomLevel: Bool = false, defaults: UserDefaults = .standard) {
    defaults.set(style.rawValue, forKey: PreferencesKeys.videoEditorAutoZoomStyle)
    if syncZoomLevel {
      setDefaultZoomLevel(style.baseZoom, defaults: defaults)
    }
  }

  static func defaultZoomLevel(for style: SmartAutoZoomStyle? = nil, defaults: UserDefaults = .standard) -> CGFloat {
    if let stored = (defaults.object(forKey: PreferencesKeys.videoEditorDefaultZoomLevel) as? NSNumber)?.doubleValue,
       stored.isFinite, stored > 1.0 {
      return CGFloat(min(max(stored, defaultZoomLevelRange.lowerBound), Double(ZoomSegment.maxZoomLevel)))
    }
    let resolvedStyle = style ?? autoZoomStyle(defaults: defaults)
    return resolvedStyle.baseZoom
  }

  static func setDefaultZoomLevel(_ level: CGFloat, defaults: UserDefaults = .standard) {
    let clamped = min(max(Double(level), defaultZoomLevelRange.lowerBound), Double(ZoomSegment.maxZoomLevel))
    defaults.set(clamped, forKey: PreferencesKeys.videoEditorDefaultZoomLevel)
  }

  static func defaultFollowSpeed(defaults: UserDefaults = .standard) -> Double {
    guard let stored = (defaults.object(forKey: PreferencesKeys.videoEditorDefaultFollowSpeed) as? NSNumber)?.doubleValue,
          stored.isFinite
    else {
      return AutoFocusSettings.defaultFollowSpeed
    }
    return AutoFocusSettings.clampFollowSpeed(stored)
  }

  static func setDefaultFollowSpeed(_ speed: Double, defaults: UserDefaults = .standard) {
    defaults.set(AutoFocusSettings.clampFollowSpeed(speed), forKey: PreferencesKeys.videoEditorDefaultFollowSpeed)
  }

  static func defaultFocusMargin(defaults: UserDefaults = .standard) -> CGFloat {
    guard let stored = (defaults.object(forKey: PreferencesKeys.videoEditorDefaultFocusMargin) as? NSNumber)?.doubleValue,
          stored.isFinite
    else {
      return AutoFocusSettings.defaultFocusMargin
    }
    return AutoFocusSettings.clampFocusMargin(CGFloat(stored))
  }

  static func setDefaultFocusMargin(_ margin: CGFloat, defaults: UserDefaults = .standard) {
    defaults.set(Double(AutoFocusSettings.clampFocusMargin(margin)), forKey: PreferencesKeys.videoEditorDefaultFocusMargin)
  }

  static func defaultMotionBlurSettings(defaults: UserDefaults = .standard) -> VideoEditorMotionBlurSettings {
    guard let isEnabled = defaults.object(forKey: PreferencesKeys.videoEditorDefaultMotionBlurEnabled) as? Bool else {
      return .disabled
    }
    let strength = (defaults.object(forKey: PreferencesKeys.videoEditorDefaultMotionBlurStrength) as? NSNumber)?.doubleValue
      ?? VideoEditorMotionBlurSettings.defaultShutterStrength
    let cursorBlur = defaults.object(forKey: PreferencesKeys.videoEditorDefaultMotionBlurCursorEnabled) as? Bool ?? true
    return VideoEditorMotionBlurSettings(
      isEnabled: isEnabled,
      shutterStrength: strength,
      cursorBlurEnabled: cursorBlur
    )
  }

  static func setDefaultMotionBlurSettings(_ settings: VideoEditorMotionBlurSettings, defaults: UserDefaults = .standard) {
    defaults.set(settings.isEnabled, forKey: PreferencesKeys.videoEditorDefaultMotionBlurEnabled)
    defaults.set(settings.shutterStrength, forKey: PreferencesKeys.videoEditorDefaultMotionBlurStrength)
    defaults.set(settings.cursorBlurEnabled, forKey: PreferencesKeys.videoEditorDefaultMotionBlurCursorEnabled)
  }

  static func resetAutoZoomDefaults(defaults: UserDefaults = .standard) {
    defaults.set(defaultAutoZoomStyle.rawValue, forKey: PreferencesKeys.videoEditorAutoZoomStyle)
    defaults.set(Double(defaultAutoZoomStyle.baseZoom), forKey: PreferencesKeys.videoEditorDefaultZoomLevel)
    defaults.set(ZoomCalculator.defaultTransitionDuration, forKey: PreferencesKeys.videoEditorZoomTransitionDuration)
    defaults.set(AutoFocusSettings.defaultFollowSpeed, forKey: PreferencesKeys.videoEditorDefaultFollowSpeed)
    defaults.set(Double(AutoFocusSettings.defaultFocusMargin), forKey: PreferencesKeys.videoEditorDefaultFocusMargin)
  }

  static func isAutoCaptionsEnabled(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: PreferencesKeys.videoEditorAutoCaptionsEnabled) as? Bool
      ?? defaultAutoCaptionsEnabled
  }

  static func setAutoCaptionsEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
    defaults.set(enabled, forKey: PreferencesKeys.videoEditorAutoCaptionsEnabled)
  }
}
