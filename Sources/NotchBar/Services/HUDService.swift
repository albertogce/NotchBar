import AppKit
import CoreAudio

/// HUD de nivel (H10). Tres fuentes sin permisos nuevos: el volumen del dispositivo de salida por
/// CoreAudio (notificación de propiedad, sin sondeo), el brillo por `DisplayServicesGetBrightness`
/// (SPI que la app observada también usa) y el estado de Bloq Mayús por los modificadores de sesión.
///
/// Todo se compara con la última lectura y solo se avisa cuando cambia: el HUD no debe salir por
/// un sondeo sin diferencia. Los primeros valores se toman como referencia al arrancar.
final class HUDService {
    struct Reading {
        var kind: NotchContent.HUDCard.Kind
        var fraction: Double?
        var title: String?
    }

    var onShow: ((Reading) -> Void)?
    /// El controlador consulta aquí las claves `settings.*HUDEnabled`.
    var isEnabled: (NotchContent.HUDCard.Kind) -> Bool = { _ in true }

    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress,
                                   AudioObjectPropertyListenerBlock)] = []
    private var systemListener: (AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)?
    private var poll: Timer?
    private var lastDevice: AudioObjectID = kAudioObjectUnknown
    private var lastVolume: Double?
    private var lastMuted = false
    private var lastBrightness: Double?
    private var lastCaps = false
    private var running = false

    // MARK: - Arranque y parada

    func start() {
        guard !running else { return }
        running = true
        lastCaps = Self.capsLockDown
        lastBrightness = Self.brightness
        lastMuted = Self.isMuted
        lastVolume = Self.volume
        watchOutputDevice()
        watchDefaultDevice()
        // El brillo y Bloq Mayús no tienen notificación pública barata: se sondean a 6,7 Hz, que es
        // lo que tarda como mucho en salir el HUD tras pulsar la tecla.
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in self?.pollSources() }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    func stop() {
        running = false
        poll?.invalidate()
        poll = nil
        volumeWork?.cancel()
        volumeWork = nil
        removeListeners()
    }

    deinit { stop() }

    // MARK: - Sondeo de brillo y Bloq Mayús

    private func pollSources() {
        if isEnabled(.capsLock) {
            let down = Self.capsLockDown
            if down != lastCaps {
                lastCaps = down
                onShow?(Reading(kind: .capsLock, fraction: nil, title: down ? "Activado" : "Desactivado"))
            }
        }
        if isEnabled(.brightness), let brightness = Self.brightness {
            if let last = lastBrightness, abs(brightness - last) > 0.01 {
                onShow?(Reading(kind: .brightness, fraction: brightness, title: nil))
            }
            lastBrightness = brightness
        }
    }

    // MARK: - Volumen (CoreAudio)

    private func watchOutputDevice() {
        removeListeners()
        guard let device = Self.defaultOutputDevice() else { return }
        lastDevice = device
        for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
            var address = AudioObjectPropertyAddress(mSelector: selector,
                                                     mScope: kAudioDevicePropertyScopeOutput,
                                                     mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectHasProperty(device, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refreshVolume() }
            if AudioObjectAddPropertyListenerBlock(device, &address, DispatchQueue.main, block) == noErr {
                deviceListeners.append((device, address, block))
            }
        }
    }

    private func watchDefaultDevice() {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.watchOutputDevice()
            self.lastVolume = Self.volume
            self.lastMuted = Self.isMuted
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address,
                                               DispatchQueue.main, block) == noErr {
            systemListener = (address, block)
        }
    }

    private func removeListeners() {
        for (device, address, block) in deviceListeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(device, &address, DispatchQueue.main, block)
        }
        deviceListeners.removeAll()
        if let (address, block) = systemListener {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address,
                                                   DispatchQueue.main, block)
            systemListener = nil
        }
    }

    private var volumeWork: DispatchWorkItem?

    private func refreshVolume() {
        guard isEnabled(.volume) else { return }
        // El listener de CoreAudio dispara antes de que el escalar del dispositivo se asiente
        // (medido: `set volume output volume 58` → lectura inmediata 0,57 y 0,58 cien ms después),
        // así que la lectura se difiere un instante y se coalescen los avisos de una misma ráfaga.
        volumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let muted = Self.isMuted
            guard let volume = Self.volume else { return }
            let changed = self.lastVolume.map { abs($0 - volume) > 0.005 } ?? false
            if muted != self.lastMuted || changed {
                self.lastMuted = muted
                self.lastVolume = volume
                self.onShow?(Reading(kind: .volume, fraction: muted ? 0 : volume,
                                     title: muted ? "Silencio" : nil))
            }
        }
        volumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    // MARK: - Lecturas

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    /// Nivel del canal principal o, si el dispositivo no expone «main», la media de los dos primeros.
    private static var volume: Double? {
        guard let device = defaultOutputDevice() else { return nil }
        if let value = scalar(device, kAudioDevicePropertyVolumeScalar,
                              element: kAudioObjectPropertyElementMain) { return value }
        let channels = [1, 2].compactMap {
            scalar(device, kAudioDevicePropertyVolumeScalar, element: AudioObjectPropertyElement($0))
        }
        return channels.isEmpty ? nil : channels.reduce(0, +) / Double(channels.count)
    }

    private static var isMuted: Bool {
        guard let device = defaultOutputDevice() else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
        else { return false }
        return value != 0
    }

    private static func scalar(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               element: AudioObjectPropertyElement) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
        else { return nil }
        return Double(value)
    }

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private static let brightnessFunction: GetBrightness? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                                  RTLD_NOW),
              let symbol = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: GetBrightness.self)
    }()

    static var brightness: Double? {
        guard let function = brightnessFunction else { return nil }
        var value: Float = 0
        guard function(CGMainDisplayID(), &value) == 0, value >= 0, value <= 1 else { return nil }
        return Double(value)
    }

    static var capsLockDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
    }
}
