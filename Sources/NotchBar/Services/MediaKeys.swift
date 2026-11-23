import AppKit
import CoreAudio

/// Supresión del HUD nativo (H12). Con `settings.suppressNativeOSD` encendido, un event tap se queda
/// con los eventos `NX_SYSDEFINED` de volumen, silencio y brillo, aplica el cambio por CoreAudio y por
/// el SPI de DisplayServices, y deja que el HUD propio salga por sus lectores de siempre (notificación
/// de propiedad para el volumen, sondeo para el brillo). Las cadenas de la app observada lo dicen
/// claro: «Needs Accessibility to hide the system HUD», y la clave está en el volcado de claves.
///
/// Sin Accesibilidad concedida el tap no se instala: tragar teclas sin permiso daría un teclado mudo
/// sin explicación.
final class MediaKeys {
    static let shared = MediaKeys()

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            isEnabled ? install() : remove()
        }
    }

    /// Paso de volumen y de brillo: 1/16, el escalón que recorre macOS con cada pulsación.
    private static let step: Float = 1.0 / 16.0

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Reintentos mientras falta la Accesibilidad: el permiso se pierde con cada re-firmado, y exigir
    /// reiniciar dejaba el OSD nativo saliendo con el interruptor encendido (queja de campo).
    private var retryWork: DispatchWorkItem?
    private var prompted = false
    private static let retryInterval: TimeInterval = 2

    // Códigos NX_KEYTYPE de los eventos de sistema: 0/1 volumen, 2/3 brillo, 7 silencio.
    private static let keySoundUp: Int = 0
    private static let keySoundDown: Int = 1
    private static let keyBrightnessUp: Int = 2
    private static let keyBrightnessDown: Int = 3
    private static let keyMute: Int = 7
    /// Las teclas multimedia llegan como `NSEventTypeSystemDefined`; `CGEventType` no tiene caso con
    /// ese nombre, así que se usa su valor crudo tanto para la máscara como para el filtro.
    private static let systemDefinedRaw: CGEventType.RawValue = 14
    /// El HUD nativo de Bloq Mayús cuelga del `flagsChanged` de la tecla 57. El driver del teclado
    /// ya ha cambiado el candado y el LED cuando el evento llega al tap, así que tragarlo apaga solo
    /// el popup del sistema: el estado sigue moviéndose y `HUDService` lo lee por sondeo.
    private static let flagsChangedRaw: CGEventType.RawValue = 12
    private static let capsLockKeycode: Int64 = 57

    private func install() {
        guard tap == nil else { return }
        let trusted = AXIsProcessTrusted()
        NSLog("[NotchBar] teclas multimedia: instalando (Accesibilidad=\(trusted ? "sí" : "no"))")
        guard trusted else {
            NSLog("[NotchBar] teclas multimedia: sin Accesibilidad no se puede suprimir el HUD nativo")
            // Cada recompilación re-firma el binario y macOS retira el permiso concedido: se pide una
            // vez con el diálogo del sistema y se reintenta en silencio — en cuanto se conceda en
            // Ajustes se instala el enganche sin reiniciar y sin apagar el interruptor.
            if !prompted {
                prompted = true
                AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeRetainedValue(): true] as CFDictionary)
            }
            scheduleRetry()
            return
        }
        prompted = false
        let mask = CGEventMask((1 << MediaKeys.systemDefinedRaw) | (1 << MediaKeys.flagsChangedRaw))
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let keys = Unmanaged<MediaKeys>.fromOpaque(userInfo).takeUnretainedValue()
            if type == .tapDisabledByTimeout, let tap = keys.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                return Unmanaged.passUnretained(event)
            }
            if type.rawValue == MediaKeys.flagsChangedRaw {
                return keys.consumeCapsLock(event)
            }
            guard type.rawValue == MediaKeys.systemDefinedRaw else {
                return Unmanaged.passUnretained(event)
            }
            return keys.consume(event)
        }
        // Primero el punto más cercano al hardware (`.cghidEventTap`): es el único que en algunas
        // versiones de macOS alcanza a tragar el evento antes de que el sistema dibuje su propio
        // indicador. Si el sistema no lo concede, se intenta en la sesión.
        var port: CFMachPort?
        var installedAt: CGEventTapLocation?
        for location: CGEventTapLocation in [.cghidEventTap, .cgSessionEventTap] {
            port = CGEvent.tapCreate(tap: location,
                                     place: .headInsertEventTap,
                                     options: .defaultTap,
                                     eventsOfInterest: mask,
                                     callback: callback,
                                     userInfo: Unmanaged.passUnretained(self).toOpaque())
            NSLog("[NotchBar] teclas multimedia: tapCreate en \(location == .cghidEventTap ? "HID" : "sesión")"
                + " -> \(port == nil ? "denegado" : "ok")")
            if port != nil {
                installedAt = location
                break
            }
        }
        guard let port else {
            NSLog("[NotchBar] teclas multimedia: el sistema no ha dejado crear el tap; reintenta")
            scheduleRetry()
            return
        }
        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        NSLog("[NotchBar] teclas multimedia: HUD nativo suprimido "
            + "(tap en \(installedAt == .cghidEventTap ? "HID" : "sesión"))")
    }

    /// Sondeo mudo hasta que la Accesibilidad esté concedida; entonces `install()` monta el tap.
    /// La clave persistida NO se apaga: el interruptor refleja la intención del usuario, y el aviso
    /// del sistema y el log explican qué falta.
    private func scheduleRetry() {
        guard retryWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isEnabled else { return }
            self.retryWork = nil
            guard AXIsProcessTrusted() else { self.scheduleRetry(); return }
            NSLog("[NotchBar] teclas multimedia: Accesibilidad concedida; instalando el enganche")
            self.install()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryInterval, execute: work)
    }

    private func remove() {
        retryWork?.cancel()
        retryWork = nil
        prompted = false
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        NSLog("[NotchBar] teclas multimedia: vuelve el HUD nativo")
    }

    /// Se queda con la pulsación y aplica el cambio; el resto de eventos de sistema (expulsar,
    /// reproducción, dictado) siguen su camino.
    private func consume(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let system = NSEvent(cgEvent: event) else { return Unmanaged.passUnretained(event) }
        let keyType = Int((system.data1 & 0xFFFF_0000) >> 16)
        let phase = Int((system.data1 & 0xFFFF) >> 8)
        switch keyType {
        case Self.keySoundUp, Self.keySoundDown, Self.keyMute,
             Self.keyBrightnessUp, Self.keyBrightnessDown:
            // 0x0A es el flanco de bajada: sin este filtro cada pulsación contaría dos veces.
            if phase == 0x0A {
                apply(keyType)
                NSLog("[NotchBar] tecla multimedia \(keyType) consumida "
                      + "volumen=\(Self.volume.map { Int(($0 * 100).rounded()) } ?? -1) "
                      + "brillo=\(Self.brightness.map { Int(($0 * 100).rounded()) } ?? -1)")
            }
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    /// Traga el `flagsChanged` de Bloq Mayús (el candado ya cambió en el driver: esto solo mata el
    /// HUD nativo). Las demás combinaciones de modificadores pasan intactas.
    private func consumeCapsLock(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard event.getIntegerValueField(.keyboardEventKeycode) == Self.capsLockKeycode else {
            return Unmanaged.passUnretained(event)
        }
        NSLog("[NotchBar] tecla: flagsChanged de Bloq Mayús consumido")
        return nil
    }

    private func apply(_ keyType: Int) {
        switch keyType {
        case Self.keySoundUp: setVolume((Self.volume ?? 0) + Double(Self.step))
        case Self.keySoundDown: setVolume((Self.volume ?? 0) - Double(Self.step))
        case Self.keyMute: setMuted(!Self.isMuted)
        case Self.keyBrightnessUp: setBrightness((Self.brightness ?? 0) + Double(Self.step))
        case Self.keyBrightnessDown: setBrightness((Self.brightness ?? 0) - Double(Self.step))
        default: break
        }
    }

    // MARK: - Escrituras

    private func setVolume(_ value: Double) {
        guard let device = Self.defaultOutputDevice() else {
            NSLog("[NotchBar] teclas multimedia: sin dispositivo de salida, el volumen no se mueve")
            return
        }
        let clamped = Float(min(1, max(0, value)))
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var scalar = clamped
        if AudioObjectHasProperty(device, &address),
           AudioObjectSetPropertyData(device, &address, 0, nil,
                                      UInt32(MemoryLayout<Float32>.size), &scalar) == noErr {
            return
        }
        for channel: AudioObjectPropertyElement in [1, 2] {
            address.mElement = channel
            AudioObjectSetPropertyData(device, &address, 0, nil,
                                       UInt32(MemoryLayout<Float32>.size), &scalar)
        }
    }

    private func setMuted(_ muted: Bool) {
        guard let device = Self.defaultOutputDevice() else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = muted ? 1 : 0
        guard AudioObjectHasProperty(device, &address) else { return }
        AudioObjectSetPropertyData(device, &address, 0, nil,
                                   UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let setBrightnessFunction: SetBrightness? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                                  RTLD_NOW),
              let symbol = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: SetBrightness.self)
    }()

    private func setBrightness(_ value: Double) {
        guard let function = Self.setBrightnessFunction else { return }
        _ = function(CGMainDisplayID(), Float(min(1, max(0, value))))
    }

    // MARK: - Lecturas (las mismas vías que el HUD, para que el escalón salga de lo que hay ahora)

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

    private static var volume: Double? {
        guard let device = defaultOutputDevice() else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
        else { return nil }
        return Double(value)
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

    private static var brightness: Double? { HUDService.brightness }
}
