import AppKit
import SwiftUI

/// Ventana de ajustes: sin barra de pestañas, con el título y el tamaño observados. El nombre de
/// autoguardado reproduce la clave de preferencia vista en el volcado real
/// (`NSWindow Frame NotchySettingsWindow`).
final class SettingsWindow: NSWindow {
    init(content: some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 700, height: 712),
                   styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered,
                   defer: false)
        title = "Ajustes de NotchBar"
        contentView = NSHostingView(rootView: content)
        isReleasedWhenClosed = false
        center()
        setFrameAutosaveName("NotchySettingsWindow")
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

/// Dueño de la ventana: se abre una sola vez y trae la app al frente. Instancia única compartida
/// por el delegado y por los ajustes rápidos del panel, para que ambos abran la misma ventana.
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: SettingsWindow?

    func show() {
        if window == nil {
            window = SettingsWindow(content: SettingsView())
            NSLog("[NotchBar] ajustes: ventana creada 700x712")
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
