import AppKit
import Foundation
import UniformTypeIdentifiers

/// Estante de archivos. La app observada lo describe como una balda donde se «aparcan» copias que
/// luego se sacan arrastrando, y avisa de que las copias viven en su propia carpeta de Application
/// Support y de que quitar una entrada nunca borra el original. Aquí se cumple eso; la forma de
/// «sacar» es poner la copia en el portapapeles, porque el lienzo no recibe eventos de ratón de
/// AppKit (ver §9.bis) y sin `mouseDown` no hay `NSDraggingSession` que lanzar.
final class ShelfService {
    struct Entry: Equatable, Codable {
        var id: String
        var name: String
        var storedPath: String
        var bytes: Int64
        var addedAt: Date = Date()
    }

    private(set) var entries: [Entry] = []
    var onChange: ((Int) -> Void)?

    let directory = ApplicationSupport.shelf
    private let manifestURL = ApplicationSupport.file("shelf.json")
    private var prefs = Preferences()
    /// Tope del estante: las entradas más antiguas se retiran con su copia.
    static let capacity = 24

    init(prefs: Preferences) {
        self.prefs = prefs
        load()
        purge(olderThan: 24 * 3600)
        NSLog("[NotchBar] estante: \(entries.count) entrada(s) recuperadas de \(directory.path)")
    }

    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }

    /// Copia los archivos pedidos dentro de la carpeta del estante. Devuelve cuántos se han añadido.
    @discardableResult
    func stage(_ urls: [URL], reason: String) -> Int {
        var added: [Entry] = []
        for url in urls where url.isFileURL {
            guard let entry = copyIn(url) else { continue }
            added.append(entry)
        }
        guard !added.isEmpty else { return 0 }
        entries.insert(contentsOf: added, at: 0)
        trim()
        save()
        prefs.addShelfStaged(added.count)
        NSLog("[NotchBar] estante: \(added.count) archivo(s) «\(added.map { $0.name }.joined(separator: ", "))» por \(reason)")
        onChange?(added.count)
        return added.count
    }

    /// Añade contenido binario ya en memoria (una captura de pantalla copiada al portapapeles).
    @discardableResult
    func stage(data: Data, name: String, reason: String) -> Entry? {
        let url = directory.appendingPathComponent(name)
        do { try data.write(to: url) } catch {
            NSLog("[NotchBar] estante: fallo al escribir «\(name)» (\(error.localizedDescription))")
            return nil
        }
        let entry = Entry(id: UUID().uuidString, name: name, storedPath: url.path,
                          bytes: Int64(data.count))
        entries.insert(entry, at: 0)
        trim()
        save()
        prefs.addShelfStaged(1)
        NSLog("[NotchBar] estante: 1 archivo «\(name)» por \(reason)")
        onChange?(1)
        return entry
    }

    /// Quita la entrada y borra solo nuestra copia.
    func remove(_ id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: index)
        try? FileManager.default.removeItem(atPath: entry.storedPath)
        save()
        NSLog("[NotchBar] estante: fuera «\(entry.name)» (quedan \(entries.count))")
        onChange?(0)
    }

    /// «Arrástralo fuera y úsalo»: deja la copia en el portapapeles como archivo, igual que un ⌘C en
    /// el Finder, para que el destino lo reciba por arrastre o pegado.
    func publish(_ id: String) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: entry.storedPath) as NSURL])
        NSLog("[NotchBar] estante: «\(entry.name)» en el portapapeles")
    }

    /// La acción observada «Clear Shelf After 24 Hours»: caduca entradas, nunca originales ajenos.
    func purge(olderThan interval: TimeInterval) {
        let cutoff = Date().addingTimeInterval(-interval)
        let expired = entries.filter { $0.addedAt < cutoff }
        guard !expired.isEmpty else { return }
        entries.removeAll { $0.addedAt < cutoff }
        for entry in expired { try? FileManager.default.removeItem(atPath: entry.storedPath) }
        save()
        NSLog("[NotchBar] estante: \(expired.count) entrada(s) caducada(s) (> \(Int(interval / 3600)) h)")
    }

    // MARK: - Persistencia

    private func copyIn(_ url: URL) -> Entry? {
        let values = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = values?[.size] as? Int64, !entries.contains(where: { $0.name == url.lastPathComponent && $0.bytes == size }) else {
            return nil
        }
        let target = uniqueTarget(for: url)
        do { try FileManager.default.copyItem(at: url, to: target) } catch {
            NSLog("[NotchBar] estante: no se ha podido copiar «\(url.lastPathComponent)» (\(error.localizedDescription))")
            return nil
        }
        return Entry(id: UUID().uuidString, name: url.lastPathComponent,
                     storedPath: target.path, bytes: size)
    }

    private func uniqueTarget(for url: URL) -> URL {
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var candidate = directory.appendingPathComponent(url.lastPathComponent)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    private func trim() {
        while entries.count > Self.capacity {
            let entry = entries.removeLast()
            try? FileManager.default.removeItem(atPath: entry.storedPath)
            NSLog("[NotchBar] estante: fuera «\(entry.name)» por tope de \(Self.capacity)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = decoded.filter { entry in
            let exists = FileManager.default.fileExists(atPath: entry.storedPath)
            if !exists { NSLog("[NotchBar] estante: «\(entry.name)» sin copia en disco, se descarta") }
            return exists
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: manifestURL)
    }
}

extension ShelfService.Entry {
    /// Icono según el tipo declarado por la extensión: el estante se dibuja con símbolos del sistema.
    var symbol: String {
        if let type = UTType(filenameExtension: (name as NSString).pathExtension) {
            if type.conforms(to: .folder) { return "folder" }
            if type.conforms(to: .image) { return "photo" }
            if type.conforms(to: .pdf) { return "doc.richtext" }
            if type.conforms(to: .archive) { return "doc.zipper" }
            if type.conforms(to: .movie) { return "film" }
            if type.conforms(to: .audio) { return "music.note" }
            if type.conforms(to: .plainText) || type.conforms(to: .json) { return "doc.plaintext" }
        }
        return "doc"
    }

    var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
