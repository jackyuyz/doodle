#!/bin/sh
# Bind only to one private Mac interface. Set DOODLE_HOST to override a VPN route.
set -eu
cd "$(dirname "$0")"
if [ -z "${DOODLE_HOST:-}" ]; then
  interface=$(route -n get default | awk '/interface:/{print $2}')
  DOODLE_HOST=$(ipconfig getifaddr "$interface" || true)
fi
case "$DOODLE_HOST" in
  10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) ;;
  *) echo "Set DOODLE_HOST to the Mac's private Wi-Fi IPv4 address." >&2; exit 1 ;;
esac
if [ "${1:-}" = "--stable" ] && [ -z "${DOODLE_ADDRESS:-}" ]; then
  name=$(scutil --get LocalHostName)
  test -n "$name"
  export DOODLE_ADDRESS="$name.local"
fi
export DOODLE_HOST
exec node server.ts
