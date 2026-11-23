import Foundation
import IOKit
import Darwin

/// Una fila del flyout de estadísticas: icono, etiqueta, valor a la derecha y, si procede, la
/// proporción 0…1 que pinta la barrita. `fraction == nil` es la fila de temperatura, que en la app
/// observada no lleva barra (medido en `evidence/system-stats-flyout.txt`).
struct StatRow: Equatable {
    var symbol: String
    var label: String
    var value: String
    /// Segunda línea bajo la etiqueta; solo se pinta cuando el flyout cabe en una columna.
    var detail: String? = nil
    var fraction: Double? = nil
    /// PID del proceso que representa esta fila. Solo lo traen las filas del listado de procesos: es
    /// la que permite cerrar la tarea pulsándola.
    var pid: pid_t? = nil
}

/// Retrato de la máquina en un instante. Las tasas de red van en bytes/segundo y `nil` significa
/// «sin muestra reciente», que la app observada pinta como `--`.
struct SystemSnapshot: Equatable {
    struct Volume: Equatable {
        var name: String
        var total: UInt64
        var free: UInt64
        var usedFraction: Double {
            guard total > 0 else { return 0 }
            return Double(total - free) / Double(total)
        }
    }
    struct Process: Equatable {
        var pid: pid_t
        var name: String
        /// Porcentaje sobre **una** sola alma, como el monitor del sistema.
        var percent: Double
    }

    var cpu: Double
    var gpu: Double?
    var celsius: Double?
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    var volumes: [Volume]
    var download: Double?
    var upload: Double?
    var processes: [Process]

    var memoryFraction: Double { memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0 }

    /// Filas en el orden medido: CPU, temperatura, GPU, memoria, un volumen por fila, descarga,
    /// subida y «Procesos principales». La clasificación ya viene aplicada en `processes`.
    func rows() -> (meters: [StatRow], processes: [StatRow]) {
        var meters: [StatRow] = [
            StatRow(symbol: "cpu", label: "CPU", value: Self.percentText(cpu), fraction: cpu),
        ]
        if let celsius {
            meters.append(StatRow(symbol: "thermometer", label: "Temperatura",
                                  value: "\(Int(celsius.rounded())) °C"))
        }
        if let gpu {
            meters.append(StatRow(symbol: "display", label: "GPU", value: Self.percentText(gpu),
                                  fraction: gpu))
        }
        meters.append(StatRow(symbol: "memorychip", label: "Memoria",
                              value: Self.gigabytes(memoryUsed), fraction: memoryFraction))
        for volume in volumes {
            meters.append(StatRow(symbol: "externaldrive", label: volume.name,
                                  value: Self.diskGigabytes(volume.free),
                                  detail: "quedan \(Self.diskGigabytes(volume.free)) de "
                                      + "\(Self.diskGigabytes(volume.total))",
                                  fraction: volume.usedFraction))
        }
        meters.append(StatRow(symbol: "arrow.down", label: "Descarga", value: Self.rate(download)))
        meters.append(StatRow(symbol: "arrow.up", label: "Subida", value: Self.rate(upload)))
        let processes = self.processes.map {
            StatRow(symbol: "app.dashed", label: $0.name,
                    value: String(format: "%.0f %%", $0.percent), pid: $0.pid)
        }
        return (meters, processes)
    }

    static func percentText(_ fraction: Double) -> String {
        String(format: "%.0f %%", (fraction * 100).rounded())
    }

    /// GB con la misma escala que la evidencia: tres dígitos significativos (`171 GB`, `86.7 GB`,
    /// `0.0 GB`).
    /// Gigabytes **binarios** (1024³): es la escala con la que la app observada pinta la memoria — su
    /// barra marcaba 67,5 % con 10,8 GB leídos sobre una máquina de 16 GiB.
    static func gigabytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
    }

    /// Gigabytes **decimales** (1000³) para volúmenes: medido sobre las cuatro unidades montadas, la
    /// app observada dice «245 GB» donde hay 245,1·10⁹ y «362 GB» donde hay 361,9·10⁹. Con la escala
    /// binera salían 228 y 337, que no son los números de la evidencia.
    static func diskGigabytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
    }

    /// Tasa en bytes/segundo. Sin muestra reciente la app observada pinta `--`, no `0 KB/s`.
    static func rate(_ bytesPerSecond: Double?) -> String {
        guard let value = bytesPerSecond, value > 0 else { return "--" }
        let kb = value / 1024
        if kb < 1000 { return String(format: "%.0f KB/s", kb) }
        let mb = kb / 1024
        if mb < 1000 { return String(format: "%.0f MB/s", mb) }
        return String(format: "%.1f GB/s", mb / 1024)
    }
}

/// Estadísticas de sistema y red leídas sin privilegios y sin helper:
/// `host_processor_info` (CPU), `host_statistics64` (memoria), `IOAccelerator` (GPU), el cliente de
/// usuario de `AppleSMC` (temperatura), `URL.resourceValues` (volúmenes), `getifaddrs` con `AF_LINK`
/// (red) y `proc_listallpids` + `proc_pid_rusage` (procesos).
///
/// La temperatura es el hallazgo del hito: el cliente SMC responde a un proceso normal en este Mac
/// (ver `Scripts/smc-probe.swift`), así que la fila existe sin helper privilegiado. El control de
/// **velocidad de ventiladores** sí lo exige y sigue fuera de alcance.
final class SystemStatsService {
    var onUpdate: ((SystemSnapshot) -> Void)?
    private(set) var snapshot: SystemSnapshot?
    /// `cpu` o `energy`, espejo de `settings.statsProcessRanking`.
    var ranking: String = "cpu"

    /// Cuántas muestras de red recientes hay que ver para stillar una tasa; con todas a cero la
    /// lectura se muestra como `--` (medido: a los ~4 s de tráfico nulo la app observada lo hace).
    private static let rateWindow = 4
    /// Peso de un despertar inactivo en la clasificación por energía, expresado en milisegundos de
    /// CPU. Es un criterio propio: la app observada solo dice que «los despertares cuentan».
    private static let wakeupWeightMs = 1.0

    private var timer: Timer?
    private var smc: SMCHandle?
    private var previousTicks: [UInt32]?
    private var previousNet: [String: (rx: UInt64, tx: UInt64)]?
    private var previousRusage: [Int32: (cpu: UInt64, wakeups: UInt64)] = [:]
    private var names: [Int32: String] = [:]
    private var rates: [(down: Double, up: Double)] = []
    private var lastSample = ProcessInfo.processInfo.systemUptime

    func start() {
        guard timer == nil else { return }
        sample()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.sample() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        smc?.close()
        smc = nil
    }

    /// Sondeo completo. La clasificación de procesos sigue `ranking` (despertares incluidos con
    /// `energy`).
    func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0.2, now - lastSample)
        lastSample = now

        let cpu = cpuLoad()
        let (down, up) = networkRate(elapsed: elapsed)
        rates.append((down, up))
        if rates.count > Self.rateWindow { rates.removeFirst(rates.count - Self.rateWindow) }
        let quiet = rates.allSatisfy { $0.down < 1 && $0.up < 1 }
        let memory = memoryUsed()

        let next = SystemSnapshot(cpu: cpu,
                                  gpu: gpuLoad(),
                                  celsius: temperature(),
                                  memoryUsed: memory.used,
                                  memoryTotal: memory.total,
                                  volumes: volumes(),
                                  download: quiet ? nil : down,
                                  upload: quiet ? nil : up,
                                  processes: topProcesses(elapsed: elapsed,
                                                          energy: ranking == "energy"))
        snapshot = next
        onUpdate?(next)
    }

    /// Lectura puntual sin arrancar el repaso periódico: es la que usa `--stats-probe`. Entre las dos
    /// muestras hace falta un segundo real, porque CPU, red y procesos se leen como deltas.
    static func oneShot() -> SystemSnapshot {
        let service = SystemStatsService()
        service.sample()
        Thread.sleep(forTimeInterval: 1)
        service.sample()
        return service.snapshot ?? SystemSnapshot(cpu: 0, gpu: nil, celsius: nil, memoryUsed: 0,
                                                  memoryTotal: 1, volumes: [], download: nil,
                                                  upload: nil, processes: [])
    }

    // MARK: - CPU

    /// Suma de los ticks de todas las almas desde el sondeo anterior. El resultado es la fracción
    /// del total de núcleos, 0…1, igual que la lectura observada («CPU, 14 %» con 14 % de una sola
    /// alma en una máquina de 10 núcleos sería 1,4 %).
    private func cpuLoad() -> Double {
        guard let ticks = Self.readTicks() else { return snapshot?.cpu ?? 0 }
        defer { previousTicks = ticks }
        guard let previous = previousTicks, previous.count == ticks.count else { return 0 }
        var busy = 0.0
        var total = 0.0
        // Los contadores vienen por bloques de cuatro: usuario, sistema, inactivo y buena.
        for core in 0..<ticks.count / 4 {
            func delta(_ field: Int) -> UInt32 {
                let base = core * 4
                return ticks[base + field] &- previous[base + field]
            }
            let user = delta(0), system = delta(1), idle = delta(2), nice = delta(3)
            busy += Double(user &+ system &+ nice)
            total += Double(user &+ system &+ idle &+ nice)
        }
        return total > 0 ? min(1, busy / total) : 0
    }

    private static func readTicks() -> [UInt32]? {
        var count = mach_msg_type_number_t(0)
        var info: processor_info_array_t?
        var numCPU = natural_t(0)
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPU, &info, &count)
                == KERN_SUCCESS, let info, count > 0 else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { UInt32(bitPattern: info[$0]) }
    }

    // MARK: - GPU

    /// `IOAccelerator` publica «PerformanceStatistics» → «Device Utilization %»; es la misma cifra
    /// que muestra la app observada (51 % en el registro frente a 49–59 % en su flyout).
    private func gpuLoad() -> Double? {
        var best: Double?
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                                                           kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
               let value = stats["Device Utilization %"] as? Double ?? (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, min(1, value / 100))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return best
    }

    // MARK: - Temperatura

    private func temperature() -> Double? {
        if smc == nil { smc = SMCHandle() }
        return smc?.cpuTemperature()
    }

    // MARK: - Memoria

    /// Páginas activas + cableadas + comprimidas: es la cifra que coincide con la leída en la app
    /// observada (10,7–10,8 GB de 16 GB en esta máquina, barrita naranja al 67 %).
    private func memoryUsed() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride
                                           / MemoryLayout<integer_t>.stride)
        var stats = vm_statistics64()
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (total / 2, total) }
        let page = UInt64(vm_kernel_page_size)
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    // MARK: - Volúmenes

    private func volumes() -> [SystemSnapshot.Volume] {
        // `volumeAvailableCapacityForImportantUsage`: es la lectura que reproduce los números
        // observados (Macintosh HD 171 GB libres de 245, MacWindows 0,0 de 50,0). Con
        // `volumeAvailableCapacity` salían 155 y 50, y la barra del volumen lleno no se llenaba.
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                              options: [.skipHiddenVolumes]) else { return [] }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  let name = values.volumeName,
                  let total = values.volumeTotalCapacity, total > 0 else { return nil }
            return SystemSnapshot.Volume(name: name, total: UInt64(total),
                                         free: UInt64(max(0, values.volumeAvailableCapacityForImportantUsage ?? 0)))
        }
        // Sin ordenar por uso: el orden de `mountedVolumeURLs` (HD, MacWindows, Pendrive, Backup) es
        // el que sale en la evidencia.
    }

    // MARK: - Red

    /// Deltas de los contadores `AF_LINK` de las interfaces físicas (Wi-Fi e Ethernet), sumados.
    private func networkRate(elapsed: TimeInterval) -> (down: Double, up: Double) {
        var current: [String: (rx: UInt64, tx: UInt64)] = [:]
        var interfaces = UnsafeMutablePointer<ifaddrs>(nil)
        guard getifaddrs(&interfaces) == 0, let head = interfaces else { return (0, 0) }
        defer { freeifaddrs(interfaces) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let node = cursor {
            let address = node.pointee.ifa_addr
            if let address, address.pointee.sa_family == UInt8(AF_LINK) {
                let name = String(cString: node.pointee.ifa_name)
                if (name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("awdl")),
                   let data = node.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    current[name, default: (0, 0)].rx += UInt64(data.pointee.ifi_ibytes)
                    current[name, default: (0, 0)].tx += UInt64(data.pointee.ifi_obytes)
                }
            }
            cursor = node.pointee.ifa_next
        }
        defer { previousNet = current }
        guard let previous = previousNet else { return (0, 0) }
        var down = 0.0
        var up = 0.0
        for (name, counters) in current {
            guard let old = previous[name] else { continue }
            // Un reinicio de interfaz deja el contador por debajo: esa muestra se descarta.
            if counters.rx >= old.rx { down += Double(counters.rx - old.rx) }
            if counters.tx >= old.tx { up += Double(counters.tx - old.tx) }
        }
        return (down / elapsed, up / elapsed)
    }

    // MARK: - Procesos

    /// Ocho procesos: la lista medida en la app observada traía cuatro, pero aquí el flyout de procesos
    /// tiene columnas enteras que llenar y el usuario pidió ver los que más energía gastan, no cuatro.
    private static let processListLimit = 8

    /// Con `energy` se suma el peso de los despertares inactivos, que es justo lo que promete la frase
    /// observada.
    private func topProcesses(elapsed: TimeInterval, energy: Bool) -> [SystemSnapshot.Process] {
        var capacity = Int(proc_listallpids(nil, 0))
        if capacity <= 0 { return [] }
        capacity += 32
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytes = capacity * MemoryLayout<pid_t>.stride
        let found = Int(proc_listallpids(&pids, Int32(min(bytes, Int(Int32.max)))))
        guard found > 0 else { return [] }

        var scored: [(pid: pid_t, cpu: UInt64, wakeups: UInt64)] = []
        var fresh: [Int32: (cpu: UInt64, wakeups: UInt64)] = [:]
        for pid in pids.prefix(found) where pid > 0 {
            guard let usage = Self.rusage(pid) else { continue }
            fresh[pid] = usage
            let old = previousRusage[pid]
            let cpu = old.map { usage.cpu > $0.cpu ? usage.cpu - $0.cpu : 0 } ?? 0
            let wakeups = old.map { usage.wakeups > $0.wakeups ? usage.wakeups - $0.wakeups : 0 } ?? 0
            scored.append((pid, cpu, wakeups))
        }
        previousRusage = fresh

        let ranked = scored.map { item -> (pid: pid_t, score: Double) in
            let seconds = Double(item.cpu) / 1_000_000_000
            let base = seconds / elapsed * 100
            return (item.pid, energy ? base + Double(item.wakeups) * Self.wakeupWeightMs / 1000 : base)
        }
        .sorted { $0.score > $1.score }
        .prefix(Self.processListLimit)
        return ranked.map {
            SystemSnapshot.Process(pid: $0.pid, name: name(of: $0.pid), percent: max(0, $0.score))
        }
    }

    /// Cierra un proceso del listado con SIGTERM. Solo puede con los del usuario: si el dueño es
    /// otro, `kill` devuelve EPERM y la fila seguirá ahí. El propio proceso de la app nunca se toca.
    func terminate(pid: pid_t) -> Bool {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        return kill(pid, SIGTERM) == 0
    }

    /// `ri_user_time` y `ri_system_time` vienen en **tics de `mach_absolute_time`**, no en
    /// nanosegundos, aunque el encabezado lo sugiera: tratados como ns esta máquina daba 12 % para un
    /// proceso que `ps` mostraba al 500 % (medido con `proc_pidinfo(PROC_PIDTASKINFO)` como testigo).
    /// Aquí se convierten con el timebase, que en este Mac es 1/24 MHz (41,667 ns).
    private static let nsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == 0, info.denom > 0 else { return 1 }
        return Double(info.numer) / Double(info.denom)
    }()

    private static func rusage(_ pid: pid_t) -> (cpu: UInt64, wakeups: UInt64)? {
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
            }
        }
        guard result == 0 else { return nil }
        let ns = Self.nsPerTick
        let cpu = (Double(info.ri_user_time) + Double(info.ri_system_time)) * ns
        return (UInt64(max(0, cpu)), UInt64(info.ri_pkg_idle_wkups &+ info.ri_interrupt_wkups))
    }

    private func name(of pid: pid_t) -> String {
        if let cached = names[pid] { return cached }
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        let name = length > 0 ? String(cString: buffer) : "pid \(pid)"
        names[pid] = name
        return name
    }
}

/// Cliente de usuario de `AppleSMC` en modo lectura. El `SMCKeyData_t` del kernel va alineado a 4
/// (`key`@0, `vers`@4, `pLimitData`@12, `keyInfo`@28, `result`@40, `status`@41, `data8`@42,
/// `data32`@44, `bytes`@48 = 80 bytes); un `struct` de Swift no reproduce ese relleno — dio 76 bytes
/// y el driver contestaba todo ceros —, así que el búfer se escribe a mano.
final class SMCHandle {
    private static let structSize = 80
    private static let keyInfoOffset = 28
    private static let data8Offset = 42
    private static let bytesOffset = 48
    private static let readKeyInfo: UInt8 = 9
    private static let readBytes: UInt8 = 5
    /// Claves de temperatura del CPU en Apple Silicon que existen en este Mac y su tipo es `flt `
    /// (Float32 little-endian). Se toma la mayor, que es la que coincide con la lectura observada.
    private static let temperatureKeys = ["Tp09", "Tp05", "Tp0C", "Tp04"]

    private var connection: io_connect_t = 0
    private var opened = false

    init() {
        var service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMCKeysEndpoint"))
        }
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        opened = IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS
    }

    func close() {
        guard opened else { return }
        IOServiceClose(connection)
        opened = false
    }

    deinit { close() }

    func cpuTemperature() -> Double? {
        guard opened else { return nil }
        var best: Double?
        for key in Self.temperatureKeys {
            guard let value = readFloat(key) else { continue }
            best = max(best ?? 0, value)
        }
        return best
    }

    private func readFloat(_ key: String) -> Double? {
        guard let info = keyInfo(Self.fourcc(key)), info.type == "flt ", info.size >= 4,
              let bytes = readBytes(Self.fourcc(key), size: info.size) else { return nil }
        let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
        return Double(Float(bitPattern: bits))
    }

    private static func fourcc(_ text: String) -> UInt32 {
        var value: UInt32 = 0
        for byte in text.utf8.prefix(4) { value = (value << 8) | UInt32(byte) }
        return value
    }

    private func call(_ key: UInt32, command: UInt8, dataSize: UInt32) -> [UInt8]? {
        guard opened else { return nil }
        var input = [UInt8](repeating: 0, count: Self.structSize)
        var output = [UInt8](repeating: 0, count: Self.structSize)
        Self.writeLE(key, into: &input, at: 0)
        input[Self.data8Offset] = command
        Self.writeLE(dataSize, into: &input, at: Self.keyInfoOffset)
        var size = Self.structSize
        let result = input.withUnsafeMutableBytes { source in
            output.withUnsafeMutableBytes { target in
                IOConnectCallStructMethod(connection, 2, source.baseAddress, Self.structSize,
                                          target.baseAddress, &size)
            }
        }
        // `result` en el desplazamiento 40: 0 es «clave existe y la operación fue bien».
        guard result == KERN_SUCCESS, output[40] == 0 else { return nil }
        return output
    }

    private func keyInfo(_ key: UInt32) -> (size: Int, type: String)? {
        guard let out = call(key, command: Self.readKeyInfo, dataSize: 0) else { return nil }
        let size = Int(Self.readLE(out, at: Self.keyInfoOffset))
        let type = String(bytes: [out[Self.keyInfoOffset + 7], out[Self.keyInfoOffset + 6],
                                  out[Self.keyInfoOffset + 5], out[Self.keyInfoOffset + 4]],
                          encoding: .ascii) ?? "?"
        return (size, type)
    }

    private func readBytes(_ key: UInt32, size: Int) -> [UInt8]? {
        guard let out = call(key, command: Self.readBytes, dataSize: UInt32(size)) else { return nil }
        return Array(out[Self.bytesOffset..<Self.bytesOffset + min(size, 32)])
    }

    private static func writeLE(_ value: UInt32, into buffer: inout [UInt8], at offset: Int) {
        buffer[offset] = UInt8(value & 0xff)
        buffer[offset + 1] = UInt8(value >> 8 & 0xff)
        buffer[offset + 2] = UInt8(value >> 16 & 0xff)
        buffer[offset + 3] = UInt8(value >> 24 & 0xff)
    }

    private static func readLE(_ buffer: [UInt8], at offset: Int) -> UInt32 {
        UInt32(buffer[offset]) | UInt32(buffer[offset + 1]) << 8
            | UInt32(buffer[offset + 2]) << 16 | UInt32(buffer[offset + 3]) << 24
    }
}
