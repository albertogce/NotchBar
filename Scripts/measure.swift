import Foundation
import ImageIO
import CoreGraphics

// Mide la silueta oscura de una captura, o diferencia dos capturas píxel a píxel.
// Uso: measure <png> [umbral-luminancia] | measure diff <a.png> <b.png> [umbral-de-diferencia]
let args = CommandLine.arguments

func bitmap(_ path: String) -> (w: Int, h: Int, px: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let bytesPerRow = image.width * 4
    var buffer = [UInt8](repeating: 0, count: bytesPerRow * image.height)
    guard let context = CGContext(data: &buffer,
                                  width: image.width,
                                  height: image.height,
                                  bitsPerComponent: 8,
                                  bytesPerRow: bytesPerRow,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return (image.width, image.height, buffer)
}

if args.count >= 4, args[1] == "diff" {
    guard let a = bitmap(args[2]), let b = bitmap(args[3]) else {
        FileHandle.standardError.write("no se pueden leer las capturas\n".data(using: .utf8)!)
        exit(2)
    }
    let limit = args.count >= 5 ? Double(args[4]) ?? 0.08 : 0.08
    guard a.w == b.w, a.h == b.h else {
        print("dimensiones distintas: \(a.w)x\(a.h) frente a \(b.w)x\(b.h)")
        exit(1)
    }
    // Rango de filas opcional (px de imagen desde arriba) para acotar la comparación a la banda del
    // notch: el contenido del escritorio bajo la barra no debe contar como diferencia.
    let first = args.count >= 7 ? max(0, Int(args[5]) ?? 0) : 0
    let last = args.count >= 7 ? min(a.h - 1, Int(args[6]) ?? a.h - 1) : a.h - 1
    var count = 0
    var minX = a.w, maxX = -1, minY = a.h, maxY = -1
    var rowRanges: [(Int, Int, Int, Int)] = []
    for y in first...last {
        var lo = -1
        var hi = -1
        var n = 0
        for x in 0..<a.w {
            let i = y * a.w * 4 + x * 4
            let dr = abs(Int(a.px[i]) - Int(b.px[i]))
            let dg = abs(Int(a.px[i + 1]) - Int(b.px[i + 1]))
            let db = abs(Int(a.px[i + 2]) - Int(b.px[i + 2]))
            let delta = Double(dr + dg + db) / (3.0 * 255.0)
            guard delta > limit else { continue }
            count += 1
            n += 1
            if lo < 0 { lo = x }
            hi = x
        }
        guard lo >= 0 else { continue }
        // La fila 0 del búfer es la superior: el índice de memoria ya es el de imagen.
        rowRanges.append((y, lo, hi, n))
        minX = min(minX, lo); maxX = max(maxX, hi)
        minY = min(minY, y); maxY = max(maxY, y)
    }
    let total = a.w * (last - first + 1)
    print("diferentes=\(count) de \(total) (\(String(format: "%.3f", Double(count) * 100 / Double(total))) %) umbral=\(limit) filas=\(first)..\(last)")
    if count > 0 {
        print(String(format: "caja de diferencia: x=%d..%d (%.1f..%.1f pt) y=%d..%d (%.1f..%.1f pt)  %dx%d px",
                     minX, maxX, Double(minX) / 2.0, Double(maxX) / 2.0, minY, maxY,
                     Double(minY) / 2.0, Double(maxY) / 2.0, maxX - minX + 1, maxY - minY + 1))
        for (row, lo, hi, n) in rowRanges {
            print(String(format: "fila %3d (y=%5.1f pt) n=%3d x=%3d..%3d w=%3d (%.1f pt)",
                         row, Double(row) / 2.0, n, lo, hi, hi - lo + 1, Double(hi - lo + 1) / 2.0))
        }
    }
    exit(count == 0 ? 0 : 1)
}

// measure bottom <png> <umbral> [centro-x] → última fila oscura contigua desde la fila 0, medida en
// la columna central. Es la forma robusta de acotar lo dibujado: lo que haya detrás de la ventana
// (escritorio u otras ventanas) no cuenta porque interrumpe la contigüidad de la banda negra.
if args.count >= 3, args[1] == "bottom" {
    guard let shot = bitmap(args[2]) else { print("no se puede leer \(args[2])"); exit(2) }
    let limit = args.count >= 4 ? Double(args[3]) ?? 0.1 : 0.1
    let cx = args.count >= 5 ? (Int(args[4]) ?? shot.w / 2) : shot.w / 2
    var last = -1
    for row in 0..<shot.h {
        var dark = true
        for x in [cx - 6, cx, cx + 6] where x >= 0 && x < shot.w {
            let i = row * shot.w * 4 + x * 4
            let lum = (0.2126 * Double(shot.px[i]) + 0.7152 * Double(shot.px[i + 1])
                     + 0.0722 * Double(shot.px[i + 2])) / 255.0
            if lum >= limit { dark = false }
        }
        guard dark else { break }
        last = row
    }
    print(String(format: "ultima fila oscura contigua=%d (%.1f pt) en x=%d umbral=%.2f",
                 last, Double(last) / 2.0, cx, limit))
    exit(last >= 0 ? 0 : 1)
}

// measure span <png> <fila-px> <umbral> [centro-px] → tramo oscuro contiguo que contiene el centro.
// Sirve para acotar el ancho dibujado (no el de la ventana) sin que cuenten el escritorio ni las
// ventanas de primer plano: se mide una fila que atraviesa el cuerpo negro.
if args.count >= 4, args[1] == "span" {
    guard let shot = bitmap(args[2]) else { print("no se puede leer \(args[2])"); exit(2) }
    let row = max(0, min(shot.h - 1, Int(args[3]) ?? 0))
    let limit = Double(args[4]) ?? 0.05
    let center = args.count >= 6 ? (Int(args[5]) ?? shot.w / 2) : shot.w / 2

    func dark(_ x: Int) -> Bool {
        guard x >= 0, x < shot.w else { return false }
        let i = row * shot.w * 4 + x * 4
        let lum = (0.2126 * Double(shot.px[i]) + 0.7152 * Double(shot.px[i + 1])
                 + 0.0722 * Double(shot.px[i + 2])) / 255.0
        return lum < limit
    }
    guard dark(center) else {
        print("fila \(row): el centro x=\(center) no es oscuro (umbral \(limit))")
        exit(1)
    }
    var lo = center
    while dark(lo - 1) { lo -= 1 }
    var hi = center
    while dark(hi + 1) { hi += 1 }
    print(String(format: "fila %d (y=%.1f pt) tramo oscuro x=%d..%d px = %.1f..%.1f pt  ancho=%.1f pt",
                 row, Double(row) / 2.0, lo, hi, Double(lo) / 2.0, Double(hi) / 2.0,
                 Double(hi - lo + 1) / 2.0))
    exit(0)
}

// measure alphabottom <png> [umbral-alfa] [centro-x] → última fila opaca contigua desde la fila 0.
// A diferencia de `bottom`, mide el alfa de una captura de ventana (`screencapture -l`): el
// escritorio y las ventanas de otras apps no cuentan aunque se compongan bajo el cuerpo o encima
// de él.
if args.count >= 3, args[1] == "alphabottom" {
    guard let shot = bitmap(args[2]) else { print("no se puede leer \(args[2])"); exit(2) }
    let limit = args.count >= 4 ? Double(args[3]) ?? 0.9 : 0.9
    let cx = args.count >= 5 ? (Int(args[4]) ?? shot.w / 2) : shot.w / 2
    var last = -1
    for row in 0..<shot.h {
        var opaque = true
        for x in [cx - 6, cx, cx + 6] where x >= 0 && x < shot.w {
            let i = row * shot.w * 4 + x * 4
            if Double(shot.px[i + 3]) / 255.0 < limit { opaque = false }
        }
        guard opaque else { break }
        last = row
    }
    print(String(format: "ultima fila opaca contigua=%d (%.1f pt) en x=%d alfa>=%.2f",
                 last, Double(last) / 2.0, cx, limit))
    exit(last >= 0 ? 0 : 1)
}

// measure widest <png> <fila-px> <umbral> → tramo oscuro más ancho de esa fila (sin exigir que caiga
// en el centro) y su centro. Es la forma de acotar el cuerpo de una isla en una fila concreta: el
// texto blanco interrumpe la columna central, así que «la fila más oscura contigua» da profundidades
// falsas; aquí se mide el cuerpo entero de lado a lado.
if args.count >= 4, args[1] == "widest" {
    guard let shot = bitmap(args[2]) else { print("no se puede leer \(args[2])"); exit(2) }
    let row = max(0, min(shot.h - 1, Int(args[3]) ?? 0))
    let limit = Double(args[4]) ?? 0.05
    func dark(_ x: Int) -> Bool {
        guard x >= 0, x < shot.w else { return false }
        let i = row * shot.w * 4 + x * 4
        let lum = (0.2126 * Double(shot.px[i]) + 0.7152 * Double(shot.px[i + 1])
                 + 0.0722 * Double(shot.px[i + 2])) / 255.0
        return lum < limit
    }
    var best = (-1, -1)
    var start: Int? = nil
    for x in 0...shot.w {
        if x < shot.w, dark(x) {
            if start == nil { start = x }
        } else if let s = start {
            if x - 1 - s > best.1 - best.0 { best = (s, x - 1) }
            start = nil
        }
    }
    print(String(format: "fila %d (y=%.1f pt) tramo=%d..%d px  ancho=%d px (%.1f pt) centro=%.1f px",
                 row, Double(row) / 2.0, best.0, best.1, best.1 - best.0 + 1,
                 Double(best.1 - best.0 + 1) / 2.0, Double(best.0 + best.1) / 2.0))
    exit(best.0 >= 0 ? 0 : 1)
}

guard args.count >= 2, let captured = bitmap(args[1]) else {    FileHandle.standardError.write("no se puede leer \(args.count > 1 ? args[1] : "(sin ruta)")\n".data(using: .utf8)!)
    exit(2)
}
let (width, height, buffer) = captured
let bytesPerRow = width * 4
let threshold = args.count >= 3 ? Double(args[2]) ?? 0.12 : 0.12

func luminance(_ x: Int, _ y: Int) -> Double {
    let i = y * bytesPerRow + x * 4
    let r = Double(buffer[i]) / 255.0
    let g = Double(buffer[i + 1]) / 255.0
    let b = Double(buffer[i + 2]) / 255.0
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

print("captura \(width)x\(height) umbral=\(threshold)")
// CGBitmapContext escribe la fila 0 de memoria en la parte superior de la imagen.
var firstDark = -1
var lastDark = -1
for row in 0..<height {
    let y = row
    var lo = -1
    var hi = -1
    for x in 0..<width where luminance(x, y) < threshold {
        if lo < 0 { lo = x }
        hi = x
    }
    if lo >= 0 {
        print(String(format: "y=%3d (%5.1f pt) x=%3d..%3d w=%3d (%.1f pt)", row, Double(row) / 2.0, lo, hi, hi - lo + 1, Double(hi - lo + 1) / 2.0))
        if firstDark < 0 { firstDark = row }
        lastDark = row
    }
}
print("filas con píxeles oscuros: \(firstDark)..\(lastDark) (alto \(lastDark - max(firstDark, 0) + 1))")
