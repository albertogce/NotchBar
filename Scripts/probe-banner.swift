import AppKit
import ApplicationServices

// Sonda de banners de notificación. Lo que necesita NotchBar para espejar avisos no es adivinarlo:
// hay que ver qué proceso dibuja el banner y por dónde asoma su texto.
//   dump            -> ventanas CG con capa >= 0 ordenadas por owner (una pasada)
//   watch <seg>     -> imprime solo las ventanas nuevas que aparecen durante N segundos
//   ax <pid|owner>  -> árbol AX de las ventanas del proceso indicado (roles, valores, acciones)
let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "dump"

struct Win { let owner: String; let pid: Int; let name: String; let layer: Int; let bounds: CGRect }

func windows() -> [Win] {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] else { return [] }
    return list.compactMap { d in
        guard let owner = d[kCGWindowOwnerName as String] as? String,
              let pid = d[kCGWindowOwnerPID as String] as? Int,
              let layer = d[kCGWindowLayer as String] as? Int,
              let b = d[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
        // El notch vive en la franja superior; el contenedor de banners es de pantalla completa.
        guard rect.minY < 260, rect.height > 1 else { return nil }
        return Win(owner: owner, pid: pid,
                   name: (d[kCGWindowName as String] as? String) ?? "",
                   layer: layer, bounds: rect)
    }
}

func describe(_ w: Win) -> String {
    String(format: "%-22@ pid=%-6d capa=%-6d x=%.0f y=%.0f w=%.0f h=%.0f  «%@»",
           w.owner as NSString, w.pid, w.layer, w.bounds.minX, w.bounds.minY,
           w.bounds.width, w.bounds.height, w.name as NSString)
}

func attr(_ el: AXUIElement, _ name: String) -> Any? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

func string(_ el: AXUIElement, _ name: String) -> String? {
    attr(el, name) as? String
}

func children(_ el: AXUIElement) -> [AXUIElement] {
    (attr(el, kAXChildrenAttribute as String) as? [AXUIElement]) ?? []
}

func positionSize(_ el: AXUIElement) -> String {
    var out = "?"
    if let p = attr(el, kAXPositionAttribute as String) {
        var pt = CGPoint.zero
        if AXValueGetValue(p as! AXValue, .cgPoint, &pt) { out = "(\(Int(pt.x)),\(Int(pt.y)))" }
    }
    var size = "?"
    if let s = attr(el, kAXSizeAttribute as String) {
        var sz = CGSize.zero
        if AXValueGetValue(s as! AXValue, .cgSize, &sz) { size = "\(Int(sz.width))x\(Int(sz.height))" }
    }
    return "\(out) \(size)"
}

func valueText(_ el: AXUIElement) -> String? {
    if let v = attr(el, kAXValueAttribute as String) as? String, !v.isEmpty { return v }
    if let v = attr(el, kAXValueAttribute as String) as? [Any] {
        var parts: [String] = []
        for item in v {
            let cf = item as CFTypeRef
            if CFGetTypeID(cf) == AXUIElementGetTypeID() {
                if let s = string(cf as! AXUIElement, kAXValueAttribute as String) { parts.append(s) }
            } else if let s = item as? String {
                parts.append(s)
            }
        }
        if !parts.isEmpty { return parts.joined(separator: "|") }
    }
    return nil
}

func dumpTree(_ el: AXUIElement, depth: Int, maxDepth: Int) {
    let role = string(el, kAXRoleAttribute as String) ?? "?"
    let title = string(el, kAXTitleAttribute as String)
    let desc = string(el, kAXDescriptionAttribute as String)
    let help = string(el, kAXHelpAttribute as String)
    let value = valueText(el)
    var pieces = ["[\(role)]"]
    if let id = string(el, "AXIdentifier") { pieces.append("id=\(id)") }
    if let t = title, !t.isEmpty { pieces.append("title=\u{201c}\(t)\u{201d}") }
    if let d = desc, !d.isEmpty { pieces.append("desc=\u{201c}\(d)\u{201d}") }
    if let h = help, !h.isEmpty { pieces.append("help=\u{201c}\(h)\u{201d}") }
    if let v = value, !v.isEmpty { pieces.append("value=\u{201c}\(v)\u{201d}") }
    pieces.append(positionSize(el))
    print(String(repeating: "  ", count: depth) + pieces.joined(separator: " "))
    var actions: CFArray?
    if AXUIElementCopyActionNames(el, &actions) == .success,
       let list = actions as? [String], !list.isEmpty {
        print(String(repeating: "  ", count: depth) + "    acciones=\(list.joined(separator: ","))")
    }
    guard depth < maxDepth else { return }
    for c in children(el) { dumpTree(c, depth: depth + 1, maxDepth: maxDepth) }
}

func axTarget(_ token: String) -> (pid: pid_t, name: String)? {
    if let pid = Int32(token) {
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
        return (pid, name)
    }
    for app in NSWorkspace.shared.runningApplications
    where app.localizedName?.caseInsensitiveCompare(token) == .orderedSame {
        return (app.processIdentifier, app.localizedName ?? token)
    }
    return nil
}

switch mode {
case "dump":
    for w in windows().sorted(by: { $0.layer > $1.layer }) { print(describe(w)) }
case "watch":
    let seconds = Double(args.count > 2 ? args[2] : "8") ?? 8
    var seen = Set(windows().map { "\($0.owner):\($0.layer):\($0.name)" })
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        for w in windows() {
            let key = "\(w.owner):\(w.layer):\(w.name)"
            if !seen.contains(key) {
                seen.insert(key)
                print("NUEVA \(describe(w))")
                fflush(stdout)
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }
case "ax":
    guard args.count > 2, let t = axTarget(args[2]) else {
        print("proceso no encontrado: \(args.count > 2 ? args[2] : "?")"); exit(2)
    }
    let app = AXUIElementCreateApplication(t.pid)
    print("== AX de \(t.name) (pid \(t.pid)) ==")
    guard let wins = attr(app, kAXWindowsAttribute as String) as? [AXUIElement] else {
        print("  sin AXWindows (¿permiso de Accessibilidad?)"); exit(1)
    }
    print("  \(wins.count) ventana(s) AX")
    for (i, w) in wins.enumerated() {
        print("-- ventana \(i) --")
        dumpTree(w, depth: 0, maxDepth: Int(args.count > 3 ? args[3] : "5") ?? 5)
    }
case "park":
    // Prueba de escritura: ¿se puede mover el banner fuera de pantalla desde un app normal?
    guard args.count > 2, let t = axTarget(args[2]) else {
        print("proceso no encontrado: \(args.count > 2 ? args[2] : "?")"); exit(2)
    }
    let newY = Double(args.count > 3 ? args[3] : "-99946") ?? -99_946
    let app = AXUIElementCreateApplication(t.pid)
    guard let wins = attr(app, kAXWindowsAttribute as String) as? [AXUIElement] else {
        print("sin AXWindows (¿permiso de Accesibilidad?)"); exit(1)
    }
    var found: [AXUIElement] = []
    func hunt(_ el: AXUIElement, _ depth: Int) {
        guard depth < 8 else { return }
        let id = (attr(el, "AXIdentifier") as? String) ?? ""
        let kids = children(el)
        if id.count >= 30, kids.contains(where: { (attr($0, "AXIdentifier") as? String) == "title" }) {
            found.append(el)
            return
        }
        for c in kids { hunt(c, depth + 1) }
    }
    for w in wins { hunt(w, 0) }
    print("banneros: \(found.count)")
    for el in found {
        let before = attr(el, kAXPositionAttribute as String)
        var point = CGPoint(x: 1560, y: newY)
        guard let value = AXValueCreate(.cgPoint, &point) else {
            print("  AXValueCreate falló"); continue
        }
        let err = AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, value)
        let after = attr(el, kAXPositionAttribute as String)
        print("  id=\(attr(el, "AXIdentifier") as? String ?? "?") err=\(err.rawValue) "
            + "antes=\(before.map { String(describing: $0) } ?? "nil") "
            + "despues=\(after.map { String(describing: $0) } ?? "nil")")
    }
case "parkchain":
    // ¿Se mueve el banner escribiendo la posición de un ANCESTRO? Notchy lo deja en y = natural-100000,
    // así que se prueba cadena arriba y se restaura enseguida.
    guard args.count > 2, let t = axTarget(args[2]) else {
        print("proceso no encontrado: \(args.count > 2 ? args[2] : "?")"); exit(2)
    }
    let app = AXUIElementCreateApplication(t.pid)
    guard let wins = attr(app, kAXWindowsAttribute as String) as? [AXUIElement] else {
        print("sin AXWindows (¿permiso de Accesibilidad?)"); exit(1)
    }
    var banner: AXUIElement?
    func huntOne(_ el: AXUIElement, _ depth: Int) {
        guard depth < 8, banner == nil else { return }
        let id = (attr(el, "AXIdentifier") as? String) ?? ""
        let kids = children(el)
        if id.count >= 30, kids.contains(where: { (attr($0, "AXIdentifier") as? String) == "title" }) {
            banner = el
            return
        }
        for c in kids { huntOne(c, depth + 1) }
    }
    for w in wins where banner == nil { huntOne(w, 0) }
    guard let found = banner else { print("sin banner en pantalla"); exit(1) }
    func point(_ el: AXUIElement) -> CGPoint? {
        guard let raw = attr(el, kAXPositionAttribute as String) else { return nil }
        let cf = raw as CFTypeRef
        guard CFGetTypeID(cf) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(cf as! AXValue, .cgPoint, &p) ? p : nil
    }
    func setPoint(_ el: AXUIElement, _ target: CGPoint) -> AXError {
        var mutable = target
        guard let value = AXValueCreate(.cgPoint, &mutable) else { return .failure }
        return AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, value)
    }
    print("banner: \(String(describing: point(found)))")
    var node: AXUIElement? = found
    var level = 0
    while let el = node, level < 7 {
        let before = point(el)
        if let b = before {
            let err = setPoint(el, CGPoint(x: b.x, y: b.y - 100_000))
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let bannerNow = point(found)
            print("  nivel \(level) role=\((attr(el, kAXRoleAttribute as String) as? String) ?? "?") "
                + "id=\((attr(el, "AXIdentifier") as? String) ?? "sin id") "
                + "marco=\(positionSize(el)) hijos=\(children(el).count) "
                + "err=\(err.rawValue) antes=\(String(describing: before)) "
                + "banner=\(String(describing: bannerNow))")
            setPoint(el, b)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            print("      restaurado -> banner=\(String(describing: point(found)))")
        }
        let parent = attr(el, "AXParent")
        if let raw = parent {
            let cf = raw as CFTypeRef
            node = CFGetTypeID(cf) == AXUIElementGetTypeID() ? (cf as! AXUIElement) : nil
        } else {
            node = nil
        }
        level += 1
    }
case "press":
    // AXPress sobre el primer elemento cuya descripción/título/value contenga el texto dado.
    // Hace falta para las listas de la app observada que no caben en pantalla: el clic por
    // coordenadas sería imposible, pero la acción AX no necesita que el elemento sea visible.
    //   press <pid|nombre> <texto> [otra texto…]  -> pulsa el botón y opcionalmente un segundo
    guard args.count > 3, let t = axTarget(args[2]) else {
        print("proceso no encontrado"); exit(2)
    }
    let needle = args[3]
    let app = AXUIElementCreateApplication(t.pid)
    var hit: AXUIElement?
    func seek(_ el: AXUIElement, _ depth: Int) {
        guard depth < 14, hit == nil else { return }
        let texts = [string(el, kAXDescriptionAttribute as String),
                    string(el, kAXTitleAttribute as String),
                    valueText(el)].compactMap { $0 }
        let role = string(el, kAXRoleAttribute as String) ?? "?"
        if role == kAXButtonRole as String || role == kAXCheckBoxRole as String,
           texts.contains(where: { $0.range(of: needle, options: .caseInsensitive) != nil }) {
            hit = el
            return
        }
        for c in children(el) { seek(c, depth + 1) }
    }
    if let wins = attr(app, kAXWindowsAttribute as String) as? [AXUIElement] {
        for w in wins { seek(w, 0) }
    }
    guard let target = hit else { print("sin elemento que contenga «\(needle)»"); exit(1) }
    let err = AXUIElementPerformAction(target, kAXPressAction as CFString)
    print("press err=\(err.rawValue) role=\(string(target, kAXRoleAttribute as String) ?? "?") "
        + "desc=\(string(target, kAXDescriptionAttribute as String) ?? "-") marco=\(positionSize(target))")
    if args.count > 4 {
        let again = Double(args[4]) ?? 0.6
        RunLoop.current.run(until: Date().addingTimeInterval(again))
    }
default:
    print("uso: probe-banner <dump|watch <seg>|ax <pid|nombre> [profundidad]|park <pid> [y]|press <pid> <texto> [espera]>")
    exit(2)
}
