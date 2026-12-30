# Doodle change log

## 2026-12-27 · Docs · Add project guidance for Doodle

- Added [AGENTS.md](AGENTS.md) with rules for logging changes, reporting verification and releases, and writing concise UI copy.
- Mapped the Swift package and both Xcode test schemes to the files they cover. Kept acceptance findings in [docs/M1.md](docs/M1.md).
- Checked local links, paths and scheme names against [README.md](README.md) and [project.yml](project.yml). Skipped builds and tests because only documentation changed.

## 2026-12-27 · Feature · Build the Phase 0 M1 native notebook

- Added the two native app targets in [project.yml](project.yml), shared [DoodleKit](packages/DoodleKit/Package.swift) and a single local page with PencilKit ink, selection, movement, text, ink undo and SQLite-backed Automerge history.
- Added simulator UI, Mac-hosted ink and Swift package tests. All three suites passed. The signed development build installed and launched on the paired physical iPad.
- Recorded test instructions in [README.md](README.md) and results in [docs/M1.md](docs/M1.md). Physical Apple Pencil input and offline force-quit recovery still need hands-on confirmation.

## 2026-12-27 · Feature · Make English the primary Doodle interface

- Updated the shared [editor](apps/Shared/DoodleApp.swift), [storage errors](packages/DoodleKit/Sources/DoodleKit/PageStore.swift) and [product specification](SPEC.md) for English-first use. Kept note content independent of the interface language.
- Extended the [iPad UI test](tests/PadUI/EditorTests.swift) and updated [README.md](README.md). SwiftPM, macOS and iPad simulator tests passed. See [M1 verification](docs/M1.md) for device status and remaining manual checks.

## 2026-12-27 · Feature · Sync the Phase 0 M2 shared page and merge offline edits

- Added the authenticated [LAN relay](services/sync-server/server.ts), [Swift transport](packages/DoodleKit/Sources/DoodleKit/Sync.swift), and durable [change and receipt journal](packages/DoodleKit/Sources/DoodleKit/PageStore.swift). Kept existing local pages separate.
- Added English pairing, offline controls, conflict indicators and stroke-specific undo to the native apps. Updated [project.yml](project.yml), regenerated the Xcode project and documented setup in [README.md](README.md).
- Relay checks, Swift integration, Mac host and iPad simulator suites passed. Installed and launched the signed development build on the physical iPad. [M2 verification](docs/M2.md) records the live pair, Mac offline relaunch and isolated outage tests. Simultaneous hardware disconnection, side-by-side zoom review and frame timing remain open.

## 2026-12-27 · Feature · Add OpenAI key setup and selected handwriting explanations

- Added [device credentials and the OpenAI adapter](apps/Shared/OpenAI.swift), [isolated ink rendering](apps/Shared/InkSnapshot.swift) and [settings and preview sheets](apps/Shared/AIViews.swift). Added Mac lasso selection, regenerated the Xcode project and updated [README.md](README.md).
- Swift package integration, Mac host and iPad simulator suites passed. Installed and launched the signed M3 development build on the physical iPad. Verified the Mac preview without a key.
- Recorded credential risks and test coverage in [docs/M3.md](docs/M3.md). Live P0-5 and P0-6 acceptance remains pending the tester’s own OpenAI key and confirmation of a real explanation.

## 2026-12-27 · Feature · Typeset Markdown and equations in AI explanations

- Recorded the tester’s successful live iPad explanation in [M3](docs/M3.md) and clarified per-device OpenAI setup in [README](README.md). No live Mac provider call was made.
- Added the shared [answer view](apps/Shared/AnswerView.swift), collapsible ink review, offline [Markdown and KaTeX assets](apps/Answer/index.html) and [rebuild tooling](tools/answer/package.json). Updated [project.yml](project.yml) and regenerated the Xcode project.
- Renderer, Swift package integration, Mac host and iPad simulator suites passed. Checked the simulator layout with a synthetic difference-of-squares answer, launched the updated Mac app and installed and launched the signed development build on the paired iPad.

## 2026-12-27 · Fix · Keep Mac Keychain access stable across development builds

- Added an isolated, development-signed [Mac build](tools/build-mac.sh) and [run instructions](README.md). Reopened the verified build and checked that it recognized the saved item and reconnected to sync.
- Updated [DeviceKey](apps/Shared/OpenAI.swift) to check running code identity and retain numeric Keychain errors, and [AI settings](apps/Shared/AIViews.swift) to explain access failures without revealing credentials.
- Mac host and iPad simulator suites passed. Reproduced the signature mismatch and verified relaunch recovery with a separate synthetic item. See [M3](docs/M3.md) for the incident and successful live Mac connection check observed in Settings.

## 2026-12-27 · Feature · Select and remember multiple local OpenAI keys

- Added per-key Keychain or session storage, explicit selection and compatibility with the existing key in [DeviceKey](apps/Shared/DeviceKey.swift). Updated [Settings and Ask AI](apps/Shared/AIViews.swift), [request routing](apps/Shared/OpenAI.swift) and the generated Xcode project.
- Updated the MVP, Section 4.5 and P0-5 in [SPEC](SPEC.md), the [setup guide](README.md) and [M3 verification notes](docs/M3.md).
- Mac host, iPad simulator and DoodleKit integration suites passed. Launched both signed development builds and checked Mac Settings. No new live OpenAI request was made. Multi-key interactions on iPad were tested in the simulator.

## 2026-12-27 · Feature · Attach AI explanations and editable formulas to handwriting

- Recorded the tester’s [M3](docs/M3.md) follow-up and implemented P0-7 in [Annotation](packages/DoodleKit/Sources/DoodleKit/Annotation.swift) and [PageStore](packages/DoodleKit/Sources/DoodleKit/PageStore.swift), including source validation, synchronized object edits and conditional undo.
- Added [placement previews and note controls](apps/Shared/Annotations.swift), formula selection and local rendering to both clients. Regenerated the Xcode project and updated the [guide](README.md) and [M4 checks](docs/M4.md).
- Renderer, package integration, signed Mac host including [loopback sync](tools/test-annotations.sh), and iPad simulator suites passed. Launched signed development builds on Mac and the physical iPad. Live AI insertion across the physical pair remains a manual check.

## 2026-12-27 · Docs · Record M4 device acceptance and Phase 0 status

- Recorded the tester’s confirmation of insertion, cross-device sync and undo in [M4](docs/M4.md). The previous pending status predates this report.
- Linked the [Phase 0 acceptance summary](docs/Phase0.md) from the [README](README.md) and checked the evidence against Section 10 of [SPEC](SPEC.md).
- Checked local links and whitespace. No product code changed during this acceptance review, so the M4 test results above still apply.

## 2026-12-27 · Feature · Measure Phase 0 performance and complete device acceptance

- Added an opt-in [native benchmark](apps/Shared/Phase0Bench.swift), [isolated relay runner and report](tools/phase0/README.md) and a Mac storage comparison. Regenerated the Xcode project for both targets.
- Recorded physical Apple Pencil, offline recovery, propagation and dense-page trials on an M4 iPad Pro and M3 Pro Mac in the [Phase 0 results](docs/Phase0.md). Updated the [M1](docs/M1.md), [M2](docs/M2.md) and [specification](SPEC.md) status. Restored the regular iPad build.
- DoodleKit and Mac host suites passed. Four iPad simulator cases passed on the first run. The formula test inserted text at the wrong end, so the [UI test](tests/PadUI/EditorTests.swift) now taps the line end and checks the edited value before saving. It passed twice on rerun.
- Recomputed the timing results and checked script syntax, local links and whitespace.

## 2026-12-27 · Feature · Measure Phase 1 ink performance and apply incremental edits

- Added P1-1 isolated store and redraw trials in the [native harness](apps/Shared/Phase0Bench.swift), a [trace validator](tools/phase1/report.py) and [M5 evidence](docs/M5.md). Updated the README and specification status.
- Implemented P1-2 stroke indexing and patch handling in [InkDelta](packages/DoodleKit/Sources/DoodleKit/InkDelta.swift) and [PageStore](packages/DoodleKit/Sources/DoodleKit/PageStore.swift). Added Mac tests comparing mixed edits to reopened journals, including failed writes and concurrent drafts.
- Passed 9 package integration tests, 19 Mac host tests and 5 iPad simulator tests. Ran Debug benchmarks on the M4 iPad and M3 Pro Mac, a Mac Release comparison and a separate paired Wi-Fi regression. Reinstalled regular development builds. Reconnected both regular builds to the original shared room after a Wi-Fi address change.

## 2026-12-27 · Feature · Render changed ink tiles and streamline Pencil input

- Implemented P1-3 and P1-4 with [tiled rendering](apps/Shared/TiledInk.swift), [indexed selection](packages/DoodleKit/Sources/DoodleKit/InkGrid.swift), a [PencilKit working layer](apps/iPad/InkCanvas.swift) and [stroke-level undo](apps/Shared/InkEdit.swift). Fixed immediate erasing after switching tools.
- Passed the Swift package, Mac host and iPad simulator suites. Rechecked the Mac suite and two affected simulator cases after adding index reuse.
- Recorded synthetic physical iPad and Mac trials and the first-render tradeoff in [M5](docs/M5.md). Restored both regular development builds. The tester confirmed consistent final placement and erasure and reported a missing drag preview.

## 2026-12-27 · Fix · Keep selected ink visible during iPad lasso moves

- Updated the [iPad selection surface](apps/iPad/InkCanvas.swift) to move a cached ink preview with the outline, preserve underlying strokes and commit once on drop.
- Added a [long-line movement test](tests/PadUI/EditorTests.swift). All seven simulator cases passed. Verified the preview against mid-drag captures and documented the check in [M5](docs/M5.md).
- Verified signing, installed the regular development build on the physical iPad and confirmed both devices reconnected. The tester accepted live Apple Pencil dragging.

## 2026-12-27 · Feature · Recover local pages from checkpoints and pack settled history

- Added [recovery and history packing](packages/DoodleKit/Sources/DoodleKit/Recovery.swift) to [PageStore](packages/DoodleKit/Sources/DoodleKit/PageStore.swift), including fallback replay, repair, atomic rollback and preservation of pending sync operations.
- Added idle checkpointing and a revision-matched opening preview in [the editor](apps/Shared/DoodleApp.swift). Bounded reusable [tile storage](apps/Shared/TiledInk.swift) and tested reconstruction after eviction.
- Passed 12 package tests including live relay restart, 25 Mac host tests and seven iPad simulator cases. Rechecked two simulator cases after the final storage guards. Verified retained traces and local documentation links.
- Measured isolated Release recovery on the physical M4 iPad and M3 Pro Mac. Recorded results and local format limitations in [M5](docs/M5.md). Restored the accepted iPad build and left the interactive Mac unchanged. Live notebook migration and preview presentation on the regular devices remain untested.

## 2026-12-28 · Feature · Back up legacy pages and validate the M5 upgrade

- Added [verified SQLite backups](packages/DoodleKit/Sources/DoodleKit/Upgrade.swift) and a [Debug migration rehearsal](apps/Shared/DoodleApp.swift). Fixed compatibility with the first local-only databases after their Mac fixture exposed the missing receipts table.
- Added [pending-send rollback coverage](packages/DoodleKit/Tests/DoodleKitTests/PageStoreTests.swift) and a [legacy PencilKit fixture check](tests/Mac/HostTests.swift). Passed 13 package integration tests, 25 Mac host tests and seven iPad simulator cases. The Mac suite also passed in Release with testability enabled for that build.
- Rehearsed both page types on each device, launched the signed development builds, checked automatic shared-page checkpoints and received the tester’s confirmation after reopening. Recorded scope, evidence and rollback limitations in [M5](docs/M5.md).

## 2026-12-28 · Feature · Manage notebooks and synchronize separate pages

- Added a shared [library browser](apps/Shared/LibraryBrowser.swift), [catalog](packages/DoodleKit/Sources/DoodleKit/Library.swift) and [per-page storage](apps/Shared/LibraryLocation.swift) with device-local navigation, ordering and recoverable trash. Updated the specification and setup guide.
- Extended the [development relay](services/sync-server/server.ts) and editor to sync the catalog and current page independently, send edits from inactive pages and preserve the original page.
- Passed the TypeScript check, three relay tests, 15 package integration tests, 27 Mac host tests and eight iPad simulator cases. Rechecked the Mac suite and two simulator cases after protecting in-progress strokes.
- Verified the relay backup and upgrade, installed the signed development builds on Mac and physical iPad, and recorded the tester’s confirmation of shared content on both devices. See [M6](docs/M6.md) for evidence and remaining manual checks.

## 2026-12-28 · Feature · Download offline notebooks and import PDF workbooks

- Added per-device notebook downloads and refresh controls in the [library browser](apps/Shared/LibraryBrowser.swift). The [offline worker](apps/Shared/LibraryLocation.swift) checks page history and fetches missing content without creating journals for untouched empty pages.
- Added atomic PDF notebook creation, [immutable originals and rendering](packages/DoodleKit/Sources/DoodleKit/PDFSource.swift), [verified block transfers](packages/DoodleKit/Sources/DoodleKit/PDFTransfer.swift) and a [vector workbook generator](tools/phase1/pdf_fixture.py). Updated the setup guide and specification.
- Passed 18 DoodleKit tests with the isolated relay, 28 macOS host tests and nine iPad simulator UI cases. Verified development signatures and launched both updated apps. Recorded the tester’s confirmation of PDF clarity, writing, alignment, live sync, offline reopening, access to an unvisited page and merging edits on the physical iPad and Mac in [M7](docs/M7.md).

## 2026-12-29 · Docs · Default to the iPad simulator for routine testing

- Updated [AGENTS.md](AGENTS.md) to define when to use a physical iPad, group hardware checks for milestone review and ask the user for help when needed.
- Checked the guidance against the [README test commands](README.md#tests) and verified local links. No app tests were needed for this documentation-only change.

## 2026-12-29 · Feature · Zoom, navigate and export annotated notebooks

- Added [visible PDF detail tiles](apps/Shared/PDFPaper.swift) for iPad and Mac, a [thumbnail gallery and page jump](apps/Shared/PageGallery.swift), and read-only [page snapshots](packages/DoodleKit/Sources/DoodleKit/PageStore.swift). Regenerated the Xcode project to include the new shared files.
- Added [current-page and full-notebook PDF export](apps/Shared/PDFExport.swift) with handwriting, typed text and locally rendered AI notes. Updated the [specification](SPEC.md) and [usage guide](README.md).
- Passed 19 DoodleKit tests, 30 macOS host tests and nine UI tests on the 11-inch iPad Pro simulator in portrait. Verified saved copies with an independent PDF reader. See [M7](docs/M7.md) for results and the remaining physical iPad checks.

## 2026-12-29 · Feature · Ask about a printed PDF region and measure scan memory

- Added a separate [PDF selection tool](apps/Shared/PDFPaper.swift), an exact [crop preview](apps/Shared/InkSnapshot.swift) and a step-by-step question on iPad and Mac. After device feedback, kept the iPad canvas visible and included clipped handwriting by default with a PDF-only switch. Updated the [specification](SPEC.md) and [user guide](README.md).
- Added [printed-region anchors](packages/DoodleKit/Sources/DoodleKit/Annotation.swift) for explanations and editable formulas, including placement, sync, undo, recovery and export. Passed 20 DoodleKit tests, 31 macOS host tests and eleven iPad simulator UI tests.
- Added a [synthetic scan generator](tools/phase1/scan_fixture.py) and [memory measurements](apps/Shared/Phase0Bench.swift). Completed the scan trial on macOS, the iPad simulator and a physical M4 iPad Pro. Restored the signed regular build and reconnected the two devices. See [M7](docs/M7.md) for the evidence.
- Reproduced invisible ink in dark mode and corrected [white-paper rendering](packages/DoodleKit/Sources/DoodleKit/Page.swift). Added preview pixel checks, longer image request timeouts and DNS error handling. Installed the signed fix on the physical iPad. Guided Access blocked remote launch, leaving the on-device preview check open. The live PDF question timed out.

## 2026-12-30 · Docs · Record the M7 PDF question follow-up

- Updated the [M7 device review](docs/M7.md#physical-device-review-for-pdf-selection) with the tester’s follow-up on the preview and live AI request. Preserved the earlier launch and timeout observations.
- Checked the review against the test steps and verified local documentation links. No app code changed, so the automated suites were not rerun.

## 2026-12-30 · Feature · Add writing tools and movable text boxes

- Added [iPad brush preferences and controls](apps/iPad/InkTools.swift) for colored pens, translucent highlighters and adjustable widths. Reused PencilKit storage and the dense-page overlay.
- Added [plain text boxes](apps/Shared/TextBlocks.swift), selection controls, Mac shortcuts, grouped undo and restore. [DoodleKit](packages/DoodleKit/Sources/DoodleKit/TextBlock.swift) merges text separately from placement and deletion. Updated PDF export, thumbnails, AI placement, XcodeGen output and the [specification](SPEC.md).
- Passed 22 DoodleKit tests, 33 macOS host tests and 13 portrait iPad simulator tests. The iPad simulator Release build compiled. See [M8](docs/M8.md) for the automated checks.
- Built and launched matching signed development versions on the M4 iPad Pro and Mac using the existing pairing. The tester confirmed all three checks in the [physical review](docs/M8.md#physical-review) passed.

## 2026-12-30 · Feature · Verify relay changes and restore shared journals

- Added [address changes and pairing verification](apps/Shared/SyncPanel.swift) on iPad and Mac, optional local host names and [last-receipt checks](packages/DoodleKit/Sources/DoodleKit/Sync.swift) for page and catalog sync. Updated [SPEC.md](SPEC.md) and the [setup guide](README.md).
- Added [relay snapshots, verification and restore](services/sync-server/archive.ts), startup checks for incomplete state and a [recovery drill](services/sync-server/integration.sh) with offline edits and PDF blocks.
- Passed TypeScript checks, five relay tests, 22 DoodleKit tests and 34 macOS host tests. The iPad simulator passed 14 regression cases and two focused pairing checks. See [M9](docs/M9.md) for evidence. Physical network changes and independent hosting remain open. The regular relay and device builds stayed in place.
