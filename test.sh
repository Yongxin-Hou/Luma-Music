#!/bin/bash
# Run in a logged-in macOS session. On Apple silicon, the optional x86_64
# test requires an installed copy of Rosetta.
set -euo pipefail
cd "$(dirname "$0")"

machine="${1:-$(uname -m)}"
case "$machine" in
    arm64|x86_64) ;;
    *) echo "Usage: bash test.sh [arm64|x86_64]" >&2; exit 2 ;;
esac

mkdir -p .build
work="$(mktemp -d .build/luma-tests.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
app="$work/LumaTests.app"
mkdir -p "$app/Contents/MacOS"
info="$app/Contents/Info.plist"
plutil -create xml1 "$info"
plutil -insert CFBundleExecutable -string LumaTests "$info"
plutil -insert CFBundleIdentifier -string local.lumamusic.tests "$info"
plutil -insert CFBundleName -string LumaTests "$info"
plutil -insert CFBundleVersion -string 1 "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert LSUIElement -bool true "$info"

swiftc -Onone -swift-version 5 -target "$machine-apple-macosx13.0" \
    Sources/{AudioSource,Lyrics,Library,LibraryAccess,DesktopLyrics,Player}.swift \
    Tests/*.swift -o "$app/Contents/MacOS/LumaTests"
codesign --force -s - --options runtime --entitlements Luma.entitlements "$app"
codesign --verify --strict "$app"
echo "Testing $machine"
arch "-$machine" "$app/Contents/MacOS/LumaTests"
