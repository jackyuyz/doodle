# Phase 0 measurement harness

Use dedicated, development-signed Debug builds. These probes require the explicit `PHASE0_BENCH` Swift compilation condition. An ordinary launch still opens the notebook. A benchmark launch opens a new temporary page, uses a new private invitation and never opens the regular shared notebook. Use a trusted private LAN with the iPad unlocked, connected to the Mac and both test windows visible. Save any work first. The runner restarts the iPad app.

1. Install the [relay dependencies](../../README.md) and select the existing development team. Set `DEVELOPMENT_TEAM` locally and `P0_DEVICE` to the paired iPad identifier from `xcrun devicectl list devices`. Keep both values out of version control.
2. Build the benchmark separately from the interactive Mac app. Set `PRODUCTS` to the absolute path of the benchmark DerivedData Build/Products directory. Install its iPad build before a device trial.

```sh
DD="$PWD/.build/P0Tests"
export PRODUCTS="$DD/Build/Products"
xcodebuild -project Doodle.xcodeproj -scheme DoodleMac -configuration Debug -destination 'platform=macOS' -derivedDataPath "$DD" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="Apple Development" SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG PHASE0_BENCH" build
xcodebuild -project Doodle.xcodeproj -scheme DoodlePad -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$DD" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG PHASE0_BENCH" build
xcrun devicectl device install app --device "$P0_DEVICE" "$PRODUCTS/Debug-iphoneos/DoodlePad.app"
```

3. Run each mode separately. A run prints a temporary directory with numeric logs alongside private relay state. Keep the invitation, token and server key private. Use only the synthetic mac.txt and pad.txt as results.

```sh
bash tools/phase0/run.sh pair
bash tools/phase0/run.sh pad
bash tools/phase0/run.sh mac
P0_OVERLAY=1 bash tools/phase0/run.sh mac
python3 tools/phase0/report.py docs/phase0-results/paired
python3 tools/phase0/report.py docs/phase0-results/scale-pad
```

4. For storage comparisons run the Mac host tests with the same compilation conditions and inspect the three `P0 encoding` lines. Rebuild and reinstall the ordinary signed target without the benchmark flag after testing. Never rebuild the bundle of a running Mac process.

The service binds only to the private interface on TCP 18790 and the pair mode uses UDP 18791 for time probes. Override `DOODLE_HOST` for a different private interface. A relay instance is scoped to one trial. The pair trial alternates writes from each end, then disconnects both sessions, makes two divergent edits and reopens the databases before reconnecting.

To analyze a new run, replace the example results directory with the directory printed by the runner. The current harness fits the sheet at 70% for visibility on both devices. To reproduce the earlier scale runs at native size, omit the final `scaleEffect` and height modifiers on the sheet in `BenchmarkView` before building. Keep the same zoom within a comparison.

## Reading the logs

- `commit`, `arrive` and `frame` record sequence, ink or text, and milliseconds since the Unix epoch. The first two sequences warm up. Frame readiness uses a display link after the text view update, the Mac image change or the iPad PencilKit render callback. It estimates display time. See [measurement limits](../../docs/Phase0.md).
- `clock` has local send, local receive and remote response time in milliseconds. Each 50-probe batch uses its minimum RTT sample. Interpolate the offset between batches. A missing reply after one second counts as a lost UDP probe.
- `open` has initial stroke count, warm SQLite and CRDT load time, total time to a display callback, process high-water RSS and journal payload bytes. `reconnect` records time to acknowledge the accumulated queue. Times are in milliseconds and sizes in bytes.
- `mode` has scale, condition, appended stroke count, duration, P95 append-to-commit return time, frame callback count, P95 and maximum callback intervals, intervals over 50 ms, process high-water RSS, average journal bytes per new stroke and cumulative journal bytes. The AI condition uses an actual request builder with a synthetic session credential and a suspended in-process transport. It never contacts a provider.
