import AppKit
import IOKit.pwr_mgt

/// Cafeína (H10): aserción de energía para que la pantalla no se duerma. Se ve en
/// `pmset -g assertions` con el nombre propio, que es como se verifica sin permisos nuevos.
final class CaffeineService {
    private(set) var isOn = false
    private var assertion: IOPMAssertionID = 0
    private var expiry: DispatchWorkItem?
    private var minutes = 0

    /// Avisa del cambio de estado para que el controlador enseñe la píldora breve.
    var onChange: ((Bool) -> Void)?

    /// Con `minutes > 0` la cafeína se apaga sola al cumplirse el plazo; 0 es sin límite. Repetir la
    /// misma pareja (encendida, mismos minutos) no re-arma la cuenta atrás: el sondeo de preferencias
    /// vuelve a llamar aquí en cada pasada y reiniciaría el plazo indefinidamente.
    func set(_ on: Bool, minutes newMinutes: Int = 0) {
        guard on != isOn else {
            if on, newMinutes != minutes { minutes = newMinutes; scheduleExpiry() }
            return
        }
        if on {
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "NotchBar cafeína" as CFString,
                &id)
            guard status == kIOReturnSuccess else { return }
            assertion = id
        } else if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
        minutes = newMinutes
        isOn = on
        scheduleExpiry()
        onChange?(on)
    }

    func toggle(minutes: Int = 0) { set(!isOn, minutes: minutes) }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = nil
        guard isOn, minutes > 0 else { return }
        let work = DispatchWorkItem { [weak self] in self?.set(false) }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(minutes * 60), execute: work)
    }
}

/// Limpiar pantalla (H10): cortina negra a nivel de protector de pantalla durante N segundos. La
/// app observada la anuncia como «Clean Screen · %ds»; el plazo y el negro son propios [INF].
final class CleanScreenOverlay {
    /// Cortina compartida por el controlador y la ventana de ajustes.
    static let shared = CleanScreenOverlay()

    private(set) var isShowing = false
    private var windows: [NSWindow] = []
    private var endWork: DispatchWorkItem?
    private let keyBlocker = KeyBlocker()
    var onEnd: (() -> Void)?

    /// `lockKeys` traga la tecla mientras dura la cortina (para limpiar el teclado sin escribir);
    /// exige Accesibilidad y, si falta, `show` devuelve `false` sin impedir la cortina.
    @discardableResult
    func show(seconds: TimeInterval = 10, lockKeys: Bool = false) -> Bool {
        guard !isShowing else { return true }
        isShowing = true
        let locked = lockKeys && keyBlocker.start()
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            // Los clics atraviesan: la cortina no debe tragarse una pulsación que el usuario quería
            // dar a la app de debajo; se retira sola al cumplirse el plazo.
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            windows.append(window)
        }
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        endWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        NSLog("[NotchBar] cortina de limpieza: \(Int(seconds)) s, teclado "
            + (lockKeys ? (locked ? "bloqueado" : "sin bloquear (falta Accesibilidad)") : "libre"))
        return !lockKeys || locked
    }

    func hide() {
        guard isShowing else { return }
        endWork?.cancel()
        endWork = nil
        keyBlocker.stop()
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        isShowing = false
        onEnd?()
    }
}

/// Se queda con toda la tecla mientras está instalado, igual que el enganche del OSD nativo pero
/// en sentido contrario: aquí lo que sobra son las pulsaciones del usuario, no el popup del sistema.
final class KeyBlocker {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    func start() -> Bool {
        guard tap == nil, AXIsProcessTrusted() else { return false }
        // Las teclas de la fila superior (brillo, volumen, etc.) no vienen como keyDown sino
        // como eventos `systemDefined` (NX_SYSDEFINED, tipo 14); sin ellos en la máscara, el
        // Físico de la fila escapa al bloqueo.
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << 14)) // .systemDefined (NX_SYSDEFINED), como en MediaKeys
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let blocker = Unmanaged<KeyBlocker>.fromOpaque(userInfo).takeUnretainedValue()
            if type == .tapDisabledByTimeout, let tap = blocker.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                return Unmanaged.passUnretained(event)
            }
            return nil
        }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        guard tap != nil else { return }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
    }

    deinit { stop() }
}

/// Bloqueo de teclado sin cortina: el usuario pidió poder fregar el teclado sin que la pantalla
/// se ponga negra. Traga la tecla durante N segundos (re-pulsar la fila re-arma el plazo) y avisa
/// al empezar y al liberar. Necesita Accesibilidad; sin ella `lock` devuelve `false` y no pasa nada.
final class KeyboardLockService {
    static let shared = KeyboardLockService()

    private let blocker = KeyBlocker()
    private var endWork: DispatchWorkItem?
    private(set) var isLocked = false
    var onState: ((Bool) -> Void)?

    @discardableResult
    func lock(seconds: Int) -> Bool {
        guard !isLocked else { schedule(seconds: seconds); return true }
        guard blocker.start() else { return false }
        isLocked = true
        onState?(true)
        schedule(seconds: seconds)
        return true
    }

    func unlock() {
        endWork?.cancel()
        endWork = nil
        guard isLocked else { return }
        blocker.stop()
        isLocked = false
        onState?(false)
    }

    private func schedule(seconds: Int) {
        endWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.unlock() }
        endWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds), execute: work)
    }
}

/// Pestañas en la barra del sistema (H10), gobernadas por `settings.menubar.tabs`, que en la app
/// observada venía con `clipboard`. Un `NSStatusItem` por pestaña; con `iconsCollapsed` se pliegan
/// tras un solo botón con menú.
final class MenuBarTabs: NSObject {
    /// Qué hace el botón: abrir el panel en esa pestaña.
    var onSelect: ((NotchTab) -> Void)?

    private var items: [NSStatusItem] = []
    private var tabs: [NotchTab] = []

    func apply(_ tabs: [NotchTab], collapsed: Bool) {
        removeAll()
        self.tabs = tabs
        guard !tabs.isEmpty else { return }
        if collapsed {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = image(for: "chevron.down")
            item.button?.toolTip = "Pestañas"
            let menu = NSMenu()
            for tab in tabs {
                let entry = NSMenuItem(title: tab.title, action: #selector(pickMenu(_:)), keyEquivalent: "")
                entry.target = self
                entry.tag = tabs.firstIndex(of: tab) ?? 0
                entry.image = image(for: tab.symbol)
                menu.addItem(entry)
            }
            item.menu = menu
            items = [item]
            return
        }
        for tab in tabs {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = image(for: tab.symbol)
            item.button?.toolTip = tab.title
            item.button?.target = self
            item.button?.action = #selector(pickTab(_:))
            item.button?.tag = tabs.firstIndex(of: tab) ?? 0
            items.append(item)
        }
    }

    func removeAll() {
        for item in items { NSStatusBar.system.removeStatusItem(item) }
        items.removeAll()
        tabs.removeAll()
    }

    @objc private func pickTab(_ sender: NSStatusBarButton) {
        select(tag: sender.tag)
    }

    @objc private func pickMenu(_ sender: NSMenuItem) {
        select(tag: sender.tag)
    }

    private func select(tag: Int) {
        guard tag >= 0, tag < tabs.count else { return }
        onSelect?(tabs[tag])
    }

    private func image(for symbol: String) -> NSImage? {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        image?.isTemplate = true
        return image
    }
}
