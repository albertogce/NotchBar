#!/usr/bin/env bash
# Muestreo del notch de Notchy mientras llega un aviso: geometría + fotogramas.
#   island-timing.sh <owner> <prefijo-salida> [duracion-s]
set -uo pipefail
OWNER="${1:-Notchy}"
OUT="${2:-/tmp/island}"
SEC="${3:-8}"
PROBE=/tmp/probe-banner
[[ -x "$PROBE" ]] || { echo "Falta /tmp/probe-banner"; exit 1; }
T0=$(python3 -c 'import time;print(time.time())')
i=0
while (( $(echo "$i * 0.3 < $SEC" | bc -l) )); do
  LINE=$("$PROBE" dump | grep -F "$OWNER" | head -1)
  STAMP=$(python3 -c "import time;print(f'{time.time()-$T0:.2f}')")
  echo "t=${STAMP}s  ${LINE:-sin ventana $OWNER}"
  if (( i % 2 == 0 )); then
    screencapture -x -R700,0,520,120 "${OUT}-$(printf '%02d' "$i").png" 2>/dev/null
  fi
  i=$((i + 1))
  sleep 0.3
done
