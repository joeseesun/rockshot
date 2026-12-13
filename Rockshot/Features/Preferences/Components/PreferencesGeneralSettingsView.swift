//
//  GeneralSettingsView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 PreferencesKeys（@AppStorage）、LoginItemManager、SandboxFileAccessManager、ThemeManager
 * [OUTPUT]: 对外提供 GeneralSettingsView
 * [POS]: 「通用」分区的首块：启动、外观、保存位置、帮助。在线更新选项在「关于」。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

struct GeneralSettingsView: View {
  @AppStorage(PreferencesKeys.playSounds) private var playSounds = true
  @AppStorage(PreferencesKeys.screenshotSound) private var screenshotSound = ScreenshotSound.defaultValue.rawValue
  @AppStorage(PreferencesKeys.showMenuBarIcon) private var showMenuBarIcon = true
  @AppStorage(PreferencesKeys.exportLocation) private var exportLocation = ""
  @AppStorage(PreferencesKeys.useLiquidGlass) private var useLiquidGlass = true
  @Environment(\.openWindow) private var openWindow
  @ObservedObject private var themeManager = ThemeManager.shared

  @State private var startAtLogin = false
  @State private var hasLoadedAsyncState = false
  private let fileAccessManager = SandboxFileAccessManager.shared

  var body: some View {
    PrefForm {
      PrefSection(L10n.PreferencesGeneral.startupSection) {
        SettingRow(title: L10n.PreferencesGeneral.startAtLoginTitle, description: L10n.PreferencesGeneral.startAtLoginDescription) {
          Toggle("", isOn: $startAtLogin)
            .labelsHidden()
            .onChange(of: startAtLogin) { newValue in
              LoginItemManager.setEnabled(newValue)
            }
        }

        SettingRow(title: L10n.PreferencesGeneral.playSoundsTitle, description: L10n.PreferencesGeneral.playSoundsDescription) {
          Toggle("", isOn: $playSounds)
            .labelsHidden()
        }

        if playSounds {
          SettingRow(
            title: L10n.PreferencesGeneral.screenshotSoundTitle,
            description: L10n.PreferencesGeneral.screenshotSoundDescription
          ) {
            HStack(spacing: 6) {
              Picker("", selection: $screenshotSound) {
                ForEach(ScreenshotSound.allCases) { sound in
                  Text(sound.title).tag(sound.rawValue)
                }
              }
              .labelsHidden()
              .fixedSize()
              .onChange(of: screenshotSound) { raw in
                // 选中即试听：音效好不好听，只能靠耳朵选。
                if let sound = ScreenshotSound(rawValue: raw) { SoundManager.preview(sound) }
              }

              // 重听当前选项，不必来回切换。
              Button {
                SoundManager.preview(ScreenshotSound(rawValue: screenshotSound) ?? .defaultValue)
              } label: {
                Image(systemName: "play.circle")
              }
              .buttonStyle(.borderless)
              .disabled(screenshotSound == ScreenshotSound.silent.rawValue)
              .tip(L10n.PreferencesGeneral.screenshotSoundPreview)
              .accessibilityLabel(L10n.PreferencesGeneral.screenshotSoundPreview)
            }
          }
        }

        SettingRow(title: L10n.PreferencesGeneral.menuBarIconTitle, description: L10n.PreferencesGeneral.menuBarIconDescription) {
          Toggle("", isOn: $showMenuBarIcon)
            .labelsHidden()
            .onChange(of: showMenuBarIcon) { newValue in
              AppStatusBarController.shared.setMenuBarIconVisible(newValue)
            }
        }
      }

      PrefSection(L10n.PreferencesGeneral.appearanceSection) {
        PreferencesLanguageSettingRow()

        SettingRow(
          title: L10n.PreferencesGeneral.themeTitle,
          description: L10n.PreferencesGeneral.themeDescription,
          alignment: .top
        ) {
          AppearanceModePicker(selection: $themeManager.preferredAppearance)
        }

        SettingRow(title: L10n.PreferencesGeneral.liquidGlassTitle, description: L10n.PreferencesGeneral.liquidGlassDescription) {
          Toggle("", isOn: $useLiquidGlass)
            .labelsHidden()
            .onChange(of: useLiquidGlass) { _ in
              RockshotConfigurationSyncCoordinator.shared.scheduleSync(reason: .explicitChange)
            }
        }
      }

      PreferencesAppIconPickerSection()

      PrefSection(L10n.PreferencesGeneral.storageSection) {
        SettingRow(title: L10n.PreferencesGeneral.saveLocationTitle, description: exportLocationDisplay, descriptionStyle: .subtitle) {
          Button(L10n.PreferencesGeneral.chooseButton) {
            chooseExportLocation()
          }
          .buttonStyle(.bordered)
          .controlSize(.regular)
        }
      }

      PrefSection(L10n.PreferencesGeneral.helpSection) {
        SettingRow(title: L10n.PreferencesGeneral.restartOnboardingTitle, description: L10n.PreferencesGeneral.restartOnboardingDescription) {
          Button(L10n.PreferencesGeneral.restartButton) {
            restartOnboarding()
          }
          .buttonStyle(.bordered)
          .controlSize(.regular)
        }

        SettingRow(
          title: L10n.PreferencesGeneral.reportIssueTitle,
          description: L10n.PreferencesGeneral.reportIssueDescription(bugReportDisplayAddress)
        ) {
          Button(L10n.PreferencesGeneral.openReportPageButton) {
            openBugReportPage()
          }
          .buttonStyle(.bordered)
          .controlSize(.regular)
        }
      }
    }
    .task {
      guard !hasLoadedAsyncState else { return }
      hasLoadedAsyncState = true
      await Task.yield()
      startAtLogin = LoginItemManager.isEnabled
      initializeExportLocation()
    }
  }

  // MARK: - Helpers

  private var exportLocationDisplay: String {
    if exportLocation.isEmpty {
      return L10n.PreferencesGeneral.defaultSaveLocation
    }

    let displayPath = (exportLocation as NSString).abbreviatingWithTildeInPath
    if fileAccessManager.hasPersistedExportPermission {
      return displayPath
    }

    return L10n.PreferencesGeneral.accessNotGranted(displayPath)
  }

  private func initializeExportLocation() {
    fileAccessManager.ensureExportLocationInitialized()
    exportLocation = fileAccessManager.exportLocationPath
  }

  private func chooseExportLocation() {
    if let url = fileAccessManager.chooseExportDirectory(
      message: L10n.PreferencesGeneral.chooseSaveLocationMessage,
      prompt: L10n.PreferencesGeneral.saveHereButton,
      directoryURL: fileAccessManager.resolvedExportDirectoryURL()
    ) {
      exportLocation = url.path
    }
  }

  // MARK: - Onboarding

  private func restartOnboarding() {
    OnboardingFlowView.resetOnboarding()
    NSApp.keyWindow?.close()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
      NotificationCenter.default.post(name: .showOnboarding, object: nil)
    }
  }

  // MARK: - Help

  private var bugReportDisplayAddress: String {
    CrashReportService.bugReportURL.absoluteString.replacingOccurrences(of: "https://", with: "")
  }

  private func openBugReportPage() {
    NSWorkspace.shared.open(CrashReportService.bugReportURL)
  }
}

#Preview {
  GeneralSettingsView()
    .frame(width: 600, height: 500)
}
