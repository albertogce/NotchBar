import AppKit

/// Aviso puntual que se presenta en la banda del notch. La app observada coloca islas en huecos con
/// énfasis (`IslandLayout.Slot/Align/Emphasis`) y los valores numéricos de prioridad no están en
/// ningún recurso, así que el orden es propio y está declarado [INF] en SPEC.md §9.3.
struct Island: Identifiable, Equatable {
    /// Los casos salen de los avisos que la app observada declara como `IslandNotification.*` (lista en
    /// `evidence/island-notification-cases.txt`): familia de batería, familia de tiempo, las tres de M2
    /// y `AgentCostSummary` de M4. La isla de permiso no está en esa lista pero sí su superficie: el
    /// ajuste «Agent Permission Islands», el tipo `IslandActionButton` y las cadenas de petición/aprobación.
    /// No están ahí el clima ni la batería, que solo cambian la píldora, ni los
    /// `aiUsage*` de cuota remota, que no se pueden provocar sin claves de terceros.
    enum Kind: Int, Comparable {
        case unplugged, charging, batteryFull, lowPowerMode, caffeineOn
        /// Resumen de batería y hora al despertar (H12): propio, no está en la lista observada.
        case wakeSummary
        case breakReminder, pomodoroPhase, timerDone
        case lowBattery
        case agentActivity, agentCostSummary
        case appNotification, message, incomingCall
        case agentPermission

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }

        /// Un aviso de más prioridad desplaza al que esté presentado.
        var preempts: Bool { self >= .timerDone }

        /// La petición de permiso no caduca: se resuelve o la da por abandonada el plazo del socket.
        var waitsForDecision: Bool { self == .agentPermission }

        /// Las tres de M2 llevan el icono de la app emisora dentro del círculo; las demás, un glifo
        /// tintado dentro de un anillo (medido en `evidence/notchy-lowbatt-island.png`).
        var usesAppIcon: Bool { self == .appNotification || self == .message || self == .incomingCall }

        /// Color del anillo y del glifo. El rojo del nivel bajo está medido (`rgb(183,50,43)`); los
        /// demás son elección propia [INF].
        var tint: NSColor {
            switch self {
            case .lowBattery: return NSColor(red: 183/255, green: 50/255, blue: 43/255, alpha: 1)
            case .charging, .batteryFull: return .systemGreen
            case .unplugged, .lowPowerMode: return .systemYellow
            case .caffeineOn: return .systemBrown
            case .wakeSummary: return .systemGreen
            case .breakReminder, .pomodoroPhase, .timerDone: return .systemTeal
            case .agentActivity, .agentCostSummary: return .systemIndigo
            case .agentPermission: return .systemOrange
            case .appNotification, .message, .incomingCall: return .white
            }
        }

        /// Glifo del anillo cuando no hay icono de app.
        var symbol: String {
            switch self {
            case .lowBattery: return "battery.25"
            case .charging: return "battery.100.bolt"
            case .batteryFull: return "battery.100"
            case .unplugged: return "powerplug"
            case .caffeineOn: return "cup.and.saucer.fill"
            case .wakeSummary: return "battery.75"
            case .lowPowerMode: return "bolt.horizontal"
            case .breakReminder: return "cup.and.saucer"
            case .pomodoroPhase: return "timer"
            case .timerDone: return "alarm"
            case .agentActivity: return "terminal"
            case .agentCostSummary: return "chart.bar.xaxis"
            case .agentPermission: return "hand.raised.fill"
            case .appNotification: return "bell"
            case .message: return "message"
            case .incomingCall: return "phone.fill"
            }
        }
    }

    /// Botón del cromo de isla (el tipo observado `IslandActionButton`). `outcome` es lo que se
    /// devuelve al agente: `allow`, `always` o `deny`, que son los valores del campo `behavior` del
    /// `PermissionRequest` documentados públicamente por los agentes.
    struct Action: Equatable {
        var title: String
        var outcome: String
    }

    private static var counter: Int = 0

    let id: Int
    let kind: Kind
    let title: String
    var detail: String?
    /// Segundos que permanece visible; `nil` = hasta que el contenido cambie.
    var ttl: TimeInterval?
    /// Icono de la app emisora (islas de aviso/mensaje/llamada). Fuera de la igualdad: no es dato.
    var icon: NSImage?
    /// Cuerpo completo, envuelto a dos líneas dentro de la isla.
    var body: String?
    /// Referencia opaca del origen (el identificador del banner espejado) para actuar sobre él.
    var ref: String?
    /// Pulsadores del cromo: solo las islas que esperan una decisión los llevan.
    var actions: [Action] = []

    init(kind: Kind, title: String, detail: String? = nil, ttl: TimeInterval? = 5.0,
         body: String? = nil, ref: String? = nil, actions: [Action] = []) {
        Self.counter += 1
        self.id = Self.counter
        self.kind = kind
        self.title = title
        self.detail = detail
        self.ttl = ttl
        self.body = body
        self.ref = ref
        self.actions = actions
    }

    static func == (lhs: Island, rhs: Island) -> Bool {
        lhs.id == rhs.id && lhs.kind == rhs.kind && lhs.title == rhs.title && lhs.detail == rhs.detail
            && lhs.actions == rhs.actions
    }
}
