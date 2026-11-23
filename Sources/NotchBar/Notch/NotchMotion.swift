import Foundation

/// Modelo de movimiento deducido de la superficie de Ajustes observada: canales `Open`, `Close` y
/// `Hover`, cada uno con `Response` (lo que tarda el muelle en cubrir la distancia; menor = más
/// rápido) y `Damping` (cuánto rebota: 1,00 no rebota, 0,60 rebota una vez). Los perfiles con
/// nombre son `Snappy` y `Calm`; `Calm` es el descrito como «more long and fully damped».
struct NotchMotion {
    var response: TimeInterval
    var damping: Double

    /// Los cuatro canales con ajuste propio observados en la superficie real: `Open`, `Close`,
    /// `Hover` y `Content`. El `rawValue` es el prefijo de las claves `settings.<canal>Response` y
    /// `settings.<canal>Damping`.
    enum Channel: String, CaseIterable {
        case open, close, hover, content

        var defaultMotion: NotchMotion {
            switch self {
            case .open: return .open
            case .close: return .close
            case .hover: return .hover
            case .content: return .content
            }
        }
    }

    /// Valores por defecto propios: la app observada no llegó a escribir estas claves, así que no
    /// hay número de referencia [UNK en SPEC.md §9.6].
    static let open = NotchMotion(response: 0.42, damping: 1.0)
    static let close = NotchMotion(response: 0.34, damping: 1.0)
    static let hover = NotchMotion(response: 0.22, damping: 1.0)
    static let content = NotchMotion(response: 0.30, damping: 1.0)

    /// `brisk` (la referencia `Snappy`) recorta el tiempo y deja un rebote pequeño.
    func profiled(_ name: String) -> NotchMotion {
        guard name == "brisk" else { return self }
        return NotchMotion(response: max(0.12, response * 0.55), damping: min(damping, 0.72))
    }
}

/// Integrador de muelle de segundo orden usado para el ancho de la ventana.
struct SpringValue {
    var value: CGFloat
    var velocity: CGFloat = 0
    private(set) var target: CGFloat

    init(_ value: CGFloat) {
        self.value = value
        self.target = value
    }

    mutating func aim(at target: CGFloat) {
        self.target = target
    }

    /// Devuelve `false` cuando ya está asentado dentro de un píxel de tolerancia.
    @discardableResult
    mutating func step(dt: TimeInterval, motion: NotchMotion) -> Bool {
        guard dt > 0 else { return value != target }
        let omega = 2 * Double.pi / motion.response
        let force = -2.0 * motion.damping * omega * Double(velocity) - omega * omega * Double(value - target)
        velocity += CGFloat(force) * CGFloat(dt)
        value += velocity * CGFloat(dt)
        if abs(value - target) < 0.5 && abs(velocity) < 8 {
            value = target
            velocity = 0
            return false
        }
        return true
    }
}
