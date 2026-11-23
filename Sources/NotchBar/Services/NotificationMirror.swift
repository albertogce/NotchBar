import AppKit
import ApplicationServices

/// Espejo de avisos de macOS. La evidencia (`evidence/banner-notification-ax.txt`) deja dos hechos que
/// mandan el diseño:
///
/// 1. El banner **no es una ventana CG**: `CGWindowList` no cambia nada cuando llega un aviso. Lo que
///    sí existe es un `AXWindow` «Notification Center» de `com.apple.notificationcenterui` con un
///    `AXScrollArea` dentro y un `AXGroup` por aviso, cuyo `AXIdentifier` es un UUID nuevo en cada
///    publicación y cuyos hijos son `AXStaticText` con `AXIdentifier` `title`, `subtitle` y `body`.
///    **No hay bundle id del emisor**: el nombre de la app solo sale en el `AXDescription` del grupo,
///    con forma «App, Título, Subtítulo, Cuerpo».
/// 2. La app observada **no descarta** el banner: lo saca de pantalla. Escrito en la cadena AX con
///    Notchy apagado (`probe-banner parkchain`): poner la posición del grupo del aviso no hace nada
///    (`err=0` pero el aviso no se mueve), y el `AXScrollArea` intermedio rechaza la escritura
///    (`err=-25200`). Lo que sí funciona es desplazar la **`AXWindow` «Notification Center» completa
///    a `(0, -100000)`**: el aviso pasa de `(1560, 54)` a `(1560, -99946)` — exactamente la muestra
///    tomada con Notchy en marcha — y al restaurar la ventana el banner vuelve a su sitio. El aviso
///    sigue vivo en el Centro de notificaciones: solo se le quita el banner de encima.
///
/// Los tres modos de banner salen de las cadenas del binario observado (`evidence/strings-en.json`):
/// «Notchy Only» (quitar el banner de macOS), «Show After Native Banner» — «macOS shows its own
/// banner first; the island appears once that banner goes away, so a notification is never on two
/// surfaces at once»— y dejarlo arriba («Mirror this app in the notch AND leave its macOS banner up,
/// with its own buttons»).
///
/// Sobre eso se construyen las tres islas de M2 (aviso, mensaje y llamada); la clasificación por app
/// es [INF] propio porque el emisor solo se conoce por ese nombre visible.
final class NotificationMirror {
    struct Capture: Equatable, Codable {
        var id: String
        var app: String
        var title: String
        var subtitle: String?
        var body: String?
        var postedAt: Date = Date()

        var line: String {
            let message = [subtitle, body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
            return message.isEmpty ? app : message
        }
    }

    enum BannerMode: String {
        /// Mover el banner fuera de pantalla, como hace la app observada por defecto.
        case hide
        /// Esperar a que macOS lo jubile solo («After macOS»).
        case after
        /// Dejarlo visible («Both»).
        case both
    }

    /// Apps cuyo aviso se presenta como isla de mensaje. [INF] — la app observada tiene
    /// `MessageObserver` leyendo banners entrantes; la lista es propia.
    private static let messageApps: Set<String> = [
        "Mensajes", "Messages", "iMessage", "Mail", "Correo", "WhatsApp", "Telegram",
        "Signal", "Slack", "Teams", "Microsoft Teams", "Outlook", "Gmail", "Messages (Local)",
    ]

    private static let callApps: Set<String> = [
        "FaceTime", "Zoom", "zoom.us", "Google Meet", "Microsoft Teams", "Teams",
        "Webex", "WhatsApp", "Telegram", "Skype",
    ]

    private(set) var history: [Capture] = []
    var onChange: ((Int) -> Void)?
    var onIsland: ((Island) -> Void)?

    private let prefs: Preferences
    private var poller: Timer?
    private var seen: Set<String> = []
    /// Avisos del modo «Después de macOS» a la espera de que su banner se vaya.
    private var waiting: [(id: String, island: Island, since: Date)] = []
    /// Banners ya movidos fuera de pantalla: la posición se escribe una sola vez por aviso.

    init(prefs: Preferences) {
        self.prefs = prefs
        load()
        if !history.isEmpty {
            NSLog("[NotchBar] avisos: \(history.count) entrada(s) recuperadas del registro")
        }
    }

    // MARK: - Ciclo

    func start() {
        guard poller == nil else { return }
        // Todo el espejo depende de leer el árbol de Accesibilidad del Centro de notificaciones: sin
        // permiso, `readBanners()` devuelve `nil` en silencio y ningún aviso llega al notch. Cada
        // recompilación re-firma el binario y macOS retira el concedido —y en macOS 27 el toggle puede
        // quedar azul sobre una entrada obsoleta—, así que se comprueba y se pide aquí con el diálogo
        // del sistema, igual que `MediaKeys`, en vez de fallar sin decir por qué.
        if !AXIsProcessTrusted() {
            NSLog("[NotchBar] avisos: falta el permiso de Accesibilidad; no se espejará ningún aviso. "
                + "Concédelo en «Control de dispositivos y acceso a datos» y reinicia NotchBar "
                + "(si el toggle ya estaba azul, vuelve a `tccutil reset Accessibility dev.notchbar.app`).")
            AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionPrompt.takeRetainedValue(): true] as CFDictionary)
        }
        // Todo lo que ya está en pantalla al arrancar se da por visto. Medido: un banner aparcado
        // (ventana en y = -100000) **no se jubila** — sigue en la lista AX minutos después—, así que
        // sin esta siembra cada relanzamiento volvería a espejar el aviso viejo, duplicaría el
        // registro y contaría un aviso espejado que nadie ha publicado.
        if let banners = Self.readBanners() { seen = Set(banners.map { $0.id }) }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        poller = timer
        NSLog("[NotchBar] avisos: a la escucha del Centro de notificaciones "
            + "(modo \(mode.rawValue), \(history.count) en registro)")
    }

    func stop() {
        poller?.invalidate()
        poller = nil
    }

    var mode: BannerMode {
        switch prefs.notificationBannerMode {
        case "after": return .after
        case "both": return .both
        default: return .hide
        }
    }

    // MARK: - Sondeo

    private func poll() {
        guard prefs.appNotificationsEnabled else { return }
        let banners = Self.readBanners()
        if let banners {
            for banner in banners where !seen.contains(banner.id) {
                seen.insert(banner.id)
                // App vetada en Ajustes: ni se espeja, ni entra en el registro, ni se toca su
                // banner de macOS (sigue su curso nativo).
                if prefs.isNotificationBlocked(banner.app) {
                    NSLog("[NotchBar] aviso ignorado por filtro de app: «\(banner.app)»")
                    continue
                }
                receive(banner)
            }
            // El identificador del banner es un UUID nuevo en cada publicación: la lista de vistos solo
            // hace falta mientras el aviso está en pantalla.
            if seen.count > 200 { seen = Set(history.prefix(100).map { $0.id }) }
        }
        releaseWaiting(banners: banners)
    }

    /// Modo «Después de macOS»: la isla sale cuando el banner se jubila solo. Si el banner no llega a
    /// irse (aviso persistente), se presenta tras el tope para no perderlo.
    private func releaseWaiting(banners: [Banner]?) {
        guard !waiting.isEmpty else { return }
        var keep: [(id: String, island: Island, since: Date)] = []
        for item in waiting {
            let gone = banners.map { list in !list.contains { $0.id == item.id } } ?? false
            if gone || Date().timeIntervalSince(item.since) > Self.afterWaitCap {
                NSLog("[NotchBar] isla tras el banner de macOS: «\(item.island.title)»")
                onIsland?(item.island)
            } else {
                keep.append(item)
            }
        }
        waiting = keep
    }

    private func receive(_ banner: Banner) {
        let capture = Capture(id: banner.id, app: banner.app, title: banner.title,
                              subtitle: banner.subtitle, body: banner.body)
        history.insert(capture, at: 0)
        if history.count > Self.historyCap { history.removeLast(history.count - Self.historyCap) }
        save()
        prefs.addNotificationMirrored()
        onChange?(history.count)

        let kind = Self.classify(capture.app)
        switch kind {
        case .incomingCall where !prefs.callIslandsEnabled: return
        case .message where !prefs.messageIslandsEnabled: return
        default: break
        }

        var island = Island(kind: kind,
                            title: capture.title.isEmpty ? capture.app : capture.title,
                            detail: capture.line,
                            ttl: Self.islandTTL)
        island.icon = Self.icon(forApp: capture.app)
        island.body = capture.line
        island.ref = capture.id
        NSLog("[NotchBar] aviso espejado: «\(capture.app)» «\(capture.title)» "
            + "(\(history.count) en registro)")

        switch mode {
        case .hide:
            Self.park(banner.element)
            onIsland?(island)
        case .both:
            onIsland?(island)
        case .after:
            waiting.append((id: capture.id, island: island, since: Date()))
        }
    }

    static let islandTTL: TimeInterval = 9
    static let historyCap = 30
    /// Tope del modo «Después de macOS»: si el banner no se va, la isla sale de todas formas.
    static let afterWaitCap: TimeInterval = 12

    private static func classify(_ app: String) -> Island.Kind {
        if callApps.contains(app) { return .incomingCall }
        if messageApps.contains(app) { return .message }
        return .appNotification
    }

    /// Icono de la app emisora: se busca por nombre visible entre las apps en marcha y, si no, entre
    /// las registradas en LaunchServices. No se copia ningún recurso de la app observada.
    private static func icon(forApp app: String) -> NSImage? {
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == app || $0.bundleIdentifier == app
        }), let icon = running.icon {
            return icon
        }
        let url = URL(fileURLWithPath: "/Applications/\(app).app")
        if FileManager.default.fileExists(atPath: url.path) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }

    // MARK: - Registro en disco

    private var file: URL { ApplicationSupport.file("notifications.json") }

    private func load() {
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode([Capture].self, from: data) else { return }
        history = stored
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: file, options: .atomic)
    }

    // MARK: - Acciones del usuario

    /// Quitar del registro y, si el banner sigue en pantalla, descartarlo con su acción `Cerrar`.
    func dismiss(_ id: String) {
        history.removeAll { $0.id == id }
        save()
        onChange?(history.count)
        if let element = (Self.readBanners() ?? []).first(where: { $0.id == id })?.element {
            Self.performClose(element)
        }
        NSLog("[NotchBar] aviso descartado: \(id.prefix(8)) (\(history.count) en registro)")
    }

    /// Vaciar el registro de golpe. Cierra también los banners que sigan en pantalla, que es lo que se
    /// espera de «quitarlos todos» cuando el modo no los esconde.
    func clearAll() {
        guard !history.isEmpty else { return }
        for banner in Self.readBanners() ?? [] {
            if let element = banner.element { Self.performClose(element) }
        }
        let cleared = history.count
        history.removeAll()
        save()
        onChange?(0)
        NSLog("[NotchBar] registro de avisos vaciado (\(cleared) entrada(s))")
    }

    /// Abrir la app emisora (lo que hace la app observada al pulsar «Mostrar» en el banner).
    func open(_ id: String) {
        guard let capture = history.first(where: { $0.id == id }) else { return }
        // Con el banner a la vista manda su propia acción «Mostrar»; si ya lo sacamos de pantalla
        // (modo «Solo NotchBar») o ya se jubiló, lo que abre es la app emisora.
        if mode != .hide,
           let element = (Self.readBanners() ?? []).first(where: { $0.id == id })?.element,
           Self.performShow(element) {
            NSLog("[NotchBar] aviso «\(capture.title)」abierto desde su banner")
            return
        }
        let app = NSWorkspace.shared.runningApplications.first { $0.localizedName == capture.app }
        app?.activate(options: [.activateAllWindows])
        NSLog("[NotchBar] abierto «\(capture.app)» desde el aviso"
            + (app == nil ? " (sin proceso visible)" : ""))
    }

    // MARK: - Accessibilidad del Centro de notificaciones

    private struct Banner {
        var id: String
        var app: String
        var title: String
        var subtitle: String?
        var body: String?
        var element: AXUIElement?
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func text(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute as String) as? [AXUIElement]) ?? []
    }

    /// Localiza el proceso del Centro de notificaciones en cada sondeo: puede reiniciarse.
    private static var centerPID: pid_t? {
        NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == "com.apple.notificationcenterui"
        }?.processIdentifier
    }

    private static func readBanners() -> [Banner]? {
        guard let pid = centerPID else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let windows = attribute(app, kAXWindowsAttribute as String) as? [AXUIElement] else { return nil }
        var found: [Banner] = []
        for window in windows where text(window, kAXTitleAttribute as String) == "Notification Center" {
            collect(from: window, depth: 0, into: &found)
        }
        return found
    }

    /// Desciende hasta los `AXGroup` con identificador de aviso; cualquier otro grupo se ignora.
    private static func collect(from element: AXUIElement, depth: Int, into found: inout [Banner]) {
        guard depth < 8 else { return }
        let kids = children(of: element)
        if let id = text(element, "AXIdentifier"), id.count >= 30, kids.contains(where: {
            text($0, "AXIdentifier") == "title"
        }) {
            found.append(banner(id: id, element: element, kids: kids))
            return
        }
        for kid in kids { collect(from: kid, depth: depth + 1, into: &found) }
    }

    private static func banner(id: String, element: AXUIElement, kids: [AXUIElement]) -> Banner {
        func labelled(_ wanted: String) -> String? {
            kids.first { text($0, "AXIdentifier") == wanted }
                .flatMap { text($0, kAXValueAttribute as String) }
        }
        // El `AXDescription` del grupo es «App, Título, Subtítulo, Cuerpo». El cuerpo puede llevar
        // comas, así que se parten solo los tres primeros campos.
        let parts = (text(element, kAXDescriptionAttribute as String) ?? "")
            .split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let title = labelled("title") ?? (parts.count > 1 ? parts[1] : "")
        // El `AXDescription` tiene tres campos cuando el aviso no lleva subtítulo: ahí el tercero es el
        // **cuerpo** (medido con `display notification` sin subtitle), no un subtítulo.
        let third = parts.count > 2 ? parts[2] : nil
        let fourth = parts.count > 3 ? parts[3] : nil
        let subtitle = labelled("subtitle") ?? (fourth != nil ? third : nil)
        let body = labelled("body") ?? ((fourth ?? third)?.isEmpty == false ? fourth ?? third : nil)
        return Banner(id: id, app: parts.first ?? "Aviso", title: title,
                      subtitle: subtitle, body: body, element: element)
    }

    /// Sacar el banner de pantalla moviendo la `AXWindow` que lo aloja: es el único nodo de la cadena
    /// que acepta el desplazamiento (el grupo del aviso lo ignora y el `AXScrollArea` lo rechaza).
    private static func park(_ element: AXUIElement?) {
        guard let element, let window = hostingWindow(of: element) else { return }
        var point = CGPoint(x: 0, y: -100_000)
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        let error = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        if error != .success {
            NSLog("[NotchBar] avisos: el banner no se movió (AXError \(error.rawValue))")
        }
    }

    private static func hostingWindow(of element: AXUIElement) -> AXUIElement? {
        var current = element
        for _ in 0..<8 {
            guard let raw = attribute(current, kAXParentAttribute as String),
                  CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            let parent = (raw as! AXUIElement)
            if text(parent, kAXRoleAttribute as String) == (kAXWindowRole as String) { return parent }
            current = parent
        }
        return nil
    }

    /// Los nombres de acción del banner están localizados (en esta máquina salen `Mostrar detalles`,
    /// `Mostrar` y `Cerrar`), así que se buscan también sus equivalentes en inglés.
    private static func performClose(_ element: AXUIElement) {
        performAny(of: ["cerrar", "close", "dismiss"], on: element)
    }

    @discardableResult
    private static func performShow(_ element: AXUIElement) -> Bool {
        performAny(of: ["mostrar", "show", "open"], on: element)
    }

    @discardableResult
    private static func performAny(of candidates: [String], on element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let list = names as? [String],
              let match = list.first(where: { candidate in
                  candidates.contains(candidate.lowercased())
              }) else { return false }
        return AXUIElementPerformAction(element, match as CFString) == .success
    }
}
