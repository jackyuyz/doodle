#!/bin/sh
# Keep the interactive build outside the test runner's DerivedData directory.
set -eu
cd "$(dirname "$0")/.."
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to the Apple Development team ID shown in Xcode}"
derived="$PWD/.build/MacRun"
app="$derived/Build/Products/Debug/DoodleMac.app"
if [ -f "$app/Contents/MacOS/DoodleMac" ] && /usr/sbin/lsof -t "$app/Contents/MacOS/DoodleMac" >/dev/null; then
    echo "Quit Doodle before rebuilding the interactive app." >&2
    exit 1
fi
xcodebuild -project Doodle.xcodeproj -scheme DoodleMac -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$derived" \
    -disableAutomaticPackageResolution DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
    CODE_SIGN_IDENTITY="Apple Development" build
codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
