//
//  QuickAccessSettingsView.swift
//  Rockshot
//
//  Quick Access (floating overlay) settings tab
//

import SwiftUI

extension QuickAccessPinZoomMode {
  var title: String {
    switch self {
    case .windowFollowsImage: L10n.PreferencesQuickAccess.pinZoomModeWindow
    case .fixedViewport: L10n.PreferencesQuickAccess.pinZoomModeFixed
    }
  }
}

struct QuickAccessSettingsView: View {
  @ObservedObject private var manager = QuickAccessManager.shared
  @ObservedObject private var trackpadSwipeModeStore = QuickAccessTrackpadSwipeModeStore.shared
  @ObservedObject private var pinZoomModeStore = QuickAccessPinZoomModeStore.shared
  @ObservedObject private var pinBeautifyStore = QuickAccessPinBeautifyStore.shared
  @AppStorage(PreferencesKeys.quickAccessPlaySounds) private var playSounds = true
  @AppStorage(PreferencesKeys.quickAccessOpenInFinderAfterSave) private var openInFinderAfterSave = true
  @AppStorage(PreferencesKeys.quickAccessPinLiveTextEnabled) private var pinLiveTextEnabled = true
  @AppStorage(PreferencesKeys.dropShelfAutoShowOnDragEnabled) private var dropShelfAutoShowOnDragEnabled = true
  @AppStorage(PreferencesKeys.dropShelfShakeToWakeEnabled) private var dropShelfShakeToWakeEnabled = true
  @AppStorage(PreferencesKeys.dropShelfSpaceToWakeEnabled) private var dropShelfSpaceToWakeEnabled = true
  @AppStorage(PreferencesKeys.dropShelfMenuBarDropzoneEnabled) private var dropShelfMenuBarDropzoneEnabled = true
  @AppStorage(PreferencesKeys.dropShelfEdgeWakeEnabled) private var dropShelfEdgeWakeEnabled = true
  @AppStorage(PreferencesKeys.dropShelfIslandAutoDockEnabled) private var dropShelfIslandAutoDockEnabled = false

  @State private var positionIsLeft: Bool = false

  var body: some View {
    PrefForm {
      QuickAccessActionCustomizationView(manager: manager)

      QuickAccessOptimizePresetsSection()

      PrefSection(L10n.SuperPin.dropShelfSectionTitle) {
        SettingRow(
          title: L10n.SuperPin.dropShelfAutoShowOnDragTitle,
          description: L10n.SuperPin.dropShelfAutoShowOnDragDescription
        ) {
          Toggle("", isOn: $dropShelfAutoShowOnDragEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.dropShelfShakeSettingTitle,
          description: L10n.SuperPin.dropShelfShakeSettingDescription
        ) {
          Toggle("", isOn: $dropShelfShakeToWakeEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.dropShelfSpaceSettingTitle,
          description: L10n.SuperPin.dropShelfSpaceSettingDescription
        ) {
          Toggle("", isOn: $dropShelfSpaceToWakeEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.dropShelfMenuBarDropzoneTitle,
          description: L10n.SuperPin.dropShelfMenuBarDropzoneDescription
        ) {
          Toggle("", isOn: $dropShelfMenuBarDropzoneEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.dropShelfEdgeWakeTitle,
          description: L10n.SuperPin.dropShelfEdgeWakeDescription
        ) {
          Toggle("", isOn: $dropShelfEdgeWakeEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.dropShelfIslandAutoDockTitle,
          description: L10n.SuperPin.dropShelfIslandAutoDockDescription
        ) {
          Toggle("", isOn: $dropShelfIslandAutoDockEnabled)
            .labelsHidden()
        }
      }

      PrefSection(L10n.PreferencesQuickAccess.pinZoomSection) {
        // 原先是循环动画对比图；动画常驻渲染，换成分段选择。
        Picker("", selection: Binding(
          get: { pinZoomModeStore.mode },
          set: { mode in
            pinZoomModeStore.setMode(mode)
            QuickAccessPinWindowManager.shared.setPinZoomMode(mode)
          }
        )) {
          ForEach(QuickAccessPinZoomMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .labelsHidden()
        .pickerStyle(.segmented)

        SettingRow(
          title: L10n.SuperPin.liveTextSettingTitle,
          description: L10n.SuperPin.liveTextSettingDescription
        ) {
          Toggle("", isOn: $pinLiveTextEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.beautifySettingTitle,
          description: L10n.SuperPin.beautifySettingDescription
        ) {
          Toggle("", isOn: Binding(
            get: { pinBeautifyStore.isEnabled },
            set: { pinBeautifyStore.setEnabled($0) }
          ))
          .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.beautifyStyleSettingTitle,
          description: L10n.SuperPin.beautifyStyleSettingDescription
        ) {
          HStack(spacing: 8) {
            Picker("", selection: Binding<GradientPreset>(
              get: { pinBeautifyStore.currentGradientPreset ?? .auto },
              set: { preset in
                pinBeautifyStore.applyGradientPreset(preset)
                QuickAccessPinWindowManager.shared.refreshBeautifiedPins()
              }
            )) {
              ForEach(QuickAccessPinBeautifyStore.curatedPresets) { preset in
                Text(preset.displayName).tag(preset)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 130, alignment: .trailing)

            Picker("", selection: Binding<QuickAccessPinBeautifyPadding>(
              get: { pinBeautifyStore.currentPaddingLevel },
              set: { level in
                pinBeautifyStore.applyPadding(level)
                QuickAccessPinWindowManager.shared.refreshBeautifiedPins()
              }
            )) {
              ForEach(QuickAccessPinBeautifyPadding.allCases) { level in
                Text(level.title).tag(level)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 88, alignment: .trailing)
          }
        }
      }

      PrefSection(L10n.PreferencesQuickAccess.positionSection) {
        SettingRow(title: L10n.PreferencesQuickAccess.screenEdgeTitle, description: L10n.PreferencesQuickAccess.screenEdgeDescription) {
          Picker("", selection: $positionIsLeft) {
            Text(L10n.PreferencesQuickAccess.left).tag(true)
            Text(L10n.PreferencesQuickAccess.right).tag(false)
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .onChange(of: positionIsLeft) { newValue in
            manager.setPosition(newValue ? .bottomLeft : .bottomRight)
          }
        }
      }

      PrefSection(L10n.PreferencesQuickAccess.appearanceSection) {
        SettingRow(title: L10n.PreferencesQuickAccess.overlaySizeTitle, description: L10n.PreferencesQuickAccess.overlaySizeDescription) {
          HStack(spacing: 8) {
            Text(verbatim: "S")
              .font(.caption)
              .foregroundColor(.secondary)
            Slider(value: $manager.overlayScale.stepped(by: 0.25, in: 0.75...1.5), in: 0.75...1.5)
              .frame(width: 100)
            Text(verbatim: "L")
              .font(.caption)
              .foregroundColor(.secondary)
          }
        }
      }

      PrefSection(L10n.PreferencesQuickAccess.behaviorsSection) {
        SettingRow(title: L10n.PreferencesQuickAccess.floatingOverlayTitle, description: L10n.PreferencesQuickAccess.floatingOverlayDescription) {
          Toggle("", isOn: $manager.isEnabled)
            .labelsHidden()
        }

        SettingRow(title: L10n.PreferencesQuickAccess.autoCloseTitle, description: autoCloseDescription, descriptionStyle: .subtitle) {
          Toggle("", isOn: $manager.autoDismissEnabled)
            .labelsHidden()
        }

        if manager.autoDismissEnabled {
          HStack(spacing: 12) {
            Image(systemName: "clock")
              .font(.title2)
              .foregroundColor(.secondary)
              .frame(width: 28)

            Text(L10n.PreferencesQuickAccess.closeAfter)
              .fontWeight(.medium)

            Spacer()

            Slider(value: $manager.autoDismissDelay.stepped(by: 1, in: 3...30), in: 3...30)
              .frame(width: 120)

            Text("\(Int(manager.autoDismissDelay))s")
              .frame(width: 35)
              .monospacedDigit()
              .foregroundColor(.secondary)
          }
          .padding(.vertical, 4)
        }

        SettingRow(title: L10n.PreferencesQuickAccess.openInFinderAfterSaveTitle, description: L10n.PreferencesQuickAccess.openInFinderAfterSaveDescription) {
          Toggle("", isOn: $openInFinderAfterSave)
            .labelsHidden()
        }
      }

      // 低频外观、音效与触控板手势微调折叠收纳，首屏只留高频决策项。
      PrefAdvancedDisclosure(title: L10n.Common.more) {
        PrefSection(L10n.PreferencesQuickAccess.behaviorsSection) {
          SettingRow(title: L10n.PreferencesQuickAccess.hideCardWhenWindowOpenTitle, description: L10n.PreferencesQuickAccess.hideCardWhenWindowOpenDescription) {
            Toggle("", isOn: $manager.hideCardWhenWindowOpen)
              .labelsHidden()
          }

          SettingRow(title: L10n.PreferencesQuickAccess.animationStyleTitle, description: L10n.PreferencesQuickAccess.animationStyleDescription) {
            Picker("", selection: $manager.animationStyle) {
              ForEach(QuickAccessAnimationStyle.allCases) { style in
                Text(style.displayName).tag(style)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .frame(width: 150, alignment: .trailing)
          }

          SettingRow(title: L10n.PreferencesQuickAccess.soundEffectsTitle, description: L10n.PreferencesQuickAccess.soundEffectsDescription) {
            Toggle("", isOn: $playSounds)
              .labelsHidden()
          }

          if manager.autoDismissEnabled {
            SettingRow(title: L10n.PreferencesQuickAccess.pauseOnHoverTitle, description: L10n.PreferencesQuickAccess.pauseOnHoverDescription) {
              Toggle("", isOn: $manager.pauseCountdownOnHover)
                .labelsHidden()
            }
          }

          SettingRow(title: L10n.PreferencesQuickAccess.dragAndDropTitle, description: L10n.PreferencesQuickAccess.dragAndDropDescription) {
            Toggle("", isOn: $manager.dragDropEnabled)
              .labelsHidden()
          }

          SettingRow(title: L10n.PreferencesQuickAccess.twoFingerSwipeTitle, description: L10n.PreferencesQuickAccess.twoFingerSwipeDescription) {
            Toggle("", isOn: $manager.twoFingerSwipeToDismissEnabled)
              .labelsHidden()
          }

          SettingRow(title: L10n.PreferencesQuickAccess.swipeTowardEdgeCollapsesTitle, description: L10n.PreferencesQuickAccess.swipeTowardEdgeCollapsesDescription) {
            Toggle("", isOn: $manager.swipeTowardEdgeCollapses)
              .labelsHidden()
          }

          if manager.twoFingerSwipeToDismissEnabled {
            SettingRow(title: L10n.PreferencesQuickAccess.swipeSensitivityTitle, description: L10n.PreferencesQuickAccess.swipeSensitivityDescription) {
              HStack(spacing: 8) {
                Slider(value: $manager.swipeSensitivity.stepped(by: 0.25, in: 0.5...3.0), in: 0.5...3.0)
                  .frame(width: 100)
                Text("\(Int(manager.swipeSensitivity * 100))%")
                  .frame(width: 42)
                  .monospacedDigit()
                  .foregroundColor(.secondary)
              }
            }
          }
        }

        if manager.twoFingerSwipeToDismissEnabled {
          PrefSection(L10n.PreferencesQuickAccess.swipeActionsSection) {
            SettingRow(
              title: L10n.PreferencesQuickAccess.trackpadSwipeModeTitle,
              description: L10n.PreferencesQuickAccess.trackpadSwipeModeDescription
            ) {
              Picker("", selection: Binding(
                get: { trackpadSwipeModeStore.mode },
                set: { trackpadSwipeModeStore.setMode($0) }
              )) {
                ForEach(QuickAccessTrackpadSwipeMode.allCases) { mode in
                  Text(mode.displayName).tag(mode)
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
              .fixedSize()
              .frame(width: 200, alignment: .trailing)
            }

            Text(L10n.PreferencesQuickAccess.swipeActionsDescription)
              .font(.caption)
              .foregroundColor(.secondary)
              .padding(.vertical, 2)
          }
        }
      }
    }
    .onAppear {
      positionIsLeft = manager.position.isLeftSide
    }
  }

  // MARK: - Helpers

  private var autoCloseDescription: String {
    if manager.autoDismissEnabled {
      return L10n.PreferencesQuickAccess.closesAfter(Int(manager.autoDismissDelay))
    }
    return L10n.PreferencesQuickAccess.keepOpenUntilDismissed
  }
}

#Preview {
  QuickAccessSettingsView()
    .frame(width: 600, height: 450)
}
