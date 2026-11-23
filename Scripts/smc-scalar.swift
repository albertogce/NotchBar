import Foundation
import IOKit

// Segundo intento con la temperatura: en Apple Silicon el cliente de AppleSMC puede exponer métodos
// escalares en vez del struct de 80 bytes. Se prueban selectores 0..6 con la clave como escalar y se
// imprime solo lo que responde, para ver dónde cae el valor.
//   smc-scalar [clave]
let name = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "TC0D"
var code: UInt32 = 0
for ch in name.utf8.prefix(4) { code = (code << 8) | UInt32(ch) }

var service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
if service == 0 {
    service = IOServiceGetMatchingService(kIOMainPortDefault,
                                          IOServiceMatching("AppleSMCKeysEndpoint"))
    print("servicio: AppleSMCKeysEndpoint")
}
guard service != 0 else { print("sin servicio"); exit(1) }
var conn: io_connect_t = 0
print("open err=\(IOServiceOpen(service, mach_task_self_, 0, &conn)) conn=\(conn)")

for selector in 0...6 {
    var out = [UInt64](repeating: 0, count: 8)
    var counts = [UInt32](repeating: 8, count: 8)
    let e = out.withUnsafeMutableBufferPointer { outPtr in
        counts.withUnsafeMutableBufferPointer { cntPtr in
            IOConnectCallMethod(conn, UInt32(selector), [UInt64(code)], 1, nil, 0,
                                outPtr.baseAddress, cntPtr.baseAddress, nil, nil)
        }
    }
    if e == KERN_SUCCESS {
        let hex = out.prefix(4).map { String($0, radix: 16) }.joined(separator: " ")
        print("sel \(selector) escalares: \(hex)  counts=\(counts.prefix(2))")
    } else {
        print("sel \(selector) escalares err=\(e)")
    }
    var buffer = [UInt8](repeating: 0, count: 80)
    var size = 80
    let e2 = buffer.withUnsafeMutableBytes { raw in
        IOConnectCallStructMethod(conn, UInt32(selector), [UInt64(code)], 8,
                                  raw.baseAddress, &size)
    }
    if e2 == KERN_SUCCESS {
        print("sel \(selector) struct n=\(size): \(buffer.prefix(min(size, 24)).map { String(format: "%02x", $0) }.joined(separator: " "))")
    }
}
