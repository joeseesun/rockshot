//
//  PreferencesAnnotateSettingsView.swift
//  Rockshot
//
//  [INPUT]: 依赖 PreferencesKeys 的标注偏好键；依赖 AnnotateToolbarCustomizeSheet、
//           InlineAnnotateToolbarCustomizeSheet 与 InlineAreaVerticalSide
//  [OUTPUT]: 提供 AnnotateSettingsView（偏好设置「标注」页）
//  [POS]: 标注编辑器行为的设置页。工具分组里可打开主编辑器与截图并标注的工具栏自定义面板、选择截图并标注工具条的位置，以及控制截图并标注复制后是否自动退出
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI

struct AnnotateSettingsView: View {
  @AppStorage(PreferencesKeys.annotateClipboardImageOpenBehavior)
  private var annotateClipboardImageOpenBehavior = AnnotateClipboardImageBehavior.ask.rawValue
  @AppStorage(PreferencesKeys.annotateDefaultTool)
  private var annotateDefaultTool = AnnotationToolType.selection.rawValue
  @AppStorage(PreferencesKeys.annotateRememberLastTool)
  private var annotateRememberLastTool = false
  @AppStorage(PreferencesKeys.annotateCloseAfterInlineCopy)
  private var annotateCloseAfterInlineCopy = true
  @AppStorage(PreferencesKeys.annotateCloseAfterDrag) private var annotateCloseAfterDrag = true
  @AppStorage(PreferencesKeys.annotateBringForwardAfterDrag)
  private var annotateBringForwardAfterDrag = false
  @AppStorage(PreferencesKeys.annotateQuickPropertiesSyncEnabled)
  private var annotateQuickPropertiesSyncEnabled = true
  @AppStorage(PreferencesKeys.annotateCombineSaveAsEdit)
  private var annotateCombineSaveAsEdit = true
  @AppStorage(PreferencesKeys.annotateCropSnapToEdgesEnabled)
  private var annotateCropSnapToEdgesEnabled = true
  @AppStorage(PreferencesKeys.annotateAutoExpandCanvasEnabled)
  private var annotateAutoExpandCanvasEnabled = true
  @AppStorage(PreferencesKeys.annotateHighlighterTextSnappingEnabled)
  private var annotateHighlighterTextSnappingEnabled = true
  @AppStorage(PreferencesKeys.annotateScrollWheelAdjustEnabled)
  private var annotateScrollWheelAdjustEnabled = true
  @AppStorage(PreferencesKeys.annotateShowsAIDock) private var annotateShowsAIDock = false
  @AppStorage(PreferencesKeys.annotateShowsModeSwitcher) private var annotateShowsModeSwitcher = false
  @AppStorage(PreferencesKeys.annotateShowsSidebarOnOpen) private var annotateShowsSidebarOnOpen = false
  @AppStorage(PreferencesKeys.annotateInlineToolbarSide)
  private var inlineToolbarSide = InlineAreaVerticalSide.below
  @State private var isCustomizingToolbar = false
  @State private var isCustomizingInlineToolbar = false

  @AppStorage(PreferencesKeys.annotateRedactionDetectCredentials) private var redactCredentials = true
  @AppStorage(PreferencesKeys.annotateRedactionDetectPhone) private var redactPhone = true
  @AppStorage(PreferencesKeys.annotateRedactionDetectEmail) private var redactEmail = true
  @AppStorage(PreferencesKeys.annotateRedactionDetectCardAndID) private var redactCardAndID = true
  @AppStorage(PreferencesKeys.annotateRedactionDetectPersonName) private var redactPersonName = false
  @AppStorage(PreferencesKeys.annotateRedactionDetectURLAndIP) private var redactURLAndIP = false
  @AppStorage(PreferencesKeys.annotateRedactionDefaultStyle) private var redactDefaultStyle = "skeleton"
  @AppStorage(PreferencesKeys.annotateRedactionCustomTerms) private var redactCustomTerms = ""
  @State private var isCustomTermsExpanded = false

  private var customTermCount: Int {
    AnnotateRedactionPolicy.parseCustomTerms(from: redactCustomTerms).count
  }

  var body: some View {
    PrefForm {
      PrefSection(L10n.SuperAnnotate.redactionSectionTitle) {
        SettingRow(title: L10n.SuperAnnotate.redactionRuleCredentials, description: nil) {
          Toggle("", isOn: $redactCredentials)
            .labelsHidden()
        }

        SettingRow(title: L10n.SuperAnnotate.redactionRulePhone, description: nil) {
          Toggle("", isOn: $redactPhone)
            .labelsHidden()
        }

        SettingRow(title: L10n.SuperAnnotate.redactionRuleEmail, description: nil) {
          Toggle("", isOn: $redactEmail)
            .labelsHidden()
        }

        SettingRow(title: L10n.SuperAnnotate.redactionRuleCardAndID, description: nil) {
          Toggle("", isOn: $redactCardAndID)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperAnnotate.redactionRulePersonName,
          description: L10n.SuperAnnotate.redactionRulePersonNameDescription
        ) {
          Toggle("", isOn: $redactPersonName)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperAnnotate.redactionRuleURLAndIP,
          description: L10n.SuperAnnotate.redactionRuleURLAndIPDescription
        ) {
          Toggle("", isOn: $redactURLAndIP)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.SuperAnnotate.redactionDefaultStyleTitle,
          description: L10n.SuperAnnotate.redactionDefaultStyleDescription
        ) {
          Picker("", selection: $redactDefaultStyle) {
            Text(L10n.SuperAnnotate.skeletonRedact).tag("skeleton")
            Text(BlurType.pixelated.displayName).tag("pixelated")
            Text(BlurType.gaussian.displayName).tag("gaussian")
            Text(L10n.SuperAnnotate.secureRedact).tag("secureRedact")
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
          .frame(width: 180, alignment: .trailing)
        }

        VStack(alignment: .leading, spacing: 8) {
          Button {
            withAnimation(.easeInOut(duration: 0.16)) {
              isCustomTermsExpanded.toggle()
            }
          } label: {
            HStack(spacing: 6) {
              Image(systemName: isCustomTermsExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
              Text(L10n.SuperAnnotate.redactionCustomTermsTitle)
                .font(.body)
                .foregroundStyle(.primary)
              if customTermCount > 0 {
                Text("\(customTermCount)")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 1)
                  .background(Capsule().fill(Color.primary.opacity(0.08)))
              }
              Spacer()
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if isCustomTermsExpanded {
            ZStack(alignment: .topLeading) {
              TextEditor(text: $redactCustomTerms)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 72, maxHeight: 120)
                .padding(6)
                .background(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                )

              if redactCustomTerms.isEmpty {
                Text(L10n.SuperAnnotate.redactionCustomTermsPlaceholder)
                  .font(.system(size: 12))
                  .foregroundStyle(.tertiary)
                  .padding(.horizontal, 11)
                  .padding(.vertical, 10)
                  .allowsHitTesting(false)
              }
            }
          }
        }
        .padding(.vertical, 2)
      }

      PrefSection(L10n.PreferencesAnnotate.toolsSection) {
        SettingRow(
          title: L10n.PreferencesAnnotate.rememberLastToolTitle,
          description: L10n.PreferencesAnnotate.rememberLastToolDescription
        ) {
          Toggle("", isOn: $annotateRememberLastTool)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.PreferencesAnnotate.defaultToolTitle,
          description: L10n.PreferencesAnnotate.defaultToolDescription
        ) {
          Picker("", selection: $annotateDefaultTool) {
            ForEach(AnnotationToolType.inlineAnnotateTools) { tool in
              Label { Text(tool.displayName) } icon: { Image.glyph(tool.icon) }.tag(tool.rawValue)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
          .frame(width: 180, alignment: .trailing)
          .disabled(annotateRememberLastTool)
          .opacity(annotateRememberLastTool ? 0.55 : 1)
        }

        SettingRow(
          title: L10n.PreferencesAnnotate.toolbarLayoutTitle,
          description: L10n.PreferencesAnnotate.toolbarLayoutDescription
        ) {
          Button(L10n.PreferencesAnnotate.toolbarLayoutButton) { isCustomizingToolbar = true }
        }

        SettingRow(
          title: L10n.PreferencesAnnotate.inlineToolbarLayoutTitle,
          description: L10n.PreferencesAnnotate.inlineToolbarLayoutDescription
        ) {
          Button(L10n.PreferencesAnnotate.toolbarLayoutButton) { isCustomizingInlineToolbar = true }
        }

        SettingRow(
          title: L10n.PreferencesAnnotate.inlineToolbarSideTitle,
          description: L10n.PreferencesAnnotate.inlineToolbarSideDescription
        ) {
          Picker("", selection: $inlineToolbarSide) {
            Text(L10n.PreferencesAnnotate.inlineToolbarSideAbove).tag(InlineAreaVerticalSide.above)
            Text(L10n.PreferencesAnnotate.inlineToolbarSideBelow).tag(InlineAreaVerticalSide.below)
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .fixedSize()
          .frame(width: 180, alignment: .trailing)
        }

        SettingRow(
          title: L10n.PreferencesAnnotate.closeAfterInlineCopyTitle,
          description: L10n.PreferencesAnnotate.closeAfterInlineCopyDescription
        ) {
          Toggle("", isOn: $annotateCloseAfterInlineCopy)
            .labelsHidden()
        }

        SettingRow(
          title: L10n.PreferencesAnnotate.closeAfterDragTitle,
          description: L10n.PreferencesAnnotate.closeAfterDragDescription
        ) {
          Toggle("", isOn: $annotateCloseAfterDrag)
            .labelsHidden()
        }
      }

      PrefAdvancedDisclosure(title: L10n.PreferencesAnnotate.moreAnnotateOptions) {
        PrefSection(L10n.PreferencesAnnotate.drawingSection) {
          SettingRow(
            title: L10n.PreferencesAnnotate.quickPropertiesSyncTitle,
            description: L10n.PreferencesAnnotate.quickPropertiesSyncDescription
          ) {
            Toggle("", isOn: $annotateQuickPropertiesSyncEnabled)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.AnnotateUI.autoExpandCanvas,
            description: L10n.AnnotateUI.autoExpandCanvasDescription
          ) {
            Toggle("", isOn: $annotateAutoExpandCanvasEnabled)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.AnnotateUI.cropSnapToEdges,
            description: L10n.AnnotateUI.cropSnapToEdgesDescription
          ) {
            Toggle("", isOn: $annotateCropSnapToEdgesEnabled)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.AnnotateUI.highlighterTextSnapping,
            description: L10n.AnnotateUI.highlighterTextSnappingDescription
          ) {
            Toggle("", isOn: $annotateHighlighterTextSnappingEnabled)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.PreferencesAnnotate.scrollWheelAdjustTitle,
            description: L10n.PreferencesAnnotate.scrollWheelAdjustDescription
          ) {
            Toggle("", isOn: $annotateScrollWheelAdjustEnabled)
              .labelsHidden()
          }
        }

        PrefSection(L10n.PreferencesAnnotate.openSaveSection) {
          SettingRow(
            title: L10n.PreferencesAnnotate.clipboardTitle,
            description: L10n.PreferencesAnnotate.clipboardDescription
          ) {
            Picker("", selection: $annotateClipboardImageOpenBehavior) {
              ForEach(AnnotateClipboardImageBehavior.allCases) { behavior in
                Text(behavior.displayName).tag(behavior.rawValue)
              }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .frame(width: 180, alignment: .trailing)
          }

          SettingRow(
            title: L10n.PreferencesAnnotate.combineSaveAsEditTitle,
            description: L10n.PreferencesAnnotate.combineSaveAsEditDescription
          ) {
            Toggle("", isOn: $annotateCombineSaveAsEdit)
              .labelsHidden()
          }
        }

        PrefSection(L10n.PreferencesAnnotate.interfaceSection) {
          SettingRow(
            title: L10n.PreferencesAnnotate.showSidebarOnOpenTitle,
            description: L10n.PreferencesAnnotate.showSidebarOnOpenDescription
          ) {
            Toggle("", isOn: $annotateShowsSidebarOnOpen)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.PreferencesAnnotate.showAIDockTitle,
            description: L10n.PreferencesAnnotate.showAIDockDescription
          ) {
            Toggle("", isOn: $annotateShowsAIDock)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.PreferencesAnnotate.showModeSwitcherTitle,
            description: L10n.PreferencesAnnotate.showModeSwitcherDescription
          ) {
            Toggle("", isOn: $annotateShowsModeSwitcher)
              .labelsHidden()
          }

          SettingRow(
            title: L10n.PreferencesAnnotate.bringForwardAfterDragTitle,
            description: L10n.PreferencesAnnotate.bringForwardAfterDragDescription
          ) {
            Toggle("", isOn: $annotateBringForwardAfterDrag)
              .labelsHidden()
          }
          .disabled(annotateCloseAfterDrag)
        }
      }
    }
    .sheet(isPresented: $isCustomizingToolbar) {
      AnnotateToolbarCustomizeSheet()
    }
    .sheet(isPresented: $isCustomizingInlineToolbar) {
      InlineAnnotateToolbarCustomizeSheet()
    }
  }
}

#Preview {
  AnnotateSettingsView()
    .frame(width: 600, height: 550)
}
