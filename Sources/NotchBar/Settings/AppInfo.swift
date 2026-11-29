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
        let login = SMAppService.mainApp.status == .enabled
        return [
            PermissionRow(key: "accessibility",
                          title: "Accessibilidad",
                          state: accessibility ? "Concedido" : "Pendiente",
                          note: "Necesaria para leer el puntero y para los avisos del sistema.",
                          granted: accessibility,
                          settingsURL: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")),
            PermissionRow(key: "login",
                          title: "Arranque con la sesión",
                          state: LoginItem.statusTitle,
                          note: "Se registra y se retira aquí mismo. Si el sistema pide aprobación, "
                              + "el botón lleva al panel «Ítems de inicio» de Ajustes del Sistema.",
                          granted: login,
                          settingsURL: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")),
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
