#!/bin/sh
# Use a private, disposable relay and two synthetic pages.
set -eu
cd "$(dirname "$0")"
export DOODLE_HOME="$(mktemp -d)"
export DOODLE_HOST=127.0.0.1 DOODLE_PORT="${DOODLE_TEST_PORT:-18787}" DOODLE_ADDRESS=127.0.0.1
export DOODLE_TEST_PAIR="$DOODLE_HOME/Doodle.doodlepair"
export DOODLE_TEST_CONTROL="$DOODLE_HOME"
node server.ts &
relay=$!
trap 'if [ -n "$relay" ]; then kill "$relay" 2>/dev/null || true; fi' EXIT
for i in $(seq 1 100); do
  if [ -s "$DOODLE_TEST_PAIR" ]; then break; fi
  sleep .1
done
test -s "$DOODLE_TEST_PAIR"
swift test --package-path ../../packages/DoodleKit &
suite=$!
while kill -0 "$suite" 2>/dev/null; do
  if [ -f "$DOODLE_HOME/resume" ]; then
    # Restart from a verified snapshot with the original endpoint and credentials.
    restored=$(mktemp -d)
    snapshot=$(node archive.ts backup "$DOODLE_HOME" "$restored")
    node archive.ts verify "$snapshot"
    node archive.ts restore "$snapshot" "$DOODLE_HOME" "$restored/relay"
    DOODLE_HOME="$restored/relay" node server.ts &
    relay=$!
    break
  elif [ -n "$relay" ] && [ -f "$DOODLE_HOME/interrupt" ]; then
    kill "$relay"
    wait "$relay"
    relay=''
    touch "$DOODLE_HOME/stopped"
  fi
  sleep .1
done
wait "$suite"
