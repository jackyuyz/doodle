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
