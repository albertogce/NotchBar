import Foundation
import CoreGraphics
import ImageIO

// Bandas de píxeles saturados (verde/naranja/rojo) de una captura: sirve para localizar las barritas
// de las filas de estadísticas. Uso: scan-bars <png> [y0 y1]
let a = CommandLine.arguments
guard a.count >= 2, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { exit(2) }
let w = img.width, h = img.height
var buf = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
let y0 = a.count > 3 ? Int(a[2])! : 0
let y1 = a.count > 4 ? Int(a[3])! : h - 1

func sat(_ x: Int, _ y: Int) -> Bool {
    let i = y * w * 4 + x * 4
    let r = Int(buf[i]), g = Int(buf[i + 1]), b = Int(buf[i + 2])
    let mx = max(r, max(g, b)), mn = min(r, min(g, b))
    return mx - mn > 45 && mx > 60
}
func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
    let i = y * w * 4 + x * 4
    return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
}
print("imagen \(w)x\(h) px")
for y in y0...min(y1, h - 1) {
    var runs: [(Int, Int)] = []
    var start: Int? = nil
    for x in 0..<w {
        if sat(x, y) { if start == nil { start = x } }
        else if let s = start { runs.append((s, x - 1)); start = nil }
    }
    if let s = start { runs.append((s, w - 1)) }
    runs = runs.filter { $1 - $0 >= 6 }
    guard !runs.isEmpty else { continue }
    let parts = runs.map { run -> String in
        let mid = (run.0 + run.1) / 2
        let c = rgb(mid, y)
        return "x=\(run.0)..\(run.1) (\(run.1 - run.0 + 1)px) rgb(\(c.0),\(c.1),\(c.2))"
    }
    print("y=\(y): " + parts.joined(separator: " | "))
}
