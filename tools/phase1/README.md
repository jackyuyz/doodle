# M5 ink benchmark

Use the dedicated signed builds in [the measurement guide](../phase0/README.md), steps 1 and 2. The same `PHASE0_BENCH` compilation flag gates the shared harness. Set the launch variables below to select the isolated store test. It needs no relay or API key. Each run creates a temporary synthetic document per scale. Keep the app visible and avoid other load during a comparison.

For a baseline, use the Phase 0 source at `dea3c57` in a separate checkout and substitute only `apps/Shared/Phase0Bench.swift` from `2fb05c9`. The [current harness](../../apps/Shared/Phase0Bench.swift) depends on the newer ink grid. Keep the sign-in, SDK, build configuration and viewport the same. Use 100 for both counts for new runs. The retained pre-change 50,000-stroke trial used 12 because each edit took seconds to decode.

## Mac

Run the dedicated app from a terminal. Never overwrite a running app bundle.

```sh
P0_RUN=$(uuidgen) P1_COUNT=100 P1_DENSE=100 \
  "$PRODUCTS/Debug/DoodleMac.app/Contents/MacOS/DoodleMac" > /private/tmp/m5-mac.txt
python3 tools/phase1/report.py /private/tmp/m5-mac.txt
```

For Release builds substitute `-configuration Release`, set `SWIFT_ACTIVE_COMPILATION_CONDITIONS=PHASE0_BENCH` and run the executable under `Release`.

## Paired iPad

After a confirmed local save, install the dedicated iPad build as in the guide. This restarts the app. Use a fresh run ID each time.

```sh
run=$(uuidgen)
DEVICECTL_CHILD_P0_RUN="$run" DEVICECTL_CHILD_P1_COUNT=100 DEVICECTL_CHILD_P1_DENSE=100 \
  xcrun devicectl device process launch --device "$P0_DEVICE" --terminate-existing com.doodlenotes.m1.pad
```

Wait for **Benchmark complete**, then run the following in the same shell.

```sh
xcrun devicectl device copy from --device "$P0_DEVICE" --domain-type appDataContainer \
  --domain-identifier com.doodlenotes.m1.pad --source "Documents/$run.txt" --destination "/private/tmp/$run.txt"
python3 tools/phase1/report.py "/private/tmp/$run.txt"
```

Reinstall the ordinary signed build without the benchmark flag after testing. For network measurements use the [separate pair trial](../phase0/README.md).

## Recompute the retained results

```sh
python3 tools/phase1/report.py --dense 12 docs/m5-results/before-mac.txt docs/m5-results/before-pad.txt
python3 tools/phase1/report.py docs/m5-results/after-mac.txt docs/m5-results/after-pad.txt docs/m5-results/release-mac.txt
python3 tools/phase0/report.py docs/m5-results/paired
```

`edit` rows contain initial size, kind, sample number, draft milliseconds, durable commit milliseconds, receiver milliseconds, encoded bytes and high-water RSS in bytes. Combined time is computed per sample before taking percentiles. `reopen` and `render` record size, duration and peak RSS. Render also records an index before duration. Index zero is first presentation and is excluded from the redraw summary. The report rejects missing, reordered, nonfinite and duplicate samples. See [M5](../../docs/M5.md) for interpretation.

## Local redraw and lasso comparison

Use the P1-2 source at `2fb05c9` for the preceding whole-sheet redraw baseline. The current harness also emits a `selection` row after each scale. The row records size, index construction time, 12 full-scan lasso times and 12 matching indexed times in milliseconds. All ID sets must match, and a one-stroke addition must retain exactly one stroke in the compact undo record. Inspect the three retained runs with the following command.

```sh
python3 tools/phase1/report.py docs/m5-results/tiles-pad.txt docs/m5-results/tiles-mac.txt docs/m5-results/tiles-release-mac.txt
```

## Recovery trial

Use the same isolated benchmark build with Release and `SWIFT_ACTIVE_COMPILATION_CONDITIONS=PHASE0_BENCH`. On Mac run the following command with the benchmark products directory.

```sh
P0_RUN=$(uuidgen) P1_RECOVERY=1 "$PRODUCTS/Release/DoodleMac.app/Contents/MacOS/DoodleMac" > /private/tmp/m5-recovery-mac.txt
```

On iPad use the signed Release benchmark build and the following launch. Follow the paired iPad copy and restore steps above.

```sh
run=$(uuidgen)
DEVICECTL_CHILD_P0_RUN="$run" DEVICECTL_CHILD_P1_RECOVERY=1 \
  xcrun devicectl device process launch --device "$P0_DEVICE" --terminate-existing com.doodlenotes.m1.pad
```

Each recovery row gives initial stroke count, replay open, checkpoint open, checkpoint creation and preview decode in milliseconds, followed by journal bytes before and after packing, additional checkpoint bytes and process peak RSS in bytes. Each size has one paired observation. Recompute the retained [measurements](../../docs/M5.md#p1-5--recovery-and-history-compression) with the following command.

```sh
python3 tools/phase1/report.py docs/m5-results/recovery-pad.txt docs/m5-results/recovery-mac.txt
```

## Upgrade rehearsal

The signed Debug app supports a separate `DOODLE_CHECK_UPGRADE` launch variable containing a fresh UUID. Use this mode only for an authorized local migration with editing stopped. It reads the existing local and shared journals, creates verified backups for legacy files and checks memory copies. It does not start synchronization. Keep backups in the device container. The report contains aggregate counts and excludes note content, pairing data and keys.

For a signed Mac development build run `DOODLE_CHECK_UPGRADE=$(uuidgen) .build/MacRun/Build/Products/Debug/DoodleMac.app/Contents/MacOS/DoodleMac` while the interactive app is closed. On a paired iPad launch the Debug build with `DEVICECTL_CHILD_DOODLE_CHECK_UPGRADE="$run"` and collect the UUID-named report using the copy step above. Check for every expected page and the final `done` line, inspect the revision and cursor, and verify pending work before opening the regular app. A negative checkpoint value means the journal was replayed. An empty journal needs no checkpoint. Zero packed blocks are expected when compression would not save space.

For the [rollout procedure and rollback limits](../../docs/M5.md#device-migration-checks), distinguish the saved legacy copy from the current page. Keep the current page intact when testing restoration. The rehearsal tests each independently in memory.

## Scanned workbook

Use the dedicated Debug builds with `PHASE0_BENCH` from the [measurement guide](../phase0/README.md). Generate a synthetic input with Python, Pillow, ReportLab and Poppler. Use a new temporary directory. Only the benchmark builds read the run flags.

```sh
work="$(mktemp -d)"
python3 -B tools/phase1/scan_fixture.py "$work/Scans.pdf"
P0_RUN="$(uuidgen)" P1_SCAN=1 "$PRODUCTS/Debug/DoodleMac.app/Contents/MacOS/DoodleMac" \
  < "$work/Scans.pdf" > "$work/mac.txt"
```

For an unlocked, paired iPad with the dedicated build installed, use a fresh run ID. Wait for a local save and pause writing before installation. The fixture goes to Caches. Results go to Documents.

```sh
run="$(uuidgen)"
xcrun devicectl device copy to --device "$P0_DEVICE" --domain-type appDataContainer \
  --domain-identifier com.doodlenotes.m1.pad --source "$work/Scans.pdf" --destination "Library/Caches/$run.pdf"
DEVICECTL_CHILD_P0_RUN="$run" DEVICECTL_CHILD_P1_SCAN=1 xcrun devicectl device process launch \
  --device "$P0_DEVICE" --terminate-existing com.doodlenotes.m1.pad
```

After **Benchmark complete**, copy the report and restore the ordinary build as described above. On the simulator, copy the input into the same relative path under the data container from `xcrun simctl get_app_container`, use `SIMCTL_CHILD_P0_RUN` and `SIMCTL_CHILD_P1_SCAN` with `xcrun simctl launch`, and read the report under Documents.

Check for a final `done` record. Each `scan` row ends in current footprint, peak footprint and peak resident size in bytes. Before those values, `import` records input bytes and elapsed milliseconds, `page` records page number and base-ready milliseconds, `zoom` records page number, tile count and PNG bytes, and `export` records output bytes. See [M7](../../docs/M7.md#scanned-workbook-memory) for the measurements and limitations.
