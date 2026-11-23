import Foundation
import IOKit.ps
import IOKit

struct BatteryStatus: Equatable {
    var percent: Int
    var isCharging: Bool
    var isOnAC: Bool
    var secondsRemaining: Int
    var lowPowerMode: Bool

    var remainingText: String? {
        guard !isOnAC, secondsRemaining > 0 else { return nil }
        return String(format: "%d:%02d", secondsRemaining / 3600, (secondsRemaining % 3600) / 60)
    }
}

/// Datos de la batería que IOKit no publica por las vías habituales: ciclos, capacidad de diseño
/// frente a la de carga real (la salud que enseña Información del Sistema) y la potencia en el borne,
/// todo leído del registro `AppleSmartBattery`. Medido en este Mac: `CycleCount 87`,
/// `DesignCapacity 5760` con `FullChargeCapacity 5271` (91 %), y `Amperage` con signo —positivo al
/// cargar—, así que `Voltage × Amperage` da los vatios de entrada o de salida según el sentido.
struct BatteryDetails: Equatable {
    var cycleCount: Int
    var healthPercent: Int
    var watts: Double
    var adapterWatts: Int?
    var isCharging: Bool
    /// Energía guardada ahora mismo: `AppleRawCurrentCapacity` (mAh) por el voltaje actual. Medido:
    /// 4144 mAh × 12,788 V ≈ 53 Wh.
    var energyWh: Double

    /// La condición que macOS resume en «Normal» o en aviso de asistencia: sin umbral público, se
    /// toma el 80 % de la capacidad original, que es cuando el sistema empieza a recomendar servicio.
    var condition: String { healthPercent >= 80 ? "Normal" : "Asistencia" }

    /// Autonomía según el uso actual: la energía guardada dividida por la potencia de descarga.
    /// En carga no hay autonomía que estimar, y con consumo ~0 se devuelve nil en vez de un infinito.
    var autonomyText: String? {
        guard watts < -0.5 else { return nil }
        let minutes = Int((energyWh / abs(watts) * 60).rounded())
        guard minutes >= 5 else { return nil }
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    static func read() -> BatteryDetails? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
                == kIOReturnSuccess,
              let props = propsRef?.takeRetainedValue() as? [String: Any],
              let cycle = props["CycleCount"] as? Int,
              let voltage = props["Voltage"] as? Int,
              let amperage = props["Amperage"] as? Int,
              let data = props["BatteryData"] as? [String: Any],
              let design = data["DesignCapacity"] as? Int, design > 0
        else { return nil }
        let full = (data["FullChargeCapacity"] as? Int)
            ?? (data["AppleRawMaxCapacity"] as? Int) ?? design
        let mah = (data["AppleRawCurrentCapacity"] as? Int)
            ?? (data["RemainingCapacity"] as? Int) ?? 0
        let watts = Double(voltage) * Double(amperage) / 1_000_000
        let adapter = (props["AdapterDetails"] as? [String: Any])?["Watts"] as? Int
        return BatteryDetails(cycleCount: cycle,
                              healthPercent: min(100, max(0, Int((Double(full) / Double(design)
                                * 100).rounded()))),
                              watts: (watts * 10).rounded() / 10,
                              adapterWatts: adapter,
                              isCharging: (props["IsCharging"] as? Bool) ?? false,
                              energyWh: (Double(mah) * Double(voltage) / 1_000_000 * 10)
                                  .rounded() / 10)
    }
}

/// Estado de batería leído de IOKit, con aviso en los cambios que la app observada también avisa:
/// nivel bajo (según umbral), enchufado/desenenchufado, carga completa y Modo de Energía Bajo.
final class BatteryService {
    var onUpdate: ((BatteryStatus) -> Void)?
    var onIsland: ((Island) -> Void)?

    private(set) var status: BatteryStatus?
    private var source: CFRunLoopSource?
    private var threshold: Int

    init(threshold: Int) {
        self.threshold = threshold
    }

    func setThreshold(_ value: Int) {
        threshold = value
    }

    func start() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { pointer in
            guard let pointer else { return }
            Unmanaged<BatteryService>.fromOpaque(pointer).takeUnretainedValue().refresh()
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue()
        else { return }
        CFRunLoopAddSource(RunLoop.main.getCFRunLoop(), source, .defaultMode)
        self.source = source
    }

    func stop() {
        guard let source else { return }
        CFRunLoopRemoveSource(RunLoop.main.getCFRunLoop(), source, .defaultMode)
        self.source = nil
    }

    private func read() -> BatteryStatus? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for powerSource in list {
            guard let description = IOPSGetPowerSourceDescription(snapshot, powerSource)?.takeUnretainedValue()
                as? [String: Any],
                let capacity = description[kIOPSCurrentCapacityKey] as? Int,
                let maximum = description[kIOPSMaxCapacityKey] as? Int,
                maximum > 0
            else { continue }
            let charging = (description[kIOPSIsChargingKey] as? Bool) ?? false
            let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            var remaining = IOPSGetTimeRemainingEstimate()
            if remaining == kIOPSTimeRemainingUnlimited || remaining == kIOPSTimeRemainingUnknown {
                remaining = (description[kIOPSTimeToEmptyKey] as? Int).map(TimeInterval.init) ?? -1
            }
            return BatteryStatus(percent: Int((Double(capacity) / Double(maximum) * 100).rounded()),
                                 isCharging: charging,
                                 isOnAC: onAC,
                                 secondsRemaining: Int(remaining),
                                 lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
        }
        return nil
    }

    private func refresh() {
        guard let current = read() else { return }
        let previous = status
        status = current
        onUpdate?(current)
        if let island = island(before: previous, now: current) {
            onIsland?(island)
        }
    }

    private func island(before previous: BatteryStatus?, now current: BatteryStatus) -> Island? {
        guard let previous else {
            // primer sondeo: solo el nivel bajo interesa como aviso inicial
            return current.percent <= threshold && !current.isOnAC
                ? Island(kind: .lowBattery, title: "Nivel bajo de batería",
                         detail: lowBatteryLine(current), ttl: 6)
                : nil
        }
        if current.lowPowerMode != previous.lowPowerMode {
            return Island(kind: .lowPowerMode,
                          title: current.lowPowerMode ? "Modo de energía bajo" : "Energía normal",
                          ttl: 4)
        }
        if current.isOnAC != previous.isOnAC {
            return current.isOnAC
                ? Island(kind: .charging, title: "Conectado a la corriente",
                         detail: "\(current.percent) %", ttl: 4)
                : Island(kind: .unplugged, title: "Sin corriente",
                         detail: "\(current.percent) % · \(current.remainingText ?? "—")", ttl: 4)
        }
        if current.percent >= 100 && previous.percent < 100 {
            return Island(kind: .batteryFull, title: "Batería cargada", ttl: 5)
        }
        if current.percent <= threshold && previous.percent > threshold {
            return Island(kind: .lowBattery, title: "Nivel bajo de batería",
                          detail: lowBatteryLine(current), ttl: 6)
        }
        return nil
    }

    /// Línea bajo el título de la isla: nivel, autonomía y el aviso de conectar.
    private func lowBatteryLine(_ status: BatteryStatus) -> String {
        var line = "\(status.percent) %"
        if let remaining = status.remainingText { line += " · quedan \(remaining)" }
        return line + " · conecta el cargador"
    }
}
