import AppKit
import Carbon.HIToolbox

/// Atajos globales registrados con Carbon (`RegisterEventHotKey`), que es la única vía que consume
/// la combinación sin exigir Accessibilidad. Cada atajo se guarda en su clave `settings.hotkey.*`
/// como texto legible («⌃⌥,») y vacío significa «sin atajo».
final class Hotkeys {
    enum Name: Int, CaseIterable {
        case togglePanel, openSettings, startTimer

        var key: String {
            switch self {
            case .togglePanel: return "settings.hotkey.togglePanel"
            case .openSettings: return "settings.hotkey.openSettings"
            case .startTimer: return "settings.hotkey.startTimer"
            }
        }
    }

    static let shared = Hotkeys()

    private var refs: [Name: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var actions: [Name: () -> Void] = [:]

    func setActions(togglePanel: @escaping () -> Void,
                    openSettings: @escaping () -> Void,
                    startTimer: @escaping () -> Void) {
        actions = [.togglePanel: togglePanel, .openSettings: openSettings, .startTimer: startTimer]
        installHandlerIfNeeded()
        reload()
    }

    /// Reléese tras cualquier cambio en las claves: el monitor de `UserDefaults` llama aquí.
    func reload() {
        unregisterAll()
        let defaults = UserDefaults.standard
        for name in Name.allCases {
            guard let text = defaults.string(forKey: name.key), !text.isEmpty,
                  let combo = Self.parse(text) else { continue }
            register(name: name, combo: combo)
        }
        NSLog("[NotchBar] atajos activos: \(refs.count)")
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let context, let event else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let name = Name(rawValue: Int(id.id)),
                  let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().actions[name]
            else { return noErr }
            DispatchQueue.main.async { hotkeys() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func register(name: Name, combo: Combo) {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(combo.keyCode), UInt32(combo.carbonFlags),
                                        EventHotKeyID(signature: 0x4E42_4152 /* "NBAR" */,
                                                      id: UInt32(name.rawValue)),
                                        GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs[name] = ref }
    }

    private func unregisterAll() {
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }

    struct Combo {
        var keyCode: Int
        var flags: NSEvent.ModifierFlags
        var carbonFlags: UInt32 {
            var value: UInt32 = 0
            if flags.contains(.command) { value |= UInt32(cmdKey) }
            if flags.contains(.option) { value |= UInt32(optionKey) }
            if flags.contains(.control) { value |= UInt32(controlKey) }
            if flags.contains(.shift) { value |= UInt32(shiftKey) }
            return value
        }
    }

    /// «⌃⌥,» → combinación. Los modificadores se leen glifo a glifo y el resto se toma entero,
    /// porque hay teclas con nombre de varias letras («espacio», «F11»).
    static func parse(_ text: String) -> Combo? {
        var flags: NSEvent.ModifierFlags = []
        var key: String = ""
        for character in text where !character.isWhitespace {
            switch character {
            case "⌘": flags.insert(.command)
            case "⌥": flags.insert(.option)
            case "⌃": flags.insert(.control)
            case "⇧": flags.insert(.shift)
            default: key.append(character)
            }
        }
        // «P» y «F11» conviven en la misma tabla: se prueban las tres grafías antes de rendirse.
        let candidates = [key, key.lowercased(), key.uppercased()]
        guard let code = candidates.lazy.compactMap { Self.keyCodes[$0] }.first else { return nil }
        return Combo(keyCode: code, flags: flags)
    }

    /// Código de tecla → glifo, para la tabulación ANSI estándar del teclado del Mac.
    static func glyph(for keyCode: Int) -> String? {
        keyCodesByNumber[keyCode]
    }

    private static let keyCodesByNumber: [Int: String] = {
        var map: [Int: String] = [:]
        for (glyph, code) in ansi { map[code] = glyph }
        return map
    }()

    private static let keyCodes: [String: Int] = {
        var map: [String: Int] = [:]
        for (glyph, code) in ansi { map[glyph] = code }
        return map
    }()

    /// Tabla ANSI (código de tecla → carácter) para las teclas imprimibles habituales y las de flujo.
    private static let ansi: [(String, Int)] = [
        ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7),
        ("c", 8), ("v", 9), ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16),
        ("t", 17), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("=", 24),
        ("9", 25), ("7", 26), ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("o", 31), ("u", 32),
        ("[", 33), ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("'", 39), ("k", 40), (";", 41),
        ("\\", 42), (",", 43), ("/", 44), ("n", 45), ("m", 46), (".", 47), ("`", 50),
        ("return", 36), ("espacio", 49), ("tab", 48), ("esc", 53), ("⌦", 51),
        ("↑", 126), ("↓", 125), ("←", 121), ("→", 117),
        ("F1", 122), ("F2", 120), ("F3", 99), ("F4", 118), ("F5", 96), ("F6", 97),
        ("F7", 98), ("F8", 100), ("F9", 101), ("F10", 109), ("F11", 103), ("F12", 111),
    ]
}
