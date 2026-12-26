#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/AppIcon.iconset Resources
swiftc -O Tools/Artwork.swift -o .build/artwork
.build/artwork
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" .build/Icon.png --out ".build/AppIcon.iconset/icon_${n}x${n}.png" >/dev/null
  sips -z "$((n*2))" "$((n*2))" .build/Icon.png --out ".build/AppIcon.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil --convert icns .build/AppIcon.iconset -o Resources/AppIcon.icns
