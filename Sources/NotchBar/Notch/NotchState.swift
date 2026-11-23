import Foundation

enum NotchState {
    case collapsed
    case peek
    case expanded
    /// Cromo de isla (H7): ventana estrecha centrada en el notch, más alta que la píldora y mucho
    /// más angosta que el panel. Medida en `evidence/island-notification-live.txt`.
    case island
    /// HUD de nivel (H10): volumen, brillo o Bloq Mayús. Medido sobre la app observada: ventana de
    /// 380×142 pt (408 con Bloq Mayús) y una cola de 504×168 antes de plegarse.
    case hud

    var showsWideChrome: Bool { self != .collapsed }
    /// Estados con barra de pestañas y tarjetas; la isla no las tiene.
    var isPanel: Bool { self == .peek || self == .expanded }
}
