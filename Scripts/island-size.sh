#!/usr/bin/env bash
# Mide la isla de notificación para varios textos: geometría CG + caja de diferencia de píxeles.
#   island-size.sh [owner]        (por defecto Notchy)
set -uo pipefail
OWNER="${1:-Notchy}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MEASURE=/tmp/nb-measure
PROBE=/tmp/probe-banner
[[ -x "$MEASURE" ]] || swiftc -O "$ROOT/Scripts/measure.swift" -o "$MEASURE"
[[ -x "$PROBE" ]] || swiftc -O "$ROOT/Scripts/probe-banner.swift" -o "$PROBE"

# 1 corto, 2 medio, 3 cuerpo muy largo, 4 subtítulo + cuerpo muy largo
CASE="${CASE:-1}"
case "$CASE" in
  1) TITLE="Corto"; SUB=""; BODY="sí" ;;
  2) TITLE="Isla Notchy"; SUB="Sub isla"; BODY="Cuerpo de una línea" ;;
  3) TITLE="Isla Notchy"; SUB="Sub isla"; BODY="Cuerpo muy largo de prueba que ocupa bastante texto para ver si la isla de notificación crece de ancho o trunca el mensaje en dos líneas dentro del mismo hueco" ;;
  4) TITLE="Título"; SUB="Subtítulo"; BODY="" ;;
esac

capture() { # capture <ruta> <rect> — reintenta: si hay una ventana de otro proceso excluida de captura
             # en la zona, screencapture devuelve «could not create image from rect».
  local i
  for i in 1 2 3; do
    screencapture -x -R"$2" "$1" 2>/dev/null && [[ -s "$1" ]] && return 0
    sleep 0.4
  done
  return 1
}
capture /tmp/sz-base.png 400,0,1120,220 || { echo "sin captura base"; exit 1; }
sleep 0.4
if [[ -z "$SUB" ]]; then
  osascript -e "display notification \"$BODY\" with title \"$TITLE\""
else
  osascript -e "display notification \"$BODY\" with title \"$TITLE\" subtitle \"$SUB\""
fi
sleep 1.6
GEO=$("$PROBE" dump | grep -F "$OWNER")
capture /tmp/sz-island.png 400,0,1120,220 || echo "  (aviso: sin captura de isla)"
# Fila a 60 pt (120 px) por debajo del borde: dentro del cuerpo negro, por encima del texto.
SPAN=$("$MEASURE" span /tmp/sz-island.png 120 0.05 2>/dev/null)
BOTTOM=$("$MEASURE" bottom /tmp/sz-island.png 0.05 1120 2>/dev/null)
echo "caso=$CASE título=«$TITLE» sub=«$SUB» cuerpo=${#BODY} car."
echo "  CG:    ${GEO:-sin ventana}"
echo "  ancho: ${SPAN:-no medible}"
echo "  alto:  ${BOTTOM:-no medible} (x=1120 px de la captura = 960 pt de pantalla)"
