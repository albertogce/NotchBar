// Pone en el portapapeles lo que pondría el Finder con ⌘C (URLs de archivo), o lo lee.
// `pbfile write <ruta> [ruta…]` | `pbfile dump`
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
let pasteboard = NSPasteboard.general
switch args.first {
case "write":
    let urls = args.dropFirst().map { URL(fileURLWithPath: $0) }
    pasteboard.clearContents()
    let written = pasteboard.writeObjects(urls.map { $0 as NSURL })
    print("escritos \(written) · \(urls.count) archivo(s): \(urls.map { $0.lastPathComponent })")
case "dump":
    print("tipos: \((pasteboard.types ?? []).map { $0.rawValue })")
    print("texto: \(pasteboard.string(forType: .string) ?? "nil")")
    let urls = (pasteboard.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    print("archivos: \(urls.map { $0.path })")
default:
    print("uso: pbfile write <ruta> [ruta…] | pbfile dump")
}
