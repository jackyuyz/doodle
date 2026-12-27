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
