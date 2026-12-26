#!/bin/bash
# Build on macOS with Apple Command Line Tools or Xcode.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-native}" in
    native) targets=("$(uname -m)") ;;
    universal) targets=(arm64 x86_64) ;;
    *) echo "用法  bash build.sh [native|universal]" >&2; exit 2 ;;
esac
plutil -lint Info.plist Luma.entitlements Resources/PrivacyInfo.xcprivacy
mkdir -p .build dist
tmp="$(mktemp -d .build/build.XXXXXXXX)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/流光音乐.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
parts=()
for cpu in "${targets[@]}"; do
    echo "编译 $cpu"
    swiftc -swift-version 5 -target "$cpu-apple-macosx13.0" -O \
        -file-prefix-map "$PWD"=. Sources/*.swift -o "$tmp/Luma-$cpu"
    parts+=("$tmp/Luma-$cpu")
done
bin="$app/Contents/MacOS/Luma"
if [[ ${#parts[@]} == 1 ]]; then
    cp "${parts[0]}" "$bin"
else
    lipo -create "${parts[@]}" -output "$bin"
fi
for cpu in "${targets[@]}"; do
    lipo "$bin" -verify_arch "$cpu"
done
export COPYFILE_DISABLE=1
cp Info.plist "$app/Contents/"
cp Resources/{Dusk.png,Vinyl.png,AppIcon.icns,使用说明.txt,隐私政策.html,PrivacyInfo.xcprivacy} "$app/Contents/Resources/"
codesign --force -s - --options runtime --entitlements Luma.entitlements "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
if [[ -e dist/流光音乐.app ]]; then
    mv dist/流光音乐.app "$tmp/previous.app"
fi
mv "$app" dist/
echo "已生成 dist/流光音乐.app（临时签名，未经 Apple 公证）"
