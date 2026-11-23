import Foundation

/// Carpeta propia de persistencia. La app observada lo dice con todas las letras: «los archivos
/// añadidos a partir de ahora se copian a la carpeta de Application Support de la app», así que el
/// estante y el historial viven ahí, no en las preferencias.
enum ApplicationSupport {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let url = base.appendingPathComponent("NotchBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let shelf: URL = {
        let url = root.appendingPathComponent("Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func file(_ name: String) -> URL { root.appendingPathComponent(name) }
}
