import Foundation

/// Cola de islas: conserva la de más prioridad, descarta las obsoletas y caduca las temporizadas.
/// Un solo temporizador de repaso, no uno por aviso.
final class ContentQueue {
    private(set) var presented: Island?
    var onChange: ((Island?) -> Void)?

    /// En qué momento caduca lo presentado: lo necesita el controlador para re-presentar un aviso
    /// encolado sin reiniciarle el temporizador.
    var presentedDeadline: Date? { deadline }

    private var pending: [Island] = []
    private var deadline: Date?
    private var sweeper: Timer?

    func start() {
        guard sweeper == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.sweep() }
        RunLoop.main.add(timer, forMode: .common)
        sweeper = timer
    }

    func stop() {
        sweeper?.invalidate()
        sweeper = nil
    }

    /// Olvida lo presentado al instante: lo usa el controlador cuando el usuario cierra la isla a
    /// mano, para que el plegado no la vuelva a sacar de la cola.
    func dropPresented() {
        presented = nil
        deadline = nil
        onChange?(nil)
    }

    func enqueue(_ island: Island) {
        guard let current = presented else {
            show(island)
            return
        }
        if current.kind == island.kind || island.kind.preempts || current.kind < island.kind {
            show(island)
        } else {
            pending.append(island)
        }
    }

    /// Se presenta en el acto: la isla mide su propio texto al abrirse y no puede esperar al repaso.
    private func show(_ island: Island) {
        presented = island
        deadline = island.ttl.map { Date().addingTimeInterval($0) }
        onChange?(presented)
    }

    private func sweep() {
        if let deadline, Date() >= deadline {
            presented = nil
            self.deadline = nil
            onChange?(nil)
        }
        guard presented == nil, let next = pending.max(by: { $0.kind < $1.kind }) else { return }
        pending.removeAll { $0.id == next.id }
        show(next)
    }
}
