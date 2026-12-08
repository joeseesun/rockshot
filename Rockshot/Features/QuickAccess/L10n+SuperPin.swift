/**
 * [INPUT]: 依赖 L10n.string 的分片查表；键前缀 quick-access. 落在 Features/QuickAccess.xcstrings。
 * [OUTPUT]: 提供 L10n.SuperPin：穿透临摹、像素放大镜、钉图 OCR、边缘折叠及右侧统一临时中转架的界面文案。
 * [POS]: 超级钉图与临时中转架的本地文案入口。不改共享的 L10n.swift，钉图视图、中转架抽屉、边缘接收器与菜单栏均从这里取字。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation

extension L10n {
  nonisolated enum SuperPin {
    static let ghostEnter = L10n.string(
      "quick-access.super-pin.ghost-enter",
      defaultValue: "Click-through overlay (T)",
      comment: "Pinned screenshot tooltip: make the pin translucent and let clicks pass through to the app below"
    )
    static let ghostExit = L10n.string(
      "quick-access.super-pin.ghost-exit",
      defaultValue: "Exit click-through (T, or hold ⌥)",
      comment: "Pinned screenshot tooltip on the corner pill that leaves click-through mode"
    )
    static let ghostShort = L10n.string(
      "quick-access.super-pin.ghost-short",
      defaultValue: "Click-through",
      comment: "Short HUD suffix shown after the opacity percent while the pin lets clicks pass through"
    )
    static let pixelShort = L10n.string(
      "quick-access.super-pin.pixel-short",
      defaultValue: "Pixels",
      comment: "Short HUD suffix shown after the zoom percent when the pin renders crisp pixels"
    )
    static let recognizeText = L10n.string(
      "quick-access.super-pin.ocr",
      defaultValue: "Copy text (O)",
      comment: "Pinned screenshot tooltip: recognize the text in the pinned image and copy it"
    )
    static let recognizing = L10n.string(
      "quick-access.super-pin.recognizing",
      defaultValue: "Recognizing…",
      comment: "Pinned screenshot HUD while text recognition runs"
    )
    static let copiedText = L10n.string(
      "quick-access.super-pin.copied-text",
      defaultValue: "Text copied",
      comment: "Pinned screenshot HUD after recognized text was copied to the clipboard"
    )
    static let noText = L10n.string(
      "quick-access.super-pin.no-text",
      defaultValue: "No text found",
      comment: "Pinned screenshot HUD when text recognition found nothing"
    )
    static let collapse = L10n.string(
      "quick-access.super-pin.collapse",
      defaultValue: "Tuck into right shelf (E)",
      comment: "Pinned screenshot tooltip: tuck the pin into the right-edge shelf stack"
    )
    static let expand = L10n.string(
      "quick-access.super-pin.expand",
      defaultValue: "Show pinned screenshot",
      comment: "Accessibility label of the shelf item that restores a tucked pin"
    )
    static var liveTextToggle: String {
      L10n.string(
        "quick-access.super-pin.live-text-toggle",
        defaultValue: "Select text on pin (L, or hold ⌘)",
        comment: "Pinned screenshot tooltip: toggle Live Text selection mode"
      )
    }
    static var liveTextActiveHUD: String {
      L10n.string(
        "quick-access.super-pin.live-text-active",
        defaultValue: "Text selection · Esc to exit",
        comment: "HUD shown when Live Text selection mode is enabled on a pin"
      )
    }
    static var quickAnnotateToggle: String {
      L10n.string(
        "quick-access.super-pin.quick-annotate",
        defaultValue: "Annotate on pin (A)",
        comment: "Pinned screenshot tooltip: draw quick annotations directly on the pin"
      )
    }
    static var annotatedHUD: String {
      L10n.string(
        "quick-access.super-pin.annotated-hud",
        defaultValue: "Pin updated",
        comment: "HUD shown after committing quick annotations onto a pin"
      )
    }
    static var copyImage: String {
      L10n.string(
        "quick-access.super-pin.copy-image",
        defaultValue: "Copy Image",
        comment: "Context menu item on a pinned window to copy the pinned image"
      )
    }
    static var copiedImageHUD: String {
      L10n.string(
        "quick-access.super-pin.copied-image-hud",
        defaultValue: "Image copied",
        comment: "HUD shown after copying a pinned image to clipboard"
      )
    }
    static var savedImageHUD: String {
      L10n.string(
        "quick-access.super-pin.saved-image-hud",
        defaultValue: "Saved",
        comment: "HUD shown after saving a pinned image to disk"
      )
    }
    static var openInAnnotate: String {
      L10n.string(
        "quick-access.super-pin.open-in-annotate",
        defaultValue: "Open in Annotate",
        comment: "Context menu item on a pinned window to open it in the full Annotate editor"
      )
    }
    static var moveBarHelp: String {
      L10n.string(
        "quick-access.super-pin.move-bar-help",
        defaultValue: "Drag to move window (or hold Space anywhere)",
        comment: "Tooltip for the dedicated move handle on the pinned window top control bar"
      )
    }
    static var moreToolsHelp: String {
      L10n.string(
        "quick-access.super-pin.more-tools-help",
        defaultValue: "More tools",
        comment: "Tooltip for the compact overflow menu button on a small pinned window"
      )
    }
    static var restoreActualSizeHelp: String {
      L10n.string(
        "quick-access.super-pin.restore-actual-size",
        defaultValue: "Restore 100% size (⌘0)",
        comment: "Tooltip for the quick restore button on a micro-sized pinned thumbnail"
      )
    }
    static var shelfBentoShort: String {
      L10n.string(
        "quick-access.super-pin.shelf-bento-short",
        defaultValue: "Bento",
        comment: "Short footer pill button title in pin shelf to open Bento Studio"
      )
    }
    static var colorRed: String {
      L10n.string(
        "quick-access.super-pin.color-red",
        defaultValue: "Red",
        comment: "Quick annotate color swatch tooltip"
      )
    }
    static var colorOrange: String {
      L10n.string(
        "quick-access.super-pin.color-orange",
        defaultValue: "Orange",
        comment: "Quick annotate color swatch tooltip"
      )
    }
    static var colorGreen: String {
      L10n.string(
        "quick-access.super-pin.color-green",
        defaultValue: "Green",
        comment: "Quick annotate color swatch tooltip"
      )
    }
    static var colorBlue: String {
      L10n.string(
        "quick-access.super-pin.color-blue",
        defaultValue: "Blue",
        comment: "Quick annotate color swatch tooltip"
      )
    }
    static var colorWhite: String {
      L10n.string(
        "quick-access.super-pin.color-white",
        defaultValue: "White",
        comment: "Quick annotate color swatch tooltip"
      )
    }
    static var liveTextSettingTitle: String {
      L10n.string(
        "preferences-quick-access.pin-live-text-title",
        defaultValue: "Enable Live Text on Pinned Screenshots",
        comment: "Setting title for enabling VisionKit Live Text selection on pinned screenshots"
      )
    }
    static var liveTextSettingDescription: String {
      L10n.string(
        "preferences-quick-access.pin-live-text-description",
        defaultValue: "Select partial text or click links directly on pinned images (toggle with L or hold ⌘ while dragging).",
        comment: "Setting description for Live Text on pinned screenshots"
      )
    }

    // 边框美化开关
    static let beautifyOn = L10n.string(
      "quick-access.super-pin.beautify-on",
      defaultValue: "Enable border beautify (B)",
      comment: "Pinned screenshot tooltip: apply border beautify frame to the pinned card"
    )
    static let beautifyOff = L10n.string(
      "quick-access.super-pin.beautify-off",
      defaultValue: "Disable border beautify (B)",
      comment: "Pinned screenshot tooltip: remove border beautify frame from the pinned card"
    )
    static let beautifyEnabledHUD = L10n.string(
      "quick-access.super-pin.beautify-enabled-hud",
      defaultValue: "Border beautify on",
      comment: "Pinned screenshot HUD when border beautify is turned on"
    )
    static let beautifyDisabledHUD = L10n.string(
      "quick-access.super-pin.beautify-disabled-hud",
      defaultValue: "Border beautify off",
      comment: "Pinned screenshot HUD when border beautify is turned off"
    )
    static let beautifyMenuTitle = L10n.string(
      "quick-access.super-pin.beautify-menu-title",
      defaultValue: "Border Beautify",
      comment: "Context menu submenu title for pinned screenshot border beautify options"
    )
    static let beautifyPaddingCompact = L10n.string(
      "quick-access.super-pin.beautify-padding-compact",
      defaultValue: "Compact Border",
      comment: "Compact border padding option for pin beautify"
    )
    static let beautifyPaddingStandard = L10n.string(
      "quick-access.super-pin.beautify-padding-standard",
      defaultValue: "Standard Border",
      comment: "Standard border padding option for pin beautify"
    )
    static let beautifyPaddingSpacious = L10n.string(
      "quick-access.super-pin.beautify-padding-spacious",
      defaultValue: "Spacious Border",
      comment: "Spacious border padding option for pin beautify"
    )
    static let beautifySettingTitle = L10n.string(
      "quick-access.super-pin.beautify-setting-title",
      defaultValue: "Pinned card border beautify",
      comment: "Preferences toggle title for enabling border beautify on pinned cards"
    )
    static let beautifySettingDescription = L10n.string(
      "quick-access.super-pin.beautify-setting-description",
      defaultValue: "Off by default; remembers your last toggle on pinned screenshots",
      comment: "Preferences toggle description for pinned card border beautify"
    )
    static let beautifyStyleSettingTitle = L10n.string(
      "quick-access.super-pin.beautify-style-setting-title",
      defaultValue: "Beautify style",
      comment: "Preferences row title for selecting shared beautify gradient and border padding"
    )
    static let beautifyStyleSettingDescription = L10n.string(
      "quick-access.super-pin.beautify-style-setting-description",
      defaultValue: "Shared by pinned cards, Quick Access Beautify, and the editor's default backdrop",
      comment: "Preferences row description explaining the shared beautify style"
    )

    // 右侧收纳栈与多图同画布
    static func shelfExpandAccessibility(_ count: Int) -> String {
      String(
        format: L10n.string(
          "quick-access.super-pin.shelf-expand-a11y",
          defaultValue: "Open pin shelf (%d items)",
          comment: "Accessibility label for the collapsed right-edge pin shelf"
        ),
        count
      )
    }
    static func shelfTooltip(_ count: Int) -> String {
      String(
        format: L10n.string(
          "quick-access.super-pin.shelf-tooltip",
          defaultValue: "Pin shelf · %d tucked",
          comment: "Tooltip on the collapsed right-edge pin shelf"
        ),
        count
      )
    }
    static func shelfHeaderCount(_ count: Int) -> String {
      String(
        format: L10n.string(
          "quick-access.super-pin.shelf-header-count",
          defaultValue: "Shelf · %d",
          comment: "Expanded pin shelf header when no subset is selected"
        ),
        count
      )
    }
    static func shelfHeaderSelected(_ selected: Int, _ total: Int) -> String {
      String(
        format: L10n.string(
          "quick-access.super-pin.shelf-header-selected",
          defaultValue: "Selected %d / %d",
          comment: "Expanded pin shelf header showing selected count out of total"
        ),
        selected,
        total
      )
    }
    static let shelfSelectAll = L10n.string(
      "quick-access.super-pin.shelf-select-all",
      defaultValue: "Select all",
      comment: "Tooltip for select all button in pin shelf"
    )
    static let shelfDeselectAll = L10n.string(
      "quick-access.super-pin.shelf-deselect-all",
      defaultValue: "Clear selection",
      comment: "Tooltip for deselect all button in pin shelf"
    )
    static let shelfPinOpen = L10n.string(
      "quick-access.super-pin.shelf-pin-open",
      defaultValue: "Keep shelf open",
      comment: "Tooltip for keeping the pin shelf drawer open"
    )
    static let shelfUnpinOpen = L10n.string(
      "quick-access.super-pin.shelf-unpin-open",
      defaultValue: "Auto-hide shelf",
      comment: "Tooltip for allowing the pin shelf drawer to auto-collapse on pointer leave"
    )
    static let shelfRestoreAll = L10n.string(
      "quick-access.super-pin.shelf-restore-all",
      defaultValue: "Restore all to desktop",
      comment: "Tooltip for restoring all tucked pins back to desktop"
    )
    static let shelfRestoreSingle = L10n.string(
      "quick-access.super-pin.shelf-restore-single",
      defaultValue: "Restore to desktop",
      comment: "Tooltip for restoring a single tucked pin back to desktop"
    )
    static func shelfDragOutCount(_ count: Int) -> String {
      String(
        format: L10n.string(
          "quick-access.super-pin.shelf-drag-out-count",
          defaultValue: "Drag %d",
          comment: "Bottom drag handle label for dragging selected or all tucked pins to another app"
        ),
        count
      )
    }
    static let shelfDragOutHelp = L10n.string(
      "quick-access.super-pin.shelf-drag-out-help",
      defaultValue: "Drag images into X, chat, Finder, or an editing canvas",
      comment: "Tooltip for the multi-image drag handle in the pin shelf"
    )
    static let shelfCombineCanvas = L10n.string(
      "quick-access.super-pin.shelf-combine-canvas",
      defaultValue: "Edit on Canvas",
      comment: "Primary action button in pin shelf to combine selected images onto one free canvas"
    )
    static let shelfCombineCanvasHelp = L10n.string(
      "quick-access.super-pin.shelf-combine-canvas-help",
      defaultValue: "Place images on one canvas to arrange, annotate, and beautify together",
      comment: "Tooltip for combining shelf images on one canvas"
    )
    static let shelfEditSingle = L10n.string(
      "quick-access.super-pin.shelf-edit-single",
      defaultValue: "Edit",
      comment: "Primary action button in pin shelf when a single image is targeted"
    )
    static let shelfOpenBento = L10n.string(
      "quick-access.super-pin.shelf-open-bento",
      defaultValue: "Open in Bento Studio",
      comment: "Tooltip for opening 2-5 shelf images in Bento & Before/After Studio"
    )
    static func combineAllPinsToCanvas(_ count: Int) -> String {
      String(
        format: L10n.string(
          "quick-access.super-pin.combine-all-pins",
          defaultValue: "Combine All %d Pins on Canvas",
          comment: "Context menu item on a pinned window to open all active pins in one canvas"
        ),
        count
      )
    }

    // 统一临时中转架（Drop Shelf）扩展文案
    static var shelfDropHere: String {
      L10n.string(
        "quick-access.drop-shelf.drop-here",
        defaultValue: "Drop to Stash",
        comment: "Label inside the right-edge magnetic drop receptor when waking during a file drag"
      )
    }
    static var shelfDefaultLockOnHelp: String {
      L10n.string(
        "quick-access.drop-shelf.default-lock-on",
        defaultValue: "Default lock ON · new items stay for repeated drags",
        comment: "Tooltip when default lock for newly stashed Drop Shelf items is enabled"
      )
    }
    static var shelfDefaultLockOffHelp: String {
      L10n.string(
        "quick-access.drop-shelf.default-lock-off",
        defaultValue: "Default lock OFF · new items auto-remove after drag (click to keep)",
        comment: "Tooltip when default lock for newly stashed Drop Shelf items is disabled"
      )
    }
    static var shelfClearUnlocked: String {
      L10n.string(
        "quick-access.drop-shelf.clear-unlocked",
        defaultValue: "Clear unlocked items",
        comment: "Tooltip and action to remove all unlocked stashed items from the Drop Shelf"
      )
    }
    static var shelfLockItem: String {
      L10n.string(
        "quick-access.drop-shelf.lock-item",
        defaultValue: "Lock for Repeated Use (⌥-click for all)",
        comment: "Tooltip and context menu item to lock a shelf item so it stays after dragging out"
      )
    }
    static var shelfUnlockItem: String {
      L10n.string(
        "quick-access.drop-shelf.unlock-item",
        defaultValue: "Unlock (auto-remove after drag · ⌥-click for all)",
        comment: "Tooltip and context menu item to unlock a shelf item so it auto-consumes after drag"
      )
    }
    static var shelfLockAll: String {
      L10n.string(
        "quick-access.drop-shelf.lock-all",
        defaultValue: "Lock All Items",
        comment: "Context menu action to lock every item on the Drop Shelf"
      )
    }
    static var shelfUnlockAll: String {
      L10n.string(
        "quick-access.drop-shelf.unlock-all",
        defaultValue: "Unlock All Items",
        comment: "Context menu action to unlock every item on the Drop Shelf"
      )
    }
    static var shelfCopyItem: String {
      L10n.string(
        "quick-access.drop-shelf.copy-item",
        defaultValue: "Copy to Clipboard",
        comment: "Context menu action to copy a Drop Shelf item to the system clipboard"
      )
    }
    static var shelfRevealInFinder: String {
      L10n.string(
        "quick-access.drop-shelf.reveal-in-finder",
        defaultValue: "Show in Finder",
        comment: "Tooltip and context menu action to reveal a stashed Drop Shelf file in Finder"
      )
    }
    static var shelfRevealShort: String {
      L10n.string(
        "quick-access.drop-shelf.reveal-short",
        defaultValue: "Finder",
        comment: "Short footer pill button title in Drop Shelf to reveal targeted files in Finder"
      )
    }
    static var shelfOpenItem: String {
      L10n.string(
        "quick-access.drop-shelf.open-item",
        defaultValue: "Open",
        comment: "Context menu action to open a non-image stashed file or video"
      )
    }
    static var shelfMergeStack: String {
      L10n.string(
        "quick-access.drop-shelf.merge-stack",
        defaultValue: "Merge Selected into Stack",
        comment: "Context menu action to merge multiple selected Drop Shelf items into a single file stack"
      )
    }
    static var shelfSplitStack: String {
      L10n.string(
        "quick-access.drop-shelf.split-stack",
        defaultValue: "Split Stack into Individual Files",
        comment: "Context menu action to expand a multi-file stack into separate Drop Shelf cards"
      )
    }
    static var shelfPackZip: String {
      L10n.string(
        "quick-access.drop-shelf.pack-zip",
        defaultValue: "Pack as ZIP",
        comment: "Context menu and footer action to archive targeted Drop Shelf files into a single ZIP"
      )
    }
    static var shelfConvertPNG: String {
      L10n.string(
        "quick-access.drop-shelf.convert-png",
        defaultValue: "Convert to PNG (WeChat Moments)",
        comment: "Context menu action converting WebP/HEIC/TIFF image on the Drop Shelf to lossless PNG"
      )
    }
    static var shelfRemoveItem: String {
      L10n.string(
        "quick-access.drop-shelf.remove-item",
        defaultValue: "Remove from Shelf",
        comment: "Tooltip and destructive context menu item to remove an item from the Drop Shelf"
      )
    }
    static var shelfFolderSubtitle: String {
      L10n.string(
        "quick-access.drop-shelf.folder-subtitle",
        defaultValue: "Folder",
        comment: "Subtitle displayed on a Drop Shelf card representing a folder"
      )
    }
    static func shelfStackTitle(_ count: Int, _ firstName: String) -> String {
      L10n.format(
        "quick-access.drop-shelf.stack-title",
        defaultValue: "%d files · %@",
        comment: "Title of a merged multi-file stack card on the Drop Shelf",
        count,
        firstName
      )
    }
    static func shelfStackBadge(_ count: Int) -> String {
      L10n.format(
        "quick-access.drop-shelf.stack-badge",
        defaultValue: "%d items",
        comment: "Compact count badge shown on a multi-file stack card in the Drop Shelf",
        count
      )
    }
    static func menuBarShelfTooltip(_ count: Int) -> String {
      L10n.format(
        "quick-access.drop-shelf.menubar-tooltip",
        defaultValue: "Rockshot · Drop Shelf (%d)",
        comment: "Menu bar status item tooltip when idle and the Drop Shelf holds items",
        count
      )
    }
    static func menuExpandDropShelf(_ count: Int) -> String {
      L10n.format(
        "quick-access.drop-shelf.menu-expand",
        defaultValue: "Open Drop Shelf (%d)",
        comment: "Menu bar item opening and pinning open the right-edge Drop Shelf",
        count
      )
    }
    static var menuClearUnlockedDropShelf: String {
      L10n.string(
        "quick-access.drop-shelf.menu-clear-unlocked",
        defaultValue: "Clear Unlocked Shelf Items",
        comment: "Menu bar item clearing unlocked temporary files from the Drop Shelf"
      )
    }

    // 原地浮岛（Dropover）与菜单栏 Dropzone
    static var floatingIslandDropTitle: String {
      L10n.string(
        "quick-access.drop-shelf.island-drop-title",
        defaultValue: "Release to Stash",
        comment: "Primary title inside the cursor-anchored floating drop island receptor"
      )
    }
    static var floatingIslandDropSubtitle: String {
      L10n.string(
        "quick-access.drop-shelf.island-drop-subtitle",
        defaultValue: "Files, folders & images · Hold ⇧ to stack",
        comment: "Secondary hint inside the floating drop island receptor"
      )
    }
    static func floatingIslandHeader(_ count: Int) -> String {
      L10n.format(
        "quick-access.drop-shelf.island-header",
        defaultValue: "Drop Shelf (%d)",
        comment: "Header title of the stashed floating drop island showing item count",
        count
      )
    }
    static var floatingIslandDragAll: String {
      L10n.string(
        "quick-access.drop-shelf.island-drag-all",
        defaultValue: "Drag all",
        comment: "Drag handle label on the floating drop island footer"
      )
    }
    static var floatingIslandDockToRight: String {
      L10n.string(
        "quick-access.drop-shelf.island-dock-right",
        defaultValue: "Dock to Right Shelf",
        comment: "Tooltip and accessibility label to move floating island items into the right-edge Drop Shelf"
      )
    }
    static var floatingIslandDockShort: String {
      L10n.string(
        "quick-access.drop-shelf.island-dock-short",
        defaultValue: "Dock",
        comment: "Short footer button title on floating drop island to dock into right-edge shelf"
      )
    }
    static var dropzoneMainTitle: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-main-title",
        defaultValue: "Drop to Stash",
        comment: "Main drop area title in the menu bar Dropzone popover"
      )
    }
    static var dropzoneMainStackTitle: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-main-stack-title",
        defaultValue: "Drop as Stack (⇧)",
        comment: "Main drop area title in the menu bar Dropzone popover when Shift is held"
      )
    }
    static var dropzoneMainSubtitle: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-main-subtitle",
        defaultValue: "Files, folders, images & text · Hold ⇧ to stack",
        comment: "Main drop area subtitle in the menu bar Dropzone popover"
      )
    }
    static var dropzoneActionAnnotate: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-action-annotate",
        defaultValue: "Annotate",
        comment: "Quick action tile title in menu bar Dropzone to open image in Annotate editor"
      )
    }
    static var dropzoneActionBento: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-action-bento",
        defaultValue: "Bento",
        comment: "Quick action tile title in menu bar Dropzone to open image in Slicer/Bento Studio"
      )
    }
    static var dropzoneActionAI: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-action-ai",
        defaultValue: "Send AI",
        comment: "Quick action tile title in menu bar Dropzone to send to desktop AI app"
      )
    }
    static var dropzoneActionCloud: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-action-cloud",
        defaultValue: "Share",
        comment: "Quick action tile title in menu bar Dropzone to upload to cloud or run automation"
      )
    }
    static func dropzoneZipReady(_ fileName: String) -> String {
      L10n.format(
        "quick-access.drop-shelf.dropzone-zip-ready",
        defaultValue: "Packed %@ and copied to clipboard",
        comment: "Toast shown when Dropzone ZIP action succeeds",
        fileName
      )
    }
    static var dropzoneZipFailed: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-zip-failed",
        defaultValue: "Could not create ZIP archive",
        comment: "Toast shown when Dropzone ZIP action fails"
      )
    }
    static var dropzoneNeedImagesStashed: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-need-images-stashed",
        defaultValue: "No images found — stashed to Drop Shelf instead",
        comment: "Toast shown when non-image files are dropped onto an image-only Dropzone action"
      )
    }
    static var dropzoneCopiedAIPath: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-copied-ai-path",
        defaultValue: "Copied @path for AI CLI",
        comment: "Toast shown when Dropzone Send AI copies @path fallback"
      )
    }
    static var dropzoneUploadedLinkCopied: String {
      L10n.string(
        "quick-access.drop-shelf.dropzone-uploaded-link-copied",
        defaultValue: "Uploaded and link copied",
        comment: "Toast shown when Dropzone cloud upload succeeds"
      )
    }

    // 临时中转架偏好设置
    static var dropShelfTabTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-tab",
        defaultValue: "Drop Shelf",
        comment: "Sidebar tab title for Drop Shelf settings"
      )
    }
    static var dropShelfTriggerSectionTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-triggers-section",
        defaultValue: "Triggers",
        comment: "Drop Shelf settings section for wake triggers"
      )
    }
    static var dropShelfBehaviorSectionTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-behavior-section",
        defaultValue: "Docking & Lock",
        comment: "Drop Shelf settings section for docking and default lock behavior"
      )
    }
    static var dropShelfDefaultLockTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-default-lock-title",
        defaultValue: "Lock new stashed items by default",
        comment: "Preferences toggle title for default lock on new Drop Shelf items"
      )
    }
    static var dropShelfDefaultLockDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-default-lock-desc",
        defaultValue: "Keep newly stashed files, images, and text in the Drop Shelf after dragging them out so they can be reused repeatedly",
        comment: "Preferences toggle description for default lock on new Drop Shelf items"
      )
    }
    static var dropShelfSectionTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-section",
        defaultValue: "Temporary Drop Shelf",
        comment: "Preferences section header for Drop Shelf settings"
      )
    }
    static var dropShelfAutoShowOnDragTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-auto-show-drag-title",
        defaultValue: "Auto-show right shelf while dragging",
        comment: "Preferences toggle title for Yoink-style automatic right-edge shelf reveal on any drag"
      )
    }
    static var dropShelfAutoShowOnDragDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-auto-show-drag-desc",
        defaultValue: "Slide out the right-edge Drop Shelf as soon as you start dragging files, images, or text; retracts on release if unused",
        comment: "Preferences toggle description for automatic right-edge shelf reveal on drag"
      )
    }
    static var dropShelfShakeSettingTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-shake-title",
        defaultValue: "Shake while dragging to summon",
        comment: "Preferences toggle title for Dropover-style shake-to-shelf trigger"
      )
    }
    static var dropShelfShakeSettingDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-shake-desc",
        defaultValue: "Quickly shake a dragged file, folder, or image to pop up a floating shelf right under your cursor",
        comment: "Preferences toggle description for shake-to-shelf trigger"
      )
    }
    static var dropShelfSpaceSettingTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-space-title",
        defaultValue: "Press Space while dragging to summon",
        comment: "Preferences toggle title for pressing Space during drag to summon floating island"
      )
    }
    static var dropShelfSpaceSettingDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-space-desc",
        defaultValue: "Tap Space while holding a dragged item for trackpad-friendly instant staging",
        comment: "Preferences toggle description for Space-while-dragging trigger"
      )
    }
    static var dropShelfMenuBarDropzoneTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-menubar-dropzone-title",
        defaultValue: "Menu bar Dropzone drawer",
        comment: "Preferences toggle title for menu bar Dropzone popover"
      )
    }
    static var dropShelfMenuBarDropzoneDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-menubar-dropzone-desc",
        defaultValue: "Drag near the menu bar icon to slide out quick staging and action tiles (ZIP, Annotate, Bento, AI, Share)",
        comment: "Preferences toggle description for menu bar Dropzone popover"
      )
    }
    static var dropShelfEdgeWakeTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-edge-wake-title",
        defaultValue: "Right-edge magnetic wake",
        comment: "Preferences toggle title for Yoink-style right-edge drag wake"
      )
    }
    static var dropShelfEdgeWakeDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-edge-wake-desc",
        defaultValue: "Slide out the right-edge Drop Shelf when dragging files toward the exposed right screen border",
        comment: "Preferences toggle description for right-edge drag wake"
      )
    }
    static var dropShelfIslandAutoDockTitle: String {
      L10n.string(
        "quick-access.drop-shelf.settings-auto-dock-title",
        defaultValue: "Auto-dock floating island to right edge",
        comment: "Preferences toggle title for automatically docking the floating island to the right-edge shelf"
      )
    }
    static var dropShelfIslandAutoDockDescription: String {
      L10n.string(
        "quick-access.drop-shelf.settings-auto-dock-desc",
        defaultValue: "Move stashed items into the right-edge shelf after 2 seconds when the pointer leaves; off keeps the island in place",
        comment: "Preferences toggle description for auto-docking the floating island"
      )
    }
  }
}
