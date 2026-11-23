#!/usr/bin/env bash
# Segunda pasada: captura la isla de batería baja de Notchy (píxel + AX + duración) mientras está
# en pantalla. Restaura el umbral al salir, pase lo que pase.
set -uo pipefail
H=/tmp/nb-hover
BID=dev.notchy.app
OUT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/../rea-work/notchbar/evidence"
ORIG=$(defaults read "$BID" settings.lowBatteryThreshold 2>/dev/null || echo "")
[[ -z "$ORIG" ]] && { echo "sin umbral original, no se toca nada"; exit 1; }

restore() {
  defaults write "$BID" settings.lowBatteryThreshold -int "$ORIG"
  osascript -e 'tell application "Notchy" to quit' 2>/dev/null
  for _ in $(seq 12); do pgrep -f "/Applications/Notchy.app/Contents/MacOS/Notchy" >/dev/null || break; sleep 0.4; done
  echo "restaurado a $(defaults read "$BID" settings.lowBatteryThreshold), Notchy parada"
}
trap restore EXIT

pkill -x NotchBar; sleep 0.6
"$H" warp 300 900; sleep 0.4
osascript -e 'tell application "Notchy" to quit' 2>/dev/null; sleep 1.5
defaults write "$BID" settings.lowBatteryThreshold -int 72
open /Applications/Notchy.app

SEEN=0; T0=0; T1=0
for i in $(seq 1 45); do
  L=$("$H" dump | head -1)
  HH=$(sed -n 's/.* h=\([0-9.]*\).*/\1/p' <<<"$L"); WW=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$L")
  NOW=$(date +%s)
  if (( ${HH%.*} > 120 )); then
    SEEN=$((SEEN+1))
    [[ $T0 -eq 0 ]] && { T0=$NOW; echo "inicio $NOW  $L";
      screencapture -x -R670,0,580,200 "$OUT/notchy-lowbatt-island.png" 2>/dev/null
      "$H" dump > /tmp/notchy-lowbatt-dump-live.txt
      osascript -e 'tell application "System Events" to tell process "Notchy"
        set o to {}
        repeat with g in UI elements of window 1
          set end of o to {role of g, position of g, size of g}
          repeat with c in UI elements of g
            set end of o to {role of c, position of c, size of c, description of c, title of c, value of c}
          end repeat
        end repeat
        get o
      end tell' > /tmp/notchy-lowbatt-ax.txt 2>&1
      # El recorte de la isla entera, por si el primero no cuadra
      screencapture -x -R670,0,580,200 /tmp/notchy-lowbatt-island-2.png 2>/dev/null
    }
    T1=$NOW
  fi
  [[ $SEEN -gt 0 && ${HH%.*} -lt 110 ]] && break
  sleep 0.25
done
echo "isla vista en $SEEN lecturas, de $T0 a $T1 (duración ~$((T1-T0)) s)"
grep -oE 'w=[0-9.]+ h=[0-9.]+' /tmp/notchy-lowbatt-dump-live.txt | head -3
sed -n '1,30p' /tmp/notchy-lowbatt-ax.txt
