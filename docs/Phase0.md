# Phase 0 acceptance · 2026-12-27

The single-page workflow works on the paired iPad and Mac. The tester confirmed inserting both explanations and formulas, synchronization and undo. All four implementation milestones are present. The [Section 10 exit criteria](../SPEC.md#10-roadmap-and-priorities) remain open. A blocked row below means the specified device trial still needs evidence. No failure is inferred from a missing observation.

| Check | Status | Evidence and remaining work |
|---|---|---|
| P0-1 | Blocked on Pencil confirmation | [M1](M1.md) records native builds, SDKs, dependencies, capture, Mac rendering and text edits. The live iPad handwriting trial confirms ink selection. Confirm Apple Pencil input explicitly. |
| P0-2 | Blocked on offline iPad trial | [M1](M1.md) verified stroke identity and recovery in tests. Repeat the move, erase, undo and force-quit sequence on the disconnected iPad after local save. Compare IDs and geometry before reconnecting. |
| P0-3 | Blocked on alignment check | [M2](M2.md) verified two-way live delivery and small incremental changes. Compare the same ink and text at different simultaneous zoom levels, then swap levels. |
| P0-4 | Blocked on paired outage trial | [M2](M2.md) verified offline Mac recovery, isolated two-client outage, conflict handling, replay and delayed assets. Disconnect both physical devices, make divergent edits, reopen one offline and verify convergence after reconnecting. |
| P0-5 | Pass | [M3](M3.md) covers live connectivity, local key selection and lifetime, redaction and isolation. The distribution review remains open. |
| P0-6 | Pass | [M3](M3.md) records the real iPad difference-of-squares explanation, selection-only request inspection and simulated failure handling. |
| P0-7 | Pass | [M4](M4.md) combines the tester’s physical pair confirmation with native formula editing, placement, stale-target checks and operation-specific undo tests. |

## Architecture and measurement decisions

Keep the shared Swift core, native ink, SQLite journal, per-stroke Automerge changes and explicit AI confirmation as the working baseline. The trusted-LAN relay and single fixed page are development constraints. The current undo stack is session-local. The design still needs a measured decision on notebook partitioning, payload size, snapshots and history retention.

- Measure local commit to first visible remote frame for at least 100 small edits per direction with a shared timebase. Report ink and text separately with sample count, RTT, loss, median and P95. The P95 goal is below 500 ms. Existing payload sizes and relay acknowledgements do not establish frame latency.
- At 1,000, 10,000 and 50,000 strokes compare sync off, sync on and an AI request in progress. Record sustained writing duration, stalls, opening time, peak memory, bytes per change, history growth and reconnect time. If needed, compare immutable ink assets with CRDT references using the same pages. Document mitigations and retest any missed targets.
- Reserve the 100-page PDF run for Phase 1 after import exists. No production hosting or public credential distribution decision has been made.
