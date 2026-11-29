import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchController?
    private var statusItem: NSStatusItem?
    private let settings = SettingsWindowController.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else {
            NSLog("NotchBar: sin pantallas disponibles")
            NSApp.terminate(nil)
            return
        }
        let controller = NotchController(screen: screen)
        self.controller = controller
        Hotkeys.shared.setActions([
            .togglePanel: { [weak controller] in controller?.toggle(nil) },
            .openSettings: { [weak self] in self?.settings.show() },
            .startTimer: { [weak controller] in controller?.startFiveTimer(nil) },
            .startShortTimer: { [weak controller] in controller?.startShortTimer(nil) },
            .togglePomodoro: { [weak controller] in controller?.togglePomodoroMenu(nil) },
            .toggleCaffeine: { [weak controller] in controller?.toggleCaffeineHotkey(nil) },
            .cleanScreen: { [weak controller] in controller?.cleanScreenHotkey(nil) },
            .lockKeyboard: { [weak controller] in controller?.lockKeyboardHotkey(nil) },
        ])
        installStatusItem()
        LoginItem.registerIfNeeded()
        DockIcon.apply(Preferences().dockIconEnabled)
        // Modo verificación: `NotchBar --settings` abre la ventana al arrancar, igual que los
        // banderines de sonda de `main.swift`, para poder fotografiar los ajustes sin atajos.
        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [settings] in settings.show() }
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "▁"
        item.button?.toolTip = "NotchBar"

        let menu = NSMenu()
        let openItem = menu.addItem(withTitle: "Abrir NotchBar",
                                   action: #selector(NotchController.toggle(_:)),
                                   keyEquivalent: "")
        openItem.target = controller
        let settingsItem = menu.addItem(withTitle: "Ajustes de NotchBar…",
                                        action: #selector(showSettings(_:)),
                                        keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(.separator())
        let short = menu.addItem(withTitle: "Temporizador 25 s",
                                 action: #selector(NotchController.startShortTimer(_:)),
                                 keyEquivalent: "")
        short.target = controller
        let five = menu.addItem(withTitle: "Temporizador 5 min",
                                action: #selector(NotchController.startFiveTimer(_:)),
                                keyEquivalent: "")
        five.target = controller
        let pomo = menu.addItem(withTitle: "Pomodoro 25/5",
                                action: #selector(NotchController.togglePomodoroMenu(_:)),
                                keyEquivalent: "")
        pomo.target = controller
        menu.addItem(.separator())
        menu.addItem(withTitle: "Salir de NotchBar",
                     action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func showSettings(_ sender: Any?) {
        settings.show()
    }
}

enum LoginItem {
    static func registerIfNeeded() {
        guard #available(macOS 13, *) else { return }
        guard Bundle.main.bundleIdentifier != nil else { return }
        if SMAppService.mainApp.status == .notRegistered {
            try? SMAppService.mainApp.register()
        }
    }

    /// Alta y retirada explícita desde Ajustes → Permisos. El `catch` se registra porque el fallo más
    /// común (app sin bundle o firmada mal) es justo el que el usuario necesita ver en el parte.
    static func setRegistered(_ registered: Bool) {
        do {
            if registered {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("NotchBar: el ajuste del arranque con la sesión falló: \(error.localizedDescription)")
        }
    }
}

/// Icono en el Dock (petición del usuario, 2026-10-28). `main.swift` arranca la app como agregada —es
/// lo que permite que los modos de sondeo y del enganche salgan sin dejar icono ni rebote—, así que
/// enseñarlo consiste en cambiar la política de activación a `.regular`, que además mete la app en
/// ⌘-Tab. Se guarda el último estado aplicado para no relanzar el cambio en cada repaso de ajustes.
enum DockIcon {
    private(set) static var isEnabled = false

    static func apply(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        NSApp.setActivationPolicy(enabled ? .regular : .accessory)
        NSLog("[NotchBar] icono en el Dock: \(enabled ? "visible" : "oculto")")
    }
}
