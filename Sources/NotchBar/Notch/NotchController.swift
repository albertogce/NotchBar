import AppKit
import SwiftUI

/// Controla la ventana del notch: geometría, estados, apertura por puntero/clic y muelle de ancho.
final class NotchController: NSObject {
    /// Retardos del estado de entrada. La app observada los expone como ajustes sin valor por
    /// defecto grabado, así que estos son propios y están declarados [INF] en SPEC.md.
    private static let hoverDelay: TimeInterval = 0.10
    private static let expandDwell: TimeInterval = 0.30
    private static let closeDamping: TimeInterval = 0.12
    /// Reposo sobre el botón de la aguja antes de que salga el flyout (medido ≈0,8 s).
    private static let statsDwell: TimeInterval = 0.8

    private let panel = NotchPanel()
    private let prefs: Preferences
    private let monitor = PointerMonitor()
    private let queue = ContentQueue()
    private let battery: BatteryService
    private let timers = TimerService()
    private let weather = WeatherService()
    private let shelf: ShelfService
    private let clipboard: ClipboardService
    private let notifications: NotificationMirror
    private let stats = SystemStatsService()
    private let aiUsage: AIUsageService
    private let agentHook: AgentHookSocket
    private let hud = HUDService()
    private let caffeine = CaffeineService()
    private let cleanScreen = CleanScreenOverlay.shared
    private let menuBarTabs = MenuBarTabs()
    private let launcher = LauncherService()
    private(set) var geometry: NotchGeometry
    private(set) var state: NotchState = .collapsed
    private(set) var isPinned = false
    /// Flyout abierto (H8) y si el usuario lo fijó con un clic. En la app observada solo vivía mientras
    /// el puntero descansaba sobre la aguja y lo que no cabía en la tarjeta no se veía; aquí el clic lo
    /// deja puesto, que es lo único que permite leer el listado entero ([MED-H15]).
    private var flyoutButton: NotchHeaderButton?
    private var flyoutSticky = false
    private var flyoutDwellWork: DispatchWorkItem?
    private var flyoutLeaveWork: DispatchWorkItem?
    /// «Quitar todos» de la tarjeta de Avisos va armado: el primer toque avisa y el segundo vacía, para
    /// que un deslizamiento no borre el registro entero.
    private var noticesClearArmed = false
    private var noticesClearWork: DispatchWorkItem?
    /// Cierre de un proceso del listado, con el mismo armado que «Quitar todos»: el primer toque arma
    /// la fila y el segundo manda la SIGTERM.
    private var killArmed: (pid: pid_t, name: String)?
    private var killDisarmWork: DispatchWorkItem?
    /// Pestaña del panel expandido; sobrevive entre aperturas en `settings.lastTab`.
    private(set) var tab: NotchTab = .home

    private var content = NotchContent()
    private var canvas: NotchCanvasView?
    private var liveTimer: Timer?
    private var lastReading = PointerMonitor.Reading()
    private var islandWork: DispatchWorkItem?
    /// HUD visible ahora mismo y su plazo medido de nivel; entra y sale en un solo cuadro.
    private var hudCard: NotchContent.HUDCard?
    private var hudWork: DispatchWorkItem?
    /// Firma de la barra de pestañas para no recrear `NSStatusItem` en cada retoque de ajustes.
    private var menuBarSignature = ""

    private var hosting: NSHostingView<AnyView>?
    private var spring: SpringValue
    private var ticker: Timer?
    private var lastTick: TimeInterval = 0
    private var activeMotion = NotchMotion.open
    private var hoverWork: DispatchWorkItem?
    private var dwellWork: DispatchWorkItem?
    private var leaveWork: DispatchWorkItem?
    private var autoCollapseWork: DispatchWorkItem?
    private var observerTokens: [NSObjectProtocol] = []
    /// Candado del resumen al despertar: los flancos de sistema y de pantallas llegan juntos.
    private var lastWakeSummary: Date?
    /// Última firma de preferencias vista por el sondeo, para detectar escrituras de otro proceso.
    private var lastHotSignature = ""
    private var prefsPoll: Timer?

    init(screen: NSScreen, prefs: Preferences = Preferences()) {
        self.prefs = prefs
        self.geometry = NotchGeometry.measure(for: screen, index: Self.index(of: screen), prefs: prefs)
        self.spring = SpringValue(self.geometry.collapsedWidth)
        self.battery = BatteryService(threshold: prefs.lowBatteryThreshold)
        let shelf = ShelfService(prefs: prefs)
        self.shelf = shelf
        self.clipboard = ClipboardService(prefs: prefs, shelf: shelf)
        self.notifications = NotificationMirror(prefs: prefs)
        self.aiUsage = AIUsageService(prefs: prefs)
        self.agentHook = AgentHookSocket(directory: AgentHookSocket.containerDirectory())
        self.tab = NotchTab.stored(prefs.lastTabRaw)
        super.init()
        let bar = prefs.barTabs()
        if !bar.contains(tab) { tab = .home }
        logBar(bar)
        prefs.cachePhysicalNotch(geometry)
        buildContent()
        applyFrame()
        panel.orderFrontRegardless()
        installObservers()
        startPreferencePoll()
        monitor.start { [weak self] in self?.hoverRegion ?? .zero }
        monitor.onReading = { [weak self] reading in self?.handle(reading) }
        startModules()
    }

    var frame: NSRect { panel.frame }

    deinit {
        monitor.stop()
        clipboard.stop()
        queue.stop()
        battery.stop()
        stats.stop()
        weather.stop()
        aiUsage.stop()
        agentHook.stop()
        hud.stop()
        caffeine.set(false)
        cleanScreen.hide()
        KeyboardLockService.shared.unlock()
        menuBarTabs.removeAll()
        prefsPoll?.invalidate()
        liveTimer?.invalidate()
        ticker?.invalidate()
        observerTokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
    }

    /// Índice de pantalla usado en la clave de caché. En la app observada la clave es 1-based
    /// (`1-1920x1243`), así que se traslada aquí el índice 0-based de `NSScreen.screens`.
    private static func index(of screen: NSScreen) -> Int {
        (NSScreen.screens.firstIndex(of: screen) ?? -1) + 1
    }

    // MARK: - Contenido

    private func buildContent() {
        let canvas = NotchCanvasView(frame: NSRect(origin: .zero, size: panel.frame.size))
        canvas.autoresizingMask = [.width, .height]
        canvas.registerForDraggedTypes([.fileURL])
        canvas.onFilesEntered = { [weak self] in self?.openShelfForStaging() }
        canvas.onFilesDropped = { [weak self] urls in
            self?.shelf.stage(urls, reason: "arrastrados a la píldora")
        }
        let hosting = NSHostingView(rootView: AnyView(pillView()))
        hosting.frame = canvas.bounds
        hosting.autoresizingMask = [.width, .height]
        canvas.addSubview(hosting)
        panel.contentView = canvas
        self.canvas = canvas
        self.hosting = hosting
    }

    /// Botones de la cabecera que se dibujan, en el orden medido de izquierda a derecha.
    private var headerButtons: [NotchHeaderButton] {
        var buttons: [NotchHeaderButton] = []
        if prefs.batteryButtonEnabled, battery.status != nil { buttons.append(.battery) }
        if prefs.statsButtonEnabled {
            buttons.append(.stats)
            buttons.append(.processes)
        }
        buttons.append(.pin)
        return buttons
    }

    private func pillView() -> NotchPillView {
        NotchPillView(geometry: geometry, state: state, content: content, tab: tab,
                      barTabs: prefs.barTabs(),
                      header: headerButtons, isPinned: isPinned,
                      islandIcon: queue.presented?.icon,
                      reverseHUD: prefs.reverseHUDColors)
    }

    private func render() {
        hosting?.rootView = AnyView(pillView())
    }

    /// Reconstruye el contenido a partir de los módulos. Devuelve `true` si ha cambiado algo visible.
    @discardableResult
    private func refreshContent() -> Bool {
        // Los módulos ocultos en Ajustes se filtran en ContentBuilder, en la fuente: así desaparecen
        // a la vez de la línea compacta, de las filas y de las tarjetas.
        var next = ContentBuilder.build(island: queue.presented,
                                       battery: battery.status,
                                       timer: timers.status,
                                       weather: weather.current,
                                       clipboard: clipboard.items,
                                       pinnedCount: clipboard.pinnedCount,
                                       shelf: shelf.entries,
                                       shelfBytes: shelf.totalBytes,
                                       notifications: notifications.history,
                                       ai: aiUsage,
                                       launcher: launcher.entries,
                                       tab: tab,
                                       idleClock: prefs.idleClockEnabled,
                                       idleWeather: prefs.idleWeatherEnabled,
                                       noticesArmed: noticesClearArmed,
                                       hiddenModules: prefs.hiddenModules)
        next.batteryChip = headerButtons.contains(.battery) ? batteryChip() : nil
        next.stats = flyoutButton.flatMap { flyoutBlock(for: $0) }
        next.hud = hudCard
        // El aviso transitorio lo pone y lo retira `flash(_:)`; un refresco no debe borrarlo.
        next.notice = content.notice
        guard next != content else {
            if state == .island, next.island == nil { collapse() }
            return false
        }
        let previousWidth = targetWidth
        content = next
        NSLog("%@", "[NotchBar] contenido: «\(next.compact ?? "—")» pestaña=\(tab.rawValue) "
            + "filas=\(next.rows.count) tarjetas=\(next.cards.count) ancho=\(Int(targetWidth))")
        render()
        if state == .hud {
            if targetWidth != previousWidth { snapFrame() }
        } else if (state == .collapsed || state == .island), targetWidth != previousWidth {
            aim(motion: prefs.motion(for: .content))
        }
        return true
    }

    // MARK: - Flyout de estadísticas (H8)

    private func batteryChip() -> NotchContent.BatteryChip? {
        guard let status = battery.status else { return nil }
        return NotchContent.BatteryChip(percent: status.percent, charging: status.isCharging)
    }

    /// Filas del flyout, en el orden medido, con la clasificación activa de procesos.
    private func flyoutBlock(for button: NotchHeaderButton) -> NotchContent.Stats? {
        // El ranking se relea aquí y no solo al arrancar: un cambio desde Ajustes se nota sin reiniciar.
        if stats.ranking != prefs.statsProcessRanking {
            stats.ranking = prefs.statsProcessRanking
            stats.sample()
        }
        guard let snapshot = stats.snapshot else { return nil }
        let (meters, processes) = snapshot.rows()
        return NotchContent.Stats(flyout: button, meters: meters, processes: processes,
                                  ranking: stats.ranking, armedKill: killArmed?.pid)
    }

    /// Rectángulo de la tarjeta que llamaría `button`, para saber si el puntero está dentro de ella.
    private func flyoutCard(for button: NotchHeaderButton, in layout: NotchPanelLayout) -> CGRect? {
        guard let snapshot = stats.snapshot else { return nil }
        let (meters, processes) = snapshot.rows()
        return layout.flyoutPlacement(for: button, meters: meters, processes: processes,
                                      ranking: stats.ranking)?.card
    }

    private func panelLayout() -> NotchPanelLayout {
        NotchPanelLayout(size: panel.contentView?.bounds.size ?? .zero, geometry: geometry, tab: tab,
                         cards: content.cards.count, header: headerButtons, tabs: prefs.barTabs())
    }

    /// El flyout se abre con el puntero quieto sobre su botón (medido: ≈0,8 s) y se mantiene mientras
    /// el puntero esté dentro de la tarjeta. Si un clic lo fijó, el puntero ya no manda: se cierra con
    /// otro clic.
    private func trackFlyoutHover(local point: CGPoint) {
        guard state.isPanel else { cancelFlyout(); return }
        if flyoutSticky { return }
        let layout = panelLayout()
        let overButton: NotchHeaderButton? = layout.header.first {
            ($0.id == .stats || $0.id == .processes) && $0.rect.contains(point)
        }?.id
        // El sondeo llega 30 veces por segundo: las esperas se programan **una** vez y se anulan al
        // salir, si no cada lectura cancelaría la cuenta atrás anterior y el flyout no se abriría.
        if let current = flyoutButton {
            if overButton == current || flyoutCard(for: current, in: layout)?.contains(point) == true {
                cancel(flyoutLeaveWork)
                flyoutLeaveWork = nil
                return
            }
            guard flyoutLeaveWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.flyoutLeaveWork = nil
                self.setFlyout(nil)
            }
            flyoutLeaveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDamping, execute: work)
            return
        }
        guard let target = overButton else {
            cancel(flyoutDwellWork)
            flyoutDwellWork = nil
            return
        }
        guard flyoutDwellWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.isPanel else { return }
            self.flyoutDwellWork = nil
            self.setFlyout(target)
        }
        flyoutDwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.statsDwell, execute: work)
    }

    private func setFlyout(_ next: NotchHeaderButton?, sticky: Bool = false) {
        guard next != flyoutButton || sticky != flyoutSticky else { return }
        if next != .processes {
            cancel(killDisarmWork)
            killDisarmWork = nil
            killArmed = nil
        }
        flyoutButton = next
        flyoutSticky = next == nil ? false : sticky
        NSLog("[NotchBar] flyout \(next.map { "\($0)" } ?? "cerrado")"
            + "\(flyoutSticky ? " (fijado por clic)" : "")")
        if next != nil {
            stats.sample()
            if let snapshot = stats.snapshot {
                let (meters, processes) = snapshot.rows()
                NSLog("[NotchBar] flyout: \(meters.count) medidas, \(processes.count) procesos, "
                    + "ranking=\(stats.ranking)")
            }
        }
        refreshContent()
        render()
    }

    private func cancelFlyout() {
        cancel(flyoutDwellWork)
        flyoutDwellWork = nil
        cancel(flyoutLeaveWork)
        flyoutLeaveWork = nil
        if flyoutButton != nil { setFlyout(nil) }
    }

    /// Punto del lienzo desde una coordenada de pantalla; nulo si la ventana no está lista.
    private func localPoint(_ screenPoint: CGPoint) -> CGPoint? {
        guard let canvas = panel.contentView else { return nil }
        return canvas.convert(panel.convertPoint(fromScreen: screenPoint), from: nil)
    }

    // MARK: - HUD de nivel (H10)

    /// Muestra el HUD en un solo cuadro, tiene el nivel 1,6 s (medido) y lo retira en otro: sin
    /// muelle de entrada ni cola de salida, que es el efecto de «se amplía y se difumina» de la
    /// queja de campo. Solo sale con la barra en reposo: un panel abierto o una isla tienen
    /// prioridad y no se interrumpen.
    private func showHUD(_ reading: HUDService.Reading) {
        guard state == .collapsed || state == .hud else { return }
        cancel(hudWork)
        let heights = geometry.hudHeights(for: reading.kind)
        hudCard = NotchContent.HUDCard(kind: reading.kind, title: reading.kind.title,
                                       fraction: reading.fraction, note: reading.title,
                                       windowHeight: heights.window, bodyHeight: heights.body)
        refreshContent()
        if state != .hud {
            transition(to: .hud, motion: prefs.motion(for: .open))
        } else {
            snapFrame()
        }
        // Redondeo, no truncamiento: el escalar de CoreAudio viene con ruido flotante (medido:
        // ajustar a 45 devuelve 0,44999996 y a 63 devuelve 0,62999994), y `Int(... * 100)` sin
        // redondear anotaba 44 y 62, un punto por debajo de lo que se ve en pantalla.
        NSLog("[NotchBar] HUD \(reading.kind) nivel=\(Int(((reading.fraction ?? 0) * 100).rounded()))")
        let finish = DispatchWorkItem { [weak self] in self?.finishHUD() }
        hudWork = finish
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchGeometry.hudVisibleTime, execute: finish)
    }

    /// Retira el HUD en el acto (clic sobre él o plazo cumplido) y deja paso a un aviso en cola.
    private func finishHUD() {
        cancel(hudWork)
        hudWork = nil
        hudCard = nil
        if state == .hud {
            transition(to: .collapsed, motion: prefs.motion(for: .close), snap: true)
            refreshContent()
        }
        if let next = queue.presented,
           (queue.presentedDeadline ?? Date.distantFuture) > Date() {
            showIsland(next, requeue: false)
        }
    }

    /// Elige pestaña desde la barra del sistema y abre el panel fijado en ella.
    private func open(tab next: NotchTab) {
        tab = next
        prefs.setLastTab(next.rawValue)
        if next == .launcher { launcher.scan() }
        refreshContent()
        isPinned = true
        if state != .expanded {
            transition(to: .expanded, motion: prefs.motion(for: .open))
        } else {
            render()
        }
        NSLog("[NotchBar] barra del sistema: pestaña \(next.rawValue)")
    }

    // MARK: - Módulos

    private func startModules() {
        queue.onChange = { [weak self] _ in self?.refreshContent() }
        queue.start()

        battery.setThreshold(prefs.lowBatteryThreshold)
        battery.onUpdate = { [weak self] _ in self?.refreshContent() }
        battery.onIsland = { [weak self] island in self?.present(island) }
        battery.start()

        timers.onUpdate = { [weak self] _ in self?.refreshContent() }
        timers.onIsland = { [weak self] island in self?.present(island) }

        weather.onUpdate = { [weak self] _ in self?.refreshContent() }
        weather.setCity(prefs.weatherCity, coords: prefs.weatherCoords)

        notifications.onIsland = { [weak self] island in self?.present(island) }
        notifications.onChange = { [weak self] _ in self?.refreshContent() }
        notifications.start()

        clipboard.onChange = { [weak self] in self?.refreshContent() }
        clipboard.start()
        shelf.onChange = { [weak self] _ in self?.refreshContent() }

        stats.ranking = prefs.statsProcessRanking
        stats.onUpdate = { [weak self] _ in
            guard let self, self.flyoutButton != nil else { return }
            self.refreshContent()
        }

        // Hook de agentes (H9): el socket decodifica, el servicio decide qué isla sale y guarda el
        // registro. La escucha solo arranca si el usuario tiene los avisos de agente encendidos.
        aiUsage.onIsland = { [weak self] island in self?.present(island) }
        aiUsage.onUpdate = { [weak self] in
            guard let self else { return }
            self.refreshContent()
            if self.state == .collapsed { self.aim(motion: self.prefs.motion(for: .content)) }
        }
        agentHook.onEvent = { [weak self] event, reply in
            guard let self else { return }
            DispatchQueue.main.async { self.aiUsage.ingest(event, reply: reply) }
        }
        agentHook.onAbandon = { [weak self] event in
            guard let self else { return }
            DispatchQueue.main.async {
                self.aiUsage.abandon(provider: event.provider, kind: event.kind)
                // La petición caducó sin decisión: si su isla sigue delante, se retira.
                if self.queue.presented?.kind == .agentPermission {
                    self.queue.dropPresented()
                    self.collapse()
                }
            }
        }
        aiUsage.start()
        if prefs.aiAgentActivity || prefs.aiAgentApprovals { agentHook.start() }

        // HUD de nivel (H10): el servicio solo avisa cuando el nivel cambia de verdad y el
        // controlador decide si ese HUD está encendido por su clave isomorfa.
        hud.isEnabled = { [weak self] kind in
            guard let prefs = self?.prefs else { return false }
            switch kind {
            case .volume: return prefs.volumeHUDEnabled
            case .brightness: return prefs.brightnessHUDEnabled
            case .capsLock: return prefs.capsLockHUDEnabled
            case .keyboardBacklight: return prefs.keyboardBacklightHUDEnabled
            case .keystroke: return prefs.keystrokeHUDEnabled
            }
        }
        hud.onShow = { [weak self] reading in self?.showHUD(reading) }
        if prefs.volumeHUDEnabled || prefs.brightnessHUDEnabled || prefs.capsLockHUDEnabled {
            hud.start()
        }
        MediaKeys.shared.isEnabled = prefs.suppressNativeOSD

        // Cafeína: el estado vive en una clave propia [INF]; el aviso breve es el mismo cromo de isla.
        caffeine.onChange = { [weak self] on in
            guard let self else { return }
            self.prefs.setCaffeineActive(on)
            self.present(Island(kind: .caffeineOn,
                                title: on ? "Cafeína activada" : "Cafeína desactivada",
                                detail: on
                                    ? (self.prefs.caffeineMinutes > 0
                                       ? "Se apaga en \(self.prefs.caffeineMinutes) min"
                                       : "La pantalla no se apaga sola")
                                    : "Vuelve el reposo normal",
                                ttl: 3))
        }
        caffeine.set(prefs.caffeineActive, minutes: prefs.caffeineMinutes)

        // Pestañas en la barra del sistema, con la lista de `settings.menubar.tabs`.
        menuBarTabs.onSelect = { [weak self] tab in self?.open(tab: tab) }
        applyMenuBar()

        launcher.scan()
        cleanScreen.onEnd = { NSLog("[NotchBar] cortina retirada") }

        // Bloqueo de teclado sin cortina (fila rápida): aviso al empezar y al liberar.
        KeyboardLockService.shared.onState = { [weak self] on in
            NSLog("[NotchBar] bloqueo de teclado: \(on ? "activado" : "liberado")")
            self?.flash(on ? "Teclado bloqueado" : "Teclado liberado")
            self?.refreshContent()
            self?.render()
        }

        // Un solo repaso por segundo: mantiene vivo el contador y el progreso de la pista.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshLive() }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    private func refreshLive() {
        let timerAlive = timers.status.phase != .idle
        guard state.showsWideChrome || timerAlive || queue.presented != nil else { return }
        refreshContent()
    }

    /// Filtro de avisos: los de carga están apagados por defecto, igual que en la evidencia
    /// (`settings.chargingNotificationEnabled = 0`). Todos los demás salen en su isla: medido con
    /// `Scripts/probe-lowbattery-notchy.sh`, el aviso de batería baja de la app observada es un cromo
    /// de 550×168 pt, **no** el panel abierto.
    private func present(_ island: Island) {
        if !prefs.chargingNotificationEnabled,
           island.kind == .charging || island.kind == .batteryFull || island.kind == .unplugged {
            return
        }
        showIsland(island)
    }

    /// Resumen al despertar (H12): porcentaje de batería y hora actual, como pide el uso diario con la
    /// tapa. La hora sale del formato corto del sistema para no inventar una tipografía propia.
    private func wakeSummary() {
        guard prefs.batteryBannerOnWake, let status = battery.status else { return }
        let now = Date.now
        if let last = lastWakeSummary, now.timeIntervalSince(last) < 2 { return }
        lastWakeSummary = now
        let clock = now.formatted(date: .omitted, time: .shortened)
        let charge = status.isCharging ? "cargando"
            : (status.remainingText.map { "\($0) restantes" } ?? "con batería")
        NSLog("[NotchBar] despertar: batería \(status.percent) % a las \(clock)")
        present(Island(kind: .wakeSummary,
                       title: "Batería \(status.percent) %",
                       detail: "\(clock) · \(charge)",
                       ttl: 4))
    }

    /// Isla de aviso: cromo propio y **no interrumpe un panel ya abierto** — medido en la app
    /// observada, que deja el aviso en cola y lo presenta al plegar (`evidence/island-notification-live.txt`).
    private func showIsland(_ island: Island, requeue: Bool = true) {
        // A la cola entra siempre, aunque el panel esté abierto: si no, el aviso se pierde y no hay
        // nada que presentar al plegar.
        if requeue { queue.enqueue(island) }
        // Con el panel abierto no se presenta: se queda en cola y sale al plegar. Sobre otra isla sí
        // se sustituye (la cola ya habrá decidido cuál manda) y se reinicia su cuenta atrás.
        guard state == .collapsed || state == .island else { return }
        let remaining = requeue ? (island.ttl ?? 9)
            : max(1, queue.presentedDeadline?.timeIntervalSince(Date()) ?? (island.ttl ?? 9))
        transition(to: .island, motion: prefs.motion(for: .open))
        if state == .island { refreshContent() }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .island else { return }
            self.collapse()
        }
        cancel(islandWork)
        islandWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    // MARK: - Geometría y muelle

    /// Zona que cuenta como «encima del notch». En reposo es la banda de la barra más unos puntos
    /// por debajo; abierta, todo el panel.
    private var hoverRegion: NSRect {
        guard let screen = panel.screen ?? NSScreen.main else { return .zero }
        // Un punto más de alto en los dos casos: el cromo pega su borde superior al de la pantalla y
        // en la fila superior del todo `NSEvent.mouseLocation` devuelve justo `screen.frame.maxY`
        // (medido: cg_y=0 → 1243,000), que `NSRect.contains` excluye. Sin ese punto el puntero
        // aparcado contra el borde —lo que hace un gesto rápido— no entraba nunca en reposo y, ya
        // abierto, salía y entraba 30 veces por segundo (medido: el ancho oscilaba 463↔854 pt sin
        // asentarse).
        if state != .collapsed {
            let frame = panel.frame
            return NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + 1)
        }
        let band = geometry.menuBarInset + 8
        return NSRect(x: geometry.notchCenterX - geometry.collapsedWidth / 2,
                      y: screen.frame.maxY - band,
                      width: geometry.collapsedWidth,
                      height: band + 1)
    }

    /// En reposo la píldora ensancha hasta lo que pida la línea compacta (los campos `textWidth` e
    /// `islandDimensions` observados indican que la isla mide su propio texto), sin pasar del cromo.
    private var targetWidth: CGFloat {
        if state == .hud { return content.hud?.windowWidth ?? NotchGeometry.hudWindowWidth }
        if state == .island { return content.island?.windowWidth ?? geometry.collapsedWidth }
        if state.isPanel { return geometry.expandedWindowWidth }
        let wanted = content.restingWidth.map { min($0, geometry.expandedWindowWidth) } ?? 0
        return max(geometry.collapsedWidth, wanted)
    }

    private func applyFrame() {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        let width = spring.value
        let height: CGFloat
        switch state {
        case .island:
            height = content.island?.windowHeight ?? NotchGeometry.islandWindowHeight(rows: 3)
        case .hud:
            height = content.hud?.windowHeight ?? NotchGeometry.hudWindowHeight
        default:
            height = geometry.windowHeight(forWidth: width)
        }
        panel.setFrame(NSRect(x: geometry.notchCenterX - width / 2,
                              y: screen.frame.maxY - height,
                              width: width,
                              height: height),
                       display: true)
    }

    private func aim(motion: NotchMotion) {
        spring.aim(at: targetWidth)
        guard isAnimated else {
            stopTicker()
            spring = SpringValue(targetWidth)
            applyFrame()
            return
        }
        activeMotion = motion
        lastTick = ProcessInfo.processInfo.systemUptime
        startTicker()
    }

    /// Ventana al ancho objetivo en un solo cuadro, sin muelle: es la entrada y la salida del HUD
    /// y cualquier redimensión mientras está visible.
    private func snapFrame() {
        stopTicker()
        spring = SpringValue(targetWidth)
        applyFrame()
    }

    /// Congelado con Reducir Movimiento, Modo de Energía Bajo o `motionProfile = off`, igual que
    /// la frase observada «Bars hold still …».
    private var isAnimated: Bool {
        guard prefs.motionProfile != "off" else { return false }
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        // Medido (H12): con el hilo principal ocupado el repaso llega tarde y un `dt` grande revienta
        // la integración explícita —el muelle, que es críticamente amortiguado y no puede rebotar,
        // oscilaba con amplitud creciente hasta 1340 pt de ancho—. Se integra en pasos cortos y se
        // tira el sobrante de un salto enorme (0,25 s) antes que mover la ventana de golpe.
        var remaining = min(now - lastTick, 0.25)
        lastTick = now
        var moving = false
        while remaining > 0 {
            let dt = min(remaining, 1.0 / 120.0)
            moving = spring.step(dt: dt, motion: activeMotion)
            remaining -= dt
        }
        applyFrame()
        if !moving { stopTicker() }
    }

    // MARK: - Estados

    func transition(to next: NotchState, motion: NotchMotion, snap: Bool = false) {
        guard next != state else { return }
        if next != .hud {
            hudCard = nil
            cancel(hudWork)
            hudWork = nil
        }
        state = next
        render()
        // El HUD entra y sale en un solo cuadro: ni muelle ni cola de salida.
        if snap || next == .hud { snapFrame() } else { aim(motion: motion) }
        NSLog("[NotchBar] estado \(next) ancho=\(Int(targetWidth)) animado=\(isAnimated)")
        if next.isPanel {
            prefs.setLastChromeWidth(geometry.expandedBodyWidth)
            scheduleAutoCollapse()
        }
        // Las muestras solo se toman con el panel abierto: el flyout necesita deltas de un segundo,
        // y tener el sondeo corriendo siempre saldría caro en una píldora que casi nadie mira.
        if next == .expanded { stats.start() } else { stats.stop() }
        if !next.isPanel { cancelFlyout() }
    }

    /// Con el panel abierto, un clic sobre la barra de pestañas cambia de pestaña y uno sobre una fila
    /// de listado actúa sobre esa entrada. Ningún clic fija el panel: solo el botón de anclar de la
    /// cabecera (petición del usuario — antes un clic en vacío fijaba y el panel se quedaba arriba al
    /// sacar el puntero).
    private func routePress(at screenPoint: CGPoint) {
        if state == .hud {
            finishHUD()
            return
        }
        if state == .island {
            // Primero los pulsadores de la isla de permiso: si cae en uno, se responde al agente y no
            // se hace nada más (abrir la app emisora sería lo de siempre).
            if let canvas = panel.contentView, let island = queue.presented,
               !island.actions.isEmpty {
                let local = canvas.convert(panel.convertPoint(fromScreen: screenPoint), from: nil)
                let layout = NotchPillView.NotchIslandLayout(size: canvas.bounds.size,
                                                             geometry: geometry,
                                                             card: content.island)
                if let action = layout.action(at: local), let ref = island.ref {
                    resolvePermission(ref: ref, outcome: action.outcome)
                    return
                }
            }
            // Pulsar la isla abre la app emisora y la cierra: no debe volver a presentarse sola.
            if let ref = queue.presented?.ref { notifications.open(ref) }
            queue.dropPresented()
            collapse()
            return
        }
        guard state.isPanel, let canvas = panel.contentView else {
            // Clic sobre la píldora (plegada o en «peek»): abre el panel sin anclar. Al sacar el
            // puntero se recoge, como con la entrada por puntero.
            cancelHover()
            cancelDwell()
            transition(to: .expanded, motion: prefs.motion(for: .open))
            return
        }
        let local = canvas.convert(panel.convertPoint(fromScreen: screenPoint), from: nil)
        let layout = NotchPanelLayout(size: canvas.bounds.size, geometry: geometry, tab: tab,
                                      cards: content.cards.count, header: headerButtons,
                                      tabs: prefs.barTabs())
        if let button = layout.header.first(where: { $0.rect.contains(local) }) {
            pressHeader(button.id)
            return
        }
        if let current = flyoutButton, let block = content.stats,
           let placement = layout.flyoutPlacement(for: current, meters: block.meters,
                                                  processes: block.processes, ranking: block.ranking) {
            if let value = NotchPanelLayout.statsSegment(at: local, in: placement) {
                setRanking(value)
                return
            }
            if current == .processes,
               let index = placement.items.firstIndex(where: {
                   $0.row.pid != nil && $0.rect.insetBy(dx: -10, dy: 4).contains(local)
               }), index < block.processes.count {
                pressProcessRow(block.processes[index])
                return
            }
            // Un clic dentro de la tarjeta es del flyout, no de la tarjeta del panel que queda tapada
            // debajo.
            if placement.card.contains(local) { return }
        }
        if let hit = layout.rowHit(at: local, lineCounts: content.cards.map { $0.lines.count }), act(on: hit) { return }
        if let hit = layout.cellHit(at: local, specs: content.cards.map {
            (count: $0.cells.count, columns: $0.cellColumns, style: $0.cellStyle)
        }), act(onCell: hit) { return }
        guard let hit = layout.tab(at: local) else {
            // Clic en zona no interactiva del panel: no fija nada (ver cabecera de este método).
            return
        }
        guard hit != tab else { return }
        tab = hit
        prefs.setLastTab(hit.rawValue)
        NSLog("[NotchBar] pestaña \(hit.rawValue)")
        if hit == .launcher { launcher.scan() }
        refreshContent()
        render()
    }

    /// Acciones de las filas: en Portapapeles la fila devuelve la copia, el ◆ la fija y la ✕ la
    /// borra; en Ajustes cada `id` es una palanca rápida. El Estante ya no usa filas (va en celdas).
    private func act(on hit: (card: Int, row: Int, mark: Bool, mark2: Bool)) -> Bool {
        guard hit.card < content.cards.count,
              hit.row < content.cards[hit.card].lines.count,
              let id = content.cards[hit.card].lines[hit.row].id else { return false }
        switch tab {
        case .clipboard:
            if hit.mark2 {
                clipboard.remove(id)
                flash("Fuera")
            } else if hit.mark {
                clipboard.togglePin(id)
            } else {
                clipboard.copyAgain(id)
                flash("Copiado")
            }
            return true
        case .shelf:
            if hit.mark { shelf.remove(id) } else { shelf.publish(id) }
            refreshContent()
            return true
        case .home:
            if id == ContentBuilder.clearAllNoticesID {
                clearNotices()
            } else if hit.mark {
                notifications.dismiss(id)
            } else {
                notifications.open(id)
            }
            refreshContent()
            return true
        case .launcher:
            launcher.launch(id: id)
            return true
        case .settings, .quick:
            return quickSetting(id: id, mark: hit.mark, mark2: hit.mark2)
        default:
            return false
        }
    }

    /// Fila «Quitar todos» de la tarjeta de Avisos: el primer toque arma la fila y el segundo vacía el
    /// registro. Se desarma sola a los 4 s para no dejar el aviso pendiente colgando de la tarjeta.
    private func clearNotices() {
        cancel(noticesClearWork)
        noticesClearWork = nil
        if noticesClearArmed {
            noticesClearArmed = false
            notifications.clearAll()
            flash("Registro vacío")
            return
        }
        noticesClearArmed = true
        flash("Otra vez para vaciar", stays: 4)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.noticesClearArmed else { return }
            self.noticesClearArmed = false
            self.refreshContent()
            self.render()
        }
        noticesClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    /// Pulso sobre una fila del listado de procesos: el primer toque arma la fila (se pinta «✕ cerrar»
    /// en rojo) y el segundo manda la SIGTERM. A los 4 s sin confirmación se desarma sola.
    private func pressProcessRow(_ row: StatRow) {
        guard let pid = row.pid else { return }
        cancel(killDisarmWork)
        killDisarmWork = nil
        if killArmed?.pid == pid {
            let name = killArmed?.name ?? row.label
            killArmed = nil
            let sent = stats.terminate(pid: pid)
            NSLog("[NotchBar] cierre de proceso \(name) (\(pid)): "
                + "\(sent ? "SIGTERM enviada" : "sin permiso")")
            flash(sent ? "Cerrando «\(name)»" : "Sin permiso para «\(name)»")
            stats.sample()
            refreshContent()
            render()
            return
        }
        killArmed = (pid, row.label)
        refreshContent()
        render()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.killArmed?.pid == pid else { return }
            self.killArmed = nil
            self.refreshContent()
            self.render()
        }
        killDisarmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    /// Acciones de las celdas: en el Estante la celda publica el archivo y la ✕ de la esquina quita
    /// la entrada (nunca el original); en Ajustes la rejilla muestra/oculta pestañas de la barra.
    private func act(onCell hit: (card: Int, cell: Int, delete: Bool)) -> Bool {
        guard hit.card < content.cards.count,
              hit.cell < content.cards[hit.card].cells.count else { return false }
        let cell = content.cards[hit.card].cells[hit.cell]
        switch tab {
        case .shelf:
            if hit.delete {
                shelf.remove(cell.id)
                flash("Fuera")
            } else {
                shelf.publish(cell.id)
                flash("En el portapapeles")
            }
            refreshContent()
            return true
        case .settings:
            guard cell.id.hasPrefix("tab."),
                  let value = NotchTab(rawValue: String(cell.id.dropFirst(4))) else { return false }
            // Inicio y Ajustes no se ocultan: siempre queda una pestaña donde caer y la vía para
            // recuperar cualquier otra.
            guard value != .home, value != .settings else { return false }
            prefs.setTabVisible(value, !prefs.tabVisible(value))
            NSLog("[NotchBar] pestaña \(value.rawValue) \(prefs.tabVisible(value) ? "mostrada" : "ocultada")")
            if tab == value, !prefs.tabVisible(value) {
                tab = .home
                prefs.setLastTab(tab.rawValue)
            }
            refreshContent()
            render()
            return true
        default:
            return false
        }
    }

    /// Palancas de la tarjeta «Ajustes rápidos»: umbral de batería con −/+, lecturas de reposo y
    /// supresión del OSD nativo; la última fila abre la ventana de ajustes completa.
    private func quickSetting(id: String, mark: Bool, mark2: Bool) -> Bool {
        switch id {
        case "threshold":
            guard mark || mark2 else { return false }
            prefs.setLowBatteryThreshold(prefs.lowBatteryThreshold + (mark ? 5 : -5))
            flash("Batería baja: \(prefs.lowBatteryThreshold) %")
        case "idleClock":
            prefs.setIdleClockEnabled(!prefs.idleClockEnabled)
        case "idleWeather":
            prefs.setIdleWeatherEnabled(!prefs.idleWeatherEnabled)
        case "suppressOSD":
            prefs.setSuppressNativeOSD(!prefs.suppressNativeOSD)
        case "caffeine":
            if mark || mark2 {
                prefs.setCaffeineMinutes(
                    ContentBuilder.steppedCaffeine(prefs.caffeineMinutes, up: mark))
                // Con la cafetera ya encendida, el plazo nuevo cuenta desde ahora.
                if prefs.caffeineActive { caffeine.set(true, minutes: prefs.caffeineMinutes) }
                flash("Pantalla despierta: \(ContentBuilder.caffeineLabel(prefs.caffeineMinutes))")
            } else {
                prefs.setCaffeineActive(!prefs.caffeineActive)
            }
        case "keyLock":
            // −/+ eligen el plazo; pulsar la fila bloquea el teclado ese tiempo, sin cortina.
            if mark || mark2 {
                prefs.setCleanScreenSeconds(
                    ContentBuilder.stepped(in: ContentBuilder.secondsLadder,
                                           prefs.cleanScreenSeconds, up: mark))
                flash("Bloqueo de teclado: \(prefs.cleanScreenSeconds) s")
            } else if !KeyboardLockService.shared.lock(seconds: prefs.cleanScreenSeconds) {
                flash("Sin Accesibilidad: el teclado no se bloquea")
            }
        case "openSettings":
            SettingsWindowController.shared.show()
            collapse()
            return true
        default:
            return false
        }
        NSLog("[NotchBar] ajuste rápido \(id)")
        applyPreferences()
        return true
    }

    /// Aviso transitorio sobre el panel («Copiado», «Fuera»…): se retira solo a los 1,2 s.
    private var noticeClear: DispatchWorkItem?

    private func flash(_ text: String, stays: TimeInterval = 1.2) {
        noticeClear?.cancel()
        content.notice = text
        render()
        let clear = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.content.notice = nil
            self.render()
        }
        noticeClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + stays, execute: clear)
    }

    /// Respuesta a un pulsador de la isla de permiso: se contesta por la conexión que quedó abierta y
    /// la isla se cierra en el acto.
    private func resolvePermission(ref: String, outcome: String) {
        NSLog("[NotchBar] permiso de agente: \(outcome)")
        aiUsage.decide(ref: ref, outcome: outcome)
        queue.dropPresented()
        collapse()
    }

    /// Pulsación de un botón de la cabecera. La aguja y el listado fijan su flyout con el clic (y lo
    /// sueltan con el siguiente): el reposo del puntero solo lo enseñaba a medias.
    private func pressHeader(_ button: NotchHeaderButton) {
        switch button {
        case .pin:
            togglePinned()
        case .stats, .processes:
            if flyoutButton == button && flyoutSticky {
                setFlyout(nil)
            } else {
                cancel(flyoutDwellWork)
                flyoutDwellWork = nil
                setFlyout(button, sticky: true)
            }
        case .battery:
            NSLog("[NotchBar] cabecera: \(button) (el chip de batería es solo lectura)")
        }
    }

    /// «Clasificar procesos por» del flyout, con la clave isomorfa observada.
    private func setRanking(_ value: String) {
        guard stats.ranking != value else { return }
        stats.ranking = value
        prefs.setStatsProcessRanking(value)
        NSLog("[NotchBar] procesos clasificados por \(value)")
        stats.sample()
        refreshContent()
        render()
    }

    /// «Mantén un archivo sobre la píldora y se abre el estante»: la sesión de arrastre avisa antes
    /// de soltar, así que el usuario ve dónde va a caer.
    private func openShelfForStaging() {
        guard tab != .shelf || !state.showsWideChrome else { return }
        tab = .shelf
        prefs.setLastTab(tab.rawValue)
        if !state.showsWideChrome {
            transition(to: .expanded, motion: prefs.motion(for: .open))
        }
        refreshContent()
        render()
        NSLog("[NotchBar] estante: arrastre encima de la píldora, se abre la balda")
    }

    private func handle(_ reading: PointerMonitor.Reading) {
        lastReading = reading
        if reading.pressed {
            routePress(at: reading.point)
            return
        }
        if reading.inside {
            cancelLeave()
            if let local = localPoint(reading.point) { trackFlyoutHover(local: local) }
            switch state {
            case .collapsed:
                guard !reading.travelling else { cancelHover(); return }
                if hoverWork == nil { scheduleHover() }
            case .peek:
                if dwellWork == nil { scheduleDwell() }
            case .expanded, .island, .hud:
                break
            }
            return
        }
        cancelHover()
        cancelDwell()
        guard state.isPanel, !isPinned, islandWork == nil else { return }
        if leaveWork == nil { scheduleLeave() }
    }

    private func scheduleHover() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverWork = nil
            guard self.state == .collapsed else { return }
            // Sin «Peek on Hover» el panel sale directo: la franja previa de 912×72 con una sola fila
            // se ve como un destello ajeno antes del panel (queja de uso de H12).
            guard self.prefs.peekOnHover else {
                self.transition(to: .expanded, motion: self.prefs.motion(for: .open))
                return
            }
            self.transition(to: .peek, motion: self.prefs.motion(for: .hover))
            self.scheduleDwell()
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDelay, execute: work)
    }

    private func scheduleDwell() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.dwellWork = nil
            guard self.state == .peek else { return }
            self.transition(to: .expanded, motion: prefs.motion(for: .open))
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.expandDwell, execute: work)
    }

    private func scheduleLeave() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.leaveWork = nil
            self.collapse()
        }
        leaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDamping, execute: work)
    }

    /// Auto-cierre: cierra aunque el puntero siga dentro. Con retardo 0 se comporta como «Never».
    private func scheduleAutoCollapse() {
        cancel(autoCollapseWork)
        let delay = prefs.autoCollapseDelay
        guard delay > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isPinned else { return }
            self.collapse()
        }
        autoCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func collapse() {
        isPinned = false
        cancelHover()
        cancelDwell()
        cancel(autoCollapseWork)
        cancel(islandWork)
        islandWork = nil
        leaveWork = nil
        transition(to: .collapsed, motion: prefs.motion(for: .close))
        // Un aviso en cola se presenta al plegar, como hace la app observada.
        if let next = queue.presented,
           (queue.presentedDeadline ?? Date.distantFuture) > Date() {
            showIsland(next, requeue: false)
        }
    }

    private func togglePinned() {
        if state == .expanded && isPinned {
            collapse()
        } else {
            isPinned = true
            cancelHover()
            cancelDwell()
            cancel(autoCollapseWork)
            // `transition` sale por su `guard next != state` cuando el panel ya está abierto, así que
            // el botón de fijar se pulsa sobre sí mismo: sin este render el icono no se entera.
            transition(to: .expanded, motion: prefs.motion(for: .open))
            render()
        }
    }

    private func cancelHover() { cancel(hoverWork); hoverWork = nil }
    private func cancelDwell() { cancel(dwellWork); dwellWork = nil }
    private func cancelLeave() { cancel(leaveWork); leaveWork = nil }
    private func cancel(_ work: DispatchWorkItem?) { work?.cancel() }

    // MARK: - Pantallas y ajustes del sistema

    private func installObservers() {
        let center = NotificationCenter.default
        observerTokens.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                 object: nil,
                                                 queue: .main) { [weak self] _ in
            self?.reloadGeometry()
        })
        // Abrir la tapa despierta la máquina: es el flanco que pide el resumen de batería y hora.
        observerTokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.wakeSummary()
        })
        // Con el cargador puesto la tapa a veces solo apaga y enciende las pantallas, sin dormir el
        // sistema; el candado de `wakeSummary` evita que los dos flancos saquen la isla dos veces.
        observerTokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.wakeSummary()
        })
        observerTokens.append(center.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                                                 object: nil,
                                                 queue: .main) { [weak self] _ in
            guard let self else { return }
            self.aim(motion: self.prefs.motion(for: .close))
        })
        // Los ajustes se escriben con `@AppStorage`: no hay notificación por clave, así que se
        // releen todos cuando cambia el dominio y se aplican en caliente.
        observerTokens.append(center.addObserver(forName: UserDefaults.didChangeNotification,
                                                 object: nil,
                                                 queue: .main) { [weak self] _ in
            self?.applyPreferences()
        })
    }

    /// Sondeo de preferencias. `UserDefaults.didChangeNotification` no avisa cuando escribe **otro**
    /// proceso —así que una clave retocada desde fuera se vería en la próxima escritura propia—: se
    /// compara la firma cada metro y medio y se reaplica solo si ha cambiado, que es lo que hace
    /// efectivo el hot-reload de las claves isomorfas.
    private func startPreferencePoll() {
        lastHotSignature = prefs.hotSignature()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.prefs.hotSignature() != self.lastHotSignature else { return }
            self.applyPreferences()
        }
        RunLoop.main.add(timer, forMode: .common)
        prefsPoll = timer
    }

    /// Se anota cuántas celdas tiene la barra: la medida de la app observada son siete, y noveno hito
    /// añade pestañas que solo salen con su clave de visibilidad.
    private func logBar(_ bar: [NotchTab]) {
        NSLog("[NotchBar] barra: \(bar.count) pestañas (\(bar.map { $0.rawValue }.joined(separator: ",")))")
    }

    /// Pestañas de la barra del sistema: se recrean solo cuando cambia la lista o el plegado.
    private func applyMenuBar() {
        let signature = "\(prefs.menubarTabs)|\(prefs.menubarIconsCollapsed)"
        guard signature != menuBarSignature else { return }
        menuBarSignature = signature
        let tabs = prefs.menuBarTabList
        menuBarTabs.apply(tabs, collapsed: prefs.menubarIconsCollapsed)
        NSLog("[NotchBar] barra del sistema: \(tabs.count) pestañas "
            + "(\(tabs.map { $0.rawValue }.joined(separator: ",")))")
    }

    private func applyPreferences() {
        lastHotSignature = prefs.hotSignature()
        battery.setThreshold(prefs.lowBatteryThreshold)
        weather.setCity(prefs.weatherCity, coords: prefs.weatherCoords)
        Hotkeys.shared.reload()
        // La escucha del hook va con los avisos de agente: apagados los dos, no hay socket abierto.
        if prefs.aiAgentActivity || prefs.aiAgentApprovals { agentHook.start() } else { agentHook.stop() }
        if prefs.volumeHUDEnabled || prefs.brightnessHUDEnabled || prefs.capsLockHUDEnabled {
            hud.start()
        } else {
            hud.stop()
        }
        MediaKeys.shared.isEnabled = prefs.suppressNativeOSD
        DockIcon.apply(prefs.dockIconEnabled)
        caffeine.set(prefs.caffeineActive, minutes: prefs.caffeineMinutes)
        applyMenuBar()
        if !prefs.barTabs().contains(tab) { tab = .home }
        logBar(prefs.barTabs())
        applyVisibility()
        refreshContent()
        // La fila de cabecera no entra en `NotchContent`, así que `refreshContent` puede no ver el
        // cambio: se redibuja siempre que se retoca un ajuste.
        render()
        if state == .collapsed { aim(motion: prefs.motion(for: .content)) }
    }

    /// `settings.hideWhileMirroring`: con la señal duplicada o reflejada la píldora se retira. Se
    /// detecta por marcos de pantalla idénticos, sin APIs obsoletas.
    private func applyVisibility() {
        guard prefs.hideWhileMirroring else {
            if !panel.isVisible { panel.orderFrontRegardless() }
            return
        }
        if Self.isMirroring { panel.orderOut(nil) } else if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Duplicación o reflejo: dos pantallas con el mismo marco. Se comparan cadenas porque `CGRect`
    /// solo es `Hashable` a partir de macOS 15 y este binario apunta a 14.
    private static var isMirroring: Bool {
        let frames = NSScreen.screens.map { screen in
            let f = screen.frame
            return "\(f.origin.x),\(f.origin.y) \(f.width)x\(f.height)"
        }
        return frames.count > 1 && Set(frames).count < frames.count
    }

    private func reloadGeometry() {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        geometry = NotchGeometry.measure(for: screen, index: Self.index(of: screen), prefs: prefs)
        prefs.cachePhysicalNotch(geometry)
        render()
        stopTicker()
        spring = SpringValue(targetWidth)
        applyFrame()
    }
}

extension NotchController {
    /// Invocado desde el elemento de barra: alternativa al puntero para abrir y cerrar.
    @objc func toggle(_ sender: Any?) {
        if state == .expanded && isPinned {
            collapse()
        } else {
            isPinned = true
            transition(to: .expanded, motion: prefs.motion(for: .open))
        }
    }

    @objc func startShortTimer(_ sender: Any?) { timers.startTimer(seconds: 25) }
    @objc func startFiveTimer(_ sender: Any?) { timers.startTimer(seconds: 300) }
    @objc func togglePomodoroMenu(_ sender: Any?) { timers.togglePomodoro() }
}
