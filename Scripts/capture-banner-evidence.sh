#!/usr/bin/env bash
# Evidencia de H7: qué proceso dibuja los banners de macOS y por dónde asoma su texto.
# Necesita /tmp/probe-banner (swiftc -O Scripts/probe-banner.swift -o /tmp/probe-banner).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EV="$ROOT/../rea-work/notchbar/evidence/banner-notification-ax.txt"
PROBE=/tmp/probe-banner
[[ -x "$PROBE" ]] || swiftc -O "$ROOT/Scripts/probe-banner.swift" -o "$PROBE" 2>/dev/null
[[ -x "$PROBE" ]] || { echo "Falta $PROBE"; exit 1; }
PID=$(pgrep -f "NotificationCenter.app/Contents/MacOS/NotificationCenter" | head -1)
[[ -z "$PID" ]] && { echo "No hay proceso NotificationCenter en marcha"; exit 1; }
{
  echo "# Sonda Scripts/probe-banner.swift sobre el proceso que dibuja los banners de macOS"
  echo "# Fecha: $(date +'%F %T') — Notchy parada y NotchBar parada durante la toma"
  echo "== proceso =="
  ps -p "$PID" -o pid,lstart,comm | tail -1
  echo "bundle=com.apple.notificationcenterui  pid=$PID  nombre visible=«Centro de notificaciones»"
  echo
  echo "== ANTES del aviso =="
  "$PROBE" dump
  echo
  echo "== DURANTE el aviso (osascript display notification) =="
  osascript -e 'display notification "cuerpo de evidencia H7" with title "Evidencia H7" subtitle "sub de evidencia"'
  sleep 0.9
  "$PROBE" dump
  echo
  echo "== árbol AX del proceso durante el aviso =="
  "$PROBE" ax "$PID" 6
  echo
  echo "== DESPUÉS (a los 7 s) =="
  sleep 6
  "$PROBE" dump
} > "$EV" 2>&1
wc -l "$EV"
