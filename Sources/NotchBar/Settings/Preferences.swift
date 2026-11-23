import Foundation

/// Preferencias con nombres de clave isomorfos a los observados, en el dominio propio.
struct Preferences {
    static let physicalNotchKey = "cache.screen.physicalNotch"
    static let menuBarInsetKey = "cache.screen.menuBarInset"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func cachedNotchWidth(forKey key: String) -> CGFloat? {
        guard let table = defaults.dictionary(forKey: Self.physicalNotchKey),
              let entry = table[key] as? [String: Any] else { return nil }
        if let w = entry["w"] as? CGFloat { return w }
        if let w = entry["w"] as? Double { return CGFloat(w) }
        if let w = entry["w"] as? Int { return CGFloat(w) }
        return nil
    }

    func cachePhysicalNotch(_ geometry: NotchGeometry) {
        var table = defaults.dictionary(forKey: Self.physicalNotchKey) as? [String: [String: Any]] ?? [:]
        table[geometry.cacheKey] = ["w": geometry.notchWidth, "h": geometry.notchHeight]
        defaults.set(table, forKey: Self.physicalNotchKey)

        var insets = defaults.dictionary(forKey: Self.menuBarInsetKey) ?? [:]
        insets[geometry.cacheKey] = geometry.menuBarInset
        defaults.set(insets, forKey: Self.menuBarInsetKey)
    }

    var pillDesign: String { defaults.string(forKey: "settings.pillDesign") ?? "notch" }
    var motionProfile: String { defaults.string(forKey: "settings.motionProfile") ?? "calm" }
    var panelWidth: Double { defaults.double(forKey: "settings.panelWidth").nonZero(or: 820) }
    var panelHeight: Double { defaults.double(forKey: "settings.panelHeight").nonZero(or: 250) }
    var lowBatteryThreshold: Int {
        defaults.object(forKey: "settings.lowBatteryThreshold") == nil ? 15
            : defaults.integer(forKey: "settings.lowBatteryThreshold")
    }
    var hidePillInMissionControl: Bool { defaults.bool(forKey: "settings.hidePillInMissionControl") }
    var hideWhileMirroring: Bool { defaults.bool(forKey: "settings.hideWhileMirroring") }
    var idleClockEnabled: Bool { defaults.bool(forKey: "settings.idleClockEnabled") }
    /// Temperatura en la píldora en reposo, junto al reloj si también está encendido. Petición del
    /// usuario en la cuarta ronda; ni la clave ni el cromo están en la evidencia, así que son [INF].
    /// Encendido por defecto: solo se ve cuando hay ciudad configurada y la petición ha respondido.
    var idleWeatherEnabled: Bool { Self.flag(defaults, "settings.idleWeatherEnabled", true) }
    // MARK: - Uso diario (H12)

    /// «Peek on Hover» existe como ajuste con nombre en la app observada pero sin clave en el volcado,
    /// así que el nombre de clave es propio [INF]. Apagado por defecto: la franja previa de 912×72 con
    /// una sola fila se percibe como un destello ajeno antes del panel.
    var peekOnHover: Bool { Self.flag(defaults, "settings.peekOnHover", false) }
    /// Resumen de batería y hora al despertar (abrir la tapa). Comportamiento pedido por el usuario;
    /// ni la clave ni el cromo están en la evidencia, así que ambos son propios [INF].
    var batteryBannerOnWake: Bool { Self.flag(defaults, "settings.batteryBannerOnWake", true) }
    // MARK: - Avisos, mensajes y llamadas (H7)

    /// Las cuatro claves salen del volcado de la app observada con valor `1`, así que aquí también
    /// van encendidas por defecto (`settings.appNotificationsEnabled`,
    /// `settings.messageIslandsEnabled`, `settings.callIslandsEnabled`,
    /// `settings.conferenceCallIslandsEnabled`).
    var appNotificationsEnabled: Bool { Self.flag(defaults, "settings.appNotificationsEnabled", true) }
    var messageIslandsEnabled: Bool { Self.flag(defaults, "settings.messageIslandsEnabled", true) }
    var callIslandsEnabled: Bool { Self.flag(defaults, "settings.callIslandsEnabled", true) }
    var conferenceCallIslandsEnabled: Bool {
        Self.flag(defaults, "settings.conferenceCallIslandsEnabled", true)
    }

    /// Qué se hace con el banner de macOS al espejarlo: `hide` (moverlo fuera de pantalla, lo observado
    /// por defecto), `after` (esperar a que jubile) o `both` (dejarlo). La clave es [INF]: la app
    /// observada describe los tres modos en sus cadenas pero no deja ver el nombre en el volcado.
    var notificationBannerMode: String {
        defaults.string(forKey: "settings.notificationBannerMode") ?? "hide"
    }

    /// Apps cuyo aviso no se espeja. El emisor solo se conoce por su nombre visible en el
    /// `AXDescription` del banner, así que la lista son nombres, no identificadores de paquete.
    /// La clave es propia [INF]: la app observada no deja ver ningún filtro por app en el volcado.
    var notificationBlockedApps: [String] {
        (defaults.string(forKey: "settings.notificationBlockedApps") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    func setNotificationBlockedApps(_ apps: [String]) {
        defaults.set(apps.joined(separator: ", "), forKey: "settings.notificationBlockedApps")
    }

    func isNotificationBlocked(_ app: String) -> Bool {
        notificationBlockedApps.contains(app)
    }

    // MARK: - Módulos del notch (cuarta ronda)

    /// Qué módulos se dibujan en la píldora y en el panel. Las claves `settings.module.<crudo>` son
    /// propias [INF]; todo va encendido por defecto para no cambiar nada a quien no las toque.
    func moduleVisible(_ module: NotchModule) -> Bool {
        Self.flag(defaults, "settings.module.\(module.rawValue)", true)
    }

    var hiddenModules: Set<NotchModule> {
        Set(NotchModule.allCases.filter { !moduleVisible($0) })
    }

    // MARK: - Barra de pestañas (H9)

    /// Visibilidad por pestaña, con la clave observada `settings.tab.<cruda>` y el defecto propio: las
    /// siete medidas van encendidas y `aiUsage`, que no estaba en la barra medida, apagada. Inicio y
    /// Ajustes no se pueden ocultar: son la entrada al panel y a la propia rejilla que las oculta —
    /// sin Ajustes, una pestaña escondida por error no se puede recuperar (queja de campo).
    func tabVisible(_ tab: NotchTab) -> Bool {
        if tab == .home || tab == .settings { return true }
        return Self.flag(defaults, "settings.tab.\(tab.rawValue)", tab.defaultVisible)
    }

    func setTabVisible(_ tab: NotchTab, _ visible: Bool) {
        guard tab != .home, tab != .settings else { return }
        defaults.set(visible, forKey: "settings.tab.\(tab.rawValue)")
    }

    /// Umbral de batería baja y palancas de reposo/OSD: escritas desde los ajustes rápidos del panel
    /// (quinta ronda) además de desde la ventana de ajustes.
    func setLowBatteryThreshold(_ value: Int) {
        defaults.set(min(50, max(5, value)), forKey: "settings.lowBatteryThreshold")
    }

    func setIdleClockEnabled(_ value: Bool) {
        defaults.set(value, forKey: "settings.idleClockEnabled")
    }

    func setIdleWeatherEnabled(_ value: Bool) {
        defaults.set(value, forKey: "settings.idleWeatherEnabled")
    }

    func setSuppressNativeOSD(_ value: Bool) {
        defaults.set(value, forKey: "settings.suppressNativeOSD")
    }

    /// Orden de la barra (`settings.tab.order`, lista separada por comas). Lo que falte en la lista se
    /// añade al final en el orden de declaración, así que una lista parcial no rompe nada.
    func barTabs() -> [NotchTab] {
        let listed = (defaults.string(forKey: "settings.tab.order") ?? "")
            .split(separator: ",").compactMap { NotchTab(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        let rest = NotchTab.allCases.filter { !listed.contains($0) }
        return (listed + rest).filter(tabVisible)
    }

    /// Firma de todo lo que `applyPreferences` relee. Es para el sondeo del controlador: cuando escribe
    /// **otro** proceso no llega `UserDefaults.didChangeNotification` (medido en la pasada 8: la octava
    /// pestaña se aplicaba cuando la app escribía una clave propia, 38 s después), así que se compara
    /// baratamente cada metro y medio.
    func hotSignature() -> String {
        ([barTabs().map { $0.rawValue }.joined(separator: ","),
          "\(lowBatteryThreshold)", weatherCity, weatherCoords,
          aiAgentActivity ? "1" : "0", aiAgentApprovals ? "1" : "0",
          menubarTabs, menubarIconsCollapsed ? "1" : "0", caffeineActive ? "1" : "0",
          suppressNativeOSD ? "1" : "0",
          NotchModule.allCases.map { moduleVisible($0) ? "1" : "0" }.joined(),
          idleWeatherEnabled ? "1" : "0", idleClockEnabled ? "1" : "0",
          dockIconEnabled ? "1" : "0",
          notificationBlockedApps.joined(separator: ",")]
            + ["settings.hotkey.togglePanel", "settings.hotkey.openSettings", "settings.hotkey.startTimer"]
                .map { defaults.string(forKey: $0) ?? "" })
            .joined(separator: "|")
    }

    // MARK: - Uso de IA y agentes (H9)

    /// Las 17 claves `settings.aiUsage.*` están leídas del binario (`evidence/aiusage-preference-keys.txt`).
    /// Aquí se honran las que afectan a la mitad local; las de cuota remota (`tokenLimit`, umbrales y
    /// avisos de reinicio) quedan registradas con su defecto porque su motor está fuera de alcance.
    var aiAgentActivity: Bool { Self.flag(defaults, "settings.aiUsage.agentActivity", true) }
    var aiAgentApprovals: Bool { Self.flag(defaults, "settings.aiUsage.agentApprovals", true) }
    var aiTurnCostIslands: Bool { Self.flag(defaults, "settings.aiUsage.agentTurnCost", false) }
    var aiNotificationsEnabled: Bool {
        Self.flag(defaults, "settings.aiUsage.notificationsEnabled", true)
    }
    /// Con esto puesto, la isla de permiso no enseña ni herramienta ni mensaje: solo «pide permiso».
    var aiHidePersonalInfo: Bool { Self.flag(defaults, "settings.aiUsage.hidePersonalInfo", false) }
    var aiCompactLayout: Bool { Self.flag(defaults, "settings.aiUsage.compactLayout", false) }
    /// Secciones de la pestaña, con la lista cruda observada como valor.
    var aiSections: String { defaults.string(forKey: "settings.aiUsage.sections") ?? "overview" }
    var aiPermissionsCompleted: Bool {
        Self.flag(defaults, "settings.aiUsage.permissionsCompleted", false)
    }
    var aiDefaultRevision: Int { defaults.integer(forKey: "settings.aiUsage.defaultRevision") }
    var aiAgentDefaultsRevision: Int {
        defaults.integer(forKey: "settings.aiUsage.agentDefaultsRevision")
    }
    var aiTokenLimit: Int { defaults.integer(forKey: "settings.aiUsage.tokenLimit") }
    var aiEarlyWarningThreshold: Int {
        defaults.integer(forKey: "settings.aiUsage.earlyWarningThreshold")
    }
    var aiNotificationThreshold: Int {
        defaults.integer(forKey: "settings.aiUsage.notificationThreshold")
    }
    var aiPaceWarningsEnabled: Bool { Self.flag(defaults, "settings.aiUsage.paceWarningsEnabled", false) }
    var aiResetAlertsEnabled: Bool { Self.flag(defaults, "settings.aiUsage.resetAlertsEnabled", false) }
    var aiSessionQuotaAlertsEnabled: Bool {
        Self.flag(defaults, "settings.aiUsage.sessionQuotaAlertsEnabled", false)
    }

    /// Última pestaña de proveedores recordada en la propia clave [INF] de nombre: el volcado de
    /// preferencias no deja ver cuál era.
    var aiLastProviderTab: String {
        defaults.string(forKey: "settings.aiUsage.providerTab") ?? "overview"
    }

    func setAILastProviderTab(_ value: String) {
        defaults.set(value, forKey: "settings.aiUsage.providerTab")
    }

    // MARK: - HUD y extras de escritorio (H10)

    /// Las claves `settings.*HUDEnabled` están leídas del binario. La app observada trae encendidos
    /// los tres HUD de nivel y el de tecleo **apagado**: es una ayuda para grabaciones, no algo que
    /// deba salir sin pedirlo.
    var volumeHUDEnabled: Bool { Self.flag(defaults, "settings.volumeHUDEnabled", true) }
    var brightnessHUDEnabled: Bool { Self.flag(defaults, "settings.brightnessHUDEnabled", true) }
    var capsLockHUDEnabled: Bool { Self.flag(defaults, "settings.capsLockHUDEnabled", true) }
    var keyboardBacklightHUDEnabled: Bool {
        Self.flag(defaults, "settings.keyboardBacklightHUDEnabled", true)
    }
    var keystrokeHUDEnabled: Bool { Self.flag(defaults, "settings.keystrokeHUDEnabled", false) }
    var keystrokeHUDModifiedOnly: Bool {
        Self.flag(defaults, "settings.keystrokeHUDModifiedOnly", true)
    }
    var reverseHUDColors: Bool { Self.flag(defaults, "settings.reverseHUDColors", false) }
    /// Clave observada (`evidence/m5-preference-keys.txt`); las cadenas de la app observada dicen
    /// «Needs Accessibility to hide the system HUD». Sin valor en el volcado, así que el defecto es
    /// propio [INF] y va apagado: tragar las teclas multimedia sin pedirlo sería una sorpresa.
    var suppressNativeOSD: Bool { Self.flag(defaults, "settings.suppressNativeOSD", false) }
    var hudStyle: String { defaults.string(forKey: "settings.hudStyle") ?? "island" }
    var hudBesideNotch: Bool { Self.flag(defaults, "settings.hudBesideNotch", false) }
    /// Claves de tamaño del cromo: se guardan como las deja la app observada aunque el estilo radial
    /// (`settings.circularIslandHUD`) quede fuera de alcance.
    var hudSize: Double { defaults.double(forKey: "settings.hudSize") }
    var customIslandHUDSize: Double { defaults.double(forKey: "settings.customIslandHUDSize") }
    var islandHUDWidth: Double { defaults.double(forKey: "settings.islandHUDWidth") }
    var islandHUDThickness: Double { defaults.double(forKey: "settings.islandHUDThickness") }
    var circularIslandHUD: Bool { Self.flag(defaults, "settings.circularIslandHUD", false) }
    var quietVolumeDuringFocus: Bool {
        Self.flag(defaults, "settings.quietVolumeDuringFocus", false)
    }
    var quietBrightnessDuringFocus: Bool {
        Self.flag(defaults, "settings.quietBrightnessDuringFocus", false)
    }

    /// Sonidos de tecleo: se declaran isomorfos; no se reproducen (no se copia ningún mp3 ajeno).
    var typingSoundsEnabled: Bool { Self.flag(defaults, "settings.typingSoundsEnabled", false) }
    var typingSoundVolume: Double { defaults.double(forKey: "settings.typingSoundVolume") }
    var typingSoundStyle: String { defaults.string(forKey: "settings.typingSoundStyle") ?? "" }
    var typingSoundCustomPath: String { defaults.string(forKey: "settings.typingSoundCustomPath") ?? "" }
    var typingSoundModifierKeys: Bool {
        Self.flag(defaults, "settings.typingSoundModifierKeys", false)
    }
    var typingSoundsAppMode: String { defaults.string(forKey: "settings.typingSoundsAppMode") ?? "" }
    var typingSoundsApps: String { defaults.string(forKey: "settings.typingSoundsApps") ?? "" }
    var typingSoundsHotkeyCode: Int {
        defaults.integer(forKey: "settings.typingSoundsHotkey.keyCode")
    }
    var typingSoundsHotkeyModifiers: Int {
        defaults.integer(forKey: "settings.typingSoundsHotkey.modifiers")
    }

    /// Cafeína: la app observada pone el interruptor en la barra con `settings.menubar.caffeine` y
    /// anuncia el cambio con una píldora breve. El estado encendido es una clave propia [INF].
    var menubarCaffeine: Bool { Self.flag(defaults, "settings.menubar.caffeine", false) }
    var caffeineLidClosed: Bool { Self.flag(defaults, "settings.caffeineLidClosed", false) }
    var caffeineLidDisconnectInputs: Bool {
        Self.flag(defaults, "settings.caffeineLidDisconnectInputs", false)
    }
    var caffeineNotificationEnabled: Bool {
        Self.flag(defaults, "settings.caffeineNotificationEnabled", true)
    }
    var caffeineActive: Bool { Self.flag(defaults, "settings.caffeineActive", false) }

    func setCaffeineActive(_ value: Bool) { defaults.set(value, forKey: "settings.caffeineActive") }

    /// Duración de la cafeína en minutos; 0 es sin límite. Clave propia [INF]: la cafetera observada
    /// solo enciende y apaga.
    var caffeineMinutes: Int { defaults.integer(forKey: "settings.caffeineMinutes") }

    func setCaffeineMinutes(_ value: Int) { defaults.set(max(0, value), forKey: "settings.caffeineMinutes") }

    /// Pestañas que viven en la barra del sistema, con la lista cruda observada (`clipboard`).
    var menubarTabs: String { defaults.string(forKey: "settings.menubar.tabs") ?? "clipboard" }
    var menubarIconsCollapsed: Bool { Self.flag(defaults, "settings.menubar.iconsCollapsed", false) }
    var menubarHider: Bool { Self.flag(defaults, "settings.menubar.hider", false) }
    var menubarAlwaysHidden: String { defaults.string(forKey: "settings.menubar.alwaysHidden") ?? "" }
    var menubarAlwaysHiddenKey: Int { defaults.integer(forKey: "settings.menubar.alwaysHiddenKey") }
    var menubarAutoRehideDelay: Double { defaults.double(forKey: "settings.menubar.autoRehideDelay") }
    var menubarRevealOnHover: Bool { Self.flag(defaults, "settings.menubar.revealOnHover", true) }
    var menubarShowOnBarHover: Bool {
        Self.flag(defaults, "settings.menubar.showOnBarHover", true)
    }
    var hideNotchOnMenuBarOverlap: Bool {
        Self.flag(defaults, "settings.hideNotchOnMenuBarOverlap", false)
    }

    /// Artículos de la barra (batería, calendario, próxima reunión). Se declaran isomorfos; los
    /// elementos nativos quedan fuera de este hito salvo las pestañas.
    var menuBarBattery: Bool { Self.flag(defaults, "settings.menuBarBattery", false) }
    var menuBarBatteryShowsPercent: Bool {
        Self.flag(defaults, "settings.menuBarBatteryShowsPercent", true)
    }
    var menuBarCalendarDateIcon: Bool {
        Self.flag(defaults, "settings.menuBarCalendarDateIcon", false)
    }
    var menuBarExpanded: Bool { Self.flag(defaults, "settings.menuBarExpanded", false) }
    var menuBarNextEvent: Bool { Self.flag(defaults, "settings.menuBarNextEvent", false) }
    var menuBarNextEventShowsTitle: Bool {
        Self.flag(defaults, "settings.menuBarNextEventShowsTitle", true)
    }

    /// Lanzador: la rueda radial queda fuera de alcance; la pestaña sí se implementa.
    var launcherWheelEnabled: Bool { Self.flag(defaults, "settings.launcherWheelEnabled", false) }
    var launcherWheelHotkeyCode: Int {
        defaults.integer(forKey: "settings.launcherWheelHotkey.keyCode")
    }
    var launcherWheelHotkeyModifiers: Int {
        defaults.integer(forKey: "settings.launcherWheelHotkey.modifiers")
    }

    /// Concentración: necesita la API de No Molestar (con permiso de automatización), así que las
    /// claves se declaran isomorfas y el comportamiento queda fuera de alcance declarado.
    var focusIslandEnabled: Bool { Self.flag(defaults, "settings.focusIslandEnabled", false) }
    var focusSoundsEnabled: Bool { Self.flag(defaults, "settings.focusSoundsEnabled", false) }
    var focusSoundKind: String { defaults.string(forKey: "settings.focusSoundKind") ?? "" }
    var focusSoundMinutes: Int { defaults.integer(forKey: "settings.focusSoundMinutes") }
    var focusSoundVolume: Double { defaults.double(forKey: "settings.focusSoundVolume") }
    var focusSoundsStopWithFocus: Bool {
        Self.flag(defaults, "settings.focusSoundsStopWithFocus", false)
    }
    var notificationsDuringFocus: Bool {
        Self.flag(defaults, "settings.notificationsDuringFocus", true)
    }
    var focusShortcutMap: String { defaults.string(forKey: "settings.focus.shortcutMap") ?? "" }

    /// Botón/gesto de limpiar teclado y segundos de la cortina. El nombre de la duración es propio
    /// [INF]: la app observada anuncia «Clean Screen · %ds» pero no guarda el valor en el volcado.
    var keyboardCleanButtonEnabled: Bool {
        Self.flag(defaults, "settings.keyboardCleanButtonEnabled", true)
    }
    var cleanScreenSeconds: Int {
        defaults.object(forKey: "settings.cleanScreenSeconds") == nil ? 10
            : defaults.integer(forKey: "settings.cleanScreenSeconds")
    }

    func setCleanScreenSeconds(_ value: Int) { defaults.set(value, forKey: "settings.cleanScreenSeconds") }

    /// Bloqueo de teclado durante la cortina: se tragan las teclas mientras dura el negro, para
    /// poder limpiar el teclado sin escribir. Necesita Accesibilidad [INF].
    var cleanScreenKeyboardLock: Bool {
        Self.flag(defaults, "settings.cleanScreenKeyboardLock", true)
    }

    func setCleanScreenKeyboardLock(_ value: Bool) {
        defaults.set(value, forKey: "settings.cleanScreenKeyboardLock")
    }

    /// Lista de pestañas de la barra ya resuelta a casos. Lo que no exista se descarta y los
    /// duplicados se funden.
    var menuBarTabList: [NotchTab] {
        var seen = Set<NotchTab>()
        return menubarTabs.split(separator: ",")
            .compactMap { NotchTab(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
            .filter { seen.insert($0).inserted }
    }

    private static func flag(_ defaults: UserDefaults, _ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }

    // MARK: - Estadísticas del sistema y red (H8)

    /// «Clasificar procesos por» del flyout y de Pestañas→Sistema. Clave observada con valor `cpu`.
    var statsProcessRanking: String { defaults.string(forKey: "settings.statsProcessRanking") ?? "cpu" }

    func setStatsProcessRanking(_ value: String) {
        defaults.set(value, forKey: "settings.statsProcessRanking")
    }

    /// Historial de tráfico (totales de un año, no el indicador en vivo). Valor observado: `0`.
    var networkHistoryEnabled: Bool { Self.flag(defaults, "settings.networkHistoryEnabled", false) }

    /// Botón de cabecera «Estadísticas del sistema». El volcado de preferencias observadas no guarda
    /// ninguna clave para los botones de la cabecera, así que el nombre es propio [INF] y el defecto
    /// va encendido, que es como se vio en la app observada.
    var statsButtonEnabled: Bool { Self.flag(defaults, "settings.statsButtonEnabled", true) }
    var batteryButtonEnabled: Bool { Self.flag(defaults, "settings.batteryButtonEnabled", true) }
    var chargingNotificationEnabled: Bool {
        defaults.object(forKey: "settings.chargingNotificationEnabled") == nil ? false
            : defaults.bool(forKey: "settings.chargingNotificationEnabled")
    }
    var weatherCity: String { defaults.string(forKey: "settings.weather.city") ?? "" }

    /// Coordenadas de la ciudad elegida en el autocompletado («lat,lon»). Clave propia [INF]: con
    /// ella la consulta del clima no vuelve a geocodificar y las ciudades homónimas no se confunden.
    var weatherCoords: String { defaults.string(forKey: "settings.weather.coords") ?? "" }

    func setWeatherCity(_ value: String) {
        defaults.set(value, forKey: "settings.weather.city")
    }

    func setWeatherCoords(_ value: String) {
        defaults.set(value, forKey: "settings.weather.coords")
    }

    /// Pestaña activa del panel. La app observada no deja ver una clave equivalente en el volcado
    /// (`settings.lastPane` es la de ajustes), así que esta es propia y está declarada [INF].
    var lastTabRaw: String? { defaults.string(forKey: "settings.lastTab") }

    func setLastTab(_ raw: String) { defaults.set(raw, forKey: "settings.lastTab") }

    /// Ancho de cromo usado en la sesión, con la clave isomorfa observada
    /// `notchy.panel.lastChromeWidth`.
    func setLastChromeWidth(_ width: CGFloat) {
        defaults.set(Double(width), forKey: "notchy.panel.lastChromeWidth")
    }

    // MARK: - Presencia en el Dock (H16)

    /// La app arranca agregada (`LSUIElement`), así que el icono del Dock se gana cambiando la
    /// política de activación. Clave propia [INF]: en las 129 del volcado no hay ninguna equivalente.
    var dockIconEnabled: Bool { Self.flag(defaults, "settings.dockIconEnabled", true) }

    func setDockIconEnabled(_ value: Bool) {
        defaults.set(value, forKey: "settings.dockIconEnabled")
    }

    // MARK: - Portapapeles y estante (H6)

    /// Contadores de uso propios, con las claves isomorfas observadas
    /// (`settings.lifetime.clipboard = 41`, `settings.lifetime.shelf = 2`).
    private static let clipboardLifetimeKey = "settings.lifetime.clipboard"
    private static let shelfLifetimeKey = "settings.lifetime.shelf"

    var clipboardCaptures: Int { defaults.integer(forKey: Self.clipboardLifetimeKey) }
    var shelfStaged: Int { defaults.integer(forKey: Self.shelfLifetimeKey) }

    func addClipboardCapture() {
        defaults.set(clipboardCaptures + 1, forKey: Self.clipboardLifetimeKey)
    }

    /// Contador propio de avisos espejados, con el mismo esquema `settings.lifetime.*` observado
    /// ([INF] de nombre; la app observada no deja ninguno para este flujo).
    func addNotificationMirrored() {
        defaults.set(defaults.integer(forKey: Self.notificationsLifetimeKey) + 1,
                     forKey: Self.notificationsLifetimeKey)
    }

    var notificationsMirrored: Int { defaults.integer(forKey: Self.notificationsLifetimeKey) }
    private static let notificationsLifetimeKey = "settings.lifetime.notifications"

    func addShelfStaged(_ count: Int) {
        defaults.set(shelfStaged + count, forKey: Self.shelfLifetimeKey)
    }

    /// Nº de copias que se conservan. La app observada habla de un límite que «elimina las copias no
    /// fijadas más antiguas» pero no deja grabado el valor, así que la clave y el defecto son [INF].
    var clipboardHistoryLimit: Int {
        defaults.object(forKey: "settings.clipboardHistoryLimit") == nil ? 20
            : defaults.integer(forKey: "settings.clipboardHistoryLimit")
    }

    /// «Pause Clipboard Capture» observado como acción; aquí es una palanca persistente propia.
    var clipboardCapturePaused: Bool { defaults.bool(forKey: "settings.clipboardCapturePaused") }

    /// «Clipboard Capture Sound» observado como ajuste; no hay valor grabado en el volcado, así que
    /// el nombre de clave es [INF] y el defecto va apagado para no sonar sin pedirlo.
    var clipboardCaptureSoundEnabled: Bool { defaults.bool(forKey: "settings.clipboardCaptureSound") }

    /// Movimiento de un canal, leído de sus claves y ya pasado por el perfil. Las claves solo
    /// existen si el usuario tocó el deslizador, así que el valor por defecto propio se aplica
    /// mientras no se escriba ninguna.
    func motion(for channel: NotchMotion.Channel) -> NotchMotion {
        let base = channel.defaultMotion
        return NotchMotion(response: double("settings.\(channel.rawValue)Response", or: base.response),
                           damping: double("settings.\(channel.rawValue)Damping", or: base.damping))
            .profiled(motionProfile)
    }

    private func double(_ key: String, or fallback: Double) -> Double {
        defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
    }

    /// Retardo de auto-cierre en segundos. La clave observada guarda una fracción residual de
    /// máquina, así que aquí se normaliza: valores < 0,05 s se leen como «Never» (sin auto-cierre).
    var autoCollapseDelay: TimeInterval {
        let raw = defaults.double(forKey: "settings.autoCollapseDelay")
        return raw < 0.05 ? 0 : raw
    }
}

private extension Double {
    func nonZero(or fallback: Double) -> Double { self == 0 ? fallback : self }
}
