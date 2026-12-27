#!/bin/sh
# Run Mac host tests with two synthetic replicas on a fresh loopback relay.
set -eu
cd "$(dirname "$0")/.."
export DOODLE_HOME="$(mktemp -d)"
export DOODLE_HOST=127.0.0.1 DOODLE_ADDRESS=127.0.0.1 DOODLE_PORT="${DOODLE_TEST_PORT:-18788}"
export TEST_RUNNER_DOODLE_M4_TEST_PAIR="$DOODLE_HOME/Doodle.doodlepair"
node services/sync-server/server.ts &
relay=$!
trap 'kill "$relay" 2>/dev/null || true' EXIT
for i in $(seq 1 100); do
  if [ -s "$TEST_RUNNER_DOODLE_M4_TEST_PAIR" ]; then break; fi
  sleep .1
done
test -s "$TEST_RUNNER_DOODLE_M4_TEST_PAIR"
xcodebuild -project Doodle.xcodeproj -scheme DoodleMac -destination 'platform=macOS' \
    -parallel-testing-enabled NO "$@" test
