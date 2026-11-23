import AppKit

/// Pestañas del panel expandido. La barra se **midió** en `evidence/notchy-expanded.png`: siete
/// iconos dentro de una píldora a la izquierda, con la activa mostrando icono + nombre. Los nombres
/// de las pestañas que existen en la app observada están en SPEC.md §5; la lista y el orden concretos
/// siguen [UNK], así que esta es la reconstrucción propia con los módulos que NotchBar de verdad
/// tiene detrás (nada de casillas vacías).
enum NotchTab: String, CaseIterable {
    case home
    case timer
    case shelf
    case clipboard
    case battery
    case quick
    case aiUsage
    case settings
    case launcher
    case focus

    var title: String {
        switch self {
        case .home: return "Inicio"
        case .timer: return "Temporizador"
        case .shelf: return "Estante"
        case .clipboard: return "Portapapeles"
        case .battery: return "Batería"
        case .quick: return "Rápidos"
        case .aiUsage: return "Agentes"
        case .settings: return "Ajustes"
        case .launcher: return "Lanzador"
        case .focus: return "Concentración"
        }
    }

    /// Icono de sistema: no se copia ninguno de los recursos de la app observada.
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .timer: return "timer"
        case .shelf: return "shippingbox"
        case .clipboard: return "list.clipboard"
        case .battery: return "battery.100"
        case .quick: return "switch.2"
        case .aiUsage: return "terminal"
        case .settings: return "gearshape"
        case .launcher: return "rocket"
        case .focus: return "moon"
        }
    }

    /// Las siete celdas medidas en `evidence/notchy-expanded.png` son las de la app observada; la barra
    /// propia es más corta porque no hay detrás un módulo por cada hueco. `aiUsage` existe como clave
    /// observable (`settings.tab.aiUsage`) pero **no** estaba en la barra medida, así que nace oculta.
    /// Lanzador y Concentración siguen la misma regla (H10).
    var defaultVisible: Bool { self != .aiUsage && self != .launcher && self != .focus }

    var image: NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    }

    static func stored(_ raw: String?) -> NotchTab {
        raw.flatMap(NotchTab.init(rawValue:)) ?? .home
    }
}

/// Módulos de contenido que se pueden ocultar de la píldora y del panel (cuarta ronda). No son
/// pestañas: una pestaña es un destino del panel; un módulo es una fuente de filas y tarjetas.
enum NotchModule: String, CaseIterable {
    case timer
    case weather
    case battery

    var title: String {
        switch self {
        case .timer: return "Temporizador"
        case .weather: return "Clima"
        case .battery: return "Batería"
        }
    }

    var footnote: String {
        switch self {
        case .timer: return "Temporizador y pomodoro: la cuenta no se dibuja, pero sigue corriendo."
        case .weather: return "Temperatura y descripción, en reposo y en sus tarjetas."
        case .battery: return "Porcentaje y autonomía en la píldora y en sus tarjetas."
        }
    }
}
