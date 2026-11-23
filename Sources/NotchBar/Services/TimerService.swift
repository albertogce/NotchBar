import Foundation

/// Temporizador y Pomodoro. Los ciclos (25/5) son los clásicos; la app observada guarda contadores
/// diarios en `pomodoro.dayKeysGregorian`, que llega en H6 con el historial propio.
final class TimerService {
    enum Phase: Equatable {
        case idle
        case timer
        case pomodoroWork
        case pomodoroBreak
    }

    struct Status: Equatable {
        var phase: Phase
        var label: String
        var secondsRemaining: Int
    }

    var onUpdate: ((Status) -> Void)?
    var onIsland: ((Island) -> Void)?

    private(set) var status = Status(phase: .idle, label: "", secondsRemaining: 0)
    private var ticker: Timer?
    private var cycle = 0

    static let pomodoroWork: TimeInterval = 25 * 60
    static let pomodoroBreak: TimeInterval = 5 * 60

    func startTimer(seconds: Int) {
        begin(phase: .timer, seconds: seconds, label: "Temporizador")
    }

    func togglePomodoro() {
        if status.phase == .pomodoroWork || status.phase == .pomodoroBreak {
            stop()
        } else {
            cycle = 0
            begin(phase: .pomodoroWork, seconds: Int(Self.pomodoroWork), label: "Pomodoro")
        }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        status = Status(phase: .idle, label: "", secondsRemaining: 0)
        onUpdate?(status)
    }

    private func begin(phase: Phase, seconds: Int, label: String) {
        ticker?.invalidate()
        status = Status(phase: phase, label: label, secondsRemaining: seconds)
        onUpdate?(status)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        if phase == .pomodoroWork {
            onIsland?(Island(kind: .pomodoroPhase, title: "Pomodoro en marcha",
                             detail: Self.clock(seconds), ttl: 4))
        }
    }

    private func tick() {
        guard status.phase != .idle else { return }
        status.secondsRemaining -= 1
        if status.secondsRemaining > 0 {
            onUpdate?(status)
            return
        }
        switch status.phase {
        case .timer:
            onIsland?(Island(kind: .timerDone, title: "Temporizador terminado", ttl: 8))
            stop()
        case .pomodoroWork:
            cycle += 1
            onIsland?(Island(kind: .breakReminder, title: "Descanso · ciclo \(cycle)",
                             detail: Self.clock(Int(Self.pomodoroBreak)), ttl: 8))
            begin(phase: .pomodoroBreak, seconds: Int(Self.pomodoroBreak), label: "Descanso")
        case .pomodoroBreak:
            onIsland?(Island(kind: .pomodoroPhase, title: "Siguiente pomodoro", ttl: 8))
            begin(phase: .pomodoroWork, seconds: Int(Self.pomodoroWork), label: "Pomodoro")
        case .idle:
            break
        }
    }

    static func clock(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60)
                             : String(format: "%d:%02d", value / 60, value % 60)
    }
}
