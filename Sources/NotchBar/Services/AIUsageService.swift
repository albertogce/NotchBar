import Foundation

/// M4: uso de IA local y actividad de agentes.
///
/// La app observada tiene dos mitades: un motor remoto de cuotas (`Notchy_UsageCore.bundle`, 56 plugins
/// JS con `defineProvider`, aprobaciones y cookies del navegador) y el rastreo de los registros que cada
/// agente deja en el disco. **La mitad remota está fuera de alcance** (pide claves y OAuth de terceros,
/// como Spotify/YouTube Music en H4). Aquí se implementa la mitad local, que es la observable en esta
/// máquina: las rutas de estado están leídas del binario (apéndice H9 en `evidence/`) y en este equipo
/// no existe ninguna, así que el estado vacío es exactamente lo que la app de referencia enseña aquí.
///
/// Los chips de la pestaña son los casos de `AIUsageTab.AIProviderCases` leídos por símbolos: `remote`,
/// `overview`, `claude`, `codex`, `cursor`, `antigravity`, `copilot`, `opencode`. Se replica `overview`
/// y los seis proveedores locales; `remote` queda fuera de alcance declarado.
final class AIUsageService {
    /// Un proveedor de la lista observada, con las rutas de estado que el binario menciona.
    struct Provider: Equatable {
        var id: String
        var name: String
        var paths: [String]
        /// Sesiones encontradas (ficheros `*.jsonl` y `*.db` bajo esas rutas).
        var sessions: Int
        var lastActivity: Date?
        /// `running` / `waiting` / `idle`: los tres estados de las filas de agente observadas
        /// (`AgentStateRow` con las cadenas `running`, `waiting`, `idle`).
        var state: String
        /// El hook ya habló de este proveedor: su estado manda y la heurística de disco no lo pisa.
        var stateFromHook = false
    }

    /// Una entrada del registro de actividad que pasó por el hook de agentes.
    struct Activity: Equatable {
        var id: String
        var provider: String
        var event: String
        var detail: String?
        var at: Date
        /// `allow` / `deny` / `always` cuando el evento pedía decisión.
        var decision: String?
    }

    private static let storeName = "agent-activity.json"
    private static let storeVersionKey = "notchbar.ai.activity.v1"
    private static let historyLimit = 60
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path

    private(set) var providers: [Provider] = AIUsageService.localProviders()
    private(set) var activity: [Activity] = []
    /// Días consecutivos con actividad y el mejor racho de los últimos treinta, que es lo que la app
    /// observada llama `AIUsageStreakCard` sobre `AIDayBucket`.
    private(set) var currentStreak = 0
    private(set) var longestStreak = 0

    var onIsland: ((Island) -> Void)?
    /// Aviso al controlador para que rehaga contenido (píldora y pestaña).
    var onUpdate: (() -> Void)?

    private let storeURL = ApplicationSupport.file(AIUsageService.storeName)
    private let calendar = Calendar.current
    private let prefs: Preferences
    private var scanTimer: Timer?
    /// Decisiones pendientes: la respuesta hay que devolverla por la conexión que abrió el agente.
    private var pending: [String: (String?) -> Void] = [:]

    init(prefs: Preferences = Preferences()) {
        self.prefs = prefs
        load()
        scan()
    }

    func start() {
        scan()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            self?.scan()
            self?.onUpdate?()
        }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
    }

    func stop() {
        scanTimer?.invalidate()
        scanTimer = nil
    }

    // MARK: - Rastreo local

    /// id, nombre descriptivo propio y rutas leídas del binario de la app observada
    /// (`evidence/aiusage-hook-strings.txt`). No se copia ningún recurso: los glifos salen de
    /// `NSImage(systemSymbolName:)`. Son **solo** las carpetas de sesiones: donde los agentes guardan
    /// credenciales (`.credentials.json`, `auth.json`, tokens de OAuth) no se mira.
    static func localProviders() -> [Provider] {
        let home = AIUsageService.home
        return [
            Provider(id: "claude", name: "Claude",
                     paths: ["\(home)/.claude/projects", "\(home)/.config/claude/projects"],
                     sessions: 0, lastActivity: nil, state: "idle"),
            Provider(id: "codex", name: "Codex",
                     paths: ["\(home)/.codex/sessions"],
                     sessions: 0, lastActivity: nil, state: "idle"),
            Provider(id: "cursor", name: "Editor de Cursor",
                     paths: ["\(home)/.cursor/ai-tracking",
                             "\(home)/Library/Application Support/Cursor/User/globalStorage"],
                     sessions: 0, lastActivity: nil, state: "idle"),
            Provider(id: "antigravity", name: "Antigravity",
                     paths: ["\(home)/.gemini/antigravity/brain", "\(home)/.gemini/antigravity-ide/brain"],
                     sessions: 0, lastActivity: nil, state: "idle"),
            Provider(id: "copilot", name: "Copiloto",
                     paths: ["\(home)/.config/github-copilot"],
                     sessions: 0, lastActivity: nil, state: "idle"),
            Provider(id: "opencode", name: "CLI abierta",
                     paths: ["\(home)/.config/opencode", "\(home)/.local/share/opencode"],
                     sessions: 0, lastActivity: nil, state: "idle"),
        ]
    }

    /// Recorre las rutas y cuenta sesiones. Solo mira metadatos: no abre el contenido de los registros,
    /// que son conversaciones ajenas.
    func scan() {
        let manager = FileManager.default
        for index in providers.indices {
            var sessions = 0
            var last: Date?
            var present = false
            for path in providers[index].paths where manager.fileExists(atPath: path) {
                present = true
                let entries = (try? manager.contentsOfDirectory(atPath: path)) ?? []
                sessions += entries.filter { $0.hasSuffix(".jsonl") || $0.hasSuffix(".db") }.count
                for entry in entries.prefix(200) {
                    let attributes = try? manager.attributesOfItem(atPath: path + "/" + entry)
                    if let date = attributes?[.modificationDate] as? Date {
                        last = max(last ?? date, date)
                    }
                }
            }
            providers[index].sessions = sessions
            providers[index].lastActivity = last
            // El hook manda `SessionStart`/`Stop`; sin conexión de hook, la antigüedad del registro
            // decide si se considera activo. Se reevalúa en cada pasada: si solo se hiciera al salir
            // de `idle`, un proveedor quedaría «activo» para siempre tras un rato de uso.
            if !providers[index].stateFromHook {
                let fresh = present && last.map { Date().timeIntervalSince($0) < 120 } == true
                providers[index].state = fresh ? "running" : "idle"
            }
        }
        recomputeStreak()
    }

    private func recomputeStreak() {
        let days = Set(activity.map { calendar.startOfDay(for: $0.at) })
        var streak = 0
        var cursor = calendar.startOfDay(for: Date())
        while days.contains(cursor),
              let previous = calendar.date(byAdding: .day, value: -1, to: cursor) {
            streak += 1
            cursor = previous
        }
        currentStreak = streak
        var best = 0
        var running = 0
        var lastDay: Date?
        for day in Set(activity.map { calendar.startOfDay(for: $0.at) }).sorted() {
            let consecutive = lastDay.map { calendar.isDate($0, inSameDayAs:
                calendar.date(byAdding: .day, value: -1, to: day) ?? day) } ?? false
            running = consecutive ? running + 1 : 1
            best = max(best, running)
            lastDay = day
        }
        longestStreak = max(best, streak)
    }

    // MARK: - Eventos del hook

    /// Mete el evento en el registro y decide qué isla sale. Los eventos que piden decisión dejan su
    /// conexión abierta hasta que alguien llame a `decide(ref:outcome:)`.
    func ingest(_ event: AgentHookSocket.Event, reply: @escaping (String?) -> Void) {
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let entry = Activity(id: "\(event.provider)-\(event.kind.rawValue)-\(stamp)",
                             provider: Self.providerName(event.provider),
                             event: event.kind.rawValue,
                             detail: event.tool ?? event.message,
                             at: Date(), decision: nil)
        activity.insert(entry, at: 0)
        NSLog("%@", "[NotchBar] hook: \(event.provider) \(event.kind.rawValue)"
            + (entry.detail.map { " «\($0)»" } ?? ""))
        if activity.count > Self.historyLimit { activity.removeLast(activity.count - Self.historyLimit) }

        switch event.kind {
        case .permissionRequest, .preToolUseApproval:
            // «Agent Permission Islands» apagado: se contesta `nil` enseguida para que el agente siga
            // su propio flujo de permiso y no se quede con la conexión colgada.
            guard prefs.aiAgentApprovals, prefs.aiAgentActivity else {
                reply(nil)
                break
            }
            pending[entry.id] = reply
            setState(provider: event.provider, state: "waiting")
            onIsland?(Island(kind: .agentPermission,
                             title: "Pide permiso para «\(permissionSubject(event))»",
                             detail: Self.providerName(event.provider),
                             ttl: Self.approvalWindow,
                             ref: entry.id,
                             actions: [Island.Action(title: "Permitir", outcome: "allow"),
                                       Island.Action(title: "Siempre", outcome: "always"),
                                       Island.Action(title: "Denegar", outcome: "deny")]))
        case .sessionStart:
            // Sin aviso al abrir una sesión: el usuario pidió que la píldora no indique nada cuando
            // arranca un agente. Solo se apunta el estado para la pestaña.
            setState(provider: event.provider, state: "running")
        case .stop, .sessionEnd:
            setState(provider: event.provider, state: "idle")
            if event.kind == .sessionEnd, prefs.aiTurnCostIslands {
                onIsland?(Island(kind: .agentCostSummary, title: "Cierre de sesión",
                                 detail: costLine(event), ttl: 6))
            }
            reply(nil)
        case .notification:
            if let message = event.message, prefs.aiAgentActivity, !prefs.aiHidePersonalInfo {
                onIsland?(Island(kind: .agentActivity, title: "El agente avisa",
                                 detail: message, ttl: 5))
            }
            reply(nil)
        case .userPromptSubmit, .preToolUse, .postToolUse:
            reply(nil)
        }
        save()
        onUpdate?()
    }

    /// Decide una petición abierta. `outcome` es `allow`, `deny` o `always`.
    func decide(ref: String, outcome: String) {
        guard let reply = pending.removeValue(forKey: ref) else { return }
        if let index = activity.firstIndex(where: { $0.id == ref }) {
            var updated = activity[index]
            updated.decision = outcome
            activity[index] = updated
        }
        setState(provider: nil, state: outcome == "deny" ? "idle" : "running", ref: ref)
        save()
        onUpdate?()
        reply(outcome)
    }

    /// El socket caducó una petición sin decisión: se quita de pendientes y se anota. La conexión ya
    /// está cerrada, así que aquí **no** se intenta responder.
    func abandon(provider: String, kind: AgentHookSocket.Event.Kind) {
        let prefix = "\(provider)-\(kind.rawValue)-"
        guard let key = pending.keys.first(where: { $0.hasPrefix(prefix) }),
              pending.removeValue(forKey: key) != nil else { return }
        if let index = activity.firstIndex(where: { $0.id == key }) {
            var updated = activity[index]
            updated.decision = "sin decisión"
            activity[index] = updated
        }
        save()
        onUpdate?()
    }

    var pendingRefs: [String] { Array(pending.keys) }

    private func setState(provider id: String?, state: String, ref: String? = nil) {
        let identifier = id ?? activity.first(where: { $0.id == ref })?.provider.lowercased()
        guard let identifier, let index = providers.firstIndex(where: { $0.id == identifier }) else { return }
        providers[index].state = state
        providers[index].stateFromHook = true
    }

    private func costLine(_ event: AgentHookSocket.Event) -> String {
        if let cost = event.raw["total_cost_usd"] as? Double {
            return String(format: "%.3f USD", cost)
        }
        return "sin dato de coste"
    }

    private static func providerName(_ id: String) -> String {
        localProviders().first(where: { $0.id == id })?.name ?? id
    }

    /// Ventana de la isla de permiso: lo que tarda el socket en dar la petición por abandonada, para
    /// que la isla no sobreviva a la conexión que debe responder.
    static let approvalWindow: TimeInterval = 25

    /// De qué habla la petición. Con `settings.aiUsage.hidePersonalInfo` puesto no se saca ni la
    /// herramienta ni el mensaje: el contenido del prompt es dato de una conversación ajena.
    private func permissionSubject(_ event: AgentHookSocket.Event) -> String {
        if prefs.aiHidePersonalInfo { return "una acción" }
        return event.tool ?? event.message ?? "una acción"
    }

    // MARK: - Presentación

    var isEmpty: Bool { activity.isEmpty && providers.allSatisfy { $0.sessions == 0 } }

    var summaryLine: String {
        let sessions = providers.reduce(0) { $0 + $1.sessions }
        return "\(sessions) sesiones locales · racha \(currentStreak) d"
    }

    /// Estado vacío propio: la app observada enseña el suyo cuando no encuentra registros, y aquí no
    /// hay ninguno.
    var emptyLine: String {
        "Sin registros locales en las rutas miradas"
    }

    // MARK: - Persistencia

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object[Self.storeVersionKey] as? [[String: Any]] else { return }
        activity = items.compactMap { item in
            guard let provider = item["provider"] as? String, let event = item["event"] as? String,
                  let stamp = item["at"] as? Double else { return nil }
            return Activity(id: (item["id"] as? String) ?? "\(provider)-\(event)-\(Int(stamp))",
                            provider: provider, event: event,
                            detail: (item["detail"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                            at: Date(timeIntervalSince1970: stamp),
                            decision: (item["decision"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }
        recomputeStreak()
    }

    private func save() {
        let items: [[String: Any]] = activity.map {
            ["id": $0.id, "provider": $0.provider, "event": $0.event,
             "detail": $0.detail ?? "", "at": $0.at.timeIntervalSince1970,
             "decision": $0.decision ?? ""]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [Self.storeVersionKey: items],
                                                    options: [.prettyPrinted]) else { return }
        try? data.write(to: storeURL)
    }
}
