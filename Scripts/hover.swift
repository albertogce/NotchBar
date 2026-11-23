import CoreGraphics
import Foundation

// Herramienta de sondeo: mueve el puntero a una coordenada y vuelca las ventanas del notch.
// Uso: hover warp <x> <y> | hover dump [capa] | hover click <x> <y> | hover scroll <x> <y> <líneas>
func windowDump(layerFilter: Int? = 25) {
    let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return }
    for w in list {
        let layer = w[kCGWindowLayer as String] as? Int ?? -1
        if let want = layerFilter, layer != want { continue }
        let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
        let id = w[kCGWindowNumber as String] as? Int ?? -1
        let name = w[kCGWindowName as String] as? String ?? ""
        print("wid=\(id) layer=\(layer) owner=\(owner) x=\(b["X"] ?? "?") y=\(b["Y"] ?? "?") w=\(b["Width"] ?? "?") h=\(b["Height"] ?? "?")\(name.isEmpty ? "" : " name=\(name)")")
    }
}

func warp(_ x: Double, _ y: Double) {
    let pt = CGPoint(x: x, y: y)
    CGWarpMouseCursorPosition(pt)
    // sin esto el servidor de eventos no recalcula las zonas de hover
    if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
        move.post(tap: .cghidEventTap)
    }
}

func click(_ x: Double, _ y: Double) {
    let pt = CGPoint(x: x, y: y)
    let src = CGEventSource(stateID: .hidSystemState)
    warp(x, y)
    usleep(60_000)
    CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    usleep(90_000)
    CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)?
        .post(tap: .cghidEventTap)
}

/// Rueda del ratón sobre una posición: hace falta para recorrer listas de la app observada que no
/// caben en pantalla (la barra lateral de ajustes).
func scroll(_ x: Double, _ y: Double, _ lines: Int32) {
    warp(x, y)
    usleep(60_000)
    CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
            wheel1: lines, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
}

let args = CommandLine.arguments
guard args.count >= 2 else { windowDump(); exit(0) }
switch args[1] {
case "dump":
    // `dump all` vuelca cualquier capa: hace falta para medir las superficies auxiliares de la app
    // observada (panel de pestañas, HUD, orejas), que no viven en la capa 25 del notch.
    if args.count >= 3, args[2] == "all" { windowDump(layerFilter: nil) }
    else if args.count >= 3, let layer = Int(args[2]) { windowDump(layerFilter: layer) }
    else { windowDump() }
case "click":
    guard args.count == 4, let x = Double(args[2]), let y = Double(args[3]) else {
        FileHandle.standardError.write("uso: hover click <x> <y>\n".data(using: .utf8)!)
        exit(2)
    }
    click(x, y)
case "warp":
    guard args.count == 4, let x = Double(args[2]), let y = Double(args[3]) else {
        FileHandle.standardError.write("uso: hover warp <x> <y>\n".data(using: .utf8)!)
        exit(2)
    }
    warp(x, y)
case "scroll":
    guard args.count == 5, let x = Double(args[2]), let y = Double(args[3]), let lines = Int32(args[4]) else {
        FileHandle.standardError.write("uso: hover scroll <x> <y> <líneas>\n".data(using: .utf8)!)
        exit(2)
    }
    scroll(x, y, lines)
default:
    windowDump()
}
