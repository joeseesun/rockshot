//
//  PreferencesDropShelfSettingsView.swift
//  Rockshot
//
//  [INPUT]: PreferencesKeys、L10n.SuperPin、QuickAccessPinShelfController、SwiftUI
//  [OUTPUT]: DropShelfSettingsView（独立「中转架」设置页，集中管理触发方式、自动收边与默认锁定）
//  [POS]: Features/Preferences/Components 的临时中转架设置页，由 PreferencesView 的 `.dropShelf` 分区直接承载。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

struct DropShelfSettingsView: View {
  @AppStorage(PreferencesKeys.dropShelfAutoShowOnDragEnabled) private var dropShelfAutoShowOnDragEnabled = false
  @AppStorage(PreferencesKeys.dropShelfShakeToWakeEnabled) private var dropShelfShakeToWakeEnabled = true
  @AppStorage(PreferencesKeys.dropShelfSpaceToWakeEnabled) private var dropShelfSpaceToWakeEnabled = true
  @AppStorage(PreferencesKeys.dropShelfMenuBarDropzoneEnabled) private var dropShelfMenuBarDropzoneEnabled = true
  @AppStorage(PreferencesKeys.dropShelfEdgeWakeEnabled) private var dropShelfEdgeWakeEnabled = true
  @AppStorage(PreferencesKeys.dropShelfIslandAutoDockEnabled) private var dropShelfIslandAutoDockEnabled = false
  @AppStorage(PreferencesKeys.dropShelfDefaultLocked) private var dropShelfDefaultLocked = false

  var body: some View {
    PrefForm {
      PrefSection(L10n.SuperPin.dropShelfTriggerSectionTitle) {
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
          title: L10n.SuperPin.dropShelfAutoShowOnDragTitle,
          description: L10n.SuperPin.dropShelfAutoShowOnDragDescription
        ) {
          Toggle("", isOn: $dropShelfAutoShowOnDragEnabled)
            .labelsHidden()
        }
      }

      PrefSection(L10n.SuperPin.dropShelfBehaviorSectionTitle) {
        SettingRow(
          title: L10n.SuperPin.dropShelfIslandAutoDockTitle,
          description: L10n.SuperPin.dropShelfIslandAutoDockDescription
        ) {
          Toggle("", isOn: $dropShelfIslandAutoDockEnabled)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperPin.dropShelfDefaultLockTitle,
          description: L10n.SuperPin.dropShelfDefaultLockDescription
        ) {
          Toggle("", isOn: Binding(
            get: { dropShelfDefaultLocked },
            set: { newValue in
              dropShelfDefaultLocked = newValue
              QuickAccessPinShelfController.shared.store.defaultLockNewItems = newValue
            }
          ))
          .labelsHidden()
        }
      }
    }
  }
}
