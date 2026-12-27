#!/bin/bash
# Use only with dedicated PHASE0_BENCH builds and an idle development iPad.
set -eu
cd "$(dirname "$0")/../.."
mode=${1:?pair, pad or mac}
case "$mode" in pair|pad|mac) ;; *) exit 2 ;; esac
products=${PRODUCTS:-"$PWD/.build/P0Tests/Build/Products"}
if [ "$mode" != pad ]; then
    executable="$products/Debug/DoodleMac.app/Contents/MacOS/DoodleMac"
    if [ ! -x "$executable" ]; then echo "Build the benchmark Mac app first. See tools/phase0/README.md" >&2; exit 1; fi
fi
if [ "$mode" != mac ]; then
    device=${P0_DEVICE:?Set P0_DEVICE to the connected iPad identifier}
fi
run=$(uuidgen)
dir=$(mktemp -d /private/tmp/doodle-p0.XXXXXX)
echo "Run $run $dir"
bundle=com.doodlenotes.m1.pad
export DOODLE_HOME="$dir" DOODLE_PORT=${P0_PORT:-18790}
export DOODLE_HOST=${DOODLE_HOST:-$(ipconfig getifaddr "$(route -n get default | awk '/interface:/{print $2}')")}
export DOODLE_ADDRESS="$DOODLE_HOST"
case "$DOODLE_HOST" in 10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) ;; *) exit 3 ;; esac
node services/sync-server/server.ts > "$dir/relay.log" 2>&1 &
relay=$!
clock=''
trap 'kill "$relay" 2>/dev/null || true; if [ -n "$clock" ]; then kill "$clock" 2>/dev/null || true; fi' EXIT
if [ "$mode" = pair ]; then
    node tools/phase0/clock.mjs > "$dir/clock.log" 2>&1 &
    clock=$!
fi
pair="$dir/Doodle.doodlepair"
for i in $(seq 1 100); do
    if [ -s "$pair" ]; then break; fi
    sleep .1
done
test -s "$pair"
export P0_RUN="$run" P0_COUNT="${P0_COUNT:-100}"
if [ "$mode" = pair ]; then
    unset P0_SCALE DEVICECTL_CHILD_P0_SCALE
else
    export P0_SCALE="${P0_SCALE:-50000}"
fi
if [ "$mode" != mac ]; then
    transfer=(--device "$device" --domain-type appDataContainer --domain-identifier "$bundle" --timeout 25)
    xcrun devicectl device copy to "${transfer[@]}" --source "$pair" --destination "Library/Caches/$run.doodlepair" > "$dir/copy.log"
fi
if [ "$mode" != pad ]; then
    "$executable" < "$pair" > "$dir/mac.txt" 2> "$dir/mac-console.log" &
    macpid=$!
fi
if [ "$mode" != mac ]; then
    export DEVICECTL_CHILD_P0_RUN="$run" DEVICECTL_CHILD_P0_COUNT="$P0_COUNT"
    if [ "$mode" = pad ]; then export DEVICECTL_CHILD_P0_SCALE="$P0_SCALE"; fi
    xcrun devicectl device process launch --device "$device" --timeout 30 --terminate-existing "$bundle" > "$dir/launch.log"
fi
for i in $(seq 1 360); do
    sleep 3
    if [ "$mode" != pad ]; then
        if ! kill -0 "$macpid" 2>/dev/null && ! grep -qE "^(done|failed)" "$dir/mac.txt"; then echo 'Mac trial stopped early'; exit 1; fi
        if ! grep -qE '^(done|failed)' "$dir/mac.txt" 2>/dev/null; then continue; fi
    fi
    if [ "$mode" != mac ]; then
        xcrun devicectl device copy from "${transfer[@]}" --source "Documents/$run.txt" --destination "$dir/pad.txt" > "$dir/fetch.log" 2>&1 || continue
        if ! grep -qE '^(done|failed)' "$dir/pad.txt"; then continue; fi
    fi
    echo "Finished $dir"
    for out in "$dir/mac.txt" "$dir/pad.txt"; do
        if [ -f "$out" ]; then tail -2 "$out"; grep -q '^done' "$out" || exit 1; fi
    done
    exit 0
done
echo 'Timed out'
exit 1
