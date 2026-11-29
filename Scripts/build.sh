#!/usr/bin/env bash
# Compila NotchBar con SwiftPM, ensambla el .app a mano (sin Xcode) y lo instala.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="${NOTCHBAR_INSTALL_DIR:-$HOME/Applications}"
IDENTITY="${NOTCHBAR_SIGN_IDENTITY:-}"
CONFIG="${NOTCHBAR_CONFIG:-release}"

# Sin identidad explícita, se firma con «NotchBar Signing» si el Mac la tiene (make-signing-cert.sh):
# es la que mantiene los permisos TCC entre versiones. Si no, ad-hoc.
if [[ -z "$IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -q '"NotchBar Signing"'; then
  IDENTITY="NotchBar Signing"
fi

cd "$ROOT"

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/NotchBar"

APP="$INSTALL_DIR/NotchBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NotchBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] || ./Scripts/make-icon.sh
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -n "$IDENTITY" ]]; then
  # `--options runtime` solo con Developer ID: el runtime endurecido sin notariado es fuente de
  # roturas silenciosas, y para el certificado propio no aporta nada aquí.
  if [[ "$IDENTITY" == Developer\ ID* ]]; then
    codesign --force --deep --sign "$IDENTITY" --options runtime "$APP"
  else
    codesign --force --deep --sign "$IDENTITY" "$APP"
  fi
else
  codesign --force --deep --sign - "$APP"
fi

echo "Instalado en $APP"
echo "Firma: $(codesign -dv "$APP" 2>&1 | awk -F'= ' '/Signature|Authority/{print $2}' | head -1)"
