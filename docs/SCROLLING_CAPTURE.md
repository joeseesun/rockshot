# Scrolling Capture

Scrolling capture stitches a scrollable region into one long screenshot while a live preview rail shows the committed result. This doc covers the self-contained subsystem in `Rockshot/Services/Capture/ScrollingCapture/` as of HEAD.

For trigger plumbing shared with other capture modes, see [`CAPTURE.md`](CAPTURE.md); for what happens after the stitched image is saved, see [`POST_CAPTURE.md`](POST_CAPTURE.md).

## Overview

- Entry point: `ScreenCaptureViewModel.captureScrolling()` (`Rockshot/Features/Capture/CaptureViewModel.swift`), fired from the menu bar, the global shortcut (default `⇧⌘6`), or `rockshot://capture/scrolling`.
- The entry resolves the save directory (`SandboxFileAccessManager.ensureExportDirectoryForOperation` → `TempCaptureManager.resolveSaveDirectory(for: .screenshot)`), hides own windows when excluded, then starts `AreaSelectionController.startSelection(mode: .scrollingCapture)`.
- The user drags a rect around the scrolling content. The rect can also cover a whole app window: fixed toolbars, headers, footers, floating banners, and static sidebars are detected and kept out of the stitched strips.
- The rect, save directory, `ImageFormat`, and prefetched `SCShareableContent` task are handed to `ScrollingCaptureCoordinator.beginSession(rect:saveDirectory:format:prefetchedContentTask:onSessionEnded:)`.
- The subsystem is intentionally self-contained: session model, region overlay, HUD, preview rail, frame source, commit scheduling, stitcher, and metrics all live under `Services/Capture/ScrollingCapture/`. Treat the folder as one unit.

## Architecture

```mermaid
flowchart TD
    A["captureScrolling()"] --> B["AreaSelectionController.startSelection(mode: .scrollingCapture)"]
    B --> C["User selects scrolling content or a whole window"]
    C --> D["ScrollingCaptureCoordinator.beginSession()"]

    D --> E["Prewarm region capture context (ScreenCaptureManager.prepareAreaCapture)"]
    D --> F["RecordingRegionOverlayWindow per screen (movable/resizable)"]
    D --> G["ScrollingCaptureHUDWindow (Start/Done/Cancel/Auto Scroll)"]
    D --> H["ScrollingCapturePreviewWindow (floating live rail)"]
    D --> I["ScrollingCaptureFrameSource + ScrollingCaptureFrameRing"]
    D --> J["ScrollingCaptureCommitScheduler"]

    I --> I1["Timestamped region frames into bounded ring (up to 18 frames)"]
    I1 --> H

    F --> K["Global scrollWheel monitor + settle timers"]
    K --> J
    J --> L["refreshPreview() commits newest eligible frame or still fallback"]
    L --> M["ScrollingCaptureStitcher: append / ignore / height-limit"]
    M --> N["ScrollingCaptureSessionModel updates badge, caption, metrics"]

    N --> O{"Done, cancel, or limit?"}
    O -->|Continue| K
    O -->|Done| P["finish() waits for idle commit lane"]
    P --> Q["Final visible-frame refresh if needed"]
    Q --> R["stitcher.mergedImage() -> saveProcessedImage()"]
    R --> S["PostCaptureActionHandler via captureCompletedPublisher"]
```

- `ScrollingCaptureSessionModel` (in `ScrollingCaptureTypes.swift`) is the single observable state object. Phases: `ready` → `capturing` → `finalizing` → `saving`. Runtime states: `ready`, `streaming`, `previewing`, `committing`, `paused`, `finalizing`, `saving`.
- The region overlay reuses `RecordingRegionOverlayWindow` (one per screen, same class as pre-recording setup) with guidance text bound from the session model. Move/resize/reselect is allowed only in `.ready`; starting capture locks interaction.
- `ScrollingCaptureHUDWindow` is a borderless non-activating `NSPanel` at `.popUpMenu` level anchored above the region; `ScrollingCaptureHUDView` renders Start (ready phase), then Cancel / Auto Scroll / Done (capturing phase).
- `ScrollingCapturePreviewWindow` is a non-interactive (`ignoresMouseEvents`) panel one level above the region overlay, positioned beside the region (right side preferred, left fallback). `ScrollingCapturePreviewView` + `ScrollingCapturePreviewRenderer` draw the rail (layer-backed, `.fit` scaling, 244pt panel, 220pt preview width, 160–420pt height).
- `Esc` cancels a `ready` session via local + global key monitors; during `capturing` it is ignored, and during `finalizing`/`saving` it is recorded as blocked input.

## Frame Pipeline

- The capture context is prewarmed at session start (and re-prewarmed after region edits) through `ScreenCaptureManager.prepareAreaCapture(rect:excludeDesktopIcons:excludeDesktopWidgets:excludeOwnApplication:prefetchedContentTask:)`, producing a reusable `PreparedAreaCaptureContext` with the session scale factor.
- **Live lane** — ScreenCaptureKit delivers up to 60 frames per second with the cursor hidden. The sample queue drops duplicate display timestamps and converts complete samples through a shared `CIContext`.
- **Shared timeline** — The ring holds up to 18 frames with a 128 MiB target and room for at least two frames. Under pressure it thins the densest time interval between uninspected frames. The last inspected sequence and last successfully committed sequence advance independently.
- **Commit lane** — The serial scheduler coalesces requests. Each manual commit takes the uninspected frames through the newest sample and normalizes them to the output scale. The first available frame anchors the screenshot. Auto Scroll retains its settled-frame policy.
- **Still fallback**: when the ring has no usable new frame (stream not started, failed, or starved), the commit falls back to a still capture through the prewarmed context (`capturePreparedArea`). Commit frame source is logged as `stream` vs `still-fallback`.
- `ScrollingCaptureCommitFrameNormalizer` keeps every frame submitted to the stitcher at one pixel scale: it clamps the output scale to `max(sourceScaleFactor, minimumOutputScaleFactor)` and reuses `FrozenAreaCaptureSession.imageByPromotingScaleIfNeeded`. The session output scale is the capture region's native `backingScaleFactor` (no forced 2× floor), so long screenshots from non-Retina displays save at 1× like other screenshot modes (issue #414). Mixed-DPI sessions still promote frames up to the session's higher native scale when needed.
- Stitching runs off the main actor on a serial `processingQueue` (`com.rockshot.scrolling-capture.processing`, `.userInitiated`); the full merged image render is skipped while the live preview is the visible surface.

## Scroll Detection

- A global `NSEvent` monitor watches `.scrollWheel` while `phase == .capturing`.
- Events count only when the pointer is inside the region expanded by 32pt hit slop, and only when vertical dominates (`|deltaY| >= |deltaX|`). Non-precise deltas are multiplied by 18; sub-0.5pt deltas are dropped.
- When macOS Accessibility access is already granted, a session-scoped wheel event tap limits extreme vertical bursts inside the selection. The travel budget starts at 30% of the viewport and refills on fresh frames or gradually during a stall. Modified gestures, horizontal movement and Auto Scroll pass through. No delayed events are injected. Without access the frame history and matching still work.
- The manual loop checks every 16 ms. Large displacements trigger an immediate refresh subject to minimum spacing. After a wheel event the loop drains late display samples until idle. Direction reversals normally pause capture. During gap recovery the user can scroll back to the last confirmed viewport and continue down.

| Threshold | Default | Fast (locked) |
| --- | --- | --- |
| Min pending scroll to commit | 10 pt | 8 pt |
| Forced refresh distance | 42 pt | 28 pt (adaptive: ~42% of last accepted delta, clamped) |
| Scroll settle delay | 0.05 s | 0.03 s |
| Min spacing between commits | 0.035 s | 0.025 s |
| Scroll idle timeout (flush remaining) | 0.28 s | 0.28 s |

- Accumulated points × capture scale supply a travel hint. The previous delta cannot predict sudden acceleration. A large hint favors chronological processing of shorter groups within the batch.

## Stitching

`ScrollingCaptureStitcher` is a nonisolated vertical stitcher confined to the coordinator's serial processing queue. It keeps the base raster, the last frame's raster, accepted `ContentSlice`s, detected static bands, the merge direction, and a cached merged image.

- **Manual scrolling** — `appendBurst` tries to match the newest frame within a group. Failed probes recursively inspect earlier frames. Only successful matches advance the output anchor. After those probes the general matcher can run once on a remaining step within one viewport.
- **Overlap** — `ScrollingCaptureOverlap` uses a linear prefix search over sampled row signatures to find the longest old suffix equal to a new prefix. It discounts stationary edges, tests ordered runs for repeats and rejects textureless candidates. For small rendering changes, distinctive strips in eight columns vote for a shift. A dense check evaluates moving content in both frames. Settled frames can seal a final step as small as one pixel.
- **Seams** — The stitcher evaluates five-row neighborhoods across the uncommitted overlap. Pixel differences and strong edges increase the cost. A hard cut keeps text sharp. Newly detected footers cannot reclaim rows that have already been committed.
- **General registration** — The global matcher searches multiple vertical strips using FFT correlation. The guided matcher checks candidates against the estimated travel and pixel differences.
- **Fixed chrome detection** (`ScrollingCaptureStickyEdges.swift`): each row near the top and bottom is judged by the share of its contrasty pixels that stayed put (at least 40%), so partial-width chrome such as a floating banner counts. Rows are voted on across frame pairs that moved at least 8 px, and the header/footer bands only grow until 8 rounds have been cast, then stay frozen. Bands can reach 30% of the frame height each. Chrome comes from votes only and starts at none: a single pair is a poor witness, and on a page with large flat areas one coincidental row deep in a contrast-free region sets the band depth to its own index, reporting bands hundreds of pixels deep that are not there. That shrank the searchable content area until a long Auto Scroll step had no overlap left to match (Gemini, issue seen in the field).
- **Static side columns**: leading/trailing columns are voted on the same way (at least 60% of contrasty pixels stayed put, up to 45% of the width per side), so a window sidebar is excluded from matching and Vision regions. Sides are detected before rows, and rows are judged only between the side bands, because a sidebar stays put in every row and would otherwise make ordinary content look like chrome.
- **Bottom-edge fade** (`ScrollingCaptureEdgeDimmingDetector.swift`): pages fade or dim content near the bottom of the viewport for as long as it sits there. The stitcher measures how deep that treatment reaches on the first 8 moving frame pairs (rows whose content differs once carried `deltaY` rows higher), and keeps an uncommitted tail of the newest frame. Rows are committed only after a later frame has carried them `edgeClearance` rows clear of the edge: the measured depth plus 60 px, at least 80 px, at most a third of the content height. The tail is anchored to its first row, so a footer band that grows mid-capture shortens it instead of shifting it.
- **Offset verification** (`ScrollingCaptureOffsetVerifier.swift`) decides which offset is real; the band scores only propose one. Row `y` of the current frame must equal row `y + offset` of the previous one across the whole overlap, judging only rows that carry contrast and that actually moved — a row unchanged from the same row of the previous frame is fixed chrome, which cannot agree at any offset, and on a window capture such rows outnumber the scrolling content long before the chrome votes settle (at least 50% of them must agree; a row matches when at least 80% of its contrasty samples sit within 24 luma levels, counted per sample rather than averaged, since a mean hides the few columns where a repeating layout differs). This is what a flat page needs: background agrees at every offset, so the sampled bands tie and the scan settles on whichever candidate it saw first. When the scan's answer is rejected, the plausible range is swept for offsets the frames do confirm, grouped into runs. One run is taken as the answer; among separated runs (a repeating layout confirms a wrong repeat as readily as the true offset) the one nearest the expected travel is taken, and only within 15% of it. When the previous frame is known to be stale — a manual scroll that could not be locked before Auto Scroll took over — even a single run must fit the expected travel. An overlap of blank page (`blank`: no row carries anything to see) stitches seamlessly at any offset, so the distance the scroll was asked to travel is taken rather than stalling the capture over it. Blank page scrolling and blank page standing still look identical, so at most one viewport (content-area height) of consecutive blank rows is crossed this way; past that the commit is `ignoredNoMovement` with `likelyReachedBoundary`, so a page that ends in white space still auto-finishes instead of growing blank rows to the height limit. An overlap that carries content this check cannot judge (`noEvidence`) falls back to the score gates, which may never commit an offset the frames actively contradict.
- **Plausible travel**: a page routinely delivers a fraction of the step it was asked to travel (Gemini gave 48 px of a 160 px step), so a single confirmed run is committed at whatever distance it sits, down to 18 px, and it bypasses `stronglyContradictsKnownStep` — the frames confirming an offset over the whole overlap beats any expectation of how far the page should have moved. Several confirmed runs mean the frames cannot say which is real, since a repeating layout lines up at more than one distance and one may be an intermediate frame caught mid-scroll; one of them must then sit within 15% of the requested step. `allowsSettledPartialStep` still lowers the expected step to what Vision measured on a viewport verified as settled, which is how a short travel is found on the retry.
- **Sweep resolution**: the band of offsets the frames confirm can be a single pixel wide, so the sweep walks every offset in the plausible range rather than sampling it — a strided walk steps over the answer. The check reads a 160x64 grid per offset, dense enough to tell one offset from its neighbour on a page of text; a sparser grid confirmed both and left nothing to choose between them.
- **Verification plan**: which sampled rows carry content, which of those are fixed chrome, and where along each row the contrast sits are properties of the frame pair, not of the offset. `ScrollingCaptureOffsetVerifier.plan` measures them once per frame pair, the guided, Vision and recovery searches all share it, and each offset's verdict is remembered across them; reading the frames again per offset made a full sweep take about 7 s per frame on a 1419x1336 window capture, against about 40 ms now. Rows are sampled over the whole scrolling area rather than over each offset's overlap, so every offset is judged on the same rows.
- **Faded bands say nothing**: a page that fades its content out towards a pinned footer redraws the same rows paler as they move into the band, so the correct offset still leaves them disagreeing. Verification therefore treats the measured fade depth as extra footer: on a Gemini conversation the faded rows outnumbered the clear ones and voted the true 160 px step down to 48%, just under the bar, while no other offset reached 22%. This depends on the fade depth having been measured, which needs a few frames that aligned first; until then a heavily faded page leans on Vision.
- **Vision as recovery, not default**: `VNTranslationalImageRegistration` estimates alignment for cross-validation (`fastGuidedMatchDisagreesWithVision` triggers a `.guidedVision` re-match) and for `.recoveryVision` search when the fast path finds nothing. Alignment path is reported per commit: `initial-frame`, `fast-guided`, `guided-vision`, `recovery-vision`, `no-movement`, `duplicate-boundary`, `alignment-failed`, `height-limit`.
- **Duplicate-boundary rejection**: near-zero frame difference with no strong Vision movement and no match (or a likely duplicate boundary) yields `ignoredNoMovement` with `likelyReachedBoundary = true`, which powers end-of-content guidance and auto-finish.
- **Safety**: `ScrollingCaptureStitchSafety` marks each update `confirmed`, `tentative(reason)`, or `unsafe(reason)`; final output is built from accepted slices only.
- **Outcomes**: `initialized`, `appended(deltaY)`, `ignoredNoMovement`, `ignoredAlignmentFailed`, `reachedHeightLimit`. Appends clamp to the remaining `maxOutputHeight` budget (`ScrollingCaptureConfiguration.maxOutputHeight = 32768` px).
- **Memory**: a committed strip is copied out of its frame, so the stitcher keeps the base frame, the newest frame and the output rows, not every frame it has seen. Smaller Auto Scroll steps therefore cost time, not memory.
- **Output**: `mergedImage()` concatenates the committed slices, then the uncommitted tail and the footer band from the newest accepted frame, into the final `CGImage` (cached until the next append). The header stays once at the top as part of the first frame, and the footer appears once at the end in the state the capture finished in. `outputHeight` counts all of it, so the preview and the height limit never lag behind. The final tail is the one place a fading page can still show through. `previewImage(maxPixelWidth:maxPixelHeight:)` renders the downscaled rail thumbnail (2x render scale) from the same slices. Each committed slice is scaled to the preview width once and cached (cleared by `start` and bootstrap), and only the tail and footer are redrawn per commit: re-scaling every slice on every commit grew from about 8ms to 18ms over a long capture on the main path, against about 3ms flat now.

## Auto Scroll

- Available after the first frame is locked (`ScrollingCaptureAutoScrollPolicy.canToggle` requires `phase == .capturing` and at least one accepted frame).
- Requires Accessibility permission: `requestAccessibilityPermissionForAutoScrollIfNeeded()` checks `AXIsProcessTrusted()`, prompts once via `AXIsProcessTrustedWithOptions`, and degrades to manual guidance when denied.
- Closed-loop stepping, not a continuous 40ms firehose. `ScrollingCaptureAutoScrollController` walks:

  `idle → emittingBoundedStep → waitingForSettle → requestingCommit → waitingForCommitResult → decidingNextAction`

  A new synthetic step never starts while the previous commit is pending.
- Each step posts a short burst of `CGEvent` scroll-wheel events (`deltaY = -8` pixels, 16ms tick spacing) sized to about 12% of the selected region height (clamped 16–120 pt — two wheel ticks at least, since a single 8 px tick on a 1x display never aligned — never more than 15% of the region on regions tall enough for that, and never more than 35% on small ones, so frames keep most of the viewport in common — alignment has only the overlap to work from, and a long step on a page with large flat areas leaves too little). It then pauses only 50ms so the last tick reaches the page, and decides the page has stopped by watching live frames captured after the last synthetic event go quiet (`ScrollingCaptureFrameStability`, with a still-capture fallback) before it requests one stitch commit. That wait is bounded at 600ms counted from the last wheel tick, not from the end of the pause. A fixed 300ms pause used to follow every step, longer than the step itself scrolled (at most 15 ticks, 240ms), so the page moved in visible jerks. If a commit appends less than half of the expected step, the next burst is the smaller retry size so leftover movement is captured instead of skipped.
- Synthetic events still accumulate `pendingScrollDistancePoints` for the current step’s expected delta, but they do **not** schedule the manual-scroll commit loop. Manual scrolling keeps the existing event-driven settle/commit path.
- The stitch commit uses the observed wheel distance when the global monitor saw the burst, otherwise the posted step distance, as `expectedSignedDeltaPixels`. That expected delta is **not** clamped to the last accepted match, so a small false stitch cannot pin later steps to the wrong overlap. The stitcher also rejects a match that strongly contradicts the current expected step unless Vision and confidence independently support it.
- Retry steps (no new content yet, a failed alignment, or an undersized append) use a smaller burst and a longer 450ms settle; the 600ms frame wait runs from the last tick, so the two overlap instead of adding up at the end of a page. Ten consecutive settled no-movement/boundary observations auto-finish, and any step that appends resets the count: a page stops short of its end while it loads the next stretch, finishes an animation, or settles a sticky element, and two quiet steps used to be read as the end. Three consecutive alignment failures stop auto scroll so the user can continue manually. Height limit still auto-finishes immediately (`maxOutputHeight` is 32768 px, which a long page does reach — a 1534 px wide Gemini conversation filled it after 177 appends).
- Alignment failures do not pause the session while Auto Scroll is driving, and the `slowDown` guidance stays with manual scrolling, where it means something. The last manual viewport is committed before the first synthetic burst only when manual scrolling left pending distance, and a viewport that will not lock no longer stops Auto Scroll. Its manual travel is added to the first step's expected distance instead, and that step may only commit an offset that fits it (`requiresExpectedTravel`), so a stale frame cannot be spliced to a wrong repeat of the layout. Three failures still stop Auto Scroll. While the ten end-of-page steps run, the HUD already shows the end-reached guidance, so Done can cut the wait short.
- The pointer must stay inside the region (16pt hover padding). When it leaves mid-step, Auto Scroll pauses without committing a stale/partial frame and resumes when it returns.
- Done stops posting events, waits for the active step and commit lane to go idle, then always performs a final settled-frame commit so the last viewport is not dropped after Auto Scroll zeroed pending distance. Cancel invalidates the active step and ignores late commit callbacks.
- `ScrollingCaptureAutoScrollPolicy.stitchAction(for:consecutiveNoMovementCount:)` maps stitch updates to `keepScrolling` / `retryStep` / `stopScrolling` / `finishCapture`.
- Session-summary metrics include `autoScrollTicks`, `autoScrollSettledCommits`, and `autoScrollRejectedStaleFrames`. Stitch debug lines add `autoScrollPhase`, `lastSyntheticEventAgeMs`, and `postEventFrames` while Auto Scroll is driving.

## Preview Truth Badge

`ScrollingCapturePreviewTruthState` tells the user whether the rail shows committed truth:

| State | Badge | Meaning |
| --- | --- | --- |
| `ready` | — | No frame locked yet |
| `committedOnly` | Captured | Rail shows latest stitched result |
| `liveSynced` | Live | Live viewport matches committed output |
| `liveAhead` | Syncing | Live viewport is ahead of uncommitted scroll |
| `pausedRecovery` | Paused | Alignment/stream paused; slow down |
| `finalizing` | Finishing | Sealing the stitched result |
| `saving` | Saving | Writing the final image |

- Lag is computed from live-publish vs last-committed timestamps with a 90ms tolerance; `liveAhead` occurrences feed session metrics.
- The preview rail displays the stitched result, fixes its top edge and disables implicit resizing animations. As the document grows, a detail view follows the newest rows beside an overview. Publishing a new raw frame does not trigger a redraw after the first stitched preview.
- The model only publishes values that changed (`setStatus`, truth state, runtime state), and the region overlay redraws on `guidanceKind` changes only rather than on every `objectWillChange`; each redundant publish re-rendered the HUD, rail and overlay on the main thread while the page was scrolling.

## Finish and Save

1. `finish()` stops auto scroll, enters `.finalizing`, and waits for the commit lane to go idle (`commitScheduler.waitForIdle()` plus in-flight refresh).
2. One press of Done stops new wheel input. After recent motion, allow up to 120 ms for the displayed pixels to settle. A final still uses uninspected frames to recover the last step. If the tail remains unresolved, retry once after 90 ms. A genuine gap saves the confirmed portion with a single non-blocking warning. The user can scroll back to recover a gap before pressing Done.
3. The live stream stops, `stitcher.mergedImage()` becomes the final image, and the model enters `.saving`.
4. `ScreenCaptureManager.saveProcessedImage(_:to:format:scaleFactor:)` writes the file at the session's native output scale and emits `captureCompletedPublisher`.
5. `ScreenCaptureViewModel`'s single subscription routes the URL into `PostCaptureActionHandler.handleScreenshotCapture(url:)` — Quick Access, clipboard, auto-open, and history behave identically to a standard screenshot. See [`POST_CAPTURE.md`](POST_CAPTURE.md).
6. Empty results return the session to `.capturing`/`.paused` with recovery guidance instead of saving; save failures surface an error toast and keep the stitched result for another Done attempt.

## Metrics and Debug Logging

- `ScrollingCaptureSessionMetrics` (`ScrollingCaptureMetrics.swift`) accumulates per-session counters: scroll events, live-preview starts/failures/gaps, commit schedule/coalesce counts, stream vs still-fallback commits, refresh durations by reason, stitch outcomes, alignment paths, safety counts, finalizing duration, blocked inputs.
- The summary flushes once per session (reason `saved`/`cancelled`) as a `ScrollingCaptureDebug session-summary` debug line plus an info-level metrics line.
- Debug lines go through `DiagnosticLogger` into `~/Library/Logs/Rockshot/rockshot_YYYY-MM-DD.txt`. Filter them with:

```bash
grep 'ScrollingCaptureDebug' "$HOME/Library/Logs/Rockshot/rockshot_$(date +%F).txt"
```

- When a commit fails to align twice over, both frames can be written to `~/Library/Logs/Rockshot/UnalignedFrames/` and the `stitch-update` line names them in `framesDumped`. The frames are raw screen content, so this is off unless diagnostics are on **and** the hidden switch is set (`defaults write ai.qiaomu.rockshot diagnostics.scrollingCapture.dumpUnalignedFrames -bool YES`; the Debug build uses `ai.qiaomu.rockshot.debug`). At most three pairs per session, encoded off the main thread, and deleted on the same retention as the daily logs. A capture that stalls on a live page cannot always be reproduced from a saved copy, and the pair is what makes the failure workable.
- Useful events: `live-stream-started`, `live-stream-fallback`, `live-frame-sample`, `commit-frame-selected`, `stitch-update` (outcome, safety, confidence, delta error, durations), `refresh-failure`, `session-summary`.
- Session guidance, runtime badges, preview captions, and recovery toasts are localized through `L10n.ScrollingCapture*`; keep them in sync with [`LOCALIZATION.md`](LOCALIZATION.md).

## Key Files

| File | Responsibility |
| --- | --- |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureCoordinator.swift` | Session orchestration: windows, scroll monitoring, commit lane, auto scroll, finish/save |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureAutoScrollController.swift` | Closed-loop Auto Scroll state machine: one bounded step, settle, one commit |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureTypes.swift` | `ScrollingCaptureSessionModel`, phases, runtime states, truth states, guidance, auto-scroll policy |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureStitcher.swift` | Vertical stitcher: fast guided match, Vision recovery, chrome/side votes, edge-fade tail, safety, merged/preview output |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureOffsetVerifier.swift` | Whole-overlap offset confirmation over rows that carry content |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureStickyEdges.swift` | Per-row and per-column voting for fixed header/footer chrome and static side columns |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureEdgeDimmingDetector.swift` | Luma plane for row comparisons and per-page bottom-edge fade depth measurement |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureFrameSource.swift` | Region-scoped `SCStream` publishing timestamped frames |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureFrameRing.swift` | Bounded frame history (up to 18 frames) shared by preview and commit lanes |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureCommitScheduler.swift` | Serial commit lane coalescing to the latest pending request |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureCommitFrameNormalizer.swift` | Uniform pixel scale for frames entering the stitcher |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureHUDWindow.swift` | Floating non-activating control panel (Start/Done/Cancel/Auto Scroll) |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureHUDView.swift` | SwiftUI HUD content and action buttons |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCapturePreviewWindow.swift` | Non-interactive floating preview rail window |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCapturePreviewView.swift` | SwiftUI rail content: truth badge, preview, caption, layout constants |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCapturePreviewRenderer.swift` | Layer-backed `NSViewRepresentable` image surface (tail and overview) |
| `Rockshot/Services/Capture/ScrollingCapture/ScrollingCaptureMetrics.swift` | Per-session metrics counters and summary context |

### Bottom of page

An accepted index refers to the last frame that actually contributed pixels. A subsequent duplicate, confirmed tiny movement or short rebound does not imply an unaligned tail. Motion detection compares textured regions independently so a live badge can change while the page stays still. In the absence of wheel events, the final frame can still match through a unique correlation peak verified in both images. No motion is inferred from the wheel alone.

## Reproducing alignment results

Run these on macOS with the Swift toolchain. Neither script captures the desktop.

```sh
./scripts/run-scrolling-capture-accuracy-benchmark.sh --strict
./scripts/run-scrolling-capture-text-replay.sh
```

The first command checks existing guided and settled cases, fast bursts, missing frames, seam selection, frame retention and input budgeting. The second renders CoreText documents, cards, tables and repeated rows. It compares the merged bitmap with one crop of the original document. For a focused run use `p=article s=jump`. Include a real trackpad and a wheel mouse in a release check. A replay cannot model another application's scroll acceleration or display timing.

### Open-source design references

- [rsnap registration](https://github.com/acg-box/rsnap/blob/69fa7b57421f2d5bc197c7ed3246a65a550d33b7/packages/rsnap-capture-core/src/scroll_stitching/registration.rs#L29-L149) informed the separation between voting for candidate offsets and checking their residual errors.
- [ScrollSnap stitching](https://github.com/Brkgng/ScrollSnap/blob/74a613b4cbbfaa689ad3fd80043d5be79b7bc99a/ScrollSnap/Managers/StitchingManager.swift#L282-L306) informed the decision to keep a trusted anchor when a comparison fails.
- [ScrollWeave frame graph](https://github.com/xtr-hub/scrollweave/blob/113d1730d7fc60f8b66c698460624fd93eb19fac/src/graph.rs#L87-L145) illustrates the value of nearby frames for bridging a long jump. Rockshot performs that search online with bounded history.

## Related docs

- [`CAPTURE.md`](CAPTURE.md) — capture triggers, area selection, other screenshot modes
- [`POST_CAPTURE.md`](POST_CAPTURE.md) — what happens after the stitched image is saved
- [`QUICK_ACCESS.md`](QUICK_ACCESS.md) — overlay card behavior for the saved capture
- [`SHORTCUTS.md`](SHORTCUTS.md) — global shortcut registration and defaults
- [`PREFERENCES.md`](PREFERENCES.md) — scrolling hints and related capture toggles
- [`LOCALIZATION.md`](LOCALIZATION.md) — ownership of session copy
- [`STRUCTURE.md`](STRUCTURE.md) — subsystem ownership in the runtime map
