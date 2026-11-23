import CoreGraphics
import ImageIO
import Foundation

// Escanea una fila de una captura y devuelve los tramos continuos de píxeles por encima de un
// brillo dado. Sirve para medir dentro del panel negro: las tarjetas no son negras del todo, así que
// su contorno se ve como un tramo «claro» sobre el cuerpo.
//   scan <png> <fila px> <brío 0..1> [ancho minimo px]
let args = CommandLine.arguments
guard args.count >= 4, let img = load(args[1]) else {
    print("uso: scan <png> <fila px> <brío 0..1> [ancho mínimo px]")
    exit(2)
}
let row = Int(args[2]) ?? 0
let limit = Double(args[3]) ?? 0.05
let minWidth = args.count >= 5 ? (Int(args[4]) ?? 0) : 6

func load(_ path: String) -> (px: [UInt8], w: Int, h: Int)? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = image.width, h = image.height
    var buffer = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &buffer, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (buffer, w, h)
}

let y = max(0, min(img.h - 1, row))
var runs: [(Int, Int)] = []
var start = -1
for x in 0..<img.w {
    let i = y * img.w * 4 + x * 4
    let brightness = (Double(img.px[i]) + Double(img.px[i + 1]) + Double(img.px[i + 2])) / (3.0 * 255.0)
    if brightness > limit {
        if start < 0 { start = x }
    } else if start >= 0 {
        if x - start >= minWidth { runs.append((start, x - 1)) }
        start = -1
    }
}
if start >= 0, img.w - start >= minWidth { runs.append((start, img.w - 1)) }
print("fila \(y) (y=\(String(format: "%.1f", Double(y) / 2)) pt) brillo>\(limit)")
for run in runs {
    print(String(format: "  x=%d..%d  w=%d px (%.1f pt)  centro=%.1f pt",
                 run.0, run.1, run.1 - run.0 + 1,
                 Double(run.1 - run.0 + 1) / 2, Double(run.0 + run.1) / 4))
}
