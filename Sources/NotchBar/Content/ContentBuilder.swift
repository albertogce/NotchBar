import AppKit

/// Construye lo que se dibuja a partir del estado de los módulos. El orden de las filas es el de
/// prioridad de la cola (aviso > tiempo > batería > tiempo atmosférico).
enum ContentBuilder {
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("HH:mm")
        return formatter
    }()

    static func build(island: Island?,
                      battery: BatteryStatus?,
                      timer: TimerService.Status?,
                      weather: Weather?,
                      clipboard: [ClipboardService.Item] = [],
                      pinnedCount: Int = 0,
                      shelf: [ShelfService.Entry] = [],
                      shelfBytes: Int64 = 0,
                      notifications: [NotificationMirror.Capture] = [],
                      ai: AIUsageService? = nil,
                      launcher: [LauncherService.Entry] = [],
                      tab: NotchTab = .home,
                      idleClock: Bool = false,
                      idleWeather: Bool = false,
                      noticesArmed: Bool = false,
                      hiddenModules: Set<NotchModule> = []) -> NotchContent {
        var rows: [NotchContent.Row] = []
        if let island {
            rows.append(NotchContent.Row(label: island.title, value: island.detail, fraction: nil))
        }
        if !hiddenModules.contains(.timer), timer?.phase != .idle, let timer {
            rows.append(NotchContent.Row(label: NotchContent.name(for: timer.phase),
                                         value: TimerService.clock(timer.secondsRemaining),
                                         fraction: nil))
        }
        if !hiddenModules.contains(.battery), let battery {
            let suffix = battery.isCharging ? "cargando" : (battery.remainingText.map { "\($0) rest." } ?? "pila")
            rows.append(NotchContent.Row(label: NotchContent.batteryName,
                                         value: "\(battery.percent) % · \(suffix)",
                                         fraction: Double(battery.percent) / 100))
        }
        if !hiddenModules.contains(.weather), let weather {
            rows.append(NotchContent.Row(label: NotchContent.weatherName,
                                         value: "\(weather.temperatureC) ºC · \(weather.description)",
                                         fraction: nil))
        }

        var compact: String?
        if let island {
            compact = island.detail.map { "\(island.title) · \($0)" } ?? island.title
        } else if !hiddenModules.contains(.timer), timer?.phase != .idle, let timer {
            compact = "\(NotchContent.name(for: timer.phase)) \(TimerService.clock(timer.secondsRemaining))"
        } else if idleClock || idleWeather {
            // Lectura de reposo: hora y/o temperatura. Solo salen las partes encendidas y, en el
            // clima, solo si hay lectura (ciudad configurada, petición respondida y módulo visible).
            var parts: [String] = []
            if idleClock { parts.append(clockFormatter.string(from: Date())) }
            if idleWeather, !hiddenModules.contains(.weather), let weather {
                parts.append("\(weather.temperatureC) ºC · \(weather.description)")
            }
            if !parts.isEmpty { compact = parts.joined(separator: "  ") }
        }
        return NotchContent(compact: compact, rows: rows,
                            cards: cards(tab: tab, battery: battery, timer: timer,
                                         weather: weather, clipboard: clipboard,
                                         pinnedCount: pinnedCount, shelf: shelf,
                                         shelfBytes: shelfBytes, notifications: notifications,
                                         noticesArmed: noticesArmed,
                                         ai: ai, launcher: launcher, hiddenModules: hiddenModules),
                            island: islandCard(island))
    }

    /// Cromo de isla: todas las islas usan su propio cromo (medido: el aviso de batería baja de la app
    /// observada es una isla de 550×168 pt, no el panel abierto). El ancho es el que pide el texto, con
    /// el tope medido, y la altura sale de las filas: 168 pt con dos y 180 con tres.
    static func islandCard(_ island: Island?) -> NotchContent.IslandCard? {
        guard let island else { return nil }
        let body = island.body ?? island.detail ?? ""
        let titleWidth = NotchPanelLayout.textWidth(island.title, size: 15, weight: .bold)
        let bodyWidth = NotchPanelLayout.textWidth(body, size: 13, weight: .regular)
        var lines = body.isEmpty ? 1 : min(2, max(1, Int(ceil(bodyWidth / Self.islandTextLimit))))
        // Con pulsadores debajo del cuerpo solo cabe una línea: la segunda atropellaría los botones.
        if !island.actions.isEmpty { lines = min(lines, 1) }
        // Las islas con icono de app llevan reservada la fila del subtítulo, así que arrancan en tres.
        let rows = max(island.actions.isEmpty ? (island.kind.usesAppIcon ? 3 : 2) : 3, 1 + lines)
        let textWidth = min(Self.islandTextLimit, max(titleWidth, bodyWidth))
        return NotchContent.IslandCard(title: island.title, body: body, kind: island.kind,
                                       windowWidth: NotchGeometry.islandWindowWidth(forTextWidth: textWidth),
                                       rows: rows, actions: island.actions)
    }

    /// Ancho de texto que cabe en la isla con su tope de ventana.
    static var islandTextLimit: CGFloat { NotchGeometry.islandTextLimit }

    /// Tarjetas de la pestaña pedida. La de Inicio es el mosaico de lo que hay; las demás se quedan
    /// con su módulo en solitario. Estante y Portapapeles listas lo que de verdad hay dentro, con
    /// filas clicables (H6).
    private static func cards(tab: NotchTab,
                              battery: BatteryStatus?,
                              timer: TimerService.Status?,
                              weather: Weather?,
                              clipboard: [ClipboardService.Item],
                              pinnedCount: Int,
                              shelf: [ShelfService.Entry],
                              shelfBytes: Int64,
                              notifications: [NotificationMirror.Capture] = [],
                              noticesArmed: Bool = false,
                              ai: AIUsageService? = nil,
                              launcher: [LauncherService.Entry] = [],
                              hiddenModules: Set<NotchModule> = []) -> [NotchContent.Card] {
        // Módulo oculto = tarjeta fuera, aunque el servicio siga vivo (el clima se consulta, el
        // temporizador cuenta): «ocultar del notch» no significa «apagar».
        let weatherCard = (hiddenModules.contains(.weather) ? nil : weather).map {
            NotchContent.Card(title: "Clima", symbol: "cloud.sun",
                              primary: "\($0.temperatureC) º", secondary: $0.description)
        }
        var timerCard: NotchContent.Card?
        if !hiddenModules.contains(.timer), let timer, timer.phase != .idle {
            timerCard = NotchContent.Card(title: NotchContent.name(for: timer.phase), symbol: "timer",
                                          primary: TimerService.clock(timer.secondsRemaining),
                                          secondary: timer.phase == .pomodoroWork ? "foco"
                                              : (timer.phase == .pomodoroBreak ? "descanso" : nil))
        }
        let batteryCard = (hiddenModules.contains(.battery) ? nil : battery).map {
            NotchContent.Card(title: "Batería", symbol: "battery.50",
                              primary: "\($0.percent) %",
                              secondary: $0.isCharging ? "cargando" : ($0.remainingText.map { "\($0) restantes" } ?? "con batería"))
        }
        // La pestaña Batería (a petición del usuario, séptima ronda): vista visual — cápsula con el
        // porcentaje y mosaicos de métricas — gobernable desde la rejilla «Pestañas».
        let batteryTabCard = battery.map { status -> NotchContent.Card in
            let d = BatteryDetails.read()
            let gauge = NotchContent.BatteryGauge(
                percent: status.percent,
                isCharging: status.isCharging,
                healthText: d.map { "\($0.healthPercent) %" } ?? "—",
                conditionText: d?.condition ?? "sin datos",
                cyclesText: d.map { String($0.cycleCount) } ?? "—",
                wattsText: d.map { String(format: "%.1f W", abs($0.watts)) } ?? "—",
                adapterText: d?.adapterWatts.map { "\($0) W" } ?? "—",
                remainingText: status.isCharging ? nil : status.remainingText,
                autonomyText: d?.autonomyText ?? (!status.isCharging ? status.remainingText : nil))
            return NotchContent.Card(title: "Batería", symbol: "battery.100",
                                     primary: nil, secondary: nil, gauge: gauge)
        }

        // Las dos pestañas listan lo que de verdad hay dentro: el historial de copias en filas con
        // doble glifo y el estante en una rejilla de miniaturas a ancho completo (quinta ronda).

        // Registro de avisos espejados (H7). La app observada habla de una «Notifications tab» que no
        // está en la barra medida, así que va en Inicio [INF], debajo de las tarjetas de estado.
        let noticesCard = NotchContent.Card(
            title: "Avisos", symbol: "bell",
            primary: notifications.isEmpty ? nil : "\(notifications.count)",
            secondary: notifications.isEmpty ? "Ninguno espejado todavía"
                : noticesArmed ? "Confirma en la última fila para vaciar"
                    : "La ✕ quita esa fila; la última quita todas",
            lines: notifications.prefix(Self.lineLimit - (notifications.isEmpty ? 0 : 1)).map {
                NotchContent.Line(text: Self.fit("\($0.app) · \($0.title)"), mark: "✕", id: $0.id)
            } + (notifications.isEmpty ? [] : [
                NotchContent.Line(text: (noticesArmed ? "Confirma para vaciar ("
                                                      : "Quitar todos (")
                                      + "\(notifications.count))", mark: "✕",
                                  id: Self.clearAllNoticesID)
            ]))

        // Uso de IA (H9). Solo la mitad local: el motor remoto de cuotas está fuera de alcance
        // declarado, así que aquí se lista lo que hay en el disco y lo que pasó por el socket.
        var aiCards: [NotchContent.Card] = []
        if let ai {
            let agents = NotchContent.Card(
                title: "Agentes", symbol: "terminal",
                primary: ai.isEmpty ? nil : "\(ai.providers.count)",
                secondary: ai.isEmpty ? ai.emptyLine : ai.summaryLine,
                lines: ai.providers.prefix(Self.lineLimit).map {
                    NotchContent.Line(text: Self.fit("\($0.name) · \($0.sessions) sesiones · \($0.state)"))
                })
            let streak = NotchContent.Card(title: "Racha", symbol: "flame",
                                           primary: "\(ai.currentStreak) d",
                                           secondary: "Mejor: \(ai.longestStreak) d")
            let log = NotchContent.Card(
                title: "Registro", symbol: "list.bullet",
                primary: ai.activity.isEmpty ? nil : "\(ai.activity.count)",
                secondary: ai.activity.isEmpty ? "Nada pasado por el hook"
                    : "Las peticiones en espera se resuelven en su isla",
                lines: ai.activity.prefix(Self.lineLimit).map {
                    NotchContent.Line(text: Self.fit("\($0.provider) · \($0.event)"),
                                      mark: $0.decision == nil ? nil : "✓", id: $0.id)
                })
            aiCards = [agents, streak, log]
        }

        switch tab {
        case .home: return [weatherCard, timerCard ?? batteryCard, noticesCard].compactMap { $0 }
        case .timer:
            // Solo el temporizador: la batería no pinta nada aquí (quinta ronda del usuario).
            if let timerCard { return [timerCard] }
            return [NotchContent.Card(title: "Temporizador", symbol: "timer", primary: nil,
                                      secondary: "Ningún temporizador en curso.")]
        case .settings: return settingsCards()
        case .quick: return quickCards()
        case .battery:
            if let batteryTabCard { return [batteryTabCard] }
            return [NotchContent.Card(title: "Batería", symbol: "battery.100", primary: nil,
                                      secondary: "Sin batería: equipo de sobremesa o sin datos.")]
        case .shelf:
            // Una única tarjeta a ancho completo con miniaturas: tocar la celda devuelve el archivo
            // al portapapeles y la ✕ de la esquina quita la entrada (nunca el original).
            let grid = NotchContent.Card(
                title: "Estante", symbol: "shippingbox",
                primary: shelf.isEmpty ? nil
                    : "\(shelf.count) · \(ByteCountFormatter.string(fromByteCount: shelfBytes, countStyle: .file))",
                secondary: shelf.isEmpty
                    ? "Arrastra un archivo a la píldora, o copia uno, y aparecerá aquí."
                    : "Toca una miniatura para devolverla al portapapeles",
                cells: shelf.map {
                    NotchContent.Cell(id: $0.id, title: Self.fit($0.name, width: 92),
                                      symbol: $0.symbol, thumb: Self.thumbnail(for: $0))
                })
            return [grid]
        case .clipboard:
            // Historial único: las fijadas primero, dentro de la misma lista (quinta ronda). La fila
            // devuelve la copia, el ◆ la fija/suelta y la ✕ la borra.
            let ordered = clipboard.filter { $0.pinned } + clipboard.filter { !$0.pinned }
            let unified = NotchContent.Card(
                title: "Copias", symbol: "list.clipboard",
                primary: clipboard.isEmpty ? nil : "\(clipboard.count)",
                secondary: clipboard.isEmpty ? "Aún no hay copias"
                    : "\(pinnedCount) fijada(s) · toca la fila para volver a copiarla",
                lines: ordered.prefix(Self.lineLimit).map {
                    NotchContent.Line(text: Self.fit($0.text, width: Self.fullTextWidth),
                                      mark: $0.pinned ? "◆" : "○", mark2: "✕", id: $0.id)
                })
            return [unified]
        case .aiUsage: return aiCards
        case .launcher:
            let apps = NotchContent.Card(
                title: "Aplicaciones", symbol: "rocket",
                primary: launcher.isEmpty ? nil : "\(launcher.count)",
                secondary: launcher.isEmpty ? "Aún no se ha leído /Applications"
                    : "Toca una fila para abrir la app",
                lines: launcher.prefix(Self.lineLimit).map {
                    NotchContent.Line(text: Self.fit($0.name), id: $0.id)
                })
            let how = NotchContent.Card(
                title: "Cómo entra", symbol: "info.circle",
                primary: nil,
                secondary: "La lista sale de /Applications y /System/Applications. "
                    + "La rueda radial de la app observada queda fuera de alcance.")
            return [apps, how]
        case .focus:
            return [NotchContent.Card(title: "Concentración", symbol: "moon",
                                      primary: nil,
                                      secondary: "Este módulo depende de la API de No Molestar, "
                                          + "que queda fuera del alcance declarado.")]
        }
    }

    /// Filas que caben dentro de una tarjeta de 149 pt con título y cabecera.
    static let lineLimit = 5
    /// Identificador de la fila «Quitar todos» de la tarjeta de Avisos. Los `id` de aviso son el
    /// `AXIdentifier` que publica el Centro de notificaciones (UUID del aviso e identificador de
    /// bundle), así que ninguno puede confundirse con esta cadena.
    static let clearAllNoticesID = "avisos:todos"

    /// Texto que cabe en una fila de tarjeta a ancho completo (una sola columna): el cuerpo de 832 pt
    /// menos los márgenes y las dos zonas de glifo.
    static let fullTextWidth: CGFloat = 700

    // MARK: - Ajustes dentro del panel (quinta ronda)

    /// Ajustes mínimos sin abrir la ventana: la rejilla de pestañas. Las filas rápidas vivieron aquí
    /// hasta la séptima ronda, que pedieron su propia pestaña («Rápidos», a petición del usuario).
    private static func settingsCards() -> [NotchContent.Card] {
        let prefs = Preferences()
        let tabsCard = NotchContent.Card(
            title: "Pestañas", symbol: "square.grid.2x2",
            primary: nil,
            secondary: "Toca una pestaña para mostrarla u ocultarla en la barra",
            cells: NotchTab.allCases.filter { $0 != .home && $0 != .settings }.map {
                NotchContent.Cell(id: "tab.\($0.rawValue)", title: $0.title, symbol: $0.symbol,
                                  on: prefs.tabVisible($0))
            },
            cellStyle: .tabs)
        return [tabsCard]
    }

    /// Pestaña Rápidos (séptima ronda): dos tarjetas a media anchura para que cada fila vaya holgada
    /// —icono, rótulo, valor grueso y chapa de conmutador o glifos +/−—. Los `id` son los mismos que
    /// ya despachaba `quickSetting`, así que el controlador no cambia.
    private static func quickCards() -> [NotchContent.Card] {
        let prefs = Preferences()
        let pill = NotchContent.Card(
            title: "Píldora", symbol: "capsule",
            primary: nil, secondary: nil,
            lines: [
                .init(text: "Reloj en la píldora", id: "idleClock", symbol: "clock",
                      on: prefs.idleClockEnabled),
                .init(text: "Tiempo en la píldora", id: "idleWeather", symbol: "cloud.sun",
                      on: prefs.idleWeatherEnabled),
                .init(text: "Popups de macOS", id: "suppressOSD", symbol: "bell.slash",
                      on: prefs.suppressNativeOSD),
                .init(text: "Aviso de batería baja", mark: "+", mark2: "−", id: "threshold",
                      symbol: "battery.25", value: "\(prefs.lowBatteryThreshold) %"),
            ])
        let session = NotchContent.Card(
            title: "Sesión", symbol: "hourglass",
            primary: nil, secondary: nil,
            lines: [
                .init(text: "Pantalla despierta", mark: "+", mark2: "−", id: "caffeine",
                      symbol: "sun.max", value: caffeineLabel(prefs.caffeineMinutes),
                      on: prefs.caffeineActive),
                .init(text: "Bloquear teclado", mark: "+", mark2: "−", id: "keyLock",
                      symbol: "keyboard", value: "\(prefs.cleanScreenSeconds) s",
                      on: KeyboardLockService.shared.isLocked),
                .init(text: "Ventana de ajustes…", mark: "↗", id: "openSettings",
                      symbol: "gearshape"),
            ])
        return [pill, session]
    }

    /// Escala de la cafeína con plazo en la fila rápida; 0 es sin límite.
    static let caffeineLadder = [0, 5, 10, 15, 30, 45, 60, 90, 120]

    /// Escala del plazo de bloqueo de teclado, en segundos: el usuario pidió 20–30 como norma.
    static let secondsLadder = [10, 20, 30, 45, 60, 90, 120]

    static func caffeineLabel(_ minutes: Int) -> String {
        minutes == 0 ? "sin límite" : "\(minutes) min"
    }

    /// Sube o baja un peldaño de la escala sin salir de ella.
    static func stepped(in ladder: [Int], _ value: Int, up: Bool) -> Int {
        guard let index = ladder.firstIndex(of: value) else {
            return up ? ladder.first(where: { $0 > value }) ?? ladder[ladder.count - 1]
                      : ladder.last(where: { $0 < value }) ?? ladder[0]
        }
        return ladder[min(max(index + (up ? 1 : -1), 0), ladder.count - 1)]
    }

    static func steppedCaffeine(_ minutes: Int, up: Bool) -> Int {
        stepped(in: caffeineLadder, minutes, up: up)
    }

    // MARK: - Miniaturas del estante

    /// Miniaturas ya generadas, por ruta: el estante como mucho tiene 24 entradas y generar el PNG
    /// en cada redibujo se notaría.
    private static var thumbCache: [String: Data] = [:]

    /// PNG reducido de la entrada: la imagen del archivo si lo es, y si no el icono que el sistema
    /// le asigna centrado en un lienzo transparente. `Data` y no `NSImage` porque `NotchContent` es
    /// `Equatable` y se compara entero.
    private static func thumbnail(for entry: ShelfService.Entry) -> Data? {
        if let cached = thumbCache[entry.storedPath] { return cached }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        var png: Data?
        if ["png", "jpg", "jpeg", "heic", "gif", "tiff", "bmp"].contains(ext),
           let image = NSImage(contentsOfFile: entry.storedPath) {
            png = scaledPNG(image, maxDimension: 208)
        }
        if png == nil {
            png = iconPNG(NSWorkspace.shared.icon(forFile: entry.storedPath))
        }
        guard let png else { return nil }
        thumbCache[entry.storedPath] = png
        return png
    }

    /// Dibuja sobre un `NSBitmapImageRep` y devuelve el PNG. Con `lockFocus` no vale: el `NSImage`
    /// resultante no da `bestRepresentation` fuera de una ventana y la miniatura salía nil
    /// (queja de campo: el estante se veía sin miniaturas).
    private static func bitmapPNG(_ size: CGSize, _ draw: () -> Void) -> Data? {
        guard size.width > 0, size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private static func scaledPNG(_ image: NSImage, maxDimension: CGFloat) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(),
                          height: (image.size.height * scale).rounded())
        return bitmapPNG(size) { image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Icono del sistema (32 pt nominales, aunque suele traer representaciones mayores): se dibuja
    /// a 96 pt centrado en el lienzo de la celda para que el relleno proporcional no lo deforme.
    private static func iconPNG(_ icon: NSImage) -> Data? {
        let canvas = CGSize(width: 208, height: 124)
        let side: CGFloat = 96
        return bitmapPNG(canvas) {
            icon.draw(in: CGRect(x: (canvas.width - side) / 2, y: (canvas.height - side) / 2,
                                 width: side, height: side))
        }
    }

    /// Recorta el texto de una fila a lo que se puede dibujar sin que salga de la tarjeta.
    private static func fit(_ text: String,
                            width: CGFloat = NotchPanelLayout.listTextWidth) -> String {
        guard NotchPanelLayout.textWidth(text, size: 11, weight: .regular) > width else { return text }
        var characters = Array(text)
        while characters.count > 1,
              NotchPanelLayout.textWidth(String(characters) + "…", size: 11, weight: .regular) > width {
            characters.removeLast()
        }
        return String(characters) + "…"
    }

    private static func ago(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 3600 { return "\(max(1, seconds / 60)) min" }
        if seconds < 86_400 { return "\(seconds / 3600) h" }
        return "\(seconds / 86_400) d"
    }
}

extension NotchContent {
    /// Ancho de la píldora en reposo necesario para la línea compacta, con el mismo tipo de letra
    /// que usa la máscara (`size 10, medium`) más el margen de las orejas.
    var restingWidth: CGFloat? {
        guard let compact, !compact.isEmpty else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
        ]
        let text = NSAttributedString(string: compact, attributes: attributes).size().width
        return ceil(text) + 24
    }
}
