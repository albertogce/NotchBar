#!/usr/bin/env bash
# Paridad de silueta: captura la misma franja con Notchy y con NotchBar y las diferencia.
#   parity.sh [ancho alto]     (por defecto 520x110 pt desde x=700, y=0)
# Deja el estado final como lo encontró: si Notchy estaba en marcha al empezar, la devuelve.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

EV=../rea-work/notchbar/evidence
BIN=../rea-work/notchbar/bin
W=${1:-520}
H=${2:-110}
REGION="700,0,$W,$H"
ROWS=$((H * 2 - 10))

mkdir -p "$EV" "$BIN"
swiftc -O Scripts/measure.swift -o "$BIN/measure" 2>&1 | grep -v '^$' | head -5
[[ -x $BIN/hover ]] || swiftc Scripts/hover.swift -o "$BIN/hover" 2>&1 | head -5

notchy_was_running() { pgrep -f "/Applications/Notchy.app/Contents/MacOS/Notchy" >/dev/null; }

shoot() { # shoot <destino> <nombre-esperado>
  pkill -x NotchBar 2>/dev/null
  if notchy_was_running; then Scripts/notchy.sh off >/dev/null; fi
  if [[ $2 == Notchy ]]; then Scripts/notchy.sh on >/dev/null; else open -a "$HOME/Applications/NotchBar.app"; fi
  sleep 3
  "$BIN/hover" warp 300 900          # el puntero lejos del notch: estado colapsado
  sleep 1.5
  "$BIN/hover" dump | grep "$2" || echo "AVISO: no hay ventana layer 25 de $2"
  screencapture -x -R"$REGION" "$1"
}

shoot "$EV/parity-notchy.png" Notchy
shoot "$EV/parity-notchbar.png" NotchBar

echo "== región $REGION  (umbral 0,08, filas 0..$ROWS) =="
"$BIN/measure" diff "$EV/parity-notchbar.png" "$EV/parity-notchy.png" 0.08 0 "$ROWS" | head -4
"$BIN/measure" diff "$EV/parity-notchbar.png" "$EV/parity-notchy.png" 0.30 0 "$ROWS" | head -2
"$BIN/measure" diff "$EV/parity-notchbar.png" "$EV/parity-notchy.png" 0.08 0 "$ROWS" | tail -n +2 | awk 'NR>2'
