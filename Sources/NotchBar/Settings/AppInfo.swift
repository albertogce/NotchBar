import Carbon.HIToolbox
import CoreGraphics
import ServiceManagement
import SwiftUI

/// Nombre y número de versión leídos del `Info.plist` del bundle.
enum AppInfo {
    private static var dictionary: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    static var version: String { dictionary["CFBundleShortVersionString"] as? String ?? "—" }
    static var build: String { dictionary["CFBundleVersion"] as? String ?? "—" }
}

/// Estado de los permisos e item de arranque que la app necesita o usa.
struct PermissionRow {
    var key: String
    var title: String
    var state: String
    var note: String
    var granted: Bool
    var settingsURL: URL?
}

/// Consulta el estado real cada vez que se le pide, sin cachear: los permisos pueden cambiar con la
/// ventana abierta. No escribe nada: solo lee y enlaza al panel correspondiente de Ajustes del Sistema.
struct PermissionMonitor {
    func rows(at date: Date) -> [PermissionRow] {
        let accessibility = AXIsProcessTrusted()
        let screen = CGPreflightScreenCaptureAccess()
        let login = SMAppService.mainApp.status == .enabled
        return [
            PermissionRow(key: "accessibility",
                          title: "Accessibilidad",
                          state: accessibility ? "Concedido" : "Pendiente",
                          note: "Necesaria para leer el puntero y para los avisos del sistema.",
                          granted: accessibility,
                          settingsURL: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")),
            PermissionRow(key: "screen",
                          title: "Grabación de pantalla",
                          state: screen ? "Concedido" : "Pendiente",
                          note: "Solo para capturas de apoyo; la píldora funciona sin ella.",
                          granted: screen,
                          settingsURL: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")),
            PermissionRow(key: "login",
                          title: "Arranque con la sesión",
                          state: login ? "Registrado" : "No registrado",
                          note: "Se registra solo la primera vez que se ejecuta la app.",
                          granted: login,
                          settingsURL: URL(string: "x-apple.systempreferences:com.apple.General-Settings.extension?LoginItems")),
        ]
    }
}

extension LoginItem {
    static var statusTitle: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "Registrado"
        case .notRegistered: return "No registrado"
        case .requiresApproval: return "Pendiente de aprobación"
        case .notFound: return "No disponible"
        @unknown default: return "Desconocido"
        }
    }
}
