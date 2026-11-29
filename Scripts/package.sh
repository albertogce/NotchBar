#!/usr/bin/env bash
# Compila NotchBar universal (Apple Silicon + Intel), ensambla el .app y genera en dist/ el
# instalador .pkg (copia a /Applications y abre la app al terminar) y un DMG arrastrable con la
# misma app, más sus instrucciones de instalación. Sin Xcode, como el resto del proyecto.
#
# Firma: ad-hoc por defecto (el receptor tendrá que aprobar el instalador con clic derecho → Abrir).
# Si el Mac tiene el certificado propio («./Scripts/make-signing-cert.sh», una sola vez), se detecta
# solo y se firma con él: los permisos de Accesibilidad entonces sobreviven a las actualizaciones.
# Con cuenta de desarrollador hay dos identidades distintas y hay que dar las dos:
#   NOTCHBAR_SIGN_IDENTITY="Developer ID Application: Nombre (TEAM)" \
#   NOTCHBAR_INSTALLER_IDENTITY="Developer ID Installer: Nombre (TEAM)" ./Scripts/package.sh
# y luego notariado: xcrun notarytool submit dist/NotchBar-*.pkg --wait && xcrun stapler staple …
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
IDENTITY="${NOTCHBAR_SIGN_IDENTITY:-}"
INSTALLER_IDENTITY="${NOTCHBAR_INSTALLER_IDENTITY:-}"
CONFIG="${NOTCHBAR_CONFIG:-release}"
ARCHS=(--arch arm64 --arch x86_64)

# Sin identidad explícita, se firma con «NotchBar Signing» si el Mac la tiene (make-signing-cert.sh):
# es la que mantiene los permisos TCC entre versiones. Si no, ad-hoc.
if [[ -z "$IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -q '"NotchBar Signing"'; then
  IDENTITY="NotchBar Signing"
fi

cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
# La app se monta dentro de dist/payload/ para que en dist/ solo queden artefactos instalables:
# medidas de campo mostraron que un `NotchBar.app` suelto junto al instalador se confunde con él.
APP="$DIST/payload/NotchBar.app"
PKG="$DIST/NotchBar-$VERSION.pkg"
DMG="$DIST/NotchBar-$VERSION.dmg"

echo "Compilando universal (arm64 + x86_64)…"
swift build -c "$CONFIG" "${ARCHS[@]}"
BIN="$(swift build -c "$CONFIG" "${ARCHS[@]}" --show-bin-path)/NotchBar"

rm -rf "$DIST/payload"
mkdir -p "$APP" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$DIST"
cp "$BIN" "$APP/Contents/MacOS/NotchBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] || ./Scripts/make-icon.sh
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -n "$IDENTITY" ]]; then
  # `--options runtime` solo con Developer ID: endurecido sin notariar es fuente de roturas
  # silenciosas, y para el certificado propio no aporta nada aquí.
  if [[ "$IDENTITY" == Developer\ ID* ]]; then
    codesign --force --deep --sign "$IDENTITY" --options runtime "$APP"
  else
    codesign --force --deep --sign "$IDENTITY" "$APP"
  fi
else
  codesign --force --deep --sign - "$APP"
fi

cat > "$DIST/LÉEME-instalación.txt" <<'EOF'
NotchBar — instalación

Requisitos
  · macOS 14 (Sonoma) o posterior.
  · Vale para Apple Silicon y para Intel (binario universal).

Instalación (recomendada: el .pkg)
  1. Abre NotchBar-<versión>.pkg con doble clic: se lanza el Installer de macOS.
  2. «Continuar» → «Instalar». Pide tu contraseña porque escribe en /Applications.
  3. Al terminar NotchBar arranca sola (el instalador la abre) y verás su icono en el Dock.
     No tiene ventana: se abre pasando el puntero por la muesca o pulsándola.
  4. Al abrirlo por primera vez en un Mac, macOS puede avisar de que no puede comprobar que el
     instalador no contenga software malicioso — la app no está notariada (eso cuesta una cuenta de
     desarrollador de Apple, 99 €/año). Tres formas de pasarlo, de más cómoda a más manual:
       a) Por terminal, sin pasar por el aviso (recomendada para la tuya):
            sudo installer -pkg NotchBar-<versión>.pkg -target /
            y luego abres NotchBar desde Aplicaciones.
       b) Tras salir el aviso, ve a Ajustes del Sistema → Privacidad y Seguridad: ahí queda una línea
          «Abrir de todos modos» para NotchBar-<versión>.pkg. Pulsa una vez y repite el doble clic.
       c) Quítale el aviso al fichero descargado:
            xattr -d com.apple.quarantine ~/Descargas/NotchBar-<versión>.pkg
     Con cualquiera de las tres, la app ya instalada en /Applications no vuelve a pedir nada.

Alternativa sin contraseña (el .dmg)
  Doble clic a NotchBar-<versión>.dmg, arrastra NotchBar.app a «Aplicaciones» y expulsa (⌘E).
  Aquí la app no se abre sola al terminar: ábrela tú desde Aplicaciones.

Para desinstalar
  Borra /Applications/NotchBar.app. Sus datos están en ~/Library/Application Support/NotchBar
  y sus ajustes bajo la clave dev.notchbar.app («defaults delete dev.notchbar.app»).

Después de abrir
  · La app vive en el notch: no tiene ventana propia. Se abre pasando el puntero por la
    muesca o pulsándola, y su icono aparece en el Dock (se puede quitar en Ajustes → General).
  · Concede los permisos que pida:
      · Accesibilidad — necesaria para suprimir el OSD nativo de volumen/brillo y para
        espejar los avisos del Centro de notificaciones.
      · Al actualizar la app descargando una copia nueva: si el instalador viene firmado con el
        certificado «NotchBar Signing», el permiso se mantiene solo; si viene con firma ad-hoc,
        macOS lo retira y hay que volver a concederlo (o `tccutil reset Accessibility
        dev.notchbar.app` y de nuevo).

Primeros pasos
  · Ajustes → Clima: escribe tu ciudad y elige la candidata de la lista (sin ciudad
    no se consulta el tiempo).
  · Ajustes → Escritorio: «Suprimir el HUD nativo» necesita Accesibilidad concedida. Si el permiso
    falta, el interruptor se queda encendido pero no actúa: la app lo pide y reintenta cada dos
    segundos, así que en cuanto concedas el permiso deja de salir el HUD sin reiniciar.

Nota: al no estar notariada, la primera apertura del instalador en cada Mac necesita uno de los tres
pasos del punto 4. Con cuenta de desarrollador (firma Developer ID + notariado) ese aviso desaparece.
EOF

# Instalador .pkg: producto plano que copia la app a /Applications y, en el postinstall, la abre.
# Sin el postinstall no hay ningún indicio de que haya instalado nada —la app no tiene ventana—,
# que es justo la queja que motiva este formato frente al DMG arrastrable.
SCRIPTS="$DIST/.pkg-scripts"
rm -rf "$SCRIPTS" "$PKG"
mkdir -p "$SCRIPTS"
cat > "$SCRIPTS/postinstall" <<'EOF'
#!/bin/sh
# Se ejecuta como root. `open` heredado del instalador lanzaría la app como root —en la sesión de
# root, o sea, invisible para el usuario—, así que se salta antes al contexto de la consola.
/bin/sleep 1
USER_NAME="$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null)"
USER_ID="$(/usr/bin/id -u "$USER_NAME" 2>/dev/null)"
if [ -n "$USER_ID" ] && [ "$USER_NAME" != root ]; then
  /bin/launchctl asuser "$USER_ID" /usr/bin/sudo -u "$USER_NAME" -n \
    /usr/bin/open /Applications/NotchBar.app 2>/dev/null ||
    /usr/bin/open /Applications/NotchBar.app 2>/dev/null
else
  /usr/bin/open /Applications/NotchBar.app 2>/dev/null
fi
exit 0
EOF
chmod +x "$SCRIPTS/postinstall"
sh -n "$SCRIPTS/postinstall"
echo "Generando el instalador .pkg…"
# Nota de campo: `productbuild` imprime cuatro líneas «write: Permission denied». Se midió: salen
# igual con la app en el SSD externo que en /tmp y también sin pasar `--scripts`, y el paquete que
# produce pasa las comprobaciones de abajo, así que es ruido de la herramienta al leer los xattrs
# `com.apple.provenance` (macOS los pone solos en cada fichero que crea un proceso).
SIGN=()
if [[ -n "$INSTALLER_IDENTITY" ]]; then SIGN=(--sign "$INSTALLER_IDENTITY"); fi
productbuild --component "$APP" /Applications --scripts "$SCRIPTS" \
  --identifier dev.notchbar.app --version "$VERSION" ${SIGN[@]+"${SIGN[@]}"} "$PKG"
rm -rf "$SCRIPTS"

# Comprobación del instalador. `pkgutil --payload-files` lista entradas `._` que son los registros de
# xattrs del propio formato (`com.apple.provenance` se pone solo en cada fichero que crea este
# proceso), así que lo que importa es el resultado de desempaquetar: solo la app, sin ficheros
# sueltos, y la firma válida. Si esto falla, el .pkg no se envía.
# pkgutil se niega si el destino ya existe, así que se le da una ruta libre creada bajo mktemp.
CHECK="$(mktemp -d)/expanded"
if ! pkgutil --expand-full "$PKG" "$CHECK" >/dev/null; then
  echo "No se ha podido desempaquetar el .pkg para comprobarlo." >&2
  exit 1
fi
strays="$(find "$CHECK" \( -name '._*' -o -name '.DS_Store' \) -print || true)"
payload_app="$(find "$CHECK" -type d -name 'NotchBar.app' -print | head -1)"
if [[ -n "$strays" || -z "$payload_app" ]]; then
  echo "El payload del .pkg está sucio: ${strays:-$payload_app}" >&2
  rm -rf "$(dirname "$CHECK")"
  exit 1
fi
# El postinstall es lo que hace que la app se abra sola al acabar; sin él el instalador no da
# ningún indicio de haber instalado nada; se busca en todo el paquete porque con `--component` va al
# nivel del producto y con `pkgbuild --scripts` iría dentro del componente.
if [[ ! -x "$(find "$CHECK" -type f -name postinstall -print | head -1)" ]]; then
  echo "El .pkg no lleva postinstall ejecutable." >&2
  rm -rf "$(dirname "$CHECK")"
  exit 1
fi
codesign --verify --deep --strict --verbose=1 "$payload_app"
rm -rf "$(dirname "$CHECK")"

# Instalador arrastrable: una carpeta de montaje con la app, un acceso directo a /Applications y el
# LÉEME; `hdiutil create -format UDZO` la empaqueta como disco comprimido. Se firma el DMG ad-hoc
# también, para que Gatekeeper vea un contenedor firmado y no lo trate como suelto.
STAGING="$DIST/.dmg-staging"
echo "Montando el DMG…"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/NotchBar.app"
ln -s /Applications "$STAGING/Aplicaciones"
cp "$DIST/LÉEME-instalación.txt" "$STAGING/"
hdiutil create -quiet -volname "NotchBar $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG"
rm -rf "$STAGING"
codesign --force --sign - "$DMG"

echo
echo "Arquitecturas: $(lipo -archs "$APP/Contents/MacOS/NotchBar")"
echo "Firma: $(codesign -dvv "$APP" 2>&1 | awk -F'=' '/^Signature/{print $2}')"
echo "Instalador: $PKG  ($(du -h "$PKG" | cut -f1))"
echo "          SHA-256: $(shasum -a 256 "$PKG" | cut -d' ' -f1)"
echo "DMG (arrastrar, sin contraseña): $DMG  ($(du -h "$DMG" | cut -f1))"
echo "          SHA-256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo
echo "Envía a tus amigos: $PKG y $DIST/LÉEME-instalación.txt"
