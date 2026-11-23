import AppKit

// Recorta la pieza maestra al cuadrado redondeado de la rejilla de iconos de macOS (lienzo de 1024
// con 824 pt de dibujo y radio 185) sobre fondo transparente. Sin esto el fondo oscuro del dibujo
// se vería como cuatro esquinas cuadradas en el Dock.
//
// Uso: icon-mask.swift <entra.png> <sale.png> [lienzo=1024] [dibujo=824] [radio=185]
let a = CommandLine.arguments
guard a.count >= 3, let image = NSImage(contentsOfFile: a[1]) else {
    FileHandle.standardError.write(Data("icon-mask: faltan argumentos o no se lee la imagen\n".utf8))
    exit(2)
}
let canvas = a.count > 3 ? (Int(a[3]) ?? 1024) : 1024
let art = a.count > 4 ? (Int(a[4]) ?? 824) : 824
let radius = a.count > 5 ? (Double(a[5]) ?? 185) : 185

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else {
    FileHandle.standardError.write(Data("icon-mask: no se puede crear el lienzo\n".utf8))
    exit(3)
}
let rect = NSRect(x: Double(canvas - art) / 2, y: Double(canvas - art) / 2,
                  width: Double(art), height: Double(art))
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
image.draw(in: rect)
NSGraphicsContext.restoreGraphicsState()

guard let data = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("icon-mask: sin PNG de salida\n".utf8))
    exit(4)
}
try! data.write(to: URL(fileURLWithPath: a[2]))
print("recortado \(canvas)px, dibujo \(art)px, radio \(Int(radius)) → \(a[2])")
