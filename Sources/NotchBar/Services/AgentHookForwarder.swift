import Foundation

/// Cliente del enganche: lee por la entrada estándar el JSON que el agente pipea, lo pasa a la píldora
/// por el socket y escribe en la salida lo que esta responda.
///
/// Es un modo del propio binario (`--hook-forward`) y no `nc` porque el `nc` de macOS **no se entera**
/// de que el servidor ya ha cerrado: medido, con la entrada abierta se queda hasta el final del `sleep`
/// que la sostiene (30 s de 30 s) y con la entrada cerrada se va en cuanto ve EOF, así que la respuesta
/// que llega después se pierde. Un `PermissionRequest` necesita quedarse escuchando segundos o minutos,
/// y un `SessionStart` tiene que salir al instante; eso solo lo decide el cierre del servidor.
enum AgentHookForwarder {
    /// Nombre de proveedor que pasa el enganche como argumento. `nil` si este arranque no es el forwarder.
    static func provider(in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "--hook-forward") else { return nil }
        guard index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Devuelve el código de salida del proceso. **Nunca** falla ruidosamente: si la píldora no está,
    /// el agente tiene que seguir su propio flujo de permiso como si no hubiera hook.
    static func run(provider: String, payload: Data,
                    directory: URL = AgentHookSocket.containerDirectory(),
                    wait: TimeInterval = 45) -> Int32 {
        // El JSON que pipea el agente trae su salto de línea final y ese carácter **no** puede
        // engarzarse en el `raw` de la línea: convertiría la línea en JSON inválido y el servidor la
        // tiraría como «token ausente o inválido». Medido con el sondeo O19 de la pasada 8.
        let text = (String(data: payload, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = ((try? String(contentsOf: directory.appendingPathComponent("agent-hook.token"),
                                  encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !saved.isEmpty,
              let fd = openConnection(to: directory) else { return 0 }
        defer { close(fd) }
        var out = Data(line(provider: provider, event: eventName(in: text), token: saved,
                            raw: text).utf8)
        out.append(0x0A)
        guard writeAll(fd, out), let reply = readReply(fd, wait: wait) else { return 0 }
        FileHandle.standardOutput.write(reply)
        return 0
    }

    // MARK: - Línea y respuesta

    /// El `raw` se engarza tal cual detrás de `"raw":`, así el forwarder no tiene que escapar un JSON
    /// que puede venir con cualquier contenido.
    private static func line(provider: String, event: String, token: String, raw: String) -> String {
        return "{\"provider\":\"\(provider)\",\"event\":\"\(event)\",\"pid\":\(getpid()),"
            + "\"token\":\"\(token)\",\"raw\":\(raw)}"
    }

    /// Nombre del evento, que es lo que espera `AgentHookSocket`. Si el agente no lo manda, se deja vacío
    /// y el servidor descarta la conexión: mejor eso que inventarse un evento.
    private static func eventName(in text: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
              let name = (object as? [String: Any])?["hook_event_name"] as? String else { return "" }
        return name
    }

    private static func openConnection(to directory: URL) -> Int32? {
        guard let address = AgentHookSocket.address(for: directory.appendingPathComponent("agent-hook.sock"))
        else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let connected = withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { pointer in
                write(fd, pointer.baseAddress!.advanced(by: offset), data.count - offset)
            }
            guard written > 0 else { return false }
            offset += written
        }
        return true
    }

    /// Lee hasta el primer salto de línea o hasta que el servidor cierre. Con `SO_RCVTIMEO` el `read` se
    /// despierta solo, así que no hay sondeo ni `sleep` de por medio.
    private static func readReply(_ fd: Int32, wait: TimeInterval) -> Data? {
        var timeout = timeval(tv_sec: Int(wait), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 4096)
        var reply = Data()
        while true {
            let got = read(fd, &buffer, buffer.count)
            if got <= 0 {
                return reply.isEmpty ? nil : reply
            }
            if let newline = buffer[0..<got].firstIndex(of: 0x0A) {
                reply.append(contentsOf: buffer[0..<newline])
                return reply
            }
            reply.append(contentsOf: buffer[0..<got])
        }
    }
}
