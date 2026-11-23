import AppKit

/// Lanzador (H10): lista las aplicaciones de las carpetas de sistema y abre la elegida. La app
/// observada habla de «Choose apps to pin to the launcher», una rueda (`LauncherWheelView`) y una
/// pestaña con el resto («+%d more in the Launcher tab»). Aquí se cubre la pestaña; la rueda radial
/// queda declarada fuera de alcance en SPEC.md §9.décimo.
final class LauncherService {
    struct Entry {
        var name: String
        var url: URL
        var id: String { url.path }
    }

    private(set) var entries: [Entry] = []

    func scan() {
        let roots = ["/Applications", "/System/Applications", "/Applications/Utilities",
                     "/System/Applications/Utilities"]
        var seen = Set<String>()
        var found: [Entry] = []
        for root in roots {
            let listing = (try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: root),
                includingPropertiesForKeys: [.isApplicationKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in listing where url.pathExtension == "app" {
                guard seen.insert(url.resolvingSymlinksInPath().path).inserted else { continue }
                let name = FileManager.default.displayName(atPath: url.path)
                    .replacingOccurrences(of: ".app", with: "")
                found.append(Entry(name: name, url: url))
            }
        }
        entries = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Abre la app con `NSWorkspace`. Si ya estaba abierta, la trae al frente.
    @discardableResult
    func launch(id: String) -> Bool {
        guard let entry = entries.first(where: { $0.id == id }) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: entry.url, configuration: configuration) { _, error in
            if let error { NSLog("[NotchBar] lanzador: no se pudo abrir \(entry.name): \(error)") }
        }
        NSLog("[NotchBar] lanzador: \(entry.name)")
        return true
    }
}
