#!/bin/sh
# Use a temporary loopback invitation only. The simulator opens a fresh test library.
set -eu
cd "$(dirname "$0")/.."
export DOODLE_HOME="$(mktemp -d)"
export DOODLE_HOST=127.0.0.1 DOODLE_ADDRESS=127.0.0.1 DOODLE_PORT=18789
export TEST_RUNNER_DOODLE_PAD_TEST_PAIR="$DOODLE_HOME/Doodle.doodlepair"
node services/sync-server/server.ts &
relay=$!
trap 'kill "$relay" 2>/dev/null || true' EXIT
for i in $(seq 1 100); do
  if [ -s "$TEST_RUNNER_DOODLE_PAD_TEST_PAIR" ]; then break; fi
  sleep .1
done
test -s "$TEST_RUNNER_DOODLE_PAD_TEST_PAIR"
xcodebuild -project Doodle.xcodeproj -scheme DoodlePad \
    -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' \
    -parallel-testing-enabled NO "$@" test
