import AppKit

/// Historial de copias con fijado. Se entra por sondeo del portapapeles general, que es lo que la
/// app observada puede hacer sin helper privilegiado: vigilar `changeCount` y quedarse con el texto.
/// Los archivos y las imágenes no van al historial: se envían al estante, que es donde la app
/// observada declara que acaban («las imágenes se añaden al estante», «las capturas aterrizan en el
/// estante»).
final class ClipboardService {
    struct Item: Equatable, Codable {
        var id: String
        var text: String
        var pinned: Bool
        var capturedAt: Date
    }

    private(set) var items: [Item] = []
    var onChange: (() -> Void)?

    private let shelf: ShelfService
    private var prefs = Preferences()
    private var timer: Timer?
    private var lastChange = NSPasteboard.general.changeCount
    private let captureSound = NSSound(named: "Pop")
    private let storeURL = ApplicationSupport.file("clipboard.json")

    init(prefs: Preferences, shelf: ShelfService) {
        self.prefs = prefs
        self.shelf = shelf
        load()
    }

    var pinnedCount: Int { items.filter { $0.pinned }.count }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSLog("[NotchBar] portapapeles: a la escucha (límite \(prefs.clipboardHistoryLimit), "
              + "\(items.count) copia(s), \(pinnedCount) fijada(s))")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Vuelve a poner una copia en el portapapeles: «un toque la devuelve».
    func copyAgain(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.text, forType: .string)
        lastChange = pasteboard.changeCount
        NSLog("[NotchBar] portapapeles: «\(item.text)» devuelta al portapapeles")
    }

    /// Borrar una sola copia: la ✕ de la fila del panel. También borra fijadas (soltarlas es el ◆).
    func remove(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        save()
        NSLog("[NotchBar] portapapeles: «\(item.text)» borrada (quedan \(items.count))")
        onChange?()
    }

    /// Fijar/soltar: lo fijado nunca se va por el límite ni por el vaciado.
    func togglePin(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned.toggle()
        trim()
        save()
        NSLog("[NotchBar] portapapeles: «\(items[index].text)» "
              + "\(items[index].pinned ? "fijada" : "soltada") (\(pinnedCount) fijadas)")
        onChange?()
    }

    /// La acción observada «Clear history (keeps pinned)».
    func clearUnpinned() {
        let before = items.count
        items.removeAll { !$0.pinned }
        guard items.count != before else { return }
        save()
        NSLog("[NotchBar] portapapeles: vaciado conservando fijadas (\(before) -> \(items.count))")
        onChange?()
    }

    // MARK: - Sondeo

    private func poll() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChange else { return }
        lastChange = pasteboard.changeCount
        guard !prefs.clipboardCapturePaused else {
            NSLog("[NotchBar] portapapeles: captura en pausa")
            return
        }
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            record(text)
        } else {
            stageNonText(pasteboard)
        }
    }

    private func record(_ text: String) {
        let line = Self.oneLine(text)
        guard !line.isEmpty, items.first?.text != line else { return }
        items.removeAll { $0.text == line }
        items.insert(Item(id: UUID().uuidString, text: line, pinned: false, capturedAt: Date()), at: 0)
        trim()
        save()
        prefs.addClipboardCapture()
        if prefs.clipboardCaptureSoundEnabled { captureSound?.play() }
        NSLog("[NotchBar] portapapeles: copia «\(line)» (\(items.count) en historial, "
              + "total \(prefs.clipboardCaptures))")
        onChange?()
    }

    /// Un ⌘C de archivos o de una imagen se copia al estante; el historial de texto no se toca.
    private func stageNonText(_ pasteboard: NSPasteboard) {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            shelf.stage(urls, reason: "copiado al portapapeles")
            return
        }
        guard let data = pasteboard.data(forType: .tiff) ?? pasteboard.data(forType: .png),
              let image = NSImage(data: data), let png = Self.pngData(image) else { return }
        let name = "copias-\(Self.stamp.string(from: Date())).png"
        shelf.stage(data: png, name: name, reason: "imagen copiada")
    }

    private func trim() {
        let limit = max(1, prefs.clipboardHistoryLimit)
        while items.count > limit {
            guard let victim = items.lastIndex(where: { !$0.pinned }) else { break }
            NSLog("[NotchBar] portapapeles: fuera «\(items[victim].text)» por límite de \(limit)")
            items.remove(at: victim)
        }
    }

    private static func oneLine(_ text: String) -> String {
        let flattened = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        let trimmed = flattened.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 120 ? String(trimmed.prefix(117)) + "…" : trimmed
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private static func pngData(_ image: NSImage) -> Data? {
        guard let rep = image.bestRepresentation(for: NSRect(origin: .zero, size: image.size),
                                                context: nil, hints: nil) as? NSBitmapImageRep else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([Item].self, from: data) else { return }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storeURL)
    }
}
