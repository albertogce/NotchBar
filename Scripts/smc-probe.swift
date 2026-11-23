import Foundation
import IOKit

// Sonda de temperatura por SMC. El cliente de AppleSMC espera el `SMCKeyData_t` del kernel, que
// está alineado a 4 (key@0, vers@4, pLimit@12, keyInfo@28, result@40, status@41, data8@42,
// data32@44, bytes@48 → 80 bytes). Un `struct` de Swift no garantiza ese relleno — el primer
// intento dio 76 bytes y el driver contestaba todo ceros —, así que se escribe el búfer a mano.
//   smc-probe [clave …]
let keyInfoOffset = 28   // dataSize u32, dataType u32, dataAttributes u8
let data8Offset = 42
let data32Offset = 44
let bytesOffset = 48
let structSize = 80
let readKeyInfo: UInt8 = 9
let readBytes: UInt8 = 5

func fourcc(_ s: String) -> UInt32 {
    var out: UInt32 = 0
    for ch in s.utf8.prefix(4) { out = (out << 8) | UInt32(ch) }
    return out
}
func unfourcc(_ v: UInt32) -> String {
    String(bytes: [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)],
           encoding: .ascii) ?? "?"
}

var service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
if service == 0 {
    service = IOServiceGetMatchingService(kIOMainPortDefault,
                                          IOServiceMatching("AppleSMCKeysEndpoint"))
}
guard service != 0 else { print("sin servicio AppleSMC"); exit(1) }
var conn: io_connect_t = 0
guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else {
    print("IOServiceOpen rechazado"); exit(1)
}

/// Una llamada al selector 2 (HandleYPCEvent) con la clave y el comando; devuelve los 80 bytes de
/// salida. `dataSize` solo importa en READ_BYTES: el kernel lo pide en `keyInfo.dataSize`.
func smcCall(_ code: UInt32, command: UInt8, dataSize: UInt32 = 0) -> (status: Int32, result: UInt8,
                                                                       out: [UInt8]) {
    var buffer = [UInt8](repeating: 0, count: structSize)
    var reply = [UInt8](repeating: 0, count: structSize)
    withUnsafeBytes(of: code.littleEndian) { buffer.replaceSubrange(0..<4, with: $0) }
    buffer[data8Offset] = command
    withUnsafeBytes(of: dataSize.littleEndian) {
        buffer.replaceSubrange(keyInfoOffset..<keyInfoOffset + 4, with: $0)
    }
    var size = structSize
    let e = buffer.withUnsafeMutableBytes { inRaw in
        reply.withUnsafeMutableBytes { outRaw in
            IOConnectCallStructMethod(conn, 2, inRaw.baseAddress, structSize, outRaw.baseAddress, &size)
        }
    }
    return (e, reply[40], reply)
}

func keyInfo(_ code: UInt32) -> (size: Int, type: String, attributes: UInt8)? {
    let (e, result, out) = smcCall(code, command: readKeyInfo)
    guard e == KERN_SUCCESS, result == 0 else { return nil }   // result == 0 → clave existente
    func le32(_ at: Int) -> UInt32 {
        UInt32(out[at]) | UInt32(out[at + 1]) << 8 | UInt32(out[at + 2]) << 16 | UInt32(out[at + 3]) << 24
    }
    // El fourcc viaja como UInt32 nativo: el primer carácter está en el byte alto.
    let type = String(bytes: [out[keyInfoOffset + 7], out[keyInfoOffset + 6],
                              out[keyInfoOffset + 5], out[keyInfoOffset + 4]], encoding: .ascii) ?? "?"
    return (Int(le32(keyInfoOffset)), type, out[keyInfoOffset + 8])
}

func readValue(_ code: UInt32, size: Int) -> [UInt8]? {
    let (e, result, out) = smcCall(code, command: readBytes, dataSize: UInt32(size))
    guard e == KERN_SUCCESS, result == 0 else { return nil }
    return Array(out[bytesOffset..<bytesOffset + min(size, 32)])
}

func decode(_ type: String, _ data: [UInt8]) -> String {
    guard !data.isEmpty else { return "?" }
    switch type {
    case "sp78", "sp1e", "sp87":
        guard data.count >= 2 else { return "?" }
        let raw = Int16(bitPattern: UInt16(data[0]) << 8 | UInt16(data[1]))
        return String(format: "%.2f", Double(raw) / 256.0)
    case "fpl4":
        guard data.count >= 4 else { return "?" }
        let raw = Int32(bitPattern: UInt32(data[0]) << 24 | UInt32(data[1]) << 16
                        | UInt32(data[2]) << 8 | UInt32(data[3]))
        return String(format: "%.2f", Double(raw) / 4096.0)
    case "flt ":
        guard data.count >= 4 else { return "?" }
        let be = UInt32(data[0]) << 24 | UInt32(data[1]) << 16 | UInt32(data[2]) << 8 | UInt32(data[3])
        let le = UInt32(data[3]) << 24 | UInt32(data[2]) << 16 | UInt32(data[1]) << 8 | UInt32(data[0])
        return String(format: "%.2f (be) / %.2f (le)",
                      Double(Float(bitPattern: be)), Double(Float(bitPattern: le)))
    case "ui8 ", "ui16", "ui32", "ui64":
        var v = UInt64(0)
        for b in data { v = (v << 8) | UInt64(b) }
        return "\(v)"
    default:
        return data.map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}

let candidates = CommandLine.arguments.count > 1
    ? Array(CommandLine.arguments.dropFirst(1))
    : ["#KEY", "TC0D", "TC0E", "TC0F", "TC0P", "TC0H", "Tp04", "Tp05", "Tp09", "Tp0C", "Tp0K",
       "Tp0M", "Tp1M", "Tp1T", "Tp2C", "Tp2F", "Tp2H", "Tp2K", "Tp2M", "Tp5H", "Tp6C", "Ts0C",
       "TG0D", "TA0P", "TH0P", "TN0D", "TPCD", "TCXC", "TC0R", "TC1C", "TC2C", "TC3C", "TC4C",
       "TC5C", "TC6C", "TC7C", "TC8C", "TC9C", "TCA1", "TCA2", "TCA3", "TCA4", "TCA5", "TCA6",
       "TCA7", "TCA8", "TCA9", "TCAA", "TCAB", "TCAC", "TCAD", "TCAE", "TCAF"]

var hits = 0
for name in candidates {
    let code = fourcc(name)
    guard let info = keyInfo(code) else { continue }
    hits += 1
    let data = info.size > 0 ? readValue(code, size: info.size) : nil
    print("\(name): tipo=\(info.type) size=\(info.size) "
        + "valor=\(data.map { decode(info.type, $0) } ?? "—")")
}
print("claves vivas: \(hits) de \(candidates.count)")
