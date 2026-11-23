#!/usr/bin/env bash
# Compone Resources/AppIcon.icns a partir de la pieza maestra de 1024 en Resources/icon/.
# Sin Xcode: recorte a la rejilla de macOS con Scripts/icon-mask.swift, escalados con `sips` y
# empaquetado con `iconutil`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MASTER="${NOTCHBAR_ICON_MASTER:-Resources/icon/NotchBar-icon-master.png}"
OUT="${NOTCHBAR_ICON_OUT:-Resources/AppIcon.icns}"
MASKED="Resources/icon/NotchBar-icon-masked.png"
[[ -s "$MASTER" ]] || { echo "no existe la pieza maestra: $MASTER" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

echo "Recortando a la rejilla de macOS…"
swiftc -O Scripts/icon-mask.swift -o "$WORK/icon-mask" 2>/dev/null
"$WORK/icon-mask" "$MASTER" "$MASKED" 1024 824 185

for px in 16 32 64 128 256 512 1024; do
  sips -s format png -Z "$px" "$MASKED" --out "$WORK/$px.png" >/dev/null
done
cp "$WORK/16.png"   "$ICONSET/icon_16x16.png"
cp "$WORK/32.png"   "$ICONSET/icon_16x16@2x.png"
cp "$WORK/32.png"   "$ICONSET/icon_32x32.png"
cp "$WORK/64.png"   "$ICONSET/icon_32x32@2x.png"
cp "$WORK/128.png"  "$ICONSET/icon_128x128.png"
cp "$WORK/256.png"  "$ICONSET/icon_128x128@2x.png"
cp "$WORK/256.png"  "$ICONSET/icon_256x256.png"
cp "$WORK/512.png"  "$ICONSET/icon_256x256@2x.png"
cp "$WORK/512.png"  "$ICONSET/icon_512x512.png"
cp "$WORK/1024.png" "$ICONSET/icon_512x512@2x.png"

iconutil -c icns "$ICONSET" -o "$OUT"
echo "Icono: $OUT ($(du -h "$OUT" | cut -f1), $(ls "$ICONSET" | wc -l | tr -d ' ') tamaños)"
