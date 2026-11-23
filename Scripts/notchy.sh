#!/usr/bin/env bash
# Libera o restituye el notch apagando/encendiendo Notchy. No desinstala nada.
#   notchy.sh off   -> sale del proceso y desactiva su item de arranque
#   notchy.sh on    -> vuelve a arrancarla
set -uo pipefail

APP="/Applications/Notchy.app"
BUNDLE_ID="dev.notchy.app"

running() { pgrep -f "$APP/Contents/MacOS/Notchy" >/dev/null; }

case "${1:-}" in
  off)
    if running; then
      osascript -e 'tell application "Notchy" to quit' 2>/dev/null
      for _ in 1 2 3 4 5 6 7 8 9 10; do running || break; sleep 0.4; done
      if running; then
        PID=$(pgrep -f "$APP/Contents/MacOS/Notchy" | head -1)
        echo "El cierre ordenado no ha surtido efecto (PID $PID). ¿Forzar SIGTERM? [y/N] "
        read -r ans
        [[ "$ans" == y* ]] && kill "$PID"
      fi
    fi
    # Desactiva el item de arranque conservando el registro original por si acaso.
    osascript -e 'tell application "System Events" to set disabled of (first login item whose name is "Notchy") to true' 2>/dev/null \
      && echo "Item de arranque de Notchy: desactivado" \
      || echo "Item de arranque: no encontrado o ya desactivado"
    running && echo "SIGUE EN EJECUCIÓN" || echo "Notchy apagada (bundle y prefs intactos)"
    ;;
  on)
    osascript -e 'tell application "System Events" to set disabled of (first login item whose name is "Notchy") to false' 2>/dev/null
    open "$APP"
    sleep 2
    running && echo "Notchy en marcha de nuevo" || echo "No se ha podido relanzar Notchy"
    ;;
  status)
    running && echo "Notchy en ejecución" || echo "Notchy parada"
    osascript -e 'tell application "System Events" to get disabled of (first login item whose name is "Notchy")' 2>/dev/null
    ;;
  *)
    echo "uso: notchy.sh off|on|status"; exit 2 ;;
esac
