import AppKit

/// Lo que se dibuja en la píldora. La vista solo recibe texto y proporciones: el contenido se
/// compone en el controlador para que el árbol de Accessibilidad siga siendo un único `AXGroup`
/// (obligación O3), sin `AXStaticText` expuestos.
struct NotchContent: Equatable {
    struct Row: Equatable {
        var label: String
        var value: String?
        var fraction: Double?
    }

    /// Línea en la banda de reposo (`Music Peek` / `Timer Peek` observados).
    var compact: String? = nil
    var rows: [Row] = []
    /// Tarjetas del panel expandido (una por módulo, tres por fila como las medidas en H5).
    var cards: [Card] = []
    /// Isla de aviso/mensaje/llamada: cromo propio, más estrecho que el panel (H7).
    var island: IslandCard? = nil
    /// HUD de nivel (H10): volumen, brillo, retroiluminación, Bloq Mayús o tecla pulsada.
    var hud: HUDCard? = nil
    /// Tarjeta de estadísticas del sistema (H8): solo se dibuja mientras el puntero descansa sobre el
    /// botón de cabecera, como midió `evidence/system-stats-flyout.txt`.
    var stats: Stats? = nil
    /// Chip de batería de la cabecera (medido 65×30 con su valor, p. ej. «79 %»).
    var batteryChip: BatteryChip? = nil
    /// Aviso transitorio (p. ej. «copiado»): lo pone el controlador y lo retira solo; se dibuja
    /// flotando sobre el cuerpo del panel para que la confirmación se vea sin cambiar de estado.
    var notice: String? = nil

    struct BatteryChip: Equatable {
        var percent: Int
        var charging: Bool

        /// Glifo según el nivel, como los nombres de símbolo que deja ver el asset catalog del
        /// sistema. Con carga se añade el rayo.
        var symbol: String {
            if charging { return "battery.100.bolt" }
            switch percent {
            case ..<11: return "battery.0percent"
            case ..<35: return "battery.25percent"
            case ..<60: return "battery.50percent"
            case ..<85: return "battery.75percent"
            default: return "battery.100percent"
            }
        }
    }

    /// Flyout abierto: qué botón de la cabecera lo llamó, sus filas ya en el orden medido y la
    /// clasificación activa de procesos.
    struct Stats: Equatable {
        var flyout: NotchHeaderButton
        var meters: [StatRow]
        var processes: [StatRow]
        var ranking: String
        /// Proceso del listado armado para cerrar: un segundo toque sobre la misma fila lo termina.
        var armedKill: pid_t? = nil
    }

    /// Lo que se pinta dentro del cromo de isla. `windowWidth` ya viene acotado por el contenido: la
    /// app observada mide su texto (ancho medido entre 344 y 640 pt con tope en 640).
    struct IslandCard: Equatable {
        var title: String
        var body: String
        var kind: Island.Kind
        var windowWidth: CGFloat
        /// Filas de texto dibujadas: el título más una o dos del cuerpo. Manda la altura de la ventana
        /// (168 pt con dos, 180 con tres: medidas en la app observada).
        var rows: Int
        /// Pulsadores del cromo (islas de permiso). Vacío en las demás.
        var actions: [Island.Action] = []

        var windowHeight: CGFloat { NotchGeometry.islandWindowHeight(rows: rows) }
        var bodyHeight: CGFloat { NotchGeometry.islandBodyHeight(rows: rows) }
    }

    struct Card: Equatable {
        var title: String
        var symbol: String
        var primary: String?
        var secondary: String?
        /// Filas clicables del interior de la tarjeta (historial de copias, baldas del estante).
        var lines: [Line] = []
        /// Rejilla clicable: miniaturas del estante o celdas de pestañas en los ajustes del panel.
        var cells: [Cell] = []
        /// Vista de batería (pestaña Batería, séptima ronda): cápsula con porcentaje y mosaico de
        /// métricas. Los textos vienen ya formateados; el dibujo no hace aritmética.
        var gauge: BatteryGauge? = nil
        var cellStyle: CellStyle = .thumbs
        /// Columnas de la rejilla; 0 las calcula del ancho disponible.
        var cellColumns: Int = 0
    }

    /// Cómo se pinta cada celda de la rejilla: miniatura apilada con su nombre, o fila corta con
    /// icono, nombre y estado (✓/○).
    enum CellStyle: Int, Equatable {
        case thumbs
        case tabs
    }

    /// Celda de rejilla. `thumb` va en PNG ya reducido (Data es Equatable; NSImage no lo es, y
    /// `NotchContent` compara entero para saber si hay que redibujar). `on` es el estado del
    /// conmutador en las celdas de pestañas; en miniaturas va a `nil`.
    struct Cell: Equatable {
        var id: String
        var title: String
        var symbol: String? = nil
        var thumb: Data? = nil
        var on: Bool? = nil
    }

    /// Cromo del HUD de nivel. Los altos los fija el controlador desde la geometría medida: los
    /// niveles conservan la ventana observada y los estados (Bloq Mayús, tecla) cuelgan una fila
    /// bajo el recorte, donde el bisel físico no tapa nada.
    struct HUDCard: Equatable {
        enum Kind: Int {
            case volume, brightness, capsLock, keyboardBacklight, keystroke

            /// Nombre propio de cada HUD: la app observada no deja ver sus rótulos en el volcado.
            var title: String {
                switch self {
                case .volume: return "Volumen"
                case .brightness: return "Brillo"
                case .capsLock: return "Bloq Mayús"
                case .keyboardBacklight: return "Teclado"
                case .keystroke: return "Tecla"
                }
            }

            var symbol: String {
                switch self {
                case .volume: return "speaker.wave.2.fill"
                case .brightness: return "sun.max.fill"
                case .capsLock: return "capslock.fill"
                case .keyboardBacklight: return "keyboard.fill"
                case .keystroke: return "keyboard"
                }
            }

            /// Solo los niveles llevan barra; Bloq Mayús y la tecla pulsada son estados.
            var hasLevel: Bool {
                self == .volume || self == .brightness || self == .keyboardBacklight
            }

            /// Ancho de ventana medido. Volumen 380 y Bloq Mayús 408; los demás no se pudieron
            /// provocar en la app observada y comparten el de volumen [INF].
            var windowWidth: CGFloat {
                self == .capsLock ? NotchGeometry.hudCapsWindowWidth : NotchGeometry.hudWindowWidth
            }
        }

        var kind: Kind
        var title: String
        /// Nivel 0…1; `nil` cuando el HUD no es un nivel.
        var fraction: Double?
        /// Estado sin nivel («Activado», «Silencio»): es lo que se lee a la derecha.
        var note: String? = nil
        var windowHeight: CGFloat
        var bodyHeight: CGFloat

        var windowWidth: CGFloat { kind.windowWidth }
        /// Texto del nivel a la derecha: porcentaje en los niveles y el estado en los demás.
        var readout: String? {
            if let fraction { return "\(Int((fraction * 100).rounded())) %" }
            return note ?? title
        }
    }

    /// Una línea de lista dentro de una tarjeta. `mark` es el glifo de la derecha (fijar / sumar),
    /// `mark2` el de su izquierda (quitar / restar) y `id` lo que recibe el controlador cuando el
    /// pulsador cae sobre la fila.
    struct Line: Equatable {
        var text: String
        var mark: String? = nil
        var mark2: String? = nil
        var id: String? = nil
        /// Fila enriquecida (pestaña Rápidos, séptima ronda): icono a la izquierda, valor grueso a
        /// la derecha antes de los glifos, y chapa de conmutador si `on` no es nil y no hay `mark`.
        var symbol: String? = nil
        var value: String? = nil
        var on: Bool? = nil
    }

    /// Datos de la vista de batería: relleno de la cápsula, rayo de carga y cuatro mosaicos.
    struct BatteryGauge: Equatable {
        var percent: Int
        var isCharging: Bool
        var healthText: String
        var conditionText: String
        var cyclesText: String
        var wattsText: String
        var adapterText: String
        var remainingText: String?
        var autonomyText: String?
    }

    static let batteryName = "Batería"
    static let timerName = "Temporizador"
    static let pomodoroName = "Pomodoro"
    static let breakName = "Descanso"
    static let weatherName = "Tiempo"

    static func name(for phase: TimerService.Phase) -> String {
        switch phase {
        case .idle: return timerName
        case .timer: return timerName
        case .pomodoroWork: return pomodoroName
        case .pomodoroBreak: return breakName
        }
    }
}
