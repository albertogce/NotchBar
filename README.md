# NotchBar

Utilidad nativa para macOS que vive en la muesca (*notch*) de la pantalla. Contraída es la propia
muesca; al pasar el puntero o pulsarla se expande y muestra clima, batería, temporizador,
portapapeles, estadísticas del sistema, avisos espejados y el estado de tus agentes de IA.

Sin Xcode y sin dependencias externas: SwiftPM + AppKit, en un único binario universal.

- **Requisitos:** macOS 14 (Sonoma) o posterior, Apple Silicon o Intel.
- **Identificador:** `dev.notchbar.app` · **Versión actual:** 0.2.8 (build 12) · **Idioma de la interfaz:** español.
- **El instalador ya empaquetado** está en [`dist/NotchBar-0.2.8.pkg`](dist/NotchBar-0.2.8.pkg).

---

## Qué hace, a simple vista

Contraída, la píldora **es la muesca**: sin contenido no se distingue del recorte físico; con contenido
cuelga una franja bajo el borde (aquí, el reloj en reposo).

![La muesca con el reloj en reposo](docs/img/pill-reloj.png)

Al pasar el puntero se expande en un panel con pestañas. Esta es la pestaña **Batería**, con los datos
leídos del registro `AppleSmartBattery`: salud, ciclos, consumo instantáneo, adaptador y autonomía.

![Panel expandido, pestaña Batería](docs/img/panel-bateria.png)

**Rápidos** reúne las palancas de sesión sin salir del notch: reloj y tiempo en la píldora, avisos de
macOS, umbral de batería baja, cafeína con caducidad y bloqueo del teclado.

![Pestaña Rápidos](docs/img/panel-rapidos.png)

Y desde **Ajustes** se decide qué pestañas existen en tu barra. «Agentes», «Lanzador» y «Concentración»
nacen apagadas; Inicio y Ajustes no se pueden ocultar.

![Rejilla de pestañas en Ajustes](docs/img/panel-ajustes-pestanas.png)

> Las capturas son de una ejecución real sobre un MacBook Pro con notch. El historial de portapapeles,
> el estante y los avisos espejados no se muestran aquí porque dependen del contenido de cada equipo.

---

## Compilar e instalar para ti mismo

```bash
swift build -c release            # solo compilar el binario
./Scripts/build.sh                # compila, ensambla NotchBar.app y lo instala
```

`build.sh` ensambla el `.app` a mano (copia el binario, `Info.plist`, icono y `PkgInfo`), lo firma
*ad-hoc* y lo deja en `~/Applications/NotchBar.app`. Variables útiles:

| Variable | Efecto |
| --- | --- |
| `NOTCHBAR_INSTALL_DIR` | destino del `.app` (por defecto `~/Applications`) |
| `NOTCHBAR_CONFIG` | `release` (por defecto) o `debug` |
| `NOTCHBAR_SIGN_IDENTITY` | identidad de firma; sin ella, firma *ad-hoc* (`-`) |

La app se arranca sola al abrirla: no tiene ventana principal, solo la píldora en la muesca y un icono
en el Dock (opcional).

## Empaquetar un instalador para distribuir

```bash
./Scripts/package.sh
```

Hace todo el ciclo de publicación:

1. Compila **universal** (`arm64` + `x86_64`).
2. Ensambla `dist/payload/NotchBar.app` (la app se monta en `payload/` para que en `dist/` solo
   queden artefactos instalables: un `NotchBar.app` suelto junto al instalador se confunde con él).
3. Genera `dist/NotchBar-<versión>.pkg` con `productbuild`: copia la app a `/Applications` y, en el
   `postinstall`, la abre en la sesión del usuario consola (no como *root*).
4. Autocomprueba el paquete: lo desempaqueta, exige que el payload sea solo la app sin ficheros sueltos
   (`.DS_Store`, `._*`), que el `postinstall` sea ejecutable y que `codesign --verify --deep --strict`
   pase. **Si algo falla, no se emite el `.pkg`.**
5. Genera además `dist/NotchBar-<versión>.dmg` arrastrable (app + alias a Aplicaciones + LÉEME) y el
   texto `dist/LÉEME-instalación.txt`.
6. Imprime arquitecturas, firma y **SHA-256** de ambos artefactos.

### Subir la versión antes de empaquetar

El número se lee de `Resources/Info.plist`: `package.sh` toma `CFBundleShortVersionString` para el
nombre del fichero. Actualiza **las dos claves** y vuelve a empaquetar:

```bash
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 0.2.6' Resources/Info.plist
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 8' Resources/Info.plist
./Scripts/package.sh
```

### Con cuenta de desarrollador (firma + notariado)

Hay **dos identidades distintas** y hay que dar las dos:

```bash
NOTCHBAR_SIGN_IDENTITY="Developer ID Application: Tu Nombre (TEAMID)" \
NOTCHBAR_INSTALLER_IDENTITY="Developer ID Installer: Tu Nombre (TEAMID)" \
  ./Scripts/package.sh

xcrun notarytool submit dist/NotchBar-0.2.8.pkg --keychain-profile perfil --wait
xcrun stapler staple dist/NotchBar-0.2.8.pkg
```

### Con certificado propio: permisos que sobreviven a las actualizaciones

La firma *ad-hoc* cambia el cdhash en cada build, y macOS retira Accesibilidad con cada actualización.
Para que no vuelva a pasar, crea una vez en tu Mac un certificado de firma autofirmado:

```bash
./Scripts/make-signing-cert.sh
```

Fabrica «NotchBar Signing» en el llavero de inicio (puede pedir la contraseña del llavero; no
necesita `sudo`). `build.sh` y `package.sh` lo detectan solos y firman con él a partir de ese momento:
el requisito designado pasa a ser el ancla del certificado, y los permisos TCC se conservan entre
versiones. La app sigue sin notariar: Gatekeeper avisará la primera vez en cada Mac igual que antes.

### Firmas *ad-hoc*: qué tiene que saber quien la instale

Al no estar notariada, Gatekeeper avisa la primera vez que se abre el instalador en cada Mac. Tres
salidas, de más cómoda a más manual:

```bash
sudo installer -pkg NotchBar-<versión>.pkg -target /     # a) por terminal, sin pasar el aviso
# b) Ajustes del Sistema → Privacidad y Seguridad → «Abrir de todos modos», y repetir el doble clic
xattr -d com.apple.quarantine ~/Descargas/NotchBar-<versión>.pkg   # c) quitar el aviso al fichero
```

Y una consecuencia de la firma *ad-hoc* que conviene conocer: **cada rebuild revoca el permiso de
Accesibilidad**, porque la firma cambia. Se resuelve volviendo a concederlo o de una vez:

```bash
tccutil reset Accessibility dev.notchbar.app
```

### Nota sobre un mensaje inocuo

`productbuild` imprime cuatro líneas `write: Permission denied` durante el paso 3. No es un fallo: se
produce igual con la app en un SSD externo que en `/tmp` y también sin `--scripts`, y el paquete resultante
pasa todas las comprobaciones del paso 4. Es ruido de la herramienta al leer los xattrs
`com.apple.provenance` que macOS pone solos en cada fichero que crea.

---

## Características

### Cómo se abre y se cierra

- **Puntero sobre la muesca**: se sondea a 30 Hz y se exige un desplazamiento rápido (>800 pt/s) para no
  abrir con el roce accidental; expande a los ~0,30 s de permanencia.
- **Clic en la píldora**: abre el panel. Ningún clic lo fija: el anclaje es solo el botón 📌 del encabezado.
- **Auto-cierre** regulable de 0 a 12 s (o «Nunca»).
- **Atajos globales** grabables en Ajustes → Atajos, registrados vía Carbon (`RegisterEventHotKey`), que
  es la única vía que consume la combinación sin exigir Accesibilidad. El catálogo asignable son ocho
  funciones: abrir/cerrar la píldora, abrir Ajustes, temporizador 5 min, temporizador 25 s, Pomodoro
  25/5, cafeína, limpiar pantalla y bloquear el teclado. Por defecto solo viene asignado abrir Ajustes
  (`⌃⌥,`).
- **Menú de estado** (icono `▁` en la barra): Abrir NotchBar, Ajustes…, Temporizador 25 s, Temporizador
  5 min, Pomodoro 25/5, Salir.
- **Animación** por muelle de segundo orden con cuatro canales independientes (apertura, cierre, hover,
  contenido), perfiles *brisk* / *calm* / *off* y deslizadores de respuesta y amortiguación. Se congela
  sola si el sistema tiene activo *Reducir movimiento* o *Modo de bajo consumo*.
- Los ajustes se releen **en vivo**, sin reiniciar la app.

### Pestañas del panel

| Pestaña | Qué hace |
| --- | --- |
| **Inicio** | Tarjetas de Clima, Temporizador (o Batería si no hay ninguno corriendo) y Avisos. Tocar un aviso abre su app; ✕ lo descarta; «Quitar todos» pide **doble toque** con cuenta atrás. |
| **Temporizador** | Cuenta atrás y Pomodoro 25/5, con isla en cada cambio de fase. Se arranca desde el menú de estado, un atajo o la pestaña Rápidos. |
| **Estante** | Aparcamiento de **archivos e imágenes** copiados. Guarda una copia en `~/Library/Application Support/NotchBar/Shelf` (tope 24, purga a las 24 h). Tocar la miniatura la **vuelve a publicar** en el portapapeles; ✕ borra solo la copia, nunca el original. **Arrastrar archivos a la píldora los mete en el estante.** |
| **Portapapeles** | Historial de **texto** (línea de hasta 120 caracteres) persistido en `clipboard.json`, tope configurable (20 por defecto). Fila = recopiar, ◆ = fijar (los fijados no los expulsa el tope), ✕ = borrar. Sonido «Pop» opcional. |
| **Batería** | Medidor con % y mosaicos SALUD, CICLOS, CARGA/CONSUMO, ADAPTADOR y AUTONOMÍA, leídos del registro `AppleSmartBattery`. |
| **Rápidos** | Palancas de sesión: reloj/temperatura en reposo, avisos de macOS, umbral de batería (±5 en 5), cafeína y bloqueo de teclado con escaleras de minutos y segundos, y acceso a Ajustes. |
| **Agentes** | *Oculta por defecto.* Sesiones por proveedor de IA, racha actual/mejor y registro de eventos con su decisión. |
| **Ajustes** | Rejilla para mostrar/ocultar y reordenar pestañas. Inicio y Ajustes no se pueden ocultar (sin Ajustes, una pestaña escondida por error sería irrecuperable). |
| **Lanzador** | *Oculta por defecto.* Escanea `/Applications`, `/System/Applications` y las Utilidades; tocar lanza y activa. |
| **Concentración** | *Oculta por defecto y sin implementar* (ver Limitaciones). |

### Lo que se ve en la píldora contraída

Sin contenido, la píldora es **exactamente la muesca física** (se mide al sistema); con contenido cuelga
una franja de 14 pt bajo el borde. La prioridad de la línea compacta es: isla > temporizador > (reloj en
reposo + tiempo). La temperatura en reposo aparece solo si hay ciudad configurada. Los módulos
(temporizador / clima / batería) se pueden apagar, y el filtro se aplica en el origen: ocultar no es
tapar.

- **Islas**: notificaciones, mensajes, llamadas y conferencias dentro de la muesca, con icono de app de
  40 pt, título y cuerpo de dos líneas, ondas para llamada entrante y botones de acción. Cola por
  prioridad con preempción y **nunca interrumpe un panel abierto**: se muestra al plegar.
- **Resumen al despertar** la tapa: batería % y hora.
- **HUD de volumen, brillo y Bloq Mayús** dibujados en la propia muesca, con colores invertibles.

### Sensores y datos del sistema

- **CPU** por deltas de `host_processor_info`; **memoria** (activa + enlazada + comprimida); **GPU** por
  `IOAccelerator`; **discos** con la capacidad disponible real.
- **Temperatura** leyendo el user-client `AppleSMC` (claves `Tp09`/`Tp05`/`Tp0C`/`Tp04`, tipo `flt`).
- **Red** por `getifaddrs` sobre las interfaces `en`/`bridge`/`awdl`.
- **Procesos**: los 8 más activos, ordenables por CPU o por energía (peso de *wakeups*), con posibilidad de
  terminarlos (**SIGTERM**, y exige **segundo toque** a los 4 s para no matar por accidente).
- Todo ello sin privilegios, sin *helper* y sin *sandbox*.

### Clima

Open-Meteo **sin API key**, refresco cada 15 min y autocompletado de ciudad con geocodificación en
español; guarda las coordenadas elegidas para no volver a geocodificar ni confundir ciudades homónimas.
Sin ciudad configurada no se hace ninguna petición.

### Avisos espejados

Lee el árbol de Accesibilidad del Centro de notificaciones (sondeo cada 0,25 s) y lo reproduce dentro de
la muesca. Tres modos para el banner nativo: ocultarlo, esperar a que jubile, o dejarlo. Historial de 30
entradas persistido, filtro por app, y detección de apps de mensajes/llamadas/conferencias para darles
isla propia.

### Agentes de IA

- **Detección local** por metadatos (recuento y mtime de `.jsonl`/`.db`), **sin leer credenciales**:
  Claude, Codex, Cursor, Antigravity, Copilot y OpenCode. «En ejecución» si hay archivos de menos de 120 s.
- **Aprobaciones por enganche** (*hook*): isla de `PermissionRequest` con botones **Permitir / Siempre /
  Denegar** y 25 s de ventana; la respuesta viaja por un socket UNIX en el formato público de hooks de
  Claude Code. También isla de fin de turno con el coste, si se activa.
- **Instalador de hooks** escribiendo en `~/.claude/settings.json` (9 eventos) y `~/.codex/hooks.json`
  (8 eventos): es **aditivo**, solo quita lo que él puso y aborta si el JSON es inválido. Botones
  «Montar / Quitar» en Ajustes → Agentes.

### Extras de escritorio

- **Cafeína**: `IOPMAssertion` de tipo *PreventUserIdleDisplaySleep* (visible en `pmset -g assertions`),
  con caducidad opcional en minutos.
- **Limpiar pantalla**: ventanas negras por encima del salvapantallas durante N segundos que atraviesan el
  clic, con **bloqueo de teclado** para poder frotar sin escribir.
- **Ocultar el OSD nativo**: se come las teclas de volumen/brillo y Bloq Mayús y aplica el valor él mismo
  (CoreAudio + `DisplayServicesSetBrightness`).
- **Pestañas en la barra de menus**: un icono de estado por pestaña que la abre ya fijada.
- **Icono en el Dock** conmutable (la app arranca agregada, `LSUIElement`).

### Ajustes

Doce paneles: General, Módulos, Movimiento, Batería, Avisos, Clima, Sistema, Escritorio, Agentes, Atajos,
Permisos y Acerca de. El panel **Permisos** se refresca cada 2 s y dice en vivo lo que falta.

### Permisos que pide

| Permiso | Para qué |
| --- | --- |
| **Accesibilidad** | espejar avisos, suprimir el OSD nativo y las teclas de volumen/brillo, bloquear el teclado al limpiar la pantalla, y leer puntero y avisos del sistema. |
| **Item de arranque** (`SMAppService`) | autorregistro al arrancar, sin *plist* en `~/Library/LaunchAgents`. |

### Datos y desinstalación

- Ajustes: dominio `dev.notchbar.app`. Datos: `~/Library/Application Support/NotchBar`
  (`clipboard.json`, `notifications.json`, `agent-activity.json`, `Shelf/`, `agent-hook.sock`).
- Desinstalar: borrar `/Applications/NotchBar.app` y, si quieres limpiar los datos,
  `defaults delete dev.notchbar.app` y quitar la carpeta de Application Support.

---

## Limitaciones conocidas

Mejor saberlo que descubrirlo:

- **No hay control de música ni «suena ahora».** El módulo se eliminó: `mediaremoted` rechaza a los
  clientes sin el *entitlement* restringido `com.apple.nowplaying.entitlement`, que no se puede obtener
  con firma *ad-hoc*. Las teclas multimedia sí funcionan, pero como supresores del HUD nativo, no como
  reproductor.
- **Concentración** es un *stub*: la pestaña existe pero depende de la API de No Molestar y no está
  implementada.
- **Cuotas remotas de IA** (límites, avisos de reinicio, costes de proveedor): fuera de alcance. Las
  claves existen con sus defectos para no romper nada, pero no hay motor remoto.
- **No se puede arrastrar desde el estante hacia fuera** (el lienzo no genera eventos de ratón de AppKit);
  sí se puede arrastrar hacia dentro.
- **Sin historial de red** (el indicador es instantáneo), **sin HUD de teclas pulsadas**, **sin
  retroiluminación del teclado**, **sin control de ventiladores** (requeriría *helper* privilegiado), **sin
  la rueda radial del lanzador**, **sin items nativos de barra de menus** (batería, calendario, próxima
  reunión) y **sin geolocalización automática del clima**.
- **Sonidos de mecanografía**: declarados, no reproducidos.
- `panelWidth` / `panelHeight` se usan en la geometría pero no tienen control en Ajustes; se editan a mano
  con `defaults write dev.notchbar.app settings.panelWidth -float 912`.
- Usa **API privadas** del sistema (`-[NSScreen _notchFrame]`, `DisplayServicesGetBrightness/SetBrightness`
  vía `dlopen`): funcionan hoy y pueden dejar de funcionar con una actualización de macOS.

---

## Estructura

```
Package.swift              SwiftPM, plataforma macOS 14
Sources/NotchBar/
  App/                     AppDelegate, arranque, item de estado, CLI (--hook-forward, --clean-screen)
  Notch/                   ventana del notch, geometría, layout del panel, píldora, muelle, pestañas
  Content/                 construcción de filas y tarjetas, cola de islas
  Services/                clima, batería, estadísticas, portapapeles, estante, avisos, agentes, HUD, extras
  Settings/                preferencias, ventana y rejilla de ajustes
Resources/                 Info.plist, AppIcon.icns e iconos fuente
Scripts/
  build.sh                 compilar e instalar en local
  package.sh               .pkg + .dmg con autocomprobación
  make-icon.sh             regenerar AppIcon.icns
  verify.sh                suite de verificación visual y de comportamiento
dist/                      artefactos emitidos (solo se publica el .pkg)
```

`Scripts/verify.sh` comprueba las obligaciones de la app contra la instalación
(`NOTCHBAR_APP=/Applications/NotchBar.app ./Scripts/verify.sh`) y escribe su trazabilidad en
`Verification/`. Es costosa y necesita permisos concedidos; no forma parte del build.

## Licencia y origen

Reimplementación propia: sin código ni recursos de terceros, incluidos los iconos (SF Symbols del
sistema) y las cadenas. Los datos meteorológicos proceden de Open-Meteo, que no requiere clave.
