# Phase 0 acceptance · 2026-12-27

**All seven functional checks pass.** The physical iPad and Mac demonstrated the single-page workflow in [Section 10](../SPEC.md#10-roadmap-and-priorities). Under the measured LAN conditions the four estimated propagation P95s were below 500 ms. Large dense pages caused stalls on both devices. The evidence supports continuing with the architecture, subject to the limits below. No Phase 1 features or distribution changes are included.

| Check | Result | Evidence |
|---|---|---|
| P0-1 | Pass | [M1](M1.md) records builds, versions, rendering and storage. The tester confirmed Apple Pencil input on the physical iPad. |
| P0-2 | Pass | The tester confirmed that after moving selected ink, erasing, undoing, saving and force-quitting offline, the position, text and stroke ID were intact on offline reopen. [M1](M1.md) covers attribute-level tests. |
| P0-3 | Pass | Both directions updated automatically. Alignment was confirmed with Mac at 83% and iPad near 100%. [M2](M2.md) verifies incremental payloads. The physical timing trial below measured 100 edits of each type per direction. |
| P0-4 | Pass | Manual offline ink and text edits converged. The paired test independently confirmed concurrent text, two new strokes, disk recovery and empty queues on both devices. [M2](M2.md) covers duplicate delivery, deletion versus move and delayed assets. |
| P0-5 | Pass | [M3](M3.md) covers live connectivity, local key selection and lifetime, redaction and isolation. Public distribution review remains open. |
| P0-6 | Pass | [M3](M3.md) records the real iPad difference-of-squares explanation, selection-only request inspection and simulated failure handling. |
| P0-7 | Pass | [M4](M4.md) combines physical confirmation with native formula editing, placement, stale-target checks and operation-specific undo tests. |

## Device checks

The Mac was an M3 Pro with macOS 27.3.1. The physical 11-inch M4 iPad Pro ran iPadOS 27.3.1. Debug builds used Xcode 27.3, Automerge Swift 0.7.2 and GRDB 7.12.1. See [reproduction instructions](../tools/phase0/README.md) and the [measurement code](../apps/Shared/Phase0Bench.swift).

1. Write a small formula with Apple Pencil on the shared page and add text on Mac. Compare both views. Click the minus button next to the Mac zoom percentage to go from 100% to 83%. The tester confirmed alignment and two-way delivery. Clicking the percentage resets the zoom. The controls were hard to discover.
2. Choose **Work Offline** on Mac and disconnect the iPad from Wi-Fi. Append a short text marker on Mac. On iPad perform the ink steps of the [M1 offline sequence](M1.md#physical-check). Wait for **Saved locally** before force-quitting. Check the position and ID while still offline.
3. Resume the Mac session and restore iPad Wi-Fi. The Mac retained its marker and the stroke count rose from 58 to 64. The tester confirmed no duplication or missing content. Only ink was changed on iPad in this manual trial.
4. After the automated timing trial, both devices stopped their sync sessions at revision 402. Each independently added a distinct stroke and inserted text at opposite ends of the same block. Each reopened the SQLite store offline with exactly one queued operation. After reconnection, both reached revision 404 with 202 distinct strokes, all original IDs, both text fragments in order and empty queues. This separate test covered concurrent text on real hardware.
5. After restoring the regular app, the tester wrote continuously with Apple Pencil for about 60 seconds on the shared page. They reported normal ink tracking and Mac updates. This was a qualitative check without instrumented Pencil latency measurements.

## Propagation on the physical pair

The Mac hosted a fresh authenticated WSS relay on the private LAN. The iPad used Wi-Fi. Both clients used a synthetic page and alternated small commits after two warm-ups. Each stroke contained 12 points. Text edits updated a short label. Measurements below use nearest-rank P95 and milliseconds. The first timing pass exposed a late UDP reply causing subsequent probe mismatches. The retained run discards replies with the wrong nonce and uses a one-second deadline.

| Source → receiver | Change | Samples | Median | P95 | Maximum |
|---|---|---:|---:|---:|---:|
| iPad → Mac | Ink | 100 | 35.00 | 220.12 | 336.99 |
| iPad → Mac | Text | 100 | 37.03 | 254.18 | 463.22 |
| Mac → iPad | Ink | 100 | 39.80 | 281.90 | 449.14 |
| Mac → iPad | Text | 100 | 39.88 | 266.63 | 399.95 |

- Network probes before and after the run measured median RTT 8.48 ms, P95 RTT 273.76 ms and 0 unanswered UDP probes out of 100. These probes show substantial jitter and do not measure TCP retransmissions. The Mac clock offset relative to iPad moved from −11.50 ms to −11.90 ms. Minimum-RTT sample uncertainty was ±4.15 ms and ±4.23 ms respectively, allowing 1 ms for clock quantization. Offsets were linearly interpolated.
- The start is the return of a durable local commit. The endpoint is the first display-link timestamp following the updated SwiftUI text, Mac ink image or iPad PencilKit render callback. All 400 samples received callbacks. This is a presentation estimate. It excludes time spent building and persisting the local edit. The clock uncertainty does not bound compositor or panel delay. Exact visible pixels would require an independent common-timebase video trial.
- Recompute from [Mac events](phase0-results/paired/mac.txt) and [iPad events](phase0-results/paired/pad.txt) using `python3 tools/phase0/report.py docs/phase0-results/paired`. The trial uses native rendering and real storage and transport with generated edits. It measures neither Pencil tip latency nor public-network performance.

## Drawing and scale

Each device was tested independently against a disposable service. A dense fixed page reused a grid of 12-point synthetic strokes with distinct IDs. Seeds were batched up to 3,000 strokes per commit. Each subsequent mode added 12 individual strokes, targeting one every 160 ms and waiting for a commit before the next. Rows are labeled by the initial count. The initial scale pass used the native-size sheet. The paired and overlay trials used a fitted 70% view. The scale tests include a live sync session and a separate run with a synthetic AI request waiting on an injected transport. No private notes, real key or paid model request were used.

| Device | Strokes | Warm store reopen / first display estimate (ms) | Peak RSS so far (MiB) | Initial journal (MiB) | Reconnect (ms) |
|---|---:|---:|---:|---:|---:|
| iPad | 1,000 | 68 / 98 | 130 | 0.14 | 705 |
| iPad | 10,000 | 880 / 993 | 267 | 1.61 | 1,437 |
| iPad | 50,000 | 4,353 / 4,929 | 1,119 | 7.40 | 4,746 |
| Mac | 1,000 | 113 / 145 | 138 | 0.16 | 80 |
| Mac | 10,000 | 1,345 / 1,514 | 205 | 1.79 | 55 |
| Mac | 50,000 | 6,597 / 7,411 | 534 | 8.30 | 157 |

Peak RSS is the cumulative process high-water mark through each stage. Journal size sums encoded commit payloads, excluding SQLite overhead. A single new stroke added 588–596 bytes on average across the short trials. Reconnect measures the time from starting a fresh sync session to relay acknowledgement of the outstanding seed batches plus offline strokes. The Mac hosted the relay, so its traffic remained on the host. The later stages reuse prior history and queue only new work.

Each cell below gives **P95 append-to-commit return / maximum display callback gap** in ms. With only 12 strokes per short mode the reported P95 is the largest observation. The commit timing includes main-thread scheduling and rendering contention. The gap is a stall indicator, not a count of dropped display frames.

| Device | Strokes | Offline | Sync on | Sync + pending AI |
|---|---:|---:|---:|---:|
| iPad | 1,000 | 24.6 / 21.5 | 20.5 / 21.5 | 23.1 / 22.8 |
| iPad | 10,000 | 91.6 / 67.8 | 66.5 / 69.5 | 95.9 / 61.6 |
| iPad | 50,000 | 327.1 / 523.5 | 325.1 / 526.1 | 298.0 / 526.8 |
| Mac | 1,000 | 31.3 / 41.7 | 30.5 / 41.7 | 28.5 / 33.3 |
| Mac | 10,000 | 203.1 / 405.4 | 203.4 / 401.5 | 155.2 / 158.3 |
| Mac | 50,000 | 940.6 / 1,849.6 | 928.2 / 1,842.7 | 993.5 / 1,921.8 |

**Sustained synthetic writing.** With sync on after the 1,000-stroke trials, iPad appended 356 strokes in 60.04 s, P95 commit return 22.1 ms, maximum callback gap 29.4 ms. Mac appended 360 in 60.07 s, P95 33.7 ms, maximum gap 50.004 ms. These generated completed strokes exercise the native sheet, journal and sync paths. They exclude continuous Pencil sampling, the normal editor undo stack and model inference. The manual Pencil check above was qualitative. See [iPad log](phase0-results/scale-pad/pad.txt) and [Mac log](phase0-results/scale-mac/mac.txt).

## Mitigation trials and decisions

- **Rendering.** In a [separate Mac comparison](phase0-results/overlay-mac/mac.txt), keeping the base image still and rendering new strokes in a separate layer reduced the maximum gap at 10,000 strokes from 158 to 42 ms and at 50,000 from 1,863 to 100 ms. At 50,000, P95 append-to-commit return still took 277 ms versus 943 ms with full redraw. This comparison covers append-only updates. It cannot handle arbitrary moves or erasures without invalidation. Keep this experiment out of ordinary builds. Profile visible tiles, changed regions and incremental stroke indexing, then repeat on both devices. No claim of smooth 50,000-stroke editing is supported.
- **Storage.** The [Mac fixture](../tests/Mac/HostTests.swift) stored the same strokes in two disposable Automerge documents. At 50,000 strokes the [snapshot comparison](phase0-results/encoding.txt) measured 9,042,324 bytes with inline PencilKit payloads. Digest references reduced the metadata snapshot to 3,786,805 bytes but required 21,000,000 additional raw asset bytes for 50,000 unique values. These are snapshot sizes, separate from the journal above. Independent compression and lazy hydration were not measured. Keep inline per-stroke data for now. Prioritize avoiding full-page scans, bounding the working set and measuring compaction before changing encoding.
- **Partition and recovery.** Retain the native Swift core, SQLite journal, explicit AI confirmation and per-stroke identity. Prefer separate page documents and a small notebook order document in the next design review. Protect unacknowledged changes and offline clients when snapshotting. Retain item-level conditional undo. The current stack is limited to 60 local ink and AI actions in a page session.
- **Scope.** The trusted-LAN relay and one fixed page remain development constraints. Large assets, the 100-page PDF fixture, hosting and public BYOK distribution review remain outside this proof of concept.
