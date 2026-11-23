#!/usr/bin/env bash
# Comprueba las obligaciones de SPEC.md contra la app instalada: O1…O17 (aspecto por píxel incluido).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${NOTCHBAR_APP:-$HOME/Applications/NotchBar.app}"
BUNDLE_ID="dev.notchbar.app"
TODAY=$(date +%F)
LOG="$ROOT/Verification/$TODAY-verificacion.log"
RUNLOG=/tmp/notchbar-run.log
HOVER=/tmp/nb-hover
AWAY=(300 900)
NOTCH=(960 20)
mkdir -p "$(dirname "$LOG")"

fail=0
note() { printf '%s\n' "$*" | tee -a "$LOG"; }
check() { # check <etiqueta> <esperado> <obtenido>
  if [[ "$2" == "$3" ]]; then note "OK   $1: $3"
  else note "FAIL $1: esperado $2, obtenido $3"; fail=1; fi
}

[[ -d "$APP" ]] || { echo "No existe $APP — ejecuta Scripts/build.sh"; exit 1; }
swiftc -O "$ROOT/Scripts/hover.swift" -o "$HOVER" 2>/dev/null
[[ -x "$HOVER" ]] || { note "FAIL no se ha podido compilar Scripts/hover.swift"; exit 1; }

# Filtro por dueño: en la capa 25 puede haber ventanas de otras apps y leer la primera sin más
# daba medidas ajenas a NotchBar.
nbline() { "$HOVER" dump | grep 'owner=NotchBar' | head -1; }
width() { nbline | awk '{for(i=1;i<=NF;i++) if($i ~ /^w=/){sub("w=","",$i); print int($i); exit}}'; }
wait_width() { # wait_width <ancho> <segundos> — espera a que la ventana mida eso
  local deadline=$((SECONDS + $2))
  while (( SECONDS < deadline )); do
    [[ "$(width)" == "$1" ]] && return 0
    sleep 0.3
  done
  return 1
}
park_away() { "$HOVER" warp "${AWAY[0]}" "${AWAY[1]}"; sleep 0.6; }
# Se lanza el binario directamente (no con `open`) para capturar sus NSLog en $RUNLOG.
# Con nombre de fase el log se guarda aparte (`$RUNLOG.both`, …) y $RUNLOG pasa a ser un enlace:
# así una comprobación fallada conserva el log de SU fase en vez de que lo pise la siguiente.
launch() { # launch [fase]
  local phase="${1:-}" file="$RUNLOG"
  if [[ -n "$phase" ]]; then
    file="$RUNLOG.$phase"
    "$APP/Contents/MacOS/NotchBar" >"$file" 2>&1 & disown
    ln -sf "$file" "$RUNLOG"
  else
    "$APP/Contents/MacOS/NotchBar" >"$file" 2>&1 & disown
  fi
  sleep 3
}
# `pkill` devuelve antes de que el proceso muera: si se corta el log con el anterior vivo, ese
# proceso sigue escribiendo en su desplazamiento y la fase siguiente hereda sus líneas.
stop() {
  pkill -x NotchBar
  for _ in $(seq 1 20); do pgrep -x NotchBar >/dev/null || break; sleep 0.25; done
  sleep 0.5
}
waits_for() { # waits_for <segundos> <patron>
  local deadline=$((SECONDS + $1))
  until grep -q "$2" "$RUNLOG" 2>/dev/null; do
    (( SECONDS >= deadline )) && return 1
    sleep 0.3
  done
}
# Marca de bytes en $RUNLOG: permite contar solo lo pasado después de un suceso concreto y no
# arrastrar líneas de fases anteriores.
mark() { MARK=$(($(wc -c <"$RUNLOG" 2>/dev/null || echo 0) + 1)); }
since_mark() { tail -c +"$MARK" "$RUNLOG" 2>/dev/null; }

# Entorno determinista: sin isla de batería al arrancar y sin red. La suite corre sobre el dominio
# real de la app instalada, así que las claves que el usuario usa a diario se guardan y se
# restauran al terminar: en la cuarta ronda el banco borró la ciudad del clima del usuario.
CITY_SAVE=$(defaults read "$BUNDLE_ID" settings.weather.city 2>/dev/null || true)
THRESH_SAVE=$(defaults read "$BUNDLE_ID" settings.lowBatteryThreshold 2>/dev/null || true)
PROFILE_SAVE=$(defaults read "$BUNDLE_ID" settings.motionProfile 2>/dev/null || true)
defaults write "$BUNDLE_ID" settings.lowBatteryThreshold -int 5
defaults delete "$BUNDLE_ID" settings.weather.city 2>/dev/null
defaults write "$BUNDLE_ID" settings.motionProfile -string calm
stop
launch
PID=$(pgrep -f "$APP/Contents/MacOS/NotchBar" | head -1)
[[ -z "$PID" ]] && { echo "NotchBar no está en ejecución"; exit 1; }

note "== O1/O2: ventana del notch =="
park_away
# Bajo captura REA (fotogramas a 8 Hz) la animación de entrada puede seguir viva a los 3 s del
# lanzamiento: se midió 291×99, un fotograma intermedio. La obligación es la geometría en reposo,
# así que se espera a que la píldora mida 288 antes de leerla.
wait_width 288 6
LINE=$(nbline)
note "$LINE"
layer=$(sed -n 's/.*layer=\([0-9-]*\).*/\1/p' <<<"$LINE")
check "capa de ventana (O1)" "25" "$layer"
x=$(sed -n 's/.* x=\([0-9.]*\) y=.*/\1/p' <<<"$LINE")
w=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$LINE")
h=$(sed -n 's/.* h=\([0-9.]*\).*/\1/p' <<<"$LINE")
check "altura de ventana 98 (O2)" "98" "${h%.*}"
check "ancho en reposo 288 (O2)" "288" "$(cut -d. -f1 <<<"$w")"
check "centrado al eje X (O1)" "960.0" "$(python3 -c "print(round($x + $w/2, 1))")"

note "== O7: apertura por puntero y permanencia =="
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"
# El panel abre en ≈0,6 s; se espera hasta 3 s porque con la pantalla a medio dormir el primer
# repaso del puntero puede llegar tarde (visto una vez, y solo una).
wait_width 912 3
check "ancho con puntero sobre el notch (O2/O7)" "912" "$(width)"
park_away
sleep 0.4
check "se cierra al salir el puntero (O7)" "288" "$(width)"

"$HOVER" click "${NOTCH[0]}" "${NOTCH[1]}"
wait_width 912 3
park_away
sleep 0.8
check "el clic fija el panel abierto (O7)" "912" "$(width)"
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"
"$HOVER" click "${NOTCH[0]}" "${NOTCH[1]}"
park_away
wait_width 288 3
sleep 0.4
check "segundo clic lo libera y cierra (O7)" "288" "$(width)"
# Si el panel se queda fijado, todo lo que viene después (islas, cola) se falsea: se suelta aquí.
if [[ "$(width)" != "288" ]]; then
  "$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; "$HOVER" click "${NOTCH[0]}" "${NOTCH[1]}"
  park_away; wait_width 288 3
fi

note "== O3: perfil de Accessibilidad =="
# System Events pierde a veces el proceso recién relanzado (-609 «la conexión no es válida»): se
# reintenta antes de imputarle el fallo a la app.
for _ in 1 2 3; do
AX=$(osascript -e 'tell application "System Events" to tell (first process whose name is "NotchBar")
  set w to window 1
  get {role of w, subrole of w, count of UI elements of w, role of UI element 1 of w}
end tell' 2>&1)
  [[ "$AX" == *AXWindow* ]] && break
  sleep 0.6
done
note "AX: $AX"
case "$AX" in
  *AXWindow,*) note "OK   rol de ventana (O3)" ;;
  *) note "FAIL rol de ventana (O3): $AX"; fail=1 ;;
esac
check "un solo grupo hijo, sin controles (O3)" "1" "$(sed -n 's/.*, \([0-9]*\), .*/\1/p' <<<"$AX")"

note "== O8: movimiento congelado con motionProfile = off =="
defaults write "$BUNDLE_ID" settings.motionProfile -string off
stop; launch
park_away
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"
# El filtro de puntero "viajando" tarda su ventana de 0,12 s en olvidar el salto del warp y el hover
# suma 0,10 s: con 0,2 s la lectura caía dentro de la carrera y salía 288 (medido en H12).
sleep 0.45
check "salto inmediato al ancho objetivo (O8)" "912" "$(width)"
defaults write "$BUNDLE_ID" settings.motionProfile -string calm

note "== O6: islas por evento =="
stop; launch
park_away
if waits_for 4 "media: MediaRemote registrado"; then
  note "OK   módulo de medios conectado (O6)"
else
  note "FAIL módulo de medios sin conectar (O6)"; fail=1
fi

PCT=$(pmset -g batt 2>/dev/null | grep -oE '[0-9]+%' | head -1 | tr -d '%')
ON_AC=$(pmset -g batt 2>/dev/null | head -1 | grep -c 'AC Power')
if [[ -n "$PCT" && "$ON_AC" != 0 ]]; then
  # Con la corriente conectada el aviso de nivel bajo no debe aparecer nunca: se comprueba que
  # NO se emite con el umbral por encima del nivel actual (comportamiento observado en Notchy).
  defaults write "$BUNDLE_ID" settings.lowBatteryThreshold -int $((PCT + 5))
  stop; launch; park_away
  if waits_for 3 "contenido: «Nivel bajo"; then
    note "FAIL isla de nivel bajo con corriente conectada (O6)"; fail=1
  else
    note "OK   sin isla de nivel bajo mientras hay corriente, umbral $((PCT + 5)) > $PCT % (O6)"
  fi
  defaults write "$BUNDLE_ID" settings.lowBatteryThreshold -int 5
elif [[ -n "$PCT" ]]; then
  defaults write "$BUNDLE_ID" settings.lowBatteryThreshold -int $((PCT + 5))
  stop; launch; park_away
  if waits_for 4 "contenido: «Nivel bajo"; then
    note "OK   isla de batería presentada al superar el umbral (O6)"
    # El cromo de la isla, no el panel: medido en la app observada, el aviso de batería baja es una
    # isla de 550×168 pt (dos filas de texto), no el panel abierto. Ver Scripts/probe-lowbattery-notchy.sh.
    ILINE=$(nbline)
    IW=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$ILINE")
    IH=$(sed -n 's/.* h=\([0-9.]*\).*/\1/p' <<<"$ILINE")
    check "alto de la isla de batería (O6)" "168" "${IH%.*}"
    if (( ${IW%.*} >= 344 && ${IW%.*} <= 640 )); then
      note "OK   ancho de la isla de batería en el rango medido: $IW (O6)"
    else
      note "FAIL ancho de isla fuera de rango 344…640: $IW (O6)"; fail=1
    fi
    if waits_for 12 "estado collapsed"; then
      sleep 0.9
      check "la isla caduca y devuelve el reposo (O6)" "288" "$(width)"
    else
      note "FAIL la isla no ha caducado (O6)"; fail=1
    fi
  else
    note "FAIL sin isla de batería con umbral $((PCT + 5)) sobre $PCT % (O6)"; fail=1
  fi
  defaults write "$BUNDLE_ID" settings.lowBatteryThreshold -int 5
else
  note "SKIP O6 batería: este Mac no tiene batería interna"
fi

osascript -e 'tell application "System Events" to tell process "NotchBar"
  click menu bar item "▁" of menu bar 1
  delay 0.4
  click menu item "Temporizador 25 s" of menu 1 of menu bar item "▁" of menu bar 1
end tell' >/dev/null 2>&1
if waits_for 4 "contenido: «Temporizador 0:2"; then
  note "OK   contador de temporizador en la píldora (O6)"
else
  note "FAIL el temporizador no ha dibujado su cuenta (O6)"; fail=1
fi
if waits_for 30 "contenido: «Temporizador terminado»"; then
  note "OK   aviso de temporizador terminado (O6)"
else
  note "FAIL sin aviso al terminar el temporizador (O6)"; fail=1
fi

note "== O4: caché de geometría por pantalla =="
defaults read "$BUNDLE_ID" cache.screen.physicalNotch 2>&1 | tee -a "$LOG"
defaults read "$BUNDLE_ID" cache.screen.menuBarInset 2>&1 | tee -a "$LOG"

note "== O2 (aspecto): la píldora en reposo no sobresale del recorte =="
MEASURE=/tmp/nb-measure
swiftc -O "$ROOT/Scripts/measure.swift" -o "$MEASURE" 2>/dev/null
stop; launch; park_away
CAP=/tmp/nb-rest.png
screencapture -x -R700,0,520,110 "$CAP" 2>/dev/null
if [[ ! -s "$CAP" ]]; then
  note "SKIP O2 aspecto: screencapture no ha devuelto imagen (falta permiso de grabación?)"
else
  # Perfil de la banda oscura por fila (px @2x), comparado con el medido en Notchy con
  # Scripts/parity.sh: 430 px en la fila 0 por el hombro de 45°, 416 px = 208 pt de ancho recto a
  # media altura, y nada por debajo de la fila 75 (37,5 pt = fondo del recorte).
  PROF=$("$MEASURE" "$CAP" 0.08)
  row_w() { sed -n "s/^y= *$1 .* w=\([0-9]*\) .*/\1/p" <<<"$PROF"; }
  check "ancho en la fila superior, con hombro (O2)" "430" "$(row_w 0)"
  check "ancho recto = 208 pt a media altura (O2)" "416" "$(row_w 20)"
  check "ancho recto junto al fondo del recorte (O2)" "416" "$(row_w 40)"
  # Última fila de la banda negra CONTIGUA desde arriba, medida en la columna del eje (x=520 px de
  # una captura de 1040). La contigüidad es lo que descarta la línea inferior de la barra de menús
  # (filas 75 y 79) y cualquier ventana oscura que haya debajo del notch.
  LASTROW=$("$MEASURE" bottom "$CAP" 0.08 520 | sed -n 's/.*contigua=\([0-9-]*\) .*/\1/p')
  if [[ -n "$LASTROW" ]] && (( LASTROW >= 68 && LASTROW <= 75 )); then
    note "OK   la píldora termina en la fila $LASTROW (<=75 = 37,5 pt del recorte) (O2)"
  else
    note "FAIL la píldora cuelga bajo el recorte: última fila oscura ${LASTROW:-ninguna} (O2)"; fail=1
  fi
fi

note "== O5: ventana de ajustes y claves isomorfas =="
osascript -e 'tell application "System Events" to tell process "NotchBar"
  click menu bar item "▁" of menu bar 1
  delay 0.4
  click menu item "Ajustes de NotchBar…" of menu 1 of menu bar item "▁" of menu bar 1
end tell' >/dev/null 2>&1
if waits_for 4 "ajustes: ventana creada"; then
  note "OK   la ventana de ajustes se ha creado (O5)"
else
  note "FAIL no se ha abierto la ventana de ajustes (O5)"; fail=1
fi
sleep 1
WIN=$(osascript -e 'tell application "System Events"
  tell application process "NotchBar" to get name of windows
end tell' 2>&1)
note "ventanas: $WIN"
case "$WIN" in *"Ajustes de NotchBar"*) note "OK   título de ventana (O5)" ;;
  *) note "FAIL título de ventana (O5): $WIN"; fail=1 ;;
esac

# Ruta AX medida con System Events: la ventana tiene un AXGroup de hosting cuyo hijo es el
# AXSplitGroup; el listado de secciones está en outline 1 de su primer grupo.
SIDEBAR='outline 1 of scroll area 1 of group 1 of splitter group 1 of group 1 of window "Ajustes de NotchBar"'
DETAIL='UI element 3 of splitter group 1 of group 1 of window "Ajustes de NotchBar"'
row_center() { # row_center <índice> -> "x y" del centro de la fila, en enteros
  # System Events devuelve los reales con coma («710,0») bajo idioma español; se redondea y se
  # separa con coma para poder convertirla en espacio: «hover click» exige dos números limpios.
  osascript -e "tell application \"System Events\"
    tell application process \"NotchBar\"
      set r to row $1 of $SIDEBAR
      set p to position of r
      set s to size of r
      return ((round (((item 1 of p) + (item 1 of s) / 2))) as integer as text) & \",\" & ((round (((item 2 of p) + (item 2 of s) / 2))) as integer as text)
    end tell
  end tell" 2>&1 | tr , ' '
}
click_row() { # click_row <índice> <esperado en settings.lastPane>
  local rc
  rc=$(row_center "$1")
  if [[ "$rc" == *"error"* || -z "$rc" ]]; then
    note "FAIL fila $1 de la barra lateral (O5): $rc"; fail=1; return
  fi
  "$HOVER" click $rc; sleep 0.8
  check "settings.lastPane con la fila $1 (O5)" "$2" \
    "$(defaults read "$BUNDLE_ID" settings.lastPane 2>/dev/null || echo -)"
}
click_row 2 modules     # Módulos (cuarta ronda: se cuela tras General y desplaza las demás)
click_row 3 motion      # Movimiento
click_row 4 battery     # Batería

THRESH=$(defaults read "$BUNDLE_ID" settings.lowBatteryThreshold 2>/dev/null || echo -)
SL=$(osascript -e "tell application \"System Events\"
  tell application process \"NotchBar\"
    set d to $DETAIL
    return (count of sliders of d) & \" \" & (value of slider 1 of d)
  end tell
end tell" 2>&1 | tr , .)
note "panel Batería: sliders=$SL"
osascript -e "tell application \"System Events\"
  tell application process \"NotchBar\" to perform action \"AXIncrement\" of slider 1 of $DETAIL
end tell" >/dev/null 2>&1
sleep 0.6
NEW=$(defaults read "$BUNDLE_ID" settings.lowBatteryThreshold 2>/dev/null || echo -)
if [[ -n "$THRESH" && -n "$NEW" && "$THRESH" != "$NEW" ]]; then
  note "OK   el slider escribe settings.lowBatteryThreshold ($THRESH -> $NEW) (O5)"
  osascript -e "tell application \"System Events\"
    tell application process \"NotchBar\" to perform action \"AXDecrement\" of slider 1 of $DETAIL
  end tell" >/dev/null 2>&1
else
  note "FAIL el slider no ha modificado settings.lowBatteryThreshold ($THRESH -> $NEW) (O5)"; fail=1
fi
BEFORE_CB=$(defaults read "$BUNDLE_ID" settings.chargingNotificationEnabled 2>/dev/null || echo -)
osascript -e "tell application \"System Events\"
  tell application process \"NotchBar\" to click checkbox 1 of $DETAIL
end tell" >/dev/null 2>&1
sleep 0.6
AFTER_CB=$(defaults read "$BUNDLE_ID" settings.chargingNotificationEnabled 2>/dev/null || echo -)
if [[ "$BEFORE_CB" != "$AFTER_CB" ]]; then
  note "OK   la casilla escribe settings.chargingNotificationEnabled ($BEFORE_CB -> $AFTER_CB) (O5)"
  osascript -e "tell application \"System Events\"
    tell application process \"NotchBar\" to click checkbox 1 of $DETAIL
  end tell" >/dev/null 2>&1
else
  note "FAIL la casilla no ha cambiado settings.chargingNotificationEnabled ($AFTER_CB) (O5)"; fail=1
fi
check "clave de marco guardada NotchySettingsWindow (O5)" "1" \
  "$(defaults read "$BUNDLE_ID" 2>/dev/null | grep -c 'NSWindow Frame NotchySettingsWindow')"
osascript -e 'tell application "System Events"
  tell application process "NotchBar" to close window "Ajustes de NotchBar"
end tell' >/dev/null 2>&1

note "== O11: atajo global registrado y disparado =="
defaults write "$BUNDLE_ID" settings.hotkey.togglePanel -string "⌃⌥P"
stop; launch; park_away
if grep -q "atajos activos: 1" "$RUNLOG"; then
  note "OK   un atajo global registrado (O11)"
else
  note "FAIL el atajo no se ha registrado: $(grep -o 'atajos activos: [0-9]*' "$RUNLOG" | tail -1) (O11)"; fail=1
fi
osascript -e 'tell application "System Events" to key code 35 using {control down, option down}' >/dev/null 2>&1
sleep 1.2
check "el atajo abre el panel (O11)" "912" "$(width)"
osascript -e 'tell application "System Events" to key code 35 using {control down, option down}' >/dev/null 2>&1
sleep 1.2
check "el mismo atajo lo cierra (O11)" "288" "$(width)"
defaults delete "$BUNDLE_ID" settings.hotkey.togglePanel 2>/dev/null
stop; launch; park_away
check "sin la clave, cero atajos (O9)" "atajos activos: 0" \
  "$(grep -o 'atajos activos: [0-9]*' "$RUNLOG" | tail -1)"

note "== O9: panel expandido (barra de pestañas y cuerpo) =="
# Ventana medida en la app observada: 912×308 pt con 832×247 pt de negro dibujado
# (evidence/notchy-expanded.png y §9.quinto de SPEC.md).
defaults delete "$BUNDLE_ID" settings.lastTab 2>/dev/null
stop; launch; park_away
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; sleep 1.2
LINE=$(nbline)
note "$LINE"
EX=$(sed -n 's/.* x=\([0-9.]*\) y=.*/\1/p' <<<"$LINE")
EW=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$LINE")
EH=$(sed -n 's/.* h=\([0-9.]*\).*/\1/p' <<<"$LINE")
check "x de la ventana expandida (O9)" "504" "${EX%.*}"
check "ancho de ventana expandida = panelWidth + 2·46 (O9)" "912" "${EW%.*}"
check "alto de ventana expandida = panelHeight + 58 (O9)" "308" "${EH%.*}"
PANEL=/tmp/nb-panel.png
screencapture -x -R504,0,912,308 "$PANEL" 2>/dev/null
if [[ -s "$PANEL" ]]; then
  PP=$("$MEASURE" "$PANEL" 0.05)
  check "cuerpo dibujado 832 pt de ancho (O9)" "1664" "$(sed -n 's/^y= *40 .* w=\([0-9]*\) .*/\1/p' <<<"$PP")"
else
  note "FAIL sin captura del panel expandido (O9)"; fail=1
fi
# El fondo se mide sobre la captura de la ventana con alfa (`screencapture -l`): la captura de
# región compone el escritorio bajo la zona transparente de la ventana y cualquier ventana ajena
# que tape el cuerpo (el 2026-10-27 un diálogo SecurityAgent en y=242 falseó O9 con el cuerpo
# correcto en 247 pt). El alfa de la ventana no depende de lo que haya detrás.
WID=$(sed -n 's/.*wid=\([0-9]*\).*/\1/p' <<<"$LINE")
WIN=/tmp/nb-panel-win.png
[[ -n "$WID" ]] && screencapture -x -o -l "$WID" "$WIN" 2>/dev/null
if [[ -n "$WID" && -s "$WIN" ]]; then
  PB=$("$MEASURE" alphabottom "$WIN" 0.9 912 | sed -n 's/.*contigua=\([0-9-]*\).*/\1/p')
  if (( PB >= 488 && PB <= 497 )); then
    note "OK   el cuerpo termina en la fila $PB (247 pt medidos) (O9)"
  else
    note "FAIL fondo del cuerpo: última fila $PB, esperado 488..497 (O9)"; fail=1
  fi
else
  note "FAIL sin captura de ventana del panel expandido (O9)"; fail=1
fi
# Segunda pestaña (Temporizador): centro medido de la celda, x=659 pt, y=57,5 pt desde el borde arriba.
"$HOVER" click 659 57
sleep 1
check "settings.lastTab al pulsar la segunda pestaña (O9)" "timer" \
  "$(defaults read "$BUNDLE_ID" settings.lastTab 2>/dev/null || echo -)"
check "ancho de cuerpo persistido en notchy.panel.lastChromeWidth (O9)" "832" \
  "$(defaults read "$BUNDLE_ID" notchy.panel.lastChromeWidth 2>/dev/null | cut -d. -f1)"
park_away
sleep 1
check "el panel vuelve a reposo (O9)" "288" "$(width)"

note "== O12/O13: portapapeles con fijado y estante con archivos =="
SUPPORT="$HOME/Library/Application Support/NotchBar"
PBFILE=/tmp/nb-pbfile
swiftc -O "$ROOT/Scripts/pbfile.swift" -o "$PBFILE" 2>/dev/null
TOK="verificacion-$(date +%s)"
CLIP_BEFORE=$(defaults read "$BUNDLE_ID" settings.lifetime.clipboard 2>/dev/null || echo 0)
printf '%s' "$TOK" | pbcopy
# El vigilante del portapapeles sondea por temporizador: con la captura REA encima su repaso llegó
# a tardar >4 s (contador 28 en la comprobación y 29 justo después). El plazo no es una obligación
# —el intervalo propio del original es [UNK]—, solo margen para no imputar la carga al producto.
if waits_for 10 "portapapeles: copia «$TOK»"; then
  note "OK   la copia nueva entra en el historial (O12)"
else
  note "FAIL la copia no se ha capturado (O12)"; fail=1
fi
check "settings.lifetime.clipboard sube con la copia (O12)" "$((CLIP_BEFORE + 1))" \
  "$(defaults read "$BUNDLE_ID" settings.lifetime.clipboard 2>/dev/null || echo -)"
printf '%s' "$TOK" | pbcopy; sleep 1.2
check "repetirla no duplica ni cuenta otra vez (O12)" "$((CLIP_BEFORE + 1))" \
  "$(defaults read "$BUNDLE_ID" settings.lifetime.clipboard 2>/dev/null || echo -)"

# Centro de las celdas de la barra, con Inicio seleccionado (primera celda 80 pt por el rótulo):
# x = 504 + 56 + 80 + 34·(n-1) + 17 → Música 657, Estante 725, Portapapeles 759.
open_tab() { "$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; sleep 1.2; "$HOVER" click 575 57; sleep 0.7
             "$HOVER" click "$1" 57; sleep 0.9; }
open_tab 759
check "settings.lastTab = clipboard (O12)" "clipboard" \
  "$(defaults read "$BUNDLE_ID" settings.lastTab 2>/dev/null || echo -)"
"$HOVER" click 604 137; sleep 0.9          # cuerpo de la fila 1 = la última copia
if waits_for 3 "portapapeles: «$TOK» devuelta al portapapeles"; then
  note "OK   tocar la fila devuelve la copia (O12)"
else
  note "FAIL la fila no ha devuelto la copia (O12)"; fail=1
fi
check "el portapapeles general tiene la copia recuperada (O12)" "$TOK" "$(pbpaste)"
"$HOVER" click 800 137; sleep 0.9          # glifo ○ de la fila 1
PINNED=$(python3 -c "
import json,os,sys
try: items = json.load(open(os.path.expanduser('$SUPPORT/clipboard.json')))
except Exception: print('-'); raise SystemExit
print(sum(1 for i in items if i['pinned'] and i['text'] == '$TOK'))" 2>/dev/null || echo -)
check "el glifo fija la copia en el disco (O12)" "1" "$PINNED"
"$HOVER" click 800 137; sleep 0.9          # y la suelta otra vez
PINNED=$(python3 -c "
import json,os
try: items = json.load(open(os.path.expanduser('$SUPPORT/clipboard.json')))
except Exception: print('-'); raise SystemExit
print(sum(1 for i in items if i['pinned'] and i['text'] == '$TOK'))" 2>/dev/null || echo -)
check "el mismo glifo la suelta (O12)" "0" "$PINNED"
park_away; sleep 0.6

SRC=/tmp/nb-estuche-$(date +%s).txt
echo "contenido de prueba" > "$SRC"
SUM_BEFORE=$(shasum -a 256 "$SRC")
SHELF_BEFORE=$(defaults read "$BUNDLE_ID" settings.lifetime.shelf 2>/dev/null || echo 0)
"$PBFILE" write "$SRC" >/dev/null
if waits_for 10 "estante: 1 archivo"; then
  note "OK   un archivo copiado se aparca en el estante (O13)"
else
  note "FAIL el archivo copiado no se ha aparcado (O13)"; fail=1
fi
check "settings.lifetime.shelf sube con el archivo (O13)" "$((SHELF_BEFORE + 1))" \
  "$(defaults read "$BUNDLE_ID" settings.lifetime.shelf 2>/dev/null || echo -)"
check "la copia vive en Application Support (O13)" "1" \
  "$(ls "$SUPPORT/Shelf" 2>/dev/null | grep -c "$(basename "$SRC")")"
open_tab 725
check "settings.lastTab = shelf (O13)" "shelf" \
  "$(defaults read "$BUNDLE_ID" settings.lastTab 2>/dev/null || echo -)"
"$HOVER" click 800 137; sleep 0.9          # ✕ de la primera fila
check "la ✕ quita la entrada del estante (O13)" "0" \
  "$(ls "$SUPPORT/Shelf" 2>/dev/null | grep -c "$(basename "$SRC")")"
check "quitar nunca toca el original (O13)" "$SUM_BEFORE" "$(shasum -a 256 "$SRC")"
screencapture -x -c -R120,120,140,90; sleep 1.4
check "una imagen copiada también se aparca (O13)" "1" \
  "$(grep -c 'imagen copiada' "$RUNLOG")"
stop; launch
if grep -q "estante: [1-9][0-9]* entrada(s) recuperadas" "$RUNLOG"; then
  note "OK   el estante sobrevive al relanzamiento (O13)"
else
  note "FAIL el estante no se ha recuperado al relanzar (O13)"; fail=1
fi
rm -f "$SRC"

note "== O14…O17: espejo de avisos de macOS (isla, banner y registro) =="
SUPPORT="$HOME/Library/Application Support/NotchBar"
NC_PID=$(pgrep -f "NotificationCenter.app/Contents/MacOS/NotificationCenter" | head -1)
PROBE=/tmp/nb-probe
swiftc -O "$ROOT/Scripts/probe-banner.swift" -o "$PROBE" 2>/dev/null
# Lista completa de banners con sus posiciones. Hace falta porque los **aparcados no se jubilan**:
# siguen en la lista AX de `Notification Center` minutos después (medido), así que puede haber
# varios grupos y el orden de la lista no garantiza que el nuestro sea el primero.
banner_list() {
  [[ -z "$NC_PID" ]] && { echo "-"; return; }
  "$PROBE" ax "$NC_PID" 2>/dev/null | grep -oE '\(1560,-?[0-9]+\)' | tr '\n' ' '
}
post_notice() { osascript -e "display notification \"$2\" with title \"$1\"" >/dev/null; }
last_state() { grep -o 'estado [a-z]*' "$RUNLOG" | tail -1 | cut -d' ' -f2; }

# --- O14: a la escucha, espejado y registro en disco -----------------------------------------------
defaults write "$BUNDLE_ID" settings.notificationBannerMode -string hide
defaults delete "$BUNDLE_ID" settings.appNotificationsEnabled 2>/dev/null
# Registro a cero: el tope propio del historial es de 30 entradas, y con el disco lleno el alta de
# una nueva no se notaría (entra una y sale la última). La prueba mide el alta, no el tope.
stop; rm -f "$SUPPORT/notifications.json"; launch hide; park_away
if grep -q "avisos: a la escucha del Centro de notificaciones (modo hide" "$RUNLOG"; then
  note "OK   el espejo arranca en modo «Solo NotchBar» (O14)"
else
  note "FAIL el espejo no se ha declarado en el arranque (O14)"; fail=1
fi
NOTIF_BEFORE=$(python3 -c "import json,os;print(len(json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))))" 2>/dev/null || echo 0)
LIFE_BEFORE=$(defaults read "$BUNDLE_ID" settings.lifetime.notifications 2>/dev/null || echo 0)
post_notice "verificacion O14" "cuerpo de la verificacion del espejo"
if waits_for 4 "aviso espejado: «Editor de Scripts» «verificacion O14»"; then
  note "OK   el banner se lee por Accessibilidad y se espeja (O14)"
else
  note "FAIL el aviso no se ha espejado (O14)"; fail=1
fi
NOTIF_AFTER=$(python3 -c "import json,os;d=json.load(open(os.path.expanduser('$SUPPORT/notifications.json')));print(len(d))" 2>/dev/null || echo -)
check "notifications.json gana una entrada (O14)" "$((NOTIF_BEFORE + 1))" "$NOTIF_AFTER"
check "settings.lifetime.notifications sube (O14)" "$((LIFE_BEFORE + 1))" \
  "$(defaults read "$BUNDLE_ID" settings.lifetime.notifications 2>/dev/null || echo -)"
if python3 -c "
import json,os,sys
d=json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))
sys.exit(0 if d and d[0]['title']=='verificacion O14'
         and d[0]['body']=='cuerpo de la verificacion del espejo' else 1)"; then
  note "OK   título y cuerpo separados del AXDescription (O14)"
else
  note "FAIL el registro no guarda título y cuerpo por separado (O14)"; fail=1
fi

# --- O15: el banner de macOS sale de pantalla (modo «Solo NotchBar») -------------------------------
sleep 1.2
BL=$(banner_list)
if [[ "$BL" == *"(1560,-99946)"* && "$BL" != *"(1560,54)"* ]]; then
  note "OK   el banner se saca de pantalla con y = -99946 y no queda ninguno visible (O15)"
else
  note "FAIL banners tras el espejo: $BL, esperado (1560,-99946) sin (1560,54) (O15)"; fail=1
fi
defaults write "$BUNDLE_ID" settings.notificationBannerMode -string both
stop; launch both; park_away
mark
post_notice "verificacion O15b" "el banner y la isla a la vez"
sleep 1.2
BL=$(banner_list)
[[ "$BL" == *"(1560,54)"* ]] \
  && note "OK   en «Los dos» el banner de macOS queda en su sitio: $BL (O15)" \
  || { note "FAIL banners en modo «Los dos»: $BL (O15)"; fail=1; }
check "en «Los dos» la isla sale igualmente (O15)" "island" "$(last_state)"
# Modo «Después del banner»: la isla espera a que el banner se jubile (≈4,8 s medidos: el banner
# vive de 0,75 a 4,25 s tras publicar — evidence/island-notification-live.txt).
defaults write "$BUNDLE_ID" settings.notificationBannerMode -string after
stop; launch after; park_away
mark
post_notice "verificacion O15c" "la isla sale despues del banner"
sleep 1.2
check "en «Después» la isla aún no ha salido (O15)" "0" "$(since_mark | grep -c 'estado island')"
if waits_for 12 "isla tras el banner de macOS: «verificacion O15c»"; then
  note "OK   la isla sale al jubilarse el banner de macOS (O15)"
else
  note "FAIL la isla no ha esperado al banner (O15)"; fail=1
fi
defaults write "$BUNDLE_ID" settings.notificationBannerMode -string hide
stop; launch island; park_away

# --- O16: cromo de la isla y cola con el panel abierto ---------------------------------------------
post_notice "verificacion O16" "isla de ancho contenido"
sleep 1.0
LINE=$(nbline)
IX=$(sed -n 's/.* x=\([0-9.]*\) y=.*/\1/p' <<<"$LINE")
IW=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$LINE")
IH=$(sed -n 's/.* h=\([0-9.]*\).*/\1/p' <<<"$LINE")
check "alto de ventana de la isla (O16)" "180" "${IH%.*}"
check "la isla queda centrada en el notch (O16)" "960" "$(( ${IX%.*} + ${IW%.*} / 2 ))"
if (( ${IW%.*} >= 344 && ${IW%.*} <= 640 )); then
  note "OK   ancho de isla dentro del rango medido 344…640: $IW (O16)"
else
  note "FAIL ancho de isla fuera de rango: $IW (O16)"; fail=1
fi
ISLAND_SHOT=/tmp/nb-island-verify.png
# bash 3.2 (el /bin/bash de macOS) rompe las comillas si un $(( )) va justo antes de texto dentro
# de la cadena: se calculan los enteros antes.
IXI=$(( ${IX%.*} - 8 )); IWU=$(( ${IW%.*} + 16 )); IMGW=$(( IWU * 2 ))
screencapture -x -R"${IXI},0,${IWU},140" "$ISLAND_SHOT" 2>/dev/null
if [[ -s "$ISLAND_SHOT" ]]; then
  # El cuerpo negro se mide por geometría, no tanteando columnas: el texto blanco interrumpe la banda
  # negra y una columna al azar da una profundidad falsa (O16 falló así con 164 px de 232).
  #   margen ventana↔cuerpo = 42,5 pt por lado (medido dos veces sobre Notchy)
  #   fila 40 (y=20 pt): tramo recto por encima del texto → da el ANCHO dibujado
  #   fila 231 (y=115,5 pt): cuerda de la esquina redondeada → da el FONDO
  WANT_BODY_W=$(( ${IW%.*} - 85 ))
  SPAN=$("$MEASURE" span "$ISLAND_SHOT" 40 0.05 $(( IMGW / 2 )) 2>/dev/null \
         | sed -n 's/.*ancho=\([0-9.]*\) pt.*/\1/p')
  GOT_BODY_W=${SPAN%.*}
  if [[ -n "$GOT_BODY_W" ]] && (( GOT_BODY_W >= WANT_BODY_W - 3 && GOT_BODY_W <= WANT_BODY_W + 3 )); then
    note "OK   cuerpo de la isla mide ${GOT_BODY_W} pt = ventana menos 2×42,5 (O16)"
  else
    note "FAIL ancho del cuerpo de la isla: ${GOT_BODY_W:-sin tramo} (querido $WANT_BODY_W ±3) (O16)"; fail=1
  fi
  IB=$("$MEASURE" widest "$ISLAND_SHOT" 231 0.05 2>/dev/null | sed -n 's/.*ancho=\([0-9]*\) px.*/\1/p')
  IC=$("$MEASURE" widest "$ISLAND_SHOT" 231 0.05 2>/dev/null | sed -n 's/.*centro=\([0-9.-]*\) px.*/\1/p')
  # En la fila 115,5 pt el cuerpo de 116 pt y radio 20 todavía da cuerda de 227 pt (454 px); con un
  # cuerpo de 104 pt (dos filas) esa fila ya está vacía.
  if [[ -n "$IB" ]] && (( IB >= 440 && IB <= 470 )) && (( ${IC%.*} >= IMGW / 2 - 4 && ${IC%.*} <= IMGW / 2 + 4 )); then
    note "OK   cuerpo de la isla hasta la fila 231 = 116 pt (cuerda $IB px centrada) (O16)"
  else
    note "FAIL fondo del cuerpo de la isla: ${IB:-0} px en el centro ${IC:-?} (O16)"; fail=1
  fi
  OVER=$("$MEASURE" widest "$ISLAND_SHOT" 243 0.05 2>/dev/null | sed -n 's/.*ancho=\([0-9]*\) px.*/\1/p')
  if [[ -z "$OVER" ]] || (( OVER < 40 )); then
    note "OK   el cuerpo no se pasa de los 116 pt (fila 243: ${OVER:-0} px oscuras) (O16)"
  else
    note "FAIL el cuerpo baja de 116 pt: $OVER px en la fila 243 (O16)"; fail=1
  fi
else
  note "FAIL sin captura de la isla (O16)"; fail=1
fi
# Con el panel abierto la isla no interrumpe: se encola y sale al plegar.
sleep 10; park_away
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; sleep 1.0
"$HOVER" click "${NOTCH[0]}" "${NOTCH[1]}"; sleep 0.8
check "panel abierto antes del aviso (O16)" "912" "$(width)"
mark
post_notice "verificacion O16b" "aviso encolado tras el panel"
sleep 1.2
check "el aviso no le roba el panel a la vista (O16)" "912" "$(width)"
check "con el panel abierto la isla no se presenta (O16)" "0" "$(since_mark | grep -c 'estado island')"
"$HOVER" click "${NOTCH[0]}" "${NOTCH[1]}"; "$HOVER" warp "${AWAY[0]}" "${AWAY[1]}"
sleep 1.0
check "al plegar sale la isla encolada (O16)" "1" "$(since_mark | grep -c 'estado island')"
park_away; sleep 9
# Pulsar la isla la abre y la cierra: no debe volver a presentarse sola.
post_notice "verificacion O16c" "pulsar la isla la cierra"
sleep 1.0
"$HOVER" click 960 60; sleep 1.2
check "pulsar la isla la pliega (O16)" "288" "$(width)"
sleep 2
check "y no vuelve a salir (O16)" "288" "$(width)"

# --- O17: la tarjeta «Avisos» del panel (abrir y descartar) ----------------------------------------
# La lista vive en Inicio desde que se quitó la pestaña «Todo»; la primera celda de la barra queda en
# x=575 con el panel de 912.
open_tab 575
check "settings.lastTab = home (O17)" "home" \
  "$(defaults read "$BUNDLE_ID" settings.lastTab 2>/dev/null || echo -)"
if grep -q "aviso espejado" "$RUNLOG"; then
  note "OK   hay avisos que listar en la tarjeta (O17)"
else
  note "FAIL registro de avisos vacío en la prueba (O17)"; fail=1
fi
NOTIF_TITLE() { # NOTIF_TITLE <índice> → título de la entrada del registro, o «-»
  python3 -c "
import json,os,sys
d=json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))
i=int(sys.argv[1])
print(d[i]['title'] if 0 <= i < len(d) else '-')
" "$1" 2>/dev/null || echo -
}
NOTIF_COUNT() {
  python3 -c "import json,os;print(len(json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))))" 2>/dev/null || echo -
}
SECOND=$(NOTIF_TITLE 1); N_BEFORE=$(NOTIF_COUNT)
"$HOVER" click 1340 137; sleep 0.9          # ✕ de la primera fila
check "la ✕ retira la primera fila del registro (O17)" "$SECOND" "$(NOTIF_TITLE 0)"
check "la ✕ quita esa entrada y ninguna más (O17)" "$((N_BEFORE - 1))" "$(NOTIF_COUNT)"
if waits_for 3 "aviso descartado:"; then
  note "OK   el descarte queda en el registro de avisos (O17)"
else
  note "FAIL no se ha registrado el descarte (O17)"; fail=1
fi
park_away
# Espejo desactivado: ni registro ni isla.
defaults write "$BUNDLE_ID" settings.appNotificationsEnabled -bool false
stop; launch off; park_away
NOTIF_OFF=$(python3 -c "import json,os;print(len(json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))))" 2>/dev/null || echo -)
post_notice "verificacion O17b" "con el espejo apagado no pasa nada"
sleep 2
check "con settings.appNotificationsEnabled=false no se espeja (O17)" "$NOTIF_OFF" \
  "$(python3 -c "import json,os;print(len(json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))))" 2>/dev/null || echo -)"
defaults delete "$BUNDLE_ID" settings.appNotificationsEnabled 2>/dev/null
stop; launch; park_away

note "== O18: flyout de estadísticas del sistema (H8) =="
COLOR=/tmp/nb-color
swiftc -O "$ROOT/Scripts/color.swift" -o "$COLOR" 2>/dev/null
# Sondeo sin ventana: el servicio tiene que dar CPU, memoria, un volumen y cuatro procesos con un
# proceso normal, sin helper privilegiado ni Accessibilidad.
PROBE_OUT=$("$APP/Contents/MacOS/NotchBar" --stats-probe 2>/dev/null)
check "el retrato trae CPU con porcentaje (O18)" "si" \
  "$(grep -Eq '^CPU: [0-9]+ % ' <<<"$PROBE_OUT" && echo si || echo no)"
check "el retrato trae memoria en GB (O18)" "si" \
  "$(grep -Eq '^Memoria: [0-9.]+ GB ' <<<"$PROBE_OUT" && echo si || echo no)"
check "el retrato trae un volumen con su subtítulo (O18)" "si" \
  "$(grep -q '(quedan ' <<<"$PROBE_OUT" && echo si || echo no)"
check "el retrato lista ocho procesos (O18)" "8" "$(sed -n '/^Más activos:/,$p' <<<"$PROBE_OUT" | grep -c '^  ')"
check "la temperatura sale sin privilegios (AppleSMC de usuario) (O18)" "si" \
  "$(grep -Eq '^Temperatura: [0-9]+ °C' <<<"$PROBE_OUT" && echo si || echo no)"
note "$(sed -n '1,3p' <<<"$PROBE_OUT" | tr '\n' ' | ')"

AGUJA=(1265 57)   # centro del botón de la aguja en el panel de 912 (cabecera montada de derecha a
LISTA=(1305 57)   # izquierda: pin, listado, aguja)
DENTRO=(1200 200) # dentro del área de la tarjeta
mark
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; wait_width 912 3
"$HOVER" warp "${AGUJA[0]}" "${AGUJA[1]}"; sleep 1.5
if since_mark | grep -Eq "flyout (stats|processes)"; then
  note "OK   el flyout se abre con el puntero quieto sobre la aguja (O18)"
else
  note "FAIL el flyout no se abre por hover (O18)"; fail=1
fi
LINE=$(since_mark | grep -o 'flyout: [0-9]* medidas, [0-9]* procesos, ranking=[a-z]*' | tail -1)
note "$LINE"
check "el flyout abre con cinco filas como mínimo (O18)" "si" \
  "$([[ $(sed -n 's/flyout: \([0-9]*\) medidas.*/\1/p' <<<"$LINE") -ge 5 ]] && echo si || echo no)"
check "ranking isomorfo con la clave leída al abrir (O18)" "cpu" \
  "$(sed -n 's/.*ranking=\([a-z]*\).*/\1/p' <<<"$LINE")"
# Dentro de la tarjeta el flyout se queda; al salir, se cierra.
mark; "$HOVER" warp "${DENTRO[0]}" "${DENTRO[1]}"; sleep 1.2
if since_mark | grep -q "cerrado"; then
  note "FAIL el flyout se cierra estando el puntero dentro (O18)"; fail=1
else
  note "OK   el flyout se mantiene con el puntero dentro de la tarjeta (O18)"
fi
FLY=/tmp/nb-flyout.png
screencapture -x -R504,0,912,308 "$FLY" 2>/dev/null
if [[ -s "$FLY" ]]; then
  # La tarjeta va de x=581..813 e y=90..232 en coordenadas de la ventana; (600,100) cae dentro y por
  # encima de la primera fila de texto.
  CARD=$("$COLOR" px "$FLY" 1200,200 | sed -n 's/.*rgb(\([0-9,]*\)).*/\1/p')
  if [[ "$CARD" == "0,0,0" ]]; then
    note "SKIP O18 aspecto: la captura sale negra (pantalla apagada o sin permiso de grabación)"
  else
    check "material de la tarjeta rgb(25,25,26) (O18)" "25,25,26" "$CARD"
  fi
else
  note "SKIP O18 aspecto: screencapture no ha devuelto imagen"
fi
park_away; sleep 1.2
if since_mark | grep -q "flyout cerrado"; then
  note "OK   el flyout se cierra al sacar el puntero (O18)"
else
  note "FAIL el flyout no se cierra al salir (O18)"; fail=1
fi
# Un clic fija la tarjeta y el siguiente la suelta: es lo que permite leer el listado entero
# (petición del usuario, H15).
mark
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; wait_width 912 3
"$HOVER" click "${LISTA[0]}" "${LISTA[1]}"; sleep 1.5
if since_mark | grep -q "flyout processes (fijado por clic)"; then
  note "OK   el clic fija el flyout de procesos (H15)"
else
  note "FAIL el clic no fija el flyout de procesos (H15)"; fail=1
fi
mark
"$HOVER" click "${LISTA[0]}" "${LISTA[1]}"; sleep 0.6
if since_mark | grep -q "flyout cerrado"; then
  note "OK   el segundo clic suelta el flyout (H15)"
else
  note "FAIL el segundo clic no suelta el flyout (H15)"; fail=1
fi
# El ranking se puede fijar desde Ajustes y se nota sin reiniciar.
defaults write "$BUNDLE_ID" settings.statsProcessRanking -string energy
mark
"$HOVER" warp "${NOTCH[0]}" "${NOTCH[1]}"; wait_width 912 3
"$HOVER" warp "${AGUJA[0]}" "${AGUJA[1]}"; sleep 1.5
check "settings.statsProcessRanking=energy se aplica en caliente (O18)" "energy" \
  "$(since_mark | sed -n 's/.*ranking=\([a-z]*\).*/\1/p' | tail -1)"
defaults delete "$BUNDLE_ID" settings.statsProcessRanking 2>/dev/null
# Sin el botón encendido no hay aguja, y por tanto no hay flyout.
park_away
defaults write "$BUNDLE_ID" settings.statsButtonEnabled -bool false
sleep 1
mark
"$HOVER" warp "${AGUJA[0]}" "${AGUJA[1]}"; sleep 1.5
if since_mark | grep -Eq "flyout (stats|processes)"; then
  note "FAIL con settings.statsButtonEnabled=false sigue saliendo la aguja (O18)"; fail=1
else
  note "OK   settings.statsButtonEnabled=false quita la aguja (O18)"
fi
defaults delete "$BUNDLE_ID" settings.statsButtonEnabled 2>/dev/null
park_away

note "== O19: socket del hook de agentes e isla de permiso (H9) =="
SUPPORT="$HOME/Library/Application Support/NotchBar"
SOCK="$SUPPORT/agent-hook.sock"
TOKEN_FILE="$SUPPORT/agent-hook.token"
park_away; sleep 1
if [[ -S "$SOCK" ]]; then note "OK   el socket del hook escucha (O19)"; else
  note "FAIL no hay socket en $SOCK (O19)"; fail=1; fi
check "el socket es solo del usuario, modo 600 (O19)" "600" "$(stat -f %Lp "$SOCK" 2>/dev/null || echo -)"
check "el token es solo del usuario, modo 600 (O19)" "600" "$(stat -f %Lp "$TOKEN_FILE" 2>/dev/null || echo -)"
mark
printf '{"provider":"claude","event":"SessionStart","token":"no-es-el-nuestro","raw":{}}\n' \
  | nc -U -w 2 "$SOCK" >/dev/null 2>&1
sleep 0.8
check "un token ajeno se rechaza (O19)" "1" "$(since_mark | grep -c 'token ausente o inválido')"
check "y no entra en el registro (O19)" "0" "$(since_mark | grep -c 'hook: claude')"
# Petición de permiso real: la isla sale y el pulsador «Denegar» responde por la misma conexión. Se manda
# con el modo cliente del propio binario (`--hook-forward`), que es lo que ejecutan los enganches; el
# token lo lee el cliente de su fichero y no se imprime en ningún lado.
REPLY=/tmp/nb-permission-reply
rm -f "$REPLY"; mark
( printf '{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}\n' \
    | "$APP/Contents/MacOS/NotchBar" --hook-forward claude --hook-dir "$SUPPORT" >"$REPLY" 2>/dev/null ) &
NC_PID=$!
if waits_for 6 "hook: claude PermissionRequest"; then
  note "OK   la petición llega por el socket (O19)"
else
  note "FAIL la petición no llega (O19)"; fail=1
fi
sleep 1.2
check "la petición monta una isla (O19)" "1" "$(since_mark | grep -c 'estado island')"
ISLAND_LINE=$(nbline)
NX=$(sed -n 's/.* x=\([0-9.]*\).*/\1/p' <<<"$ISLAND_LINE")
NW=$(sed -n 's/.* w=\([0-9.]*\).*/\1/p' <<<"$ISLAND_LINE")
# Pulsador derecho del cromo: el cuerpo acaba 42,5 pt antes del borde de la ventana, el botón a 12 del
# cuerpo y su centro 31 pt más adentro (ancho ≈62). La banda de botones va de y=86 a y=106.
DENY_X=$(( ${NX%.*} + ${NW%.*} - 86 ))
note "isla de permiso: ventana x=$NX w=$NW → pulso en ($DENY_X, 96)"
"$HOVER" click "$DENY_X" 96
# El cliente se va cuando la píldora cierra la conexión: si el pulso no acierta, esto tarda los 25 s del
# plazo del socket y la comprobación de abajo lo deja claro.
if wait "$NC_PID"; then note "OK   el cliente sale al responder (O19)"; else
  note "FAIL el cliente no salió bien (O19)"; fail=1; fi
check "la negativa vuelve al agente (O19)" "si" \
  "$(grep -q '"behavior":"deny"' "$REPLY" 2>/dev/null && echo si || echo no)"
# El pliegue va con el rebote del muelle: medir nada más responder coge un fotograma de en medio
# (331 pt en la pasada 9).
wait_width 288 6
check "y el cromo se pliega al decidir (O19)" "288" "$(width)"
# El registro acumula history entre pasadas, así que se mira la entrada **nueva**, que es la primera del
# fichero (`activity.insert(_, at: 0)`), y no un recuento del fichero entero.
FIRST=$(awk '/"id"/{n++} n<=1' "$SUPPORT/agent-activity.json" 2>/dev/null)
check "el registro anota la decisión nueva (O19)" "si" \
  "$(grep -q 'PermissionRequest' <<<"$FIRST" && grep -qE '"decision"[[:space:]]*:[[:space:]]*"deny"' <<<"$FIRST" && echo si || echo no)"
park_away; sleep 2

note "== O20: barra de pestañas con la clave settings.tab.* (H9) =="
# La notificación de preferencias entre procesos la entrega `cfprefsd` cuando le da la gana: medido, entre
# 1 y 2 s y agrupada a veces con el cambio siguiente. Se espera la línea de log, no un tiempo fijo.
last_bar() { since_mark | grep -o 'barra: [0-9]*' | tail -1 | awk '{print $2}'; }
wait_bar() { # wait_bar <celdas>
  local deadline=$((SECONDS + 10))
  while (( SECONDS < deadline )); do
    [[ "$(last_bar)" == "$1" ]] && return 0
    sleep 0.3
  done
  return 1
}
wait_bar_line() { # wait_bar_line <patrón de la línea «barra: …»>
  local deadline=$((SECONDS + 10))
  while (( SECONDS < deadline )); do
    since_mark | grep -q "$1" && return 0
    sleep 0.3
  done
  return 1
}
check "por defecto la barra tiene las siete celdas medidas (O20)" "7" \
  "$(grep -o 'barra: [0-9]*' "$RUNLOG" | tail -1 | awk '{print $2}')"
mark
defaults write "$BUNDLE_ID" settings.tab.aiUsage -bool true
if wait_bar 8; then note "OK   settings.tab.aiUsage=true añade la octava (O20)"
else note "FAIL settings.tab.aiUsage=true no añade la octava (O20): $(last_bar)"; fail=1; fi
# Puesta delante, la celda de agentes ocupa el sitio del primer icono: x=575 con el panel de 912.
defaults write "$BUNDLE_ID" settings.tab.order -string "aiUsage,home,timer,shelf,clipboard,settings"
if wait_bar_line 'barra: 8 pestañas (aiUsage,'; then
  note "OK   settings.tab.order pone agentes al frente de la barra (O20)"
else
  note "FAIL settings.tab.order no reordena la barra (O20): $(since_mark | grep 'barra:' | tail -1)"; fail=1
fi
mark
open_tab 575
check "la primera celda abre la pestaña de agentes (O20)" "aiUsage" \
  "$(defaults read "$BUNDLE_ID" settings.lastTab 2>/dev/null || echo -)"
check "la pestaña pinta sus tarjetas (O20)" "3" \
  "$(since_mark | sed -n 's/.*tarjetas=\([0-9]*\).*/\1/p' | tail -1)"
defaults delete "$BUNDLE_ID" settings.tab.aiUsage 2>/dev/null
defaults delete "$BUNDLE_ID" settings.tab.order 2>/dev/null
defaults delete "$BUNDLE_ID" settings.lastTab 2>/dev/null
if wait_bar 7; then note "OK   retirada la clave, la barra vuelve a siete (O20)"
else note "FAIL la barra no vuelve a siete (O20): $(last_bar)"; fail=1; fi

note "== O21: instalador de enganches en un HOME de prueba (H9) =="
HT=/tmp/nb-hooktest
swiftc -O "$ROOT/Sources/NotchBar/Services/AgentHookSocket.swift" \
           "$ROOT/Sources/NotchBar/Services/AgentHookInstaller.swift" \
           "$ROOT/Sources/NotchBar/Services/AgentHookForwarder.swift" \
           "$ROOT/Sources/NotchBar/Services/ApplicationSupport.swift" \
           "$ROOT/Scripts/hooktest.swift" -o "$HT" 2>/dev/null
if [[ -x "$HT" ]]; then
  HT_OUT=$("$HT" 2>/dev/null)
  check "sin fallos en el banco del hook (O21)" "0" "$(grep -c '^HT-FAIL' <<<"$HT_OUT")"
  note "banco del hook: $(grep -c '^HT-OK' <<<"$HT_OUT") comprobaciones OK (montaje, ida y vuelta, desmontaje)"
else
  note "FAIL no se ha podido compilar Scripts/hooktest.swift (O21)"; fail=1
fi

note "== O22: isomorfismo de claves settings.aiUsage.* (H9) =="
REA="$ROOT/../rea-work/notchbar"
if [[ -r "$REA/evidence/aiusage-preference-keys.txt" ]]; then
  OBS=$(grep -oE 'settings\.aiUsage\.[A-Za-z]*' "$REA/evidence/aiusage-preference-keys.txt" | sort -u)
  OURS=$(grep -rhoE '"settings\.aiUsage\.[A-Za-z]*"' "$ROOT/Sources" | tr -d '"' | sort -u)
  MISSING=$(comm -23 <(printf '%s\n' "$OBS") <(printf '%s\n' "$OURS"))
  check "las 17 claves observadas están declaradas (O22)" "17" "$(printf '%s\n' "$OBS" | grep -c .)"
  check "y ninguna falta del código (O22)" "" "$MISSING"
  EXTRA=$(comm -13 <(printf '%s\n' "$OBS") <(printf '%s\n' "$OURS"))
  check "la única clave propia es la declarada [INF] (O22)" "settings.aiUsage.providerTab" "$EXTRA"
else
  note "SKIP O22: falta $REA/evidence/aiusage-preference-keys.txt"
fi

note "== O23: HUD de volumen con la geometría medida (H10) =="
# Máximo ancho y alto vistos en la capa 25 durante una ventana de tiempo: el HUD dura 1,6 s en un
# solo cuadro y la ventana se sondea entera para cazar cualquier ensanche intermedio.
peak() { # peak <segundos>
  local line ww hh wmax=0 hmax=0 i n
  # SECONDS es entero: el plazo se cuenta en vueltas de 0,12 s, no en aritmética con decimales.
  n=$(awk -v s="$1" 'BEGIN{printf "%d", s/0.12}')
  for ((i=0;i<n;i++)); do
    line=$(nbline)
    ww=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$line"); ww=$(awk -v v="$ww" 'BEGIN{printf "%.0f", v+0}')
    hh=$(sed -n 's/.* h=\([0-9.]*\).*/\1/p' <<<"$line"); hh=$(awk -v v="$hh" 'BEGIN{printf "%.0f", v+0}')
    [[ -n "$ww" ]] && (( ww > wmax )) && wmax=$ww
    [[ -n "$hh" ]] && (( hh > hmax )) && hmax=$hh
    sleep 0.12
  done
  echo "$wmax $hmax"
}
nbh() { nbline | sed -n 's/.* h=\([0-9.]*\).*/\1/p' | cut -d. -f1; }
# Bordes del cuerpo negro sobre una captura @2x: devuelve "primero último" de la fila o columna.
rowscan() { # rowscan <png> <y-px>
  local specs=() x
  for ((x=180;x<=860;x+=2)); do specs+=("$x,$2"); done
  "$COLOR" px "$1" "${specs[@]}" \
    | sed -n 's/^\([0-9]*\),[0-9]* = rgb(\([0-9]*\),\([0-9]*\),\([0-9]*\)).*/\1 \2 \3 \4/p' \
    | awk '$2<12 && $3<12 && $4<12 {if(!f)f=$1; l=$1} END{print f+0, l+0}'
}
colscan() { # colscan <png> <x-px>
  local specs=() y
  for ((y=120;y<=175;y++)); do specs+=("$2,$y"); done
  "$COLOR" px "$1" "${specs[@]}" \
    | sed -n 's/^[0-9]*,\([0-9]*\) = rgb(\([0-9]*\),\([0-9]*\),\([0-9]*\)).*/\1 \2 \3 \4/p' \
    | awk '$2<12 && $3<12 && $4<12 {if(!f)f=$1; l=$1} END{print f+0, l+0}'
}
VOL0=$(osascript -e 'output volume of (get volume settings)' 2>/dev/null)
VOL1=$(( VOL0 > 50 ? VOL0 - 9 : VOL0 + 9 ))
park_away; wait_width 288 4; mark
osascript -e "set volume output volume $VOL1" >/dev/null 2>&1
if wait_width 380 4; then
  note "OK   el HUD de volumen mide 380 pt de ancho (O23)"
else
  note "FAIL el HUD de volumen no mide 380 (O23): $(width)"; fail=1
fi
check "alto del HUD 142 pt (O23)" "142" "$(nbh)"
HLINE=$(nbline)
HX=$(sed -n 's/.* x=\([0-9.]*\).*/\1/p' <<<"$HLINE")
HW=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$HLINE")
check "HUD centrado al eje X (O23)" "960.0" "$(python3 -c "print(round($HX + $HW/2, 1))")"
if waits_for 2 "HUD volume nivel=$VOL1"; then
  note "OK   el servicio de volumen avisa del cambio (O23)"
else
  note "FAIL el HUD de volumen no dejó la lectura esperada (O23)"; fail=1
fi
CAP=/tmp/nb-hud.png
# El sondeo del máximo va en paralelo a la captura: el HUD vive 1,6 s y encadenar captura + sondeo
# puede empezar después de que ya haya pasado.
peak 2.4 >/tmp/nb-peak.out &
PEAKPID=$!
screencapture -x -R700,0,520,170 "$CAP" 2>/dev/null
wait "$PEAKPID" 2>/dev/null
PEAKV=$(cat /tmp/nb-peak.out)
# Tercera ronda de H12: el HUD entra y sale en un solo cuadro; la cola de salida (504×168 que se
# ampliaba y se difuminaba al 35 %) ya no existe, así que el pico de ventana es la propia tarjeta.
check "el HUD no ensancha más allá de la tarjeta de nivel (sin cola) (O23)" "380" "$(awk '{print $1}' <<<"$PEAKV")"
check "ni crece más allá de 142 pt de alto (sin cola) (O23)" "142" "$(awk '{print $2}' <<<"$PEAKV")"
if since_mark | grep -q "HUD cola"; then
  note "FAIL sigue anotándose la cola de salida del HUD (O23)"; fail=1
else
  note "OK   el HUD no tiene cola de salida (O23)"
fi
wait_width 288 5
check "y se pliega a la píldora de 288 (O23)" "288" "$(width)"
if [[ -s "$CAP" ]]; then
  read -r L R <<<"$(rowscan "$CAP" 80)"
  read -r _ B <<<"$(colscan "$CAP" 520)"
  note "cuerpo del HUD: px x=$L..$R, fondo y=$B"
  check "cuerpo del HUD 300 pt de ancho (O23)" "300" "$(((R - L + 2) / 2))"
  check "cuerpo del HUD 81 pt de alto (O23)" "81" "$(((B + 1) / 2))"
else
  note "SKIP O23 cuerpo: screencapture no ha devuelto imagen"
fi
osascript -e "set volume output volume $VOL0" >/dev/null 2>&1
wait_width 380 4
wait_width 288 6

note "== O24: HUD de Bloq Mayús (H10) =="
CAPS=/tmp/nb-caps
cat >/tmp/nb-caps.swift <<'SWIFT'
import CoreGraphics
import Foundation
let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "state"
func current() -> Bool { CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift) }
if mode == "on" || mode == "off" {
    let event = CGEvent(source: nil)!
    event.type = .flagsChanged
    event.flags = mode == "on" ? [.maskAlphaShift] : []
    event.post(tap: .cghidEventTap)
    usleep(300_000)
}
print(current() ? "on" : "off")
SWIFT
swiftc -O /tmp/nb-caps.swift -o "$CAPS" 2>/dev/null
if [[ -x "$CAPS" ]]; then
  park_away; mark
  check "el evento sintético activa Bloq Mayús (O24)" "on" "$("$CAPS" on)"
  if wait_width 408 4; then
    note "OK   el HUD de Bloq Mayús mide 408 pt de ancho (O24)"
  else
    note "FAIL el HUD de Bloq Mayús no mide 408 (O24): $(width)"; fail=1
  fi
  # Tercera ronda de H12: el estado cuelga bajo el recorte (banda de la barra + 34 pt), ya no es
  # una banda bajo el bisel: 71–72 pt de alto en esta pantalla (inset 37,5–38).
  case "$(nbh)" in
    71|72) note "OK   el HUD de Bloq Mayús cuelga bajo el notch: $(nbh) pt de alto (O24)" ;;
    *) note "FAIL alto del HUD de Bloq Mayús: $(nbh), esperado 71..72 (O24)"; fail=1 ;;
  esac
  WIDH=$(nbline | sed -n 's/.*wid=\([0-9]*\).*/\1/p')
  screencapture -x -o -l "$WIDH" /tmp/nb-caps-win.png 2>/dev/null
  BANDF=$("$MEASURE" alphabottom /tmp/nb-caps-win.png 0.9 408 2>/dev/null \
            | sed -n 's/.*contigua=\(-*[0-9]*\).*/\1/p')
  case "${BANDF:-}" in
    14[0-8])
      note "OK   el cromo de Bloq Mayús acaba en la fila $BANDF (bajo el notch, 70…74 pt) (O24)" ;;
    *) note "FAIL cromo de Bloq Mayús: última fila ${BANDF:-?}, esperado 140..148 (O24)"; fail=1 ;;
  esac
  if waits_for 2 "HUD capsLock"; then
    note "OK   el HUD de Bloq Mayús sale al cambiar el modificador (O24)"
  else
    note "FAIL el HUD de Bloq Mayús no sale (O24)"; fail=1
  fi
  "$CAPS" off >/dev/null 2>&1
  wait_width 288 6
  check "Bloq Mayús vuelve a apagado (O24)" "off" "$("$CAPS" state)"
else
  note "SKIP O24: no se ha podido compilar el emisor de flags"
fi

note "== O25: cafeína con aserción de energía verificable (H10) =="
park_away; mark
defaults write "$BUNDLE_ID" settings.caffeineActive -bool true
if waits_for 6 "Cafeína activada"; then
  note "OK   la cafeína anuncia su isla al activarse (O25)"
else
  note "FAIL la cafeína no anuncia la activación (O25)"; fail=1
fi
CAFF=no
for _ in $(seq 1 20); do
  # Con `pipefail`, `pmset | grep -q` da 141: grep sale al primer acierto y pmset muere por SIGPIPE.
  # Por eso la lista se captura entera y se busca dentro de la variable.
  ASSERTIONS=$(pmset -g assertions)
  # pmset pinta el nombre de la aserción en MacRoman; la cola ASCII «NotchBar cafe» basta.
  grep -Eq 'NotchBar cafe|PreventUserIdleDisplaySleep named: "NotchBar' <<<"$ASSERTIONS" \
    && { CAFF=si; break; }
  sleep 0.5
done
check "pmset ve la aserción PreventUserIdleDisplaySleep (O25)" "si" "$CAFF"
defaults write "$BUNDLE_ID" settings.caffeineActive -bool false
if waits_for 6 "Cafeína desactivada"; then
  note "OK   la cafeína anuncia su desactivación (O25)"
else
  note "FAIL la cafeína no anuncia la desactivación (O25)"; fail=1
fi
sleep 1
ASSERTIONS=$(pmset -g assertions)
if grep -q "NotchBar cafe" <<<"$ASSERTIONS"; then
  note "FAIL la aserción sigue viva con la cafeína apagada (O25)"; fail=1
else
  note "OK   apagada la cafeína, la aserción desaparece (O25)"
fi
defaults delete "$BUNDLE_ID" settings.caffeineActive 2>/dev/null

note "== O26: cortina de limpiar pantalla (H10) =="
"$APP/Contents/MacOS/NotchBar" --clean-screen 2 >/tmp/nb-clean.out 2>&1 &
CLEAN_PID=$!
sleep 1
CURTAIN=$("$HOVER" dump all | grep 'owner=NotchBar' | grep 'layer=1000' | head -1)
if [[ -n "$CURTAIN" ]]; then
  note "OK   la cortina vive en la capa de protector de pantalla (O26)"
else
  note "FAIL no hay ventana de cortina en la capa 1000 (O26)"; fail=1
fi
CW=$(sed -n 's/.* w=\([0-9.]*\) h=.*/\1/p' <<<"$CURTAIN")
wait "$CLEAN_PID" 2>/dev/null
# El ancho de referencia lo imprime la propia cortina desde `NSScreen.screens`: Finder por
# AppleScript exige automatización y devolvió vacío. La salida va a un fichero y stdout queda
# tamponado en bloque: la línea solo es legible cuando el proceso ha terminado, así que se espera
# antes de leerla (la ventana ya está medida arriba).
DESKTOP_W=$(sed -n 's/.*(\([0-9]*\)x[0-9]*).*/\1/p' /tmp/nb-clean.out | head -1)
if [[ -n "$CW" && -n "$DESKTOP_W" ]] && (( ${CW%.*} >= DESKTOP_W * 9 / 10 )); then
  note "OK   la cortina cubre la pantalla ($CW de $DESKTOP_W pt) (O26)"
else
  note "FAIL la cortina no cubre la pantalla ($CW de $DESKTOP_W) (O26)"; fail=1
fi
if grep -q "cortina retirada" /tmp/nb-clean.out; then
  note "OK   la cortina se retira sola al cumplir el plazo (O26)"
else
  note "FAIL la cortina no se retiró (O26)"; fail=1
fi
sleep 0.4
check "y no queda ninguna ventana de cortina (O26)" "0" \
  "$("$HOVER" dump all | grep 'owner=NotchBar' | grep -c 'layer=1000')"

note "== O27: pestaña Lanzador, barra del sistema y claves M5 (H10) =="
mark
defaults write "$BUNDLE_ID" settings.tab.launcher -bool true
if wait_bar 8; then note "OK   settings.tab.launcher=true añade la octava celda (O27)"
else note "FAIL la celda del lanzador no entra (O27): $(last_bar)"; fail=1; fi
defaults write "$BUNDLE_ID" settings.lastTab launcher
stop; launch
mark   # `launch` trunca el registro: la marca anterior quedaría más allá del final
if waits_for 4 "pestaña=launcher"; then
  note "OK   la pestaña Lanzador se dibuja al abrir (O27)"
else
  note "FAIL la pestaña Lanzador no se dibuja (O27)"; fail=1
fi
check "la pestaña Lanzador trae dos tarjetas (O27)" "2" \
  "$(grep -o 'pestaña=launcher .*tarjetas=[0-9]*' "$RUNLOG" | sed -n 's/.*tarjetas=\([0-9]*\)/\1/p' | tail -1)"
park_away
if grep -q "barra del sistema: 1 pestañas (clipboard)" "$RUNLOG"; then
  note "OK   settings.menubar.tabs crea la celda de la barra (O27)"
else
  note "FAIL no se crea la pestaña de la barra del sistema (O27)"; fail=1
fi
defaults delete "$BUNDLE_ID" settings.tab.launcher 2>/dev/null
defaults delete "$BUNDLE_ID" settings.lastTab 2>/dev/null
if wait_bar 7; then note "OK   retirada la clave, la barra vuelve a siete (O27)"
else note "FAIL la barra no vuelve a siete (O27): $(last_bar)"; fail=1; fi
M5='volumeHUDEnabled brightnessHUDEnabled capsLockHUDEnabled keyboardBacklightHUDEnabled keystrokeHUDEnabled keystrokeHUDModifiedOnly reverseHUDColors hudStyle hudBesideNotch hudSize customIslandHUDSize islandHUDWidth islandHUDThickness circularIslandHUD quietVolumeDuringFocus quietBrightnessDuringFocus typingSoundsEnabled typingSoundVolume typingSoundStyle typingSoundCustomPath typingSoundModifierKeys typingSoundsAppMode typingSoundsApps typingSoundsHotkey.keyCode typingSoundsHotkey.modifiers menubar.tabs menubar.iconsCollapsed menubar.hider menubar.alwaysHidden menubar.alwaysHiddenKey menubar.autoRehideDelay menubar.revealOnHover menubar.showOnBarHover menubar.caffeine caffeineLidClosed caffeineLidDisconnectInputs caffeineNotificationEnabled menuBarBattery menuBarBatteryShowsPercent menuBarCalendarDateIcon menuBarExpanded menuBarNextEvent menuBarNextEventShowsTitle launcherWheelEnabled launcherWheelHotkey.keyCode launcherWheelHotkey.modifiers focusIslandEnabled focusSoundsEnabled focusSoundKind focusSoundMinutes focusSoundVolume focusSoundsStopWithFocus notificationsDuringFocus focus.shortcutMap keyboardCleanButtonEnabled hideNotchOnMenuBarOverlap tab.launcher'
M5_MISSING=""
for key in $M5; do
  grep -rq "\"settings\.$key\"" "$ROOT/Sources" || M5_MISSING+=" $key"
done
check "las 57 claves M5 observadas están declaradas (O27)" "" "$M5_MISSING"
check "las claves propias de M5 están marcadas como tales (O27)" "2" \
  "$(grep -rhoE '"settings\.(caffeineActive|cleanScreenSeconds)"' "$ROOT/Sources" | sort -u | wc -l | tr -d ' ')"
if [[ -r "$REA/evidence/m5-preference-keys.txt" ]]; then
  check "y ninguna clave propia aparece en el volcado observado (O27)" "" \
    "$(grep -E 'settings\.(caffeineActive|cleanScreenSeconds)$' "$REA/evidence/m5-preference-keys.txt")"
else
  note "SKIP O27 extras: falta evidence/m5-preference-keys.txt"
fi

note "== Cuarta ronda: módulos ocultables y filtro de avisos por app =="
park_away
sleep 1.5
# Módulos ocultos: batería y clima fuera de la píldora y del panel. En reposo, sin isla ni
# temporizador, la fila y las dos tarjetas que quedan son suyas; al ocultarlos el panel se queda
# en blanco. Las claves las escribe la suite desde fuera: el sondeo de hotSignature debe notarlas.
mark
defaults write "$BUNDLE_ID" settings.module.battery -bool false
defaults write "$BUNDLE_ID" settings.module.weather -bool false
if waits_for 8 "pestaña=home filas=0 tarjetas=0"; then
  note "OK   los módulos ocultos salen de las filas y de las tarjetas (cuarta ronda)"
else
  note "FAIL al ocultar batería y clima: $(since_mark | grep -o 'pestaña=home.*' | tail -1) (cuarta ronda)"; fail=1
fi
defaults delete "$BUNDLE_ID" settings.module.battery 2>/dev/null
defaults delete "$BUNDLE_ID" settings.module.weather 2>/dev/null
if waits_for 8 "pestaña=home filas=1 tarjetas=2"; then
  note "OK   al retirar las claves los módulos vuelven (cuarta ronda)"
else
  note "FAIL tras retirar las claves: $(grep -o 'pestaña=home.*' "$RUNLOG" | tail -1) (cuarta ronda)"; fail=1
fi
# Filtro por app: «Editor de Scripts» vetada no se espeja ni entra en el registro; al retirar el
# veto vuelve a espejarse. El nombre es el visible en el AXDescription, que es lo único que el
# espejo conoce del emisor.
defaults write "$BUNDLE_ID" settings.notificationBlockedApps -string "Editor de Scripts"
sleep 2
N_BLOCKED=$(python3 -c "import json,os;print(len(json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))))" 2>/dev/null || echo -)
mark
post_notice "verificacion filtro" "una app vetada no se espeja"
if waits_for 6 "aviso ignorado por filtro de app: «Editor de Scripts»"; then
  note "OK   la app vetada no se espeja (cuarta ronda)"
else
  note "FAIL la app vetada se ha espejado o el aviso no ha llegado (cuarta ronda)"; fail=1
fi
check "la app vetada no entra en el registro (cuarta ronda)" "$N_BLOCKED" \
  "$(python3 -c "import json,os;print(len(json.load(open(os.path.expanduser('$SUPPORT/notifications.json')))))" 2>/dev/null || echo -)"
defaults delete "$BUNDLE_ID" settings.notificationBlockedApps 2>/dev/null
sleep 2
post_notice "verificacion filtro off" "con el veto retirado vuelve a espejarse"
if waits_for 6 "aviso espejado: «Editor de Scripts» «verificacion filtro off»"; then
  note "OK   al retirar el veto los avisos vuelven a espejarse (cuarta ronda)"
else
  note "FAIL tras retirar el veto no se espeja (cuarta ronda)"; fail=1
fi

note "== O5: claves de preferencia presentes =="
note "claves cache.screen: $(defaults read "$BUNDLE_ID" 2>/dev/null | grep -c 'cache.screen')"
note "claves settings.*: $(defaults read "$BUNDLE_ID" 2>/dev/null | grep -c 'settings\.')"

# Devolver al dominio del usuario lo que el banco tomó prestado.
if [[ -n "$CITY_SAVE" ]]; then defaults write "$BUNDLE_ID" settings.weather.city -string "$CITY_SAVE"
else defaults delete "$BUNDLE_ID" settings.weather.city 2>/dev/null; fi
if [[ -n "$THRESH_SAVE" ]]; then defaults write "$BUNDLE_ID" settings.lowBatteryThreshold -string "$THRESH_SAVE"
else defaults delete "$BUNDLE_ID" settings.lowBatteryThreshold 2>/dev/null; fi
if [[ -n "$PROFILE_SAVE" ]]; then defaults write "$BUNDLE_ID" settings.motionProfile -string "$PROFILE_SAVE"
else defaults delete "$BUNDLE_ID" settings.motionProfile 2>/dev/null; fi

stop
open "$APP"
note "PID=$PID  LOG=$LOG"
exit $fail
