import Foundation
import ImageIO
import CoreGraphics

// Colores saturados de una fila: sirve para medir el relleno de las barras de estadísticas,
// que son verdes/naranjas/rojas sobre un riel gris (el gris no cuenta como color).
//   color <png> <fila-px> [x-inicial] [x-final]
//   color px <png> <x,y> [x,y …]        -> imprime el RGB de píxeles concretos
let a = CommandLine.arguments
if a.count >= 3, a[1] == "px" {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("no se lee \(a[2])"); exit(2) }
    let w = img.width, h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    for spec in a.dropFirst(3) {
        let parts = spec.split(separator: ",").compactMap { Int($0) }
        guard parts.count == 2, parts[0] >= 0, parts[0] < w, parts[1] >= 0, parts[1] < h else { continue }
        let i = parts[1] * w * 4 + parts[0] * 4
        print(String(format: "%d,%d = rgb(%d,%d,%d)", parts[0], parts[1],
                     Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2])))
    }
    exit(0)
}
guard a.count >= 3, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("uso: color <png> <fila> [x0] [x1]"); exit(2) }
let w = img.width, h = img.height
var buf = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
let row = min(h - 1, max(0, Int(a[2]) ?? 0))
let x0 = a.count > 3 ? (Int(a[3]) ?? 0) : 0
let x1 = a.count > 4 ? (Int(a[4]) ?? w - 1) : w - 1

func px(_ x: Int) -> (Int, Int, Int) {
    let i = row * w * 4 + x * 4
    return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
}
func kind(_ x: Int) -> String {
    let (r, g, b) = px(x)
    let mx = max(r, g, b), mn = min(r, g, b)
    guard mx - mn > 40, mx > 60 else { return r > 90 || g > 90 || b > 90 ? "." : " " }
    if g >= r && g > b { return "G" }
    if r > g && g > b { return "O" }
    if r > g && b > g { return "P" }
    return "R"
}
var out = ""
for x in x0...x1 { out.append(kind(x)) }
print("fila \(row): \(out)")
// tramo coloreado continuo más largo
var best = (0, 0, " "), cur = (0, 0, " ")
for x in x0...x1 {
    let k = kind(x)
    if k == "." || k == " " { cur = (0, 0, k); continue }
    if cur.1 == 0 { cur.0 = x }
    cur.1 = x
    if cur.1 - cur.0 > best.1 - best.0 { best = cur }
}
if best.1 > best.0 {
    print(String(format: "tramo %@ x=%d..%d (%d px = %.1f pt)  centro=%.1f pt",
                 best.2, best.0, best.1, best.1 - best.0 + 1,
                 Double(best.1 - best.0 + 1) / 2, Double(best.0 + best.1) / 2))
}
