import AppKit

/// Sondea la posición del puntero y el estado de los botones leyendo el estado global del sistema,
/// como hace la app observada: sus símbolos `HoverIntent.record(_:at:)` e
/// `HoverIntent.isTravelling(_:now:)` muestran que muestrea puntos y descarta el puntero que está
/// viajando. Un panel sin título a nivel de barra de estados no recibe `mouseEntered:` aquí, así que
/// el sondeo es además la única vía medible desde fuera.
final class PointerMonitor {
    struct Reading: Equatable {
        var inside: Bool = false
        /// El puntero se mueve rápido: no es una intención de abrir.
        var travelling: Bool = false
        /// Flanco de subida del botón primario dentro de la región.
        var pressed: Bool = false
        /// Posición del puntero en coordenadas de pantalla (origen abajo-izquierda), para que el
        /// controlador pueda averiguar en qué elemento del panel se ha pulsado.
        var point: CGPoint = .zero
    }

    var onReading: ((Reading) -> Void)?

    private var samples: [(point: CGPoint, time: TimeInterval)] = []
    private var timer: Timer?
    private var wasPressed = false
    private var regionProvider: () -> NSRect = { .zero }

    /// Velocidad por encima de la cual el puntero cuenta como "viajando" (puntos/segundo).
    static let travellingSpeed: CGFloat = 800
    /// Ventana de muestreo para estimar la velocidad.
    static let sampleWindow: TimeInterval = 0.12

    func start(region: @escaping () -> NSRect) {
        regionProvider = region
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let point = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        samples.append((point, now))
        while let first = samples.first, now - first.time > Self.sampleWindow {
            samples.removeFirst()
        }
        let speed = travelledDistance() / Self.sampleWindow
        let region = regionProvider()
        let inside = region.contains(point)
        let pressedNow = (NSEvent.pressedMouseButtons & 1) != 0
        let pressed = pressedNow && !wasPressed && inside
        wasPressed = pressedNow
        onReading?(Reading(inside: inside, travelling: speed > Self.travellingSpeed,
                           pressed: pressed, point: point))
    }

    private func travelledDistance() -> CGFloat {
        guard samples.count > 1 else { return 0 }
        var total: CGFloat = 0
        for index in 1..<samples.count {
            total += hypot(samples[index].point.x - samples[index - 1].point.x,
                           samples[index].point.y - samples[index - 1].point.y)
        }
        return total
    }
}
