//
//  L10n+Composer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Shared/Localization/L10n.swift 的 L10n.string / L10n.format；字符串存于 Resources/Localization/Features/Combine.xcstrings（前缀 combine.composer.）。
 * [OUTPUT]: 提供 L10n.Composer：切片与拼图工作室的全部界面文字。
 * [POS]: Composer 自己的文案入口，放在本目录以免改动共享的 L10n.swift。键名前缀 combine. 已映射到 Combine 表，无需登记新分片。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation

extension L10n {
  enum Composer {
    static let windowTitle = L10n.string(
      "combine.composer.window-title",
      defaultValue: "Slicer & Bento Studio",
      comment: "Composer window title"
    )
    static let modeSlicer = L10n.string(
      "combine.composer.mode-slicer",
      defaultValue: "Slice",
      comment: "Composer mode: long image slicer"
    )
    static let modeBento = L10n.string(
      "combine.composer.mode-bento",
      defaultValue: "Bento",
      comment: "Composer mode: bento and before/after"
    )
    static let pageRatio = L10n.string(
      "combine.composer.page-ratio",
      defaultValue: "Page ratio",
      comment: "Slicer aspect section title"
    )
    static let hint3x4 = L10n.string(
      "combine.composer.hint-3x4",
      defaultValue: "Xiaohongshu",
      comment: "Slicer 3:4 preset hint"
    )
    static let hint4x5 = L10n.string(
      "combine.composer.hint-4x5",
      defaultValue: "Feed post",
      comment: "Slicer 4:5 preset hint"
    )
    static let hint1x1 = L10n.string(
      "combine.composer.hint-1x1",
      defaultValue: "Square",
      comment: "Slicer 1:1 preset hint"
    )
    static let hint16x9 = L10n.string(
      "combine.composer.hint-16x9",
      defaultValue: "Slides",
      comment: "Slicer 16:9 preset hint"
    )
    static let cutHint = L10n.string(
      "combine.composer.cut-hint",
      defaultValue: "Cuts snap to the whitespace between lines and cards.",
      comment: "Slicer explanation"
    )
    static let searchBand = L10n.string(
      "combine.composer.search-band",
      defaultValue: "Cut search band",
      comment: "Slicer search band slider"
    )
    static let backdropFrame = L10n.string(
      "combine.composer.backdrop-frame",
      defaultValue: "Backdrop frame",
      comment: "Toggle for framing each page"
    )
    static let backdrop = L10n.string(
      "combine.composer.backdrop",
      defaultValue: "Backdrop",
      comment: "Backdrop picker title"
    )
    static let padding = L10n.string(
      "combine.composer.padding",
      defaultValue: "Padding",
      comment: "Padding slider"
    )
    static let pageBadge = L10n.string(
      "combine.composer.page-badge",
      defaultValue: "Page badge 1 / N",
      comment: "Toggle for page number pill"
    )
    static let roundedCanvas = L10n.string(
      "combine.composer.rounded-canvas",
      defaultValue: "Rounded canvas",
      comment: "Toggle for rounded outer canvas"
    )
    static let shadow = L10n.string(
      "combine.composer.shadow",
      defaultValue: "Shadow",
      comment: "Shadow slider"
    )
    static func pagesCount(_ count: Int) -> String {
      L10n.format(
        "combine.composer.pages-count",
        defaultValue: "%d pages",
        comment: "Number of slice pages",
        count
      )
    }
    static let analyzing = L10n.string(
      "combine.composer.analyzing",
      defaultValue: "Finding clean cuts…",
      comment: "Slicer progress"
    )
    static let exportAll = L10n.string(
      "combine.composer.export-all",
      defaultValue: "Export All to Folder…",
      comment: "Export all slice pages"
    )
    static let copyPage = L10n.string(
      "combine.composer.copy-page",
      defaultValue: "Copy Page",
      comment: "Copy current page"
    )
    static let copyAll = L10n.string(
      "combine.composer.copy-all",
      defaultValue: "Copy All",
      comment: "Copy all pages"
    )
    static let exportChoose = L10n.string(
      "combine.composer.export-choose",
      defaultValue: "Export Here",
      comment: "Folder picker confirm"
    )
    static let exportMessage = L10n.string(
      "combine.composer.export-message",
      defaultValue: "Choose a folder for 01.png, 02.png…",
      comment: "Folder picker message"
    )
    static func exportedPages(_ count: Int) -> String {
      L10n.format(
        "combine.composer.exported-pages",
        defaultValue: "Exported %d pages",
        comment: "Toast after export",
        count
      )
    }
    static let exportFailed = L10n.string(
      "combine.composer.export-failed",
      defaultValue: "Export failed",
      comment: "Toast on export failure"
    )
    static func copiedPages(_ count: Int) -> String {
      L10n.format(
        "combine.composer.copied-pages",
        defaultValue: "Copied %d pages",
        comment: "Toast after copy all",
        count
      )
    }
    static let emptySlicer = L10n.string(
      "combine.composer.empty-slicer",
      defaultValue: "Drop a long screenshot here, or choose one.",
      comment: "Slicer empty state"
    )
    static let chooseImage = L10n.string(
      "combine.composer.choose-image",
      defaultValue: "Choose Image…",
      comment: "Choose a single image"
    )
    static let loadFailed = L10n.string(
      "combine.composer.load-failed",
      defaultValue: "Could not open the image.",
      comment: "Image decode failure"
    )
    static let layout = L10n.string(
      "combine.composer.layout",
      defaultValue: "Layout",
      comment: "Bento layout section title"
    )
    static let layoutBeforeAfter = L10n.string(
      "combine.composer.layout-before-after",
      defaultValue: "Before / After",
      comment: "Bento layout name"
    )
    static let layoutSplit = L10n.string(
      "combine.composer.layout-split",
      defaultValue: "Split Compare",
      comment: "Bento layout name"
    )
    static let layoutDuo = L10n.string(
      "combine.composer.layout-duo",
      defaultValue: "Bento Duo",
      comment: "Bento layout name"
    )
    static let layoutHero = L10n.string(
      "combine.composer.layout-hero",
      defaultValue: "Hero + Stack",
      comment: "Bento layout name"
    )
    static let layoutGrid = L10n.string(
      "combine.composer.layout-grid",
      defaultValue: "Bento Grid",
      comment: "Bento layout name"
    )
    static let layoutSteps = L10n.string(
      "combine.composer.layout-steps",
      defaultValue: "Step Flow",
      comment: "Bento layout name"
    )
    static let layoutVerticalStrip = L10n.string(
      "combine.composer.layout-vertical-strip",
      defaultValue: "Vertical Strip",
      comment: "Bento layout name"
    )
    static let layoutHorizontalStrip = L10n.string(
      "combine.composer.layout-horizontal-strip",
      defaultValue: "Horizontal Strip",
      comment: "Bento layout name"
    )
    static let layoutVerticalSteps = L10n.string(
      "combine.composer.layout-vertical-steps",
      defaultValue: "Vertical Steps",
      comment: "Bento layout name"
    )
    static let layoutAutoGrid = L10n.string(
      "combine.composer.layout-auto-grid",
      defaultValue: "Smart Grid",
      comment: "Bento layout name"
    )
    static let layoutJustifiedMasonry = L10n.string(
      "combine.composer.layout-justified-masonry",
      defaultValue: "Waterfall Masonry",
      comment: "Bento layout name"
    )
    static let layoutTopHero = L10n.string(
      "combine.composer.layout-top-hero",
      defaultValue: "Top Hero",
      comment: "Bento layout name"
    )
    static let groupStrip = L10n.string(
      "combine.composer.group-strip",
      defaultValue: "Strips & Steps",
      comment: "Bento layout group title"
    )
    static let groupGrid = L10n.string(
      "combine.composer.group-grid",
      defaultValue: "Grid & Bento",
      comment: "Bento layout group title"
    )
    static let groupCompare = L10n.string(
      "combine.composer.group-compare",
      defaultValue: "Compare",
      comment: "Bento layout group title"
    )
    static let openAnnotate = L10n.string(
      "combine.composer.open-annotate",
      defaultValue: "Annotate",
      comment: "Open composed collage directly in Annotate editor"
    )
    static let canvas = L10n.string(
      "combine.composer.canvas",
      defaultValue: "Canvas",
      comment: "Bento canvas section title"
    )
    static let canvasAuto = L10n.string(
      "combine.composer.canvas-auto",
      defaultValue: "Auto",
      comment: "Bento canvas auto ratio"
    )
    static let canvasWidth = L10n.string(
      "combine.composer.canvas-width",
      defaultValue: "Export width",
      comment: "Bento export width picker"
    )
    static let gap = L10n.string(
      "combine.composer.gap",
      defaultValue: "Gap",
      comment: "Bento gutter slider"
    )
    static let showBadges = L10n.string(
      "combine.composer.show-badges",
      defaultValue: "Show badges",
      comment: "Toggle for before/after and step badges"
    )
    static let beforeBadge = L10n.string(
      "combine.composer.before-badge",
      defaultValue: "Before badge",
      comment: "Text field label"
    )
    static let afterBadge = L10n.string(
      "combine.composer.after-badge",
      defaultValue: "After badge",
      comment: "Text field label"
    )
    static let presetEnglish = L10n.string(
      "combine.composer.preset-english",
      defaultValue: "BEFORE / AFTER",
      comment: "Badge text preset"
    )
    static let presetChinese = L10n.string(
      "combine.composer.preset-chinese",
      defaultValue: "改版前 / 改版后",
      comment: "Badge text preset"
    )
    static let swapOrder = L10n.string(
      "combine.composer.swap-order",
      defaultValue: "Swap Order",
      comment: "Swap first two images"
    )
    static let addImages = L10n.string(
      "combine.composer.add-images",
      defaultValue: "Add Images…",
      comment: "Add images to bento"
    )
    static let emptyBento = L10n.string(
      "combine.composer.empty-bento",
      defaultValue: "Choose 2 to 5 images to compose.",
      comment: "Bento empty state"
    )
    static let imageOrder = L10n.string(
      "combine.composer.image-order",
      defaultValue: "Images",
      comment: "Image strip title"
    )
    static let moveEarlier = L10n.string(
      "combine.composer.move-earlier",
      defaultValue: "Move Earlier",
      comment: "Reorder image button"
    )
    static let moveLater = L10n.string(
      "combine.composer.move-later",
      defaultValue: "Move Later",
      comment: "Reorder image button"
    )
    static let removeImage = L10n.string(
      "combine.composer.remove-image",
      defaultValue: "Remove",
      comment: "Remove image button"
    )
    static let savePNG = L10n.string(
      "combine.composer.save-png",
      defaultValue: "Save PNG…",
      comment: "Bento save button"
    )
    static let copyImage = L10n.string(
      "combine.composer.copy-image",
      defaultValue: "Copy",
      comment: "Bento copy button"
    )
    static let saved = L10n.string(
      "combine.composer.saved",
      defaultValue: "Saved",
      comment: "Toast after save"
    )
    static let openSlicer = L10n.string(
      "combine.composer.open-slicer",
      defaultValue: "Slice Long Image…",
      comment: "Picker menu: open slicer"
    )
    static let openBento = L10n.string(
      "combine.composer.open-bento",
      defaultValue: "Bento / Before-After…",
      comment: "Picker menu: open bento"
    )
    static let pickerChoiceTitle = L10n.string(
      "combine.composer.picker-choice-title",
      defaultValue: "What would you like to make?",
      comment: "Picker choice heading"
    )
    static let pickerChoiceSingle = L10n.string(
      "combine.composer.picker-choice-single",
      defaultValue: "One image selected. Slice it into social pages.",
      comment: "Picker choice message for a single image"
    )
    static func pickerChoiceMulti(_ count: Int) -> String {
      L10n.format(
        "combine.composer.picker-choice-multi",
        defaultValue: "%d images selected. Stitch them on the canvas, or compose a Bento.",
        comment: "Picker choice message for several images",
        count
      )
    }
    static let pickerChoiceStitch = L10n.string(
      "combine.composer.picker-choice-stitch",
      defaultValue: "Stitch on Canvas",
      comment: "Picker choice: classic combine"
    )
    static let pickerMessage = L10n.string(
      "combine.composer.picker-message",
      defaultValue: "Select one image to slice, or two or more to stitch or compose.",
      comment: "Combine picker message"
    )
    static let pickerSlicerTitle = L10n.string(
      "combine.composer.picker-slicer-title",
      defaultValue: "Choose a Long Image to Slice",
      comment: "Slicer picker title"
    )
    static let pickerBentoTitle = L10n.string(
      "combine.composer.picker-bento-title",
      defaultValue: "Choose 2 to 5 Images to Compose",
      comment: "Bento picker title"
    )
    static let clipboardButton = L10n.string(
      "combine.composer.clipboard-button",
      defaultValue: "Clipboard",
      comment: "Composer toolbar button title to pick images from clipboard and capture history"
    )
    static let clipboardButtonHelp = L10n.string(
      "combine.composer.clipboard-button-help",
      defaultValue: "Pick images from clipboard and capture history",
      comment: "Composer toolbar button tooltip for clipboard picker"
    )
    static let pickFromClipboard = L10n.string(
      "combine.composer.pick-from-clipboard",
      defaultValue: "Pick from Clipboard",
      comment: "Composer empty state primary button to pick from clipboard"
    )
    static func statusPagesRatio(_ count: Int, _ ratio: String) -> String {
      L10n.format(
        "combine.composer.status-pages-ratio",
        defaultValue: "%d pages · %@",
        comment: "Composer slicer status pill showing page count and aspect ratio",
        count,
        ratio
      )
    }
    static func statusBentoCount(_ count: Int, _ maxCount: Int) -> String {
      L10n.format(
        "combine.composer.status-bento-count",
        defaultValue: "%d / %d images",
        comment: "Composer bento status pill showing current and maximum image count",
        count,
        maxCount
      )
    }
    static let dropSlicerHint = L10n.string(
      "combine.composer.drop-slicer-hint",
      defaultValue: "Drop to load long image and find clean cuts",
      comment: "Drop overlay hint in slicer mode"
    )
    static func dropBentoHint(_ remaining: Int) -> String {
      L10n.format(
        "combine.composer.drop-bento-hint",
        defaultValue: "Drop to add to Bento (%d slots left)",
        comment: "Drop overlay hint in bento mode when space remains",
        remaining
      )
    }
    static func dropBentoLimit(_ maxCount: Int) -> String {
      L10n.format(
        "combine.composer.drop-bento-limit",
        defaultValue: "Bento limit reached (%d images)",
        comment: "Drop overlay hint in bento mode when maximum images reached",
        maxCount
      )
    }
    static let clipboardFilterAll = L10n.string(
      "combine.composer.clipboard-filter-all",
      defaultValue: "All Images",
      comment: "Composer clipboard picker filter tab: all images"
    )
    static let clipboardFilterCaptures = L10n.string(
      "combine.composer.clipboard-filter-captures",
      defaultValue: "Screenshots",
      comment: "Composer clipboard picker filter tab: screenshots"
    )
    static let clipboardFilterClips = L10n.string(
      "combine.composer.clipboard-filter-clips",
      defaultValue: "Clipboard Images",
      comment: "Composer clipboard picker filter tab: clipboard images"
    )
    static func filmstripMultiHeader(_ maxSelection: Int) -> String {
      L10n.format(
        "combine.composer.filmstrip-multi-header",
        defaultValue: "Quick pick from recent clipboard (up to %d)",
        comment: "Composer empty state filmstrip header for multi-selection",
        maxSelection
      )
    }
    static let filmstripSingleHeader = L10n.string(
      "combine.composer.filmstrip-single-header",
      defaultValue: "Quick load from recent clipboard",
      comment: "Composer empty state filmstrip header for single selection"
    )
    static func filmstripAddToCanvas(_ count: Int) -> String {
      L10n.format(
        "combine.composer.filmstrip-add-to-canvas",
        defaultValue: "Add to Canvas (%d)",
        comment: "Composer empty state filmstrip confirm button",
        count
      )
    }
    static let browseAll = L10n.string(
      "combine.composer.browse-all",
      defaultValue: "Browse All",
      comment: "Button to open full clipboard image picker"
    )
    static let pickerConfirmBento = L10n.string(
      "combine.composer.picker-confirm-bento",
      defaultValue: "Add to Bento",
      comment: "Default confirm button title in clipboard picker sheet"
    )
    static let pickerSheetMultiTitle = L10n.string(
      "combine.composer.picker-sheet-multi-title",
      defaultValue: "Pick from Clipboard & Screenshots",
      comment: "Clipboard picker sheet title in multi-select mode"
    )
    static let pickerSheetSingleTitle = L10n.string(
      "combine.composer.picker-sheet-single-title",
      defaultValue: "Choose a Screenshot or Image",
      comment: "Clipboard picker sheet title in single-select mode"
    )
    static func pickerSheetMultiSubtitle(_ maxSelection: Int) -> String {
      L10n.format(
        "combine.composer.picker-sheet-multi-subtitle",
        defaultValue: "Ordered by selection, up to %d more",
        comment: "Clipboard picker sheet subtitle in multi-select mode",
        maxSelection
      )
    }
    static let pickerSheetSingleSubtitle = L10n.string(
      "combine.composer.picker-sheet-single-subtitle",
      defaultValue: "Click an image to load it into Slicer",
      comment: "Clipboard picker sheet subtitle in single-select mode"
    )
    static let pickerSearchPlaceholder = L10n.string(
      "combine.composer.picker-search-placeholder",
      defaultValue: "Search source app or text in image…",
      comment: "Search field placeholder in composer clipboard picker"
    )
    static let pickerEmpty = L10n.string(
      "combine.composer.picker-empty",
      defaultValue: "No matching clipboard or screenshot images",
      comment: "Empty state text in composer clipboard picker"
    )
    static let pickerClickOrderHint = L10n.string(
      "combine.composer.picker-click-order-hint",
      defaultValue: "Click images to select in order",
      comment: "Footer hint in clipboard picker when nothing is selected"
    )
    static func pickerSelectedCount(_ count: Int, _ maxSelection: Int) -> String {
      L10n.format(
        "combine.composer.picker-selected-count",
        defaultValue: "Selected %d / %d",
        comment: "Footer status in clipboard picker showing selected count",
        count,
        maxSelection
      )
    }
    static func pickerAvailableCount(_ count: Int) -> String {
      L10n.format(
        "combine.composer.picker-available-count",
        defaultValue: "%d images available",
        comment: "Footer status in single-select clipboard picker",
        count
      )
    }
  }
}
